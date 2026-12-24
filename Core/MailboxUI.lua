local _, ns = ...

-- Postbox :: the window shell.
--
-- One movable, resizable window that replaces the native mailbox: a title bar
-- with a close button, an options cog and a status line; a two-tab bar; and a
-- content area holding one tab panel at a time. This file owns the window, the
-- tabs, the status line, where the window sits on screen, and the mailbox
-- session lifecycle. It owns no mail logic: it asks the domain and the two tab
-- modules to do the work and renders what they report.
--
-- Three things here are subtle enough to be worth reading before editing:
--
--   * Everything that touches MailFrame is taint-sensitive. COMBAT_TAINT.md is
--     the authority; the guards below are load-bearing and each one has a
--     comment saying which failure it prevents.
--   * The status line has three competing writers (see section 4). It is a
--     priority stack, not a text field, because the previous build let an
--     unrelated inbox event erase "Incomplete: 3 left" -- the one message a
--     player most needs to read.
--   * Grid docking is a three-state interaction (docked / dragged this session /
--     free-floating) and users notice when it breaks.

ns.MailboxUI = ns.MailboxUI or {}
local UI = ns.MailboxUI

local max, min, ceil, floor = math.max, math.min, math.ceil, math.floor

-- Underscore-prefixed but public in practice: Core/Skin_EllesmereUI.lua and
-- Core/Skin_ElvUI.lua read `_frame` and `_state.activeTab`, and
-- Core/OptionsPanel.lua writes `_state.freeMoved`. The accessors further down
-- are the preferred route for new code; the fields stay.
UI._state = UI._state or {
  ready          = false,     -- Initialize has run
  visible        = false,     -- our window is up
  mailboxOpen    = false,     -- a mail session is live
  preview        = false,     -- the window is up as the preview (section 5c), no mailbox
  previewPlaced  = false,     -- since the preview, until a mailbox shows it: no place of its saved (5c)
  inboxSeen      = false,     -- a real MAIL_INBOX_UPDATE has landed this visit
  visit          = 0,         -- counts real opens; tells one visit from the next (InboxAsk)
  inboxUpdates   = 0,         -- MAIL_INBOX_UPDATEs this visit (/postbox debug)
  -- inboxFirst: seconds from the open to its first update, nil until one
  -- came; openedAt: GetTime() at the open; asked: what InboxAsk did this
  -- visit ("now", "later"), nil when it did not ask. All /postbox debug's.
  -- late: what the status line says of this visit's list while it has not
  -- come ("asking": InboxAsk asked again; "failed": that brought nothing
  -- either), nil on every other visit; lateGap / lateExpect: Mail Memory's
  -- count of the box less what the game lists, and that count, taken once
  -- as InboxAsk asks, nil unless Mail Memory expects more (InboxAsk.Gap).
  activeTab      = "collect",
  freeMoved      = false,     -- the user dragged the window this session (grid mode)
  attachRows     = 1,         -- rows of attachment slots the compose screen shows
  extraH         = 0,         -- transient height added for a second attachment row
  bodyH          = 0,         -- transient height added for a message that outgrew its box
  extraW         = 0,         -- transient width lent while the Mail tab's top row needs more
  -- slotNativeW / slotSetW: MailFrame's width before Postbox first changed
  -- it, and the width Postbox gave it; nil while it holds none (section 4).
  -- mailSeen: a mailbox has opened in Postbox's window this session; nil
  -- until then, so nothing is written to MailFrame before the first open.
}

-------------------------------------------------------------
-- 0. Lazily resolved dependencies
--
-- Every cross-module reference is resolved at call time, never at file scope,
-- so a TOC reorder degrades to a no-op instead of erroring at load. Every entry
-- point below also survives a nil frame: one error inside an event handler can
-- leave the window half-built with no way back short of /reload.
-------------------------------------------------------------

local function WindowHelpers()
  return ns.Core and ns.Core.UI and ns.Core.UI.Helpers or nil
end

local function L(key)
  local strings = ns.L
  local text = strings and strings[key]
  return type(text) == "string" and text or key
end

-- Format-string reads are protected: a mistyped placeholder in one of the seven
-- locale blocks would otherwise raise inside an event handler.
local function LF(key, ...)
  local template = L(key)
  local ok, formatted = pcall(string.format, template, ...)
  return ok and formatted or template
end

local function CollectPanel()
  local frame = UI._frame
  return frame and frame.Tabs and frame.Tabs.collect or nil
end

local function SendPanel()
  local frame = UI._frame
  return frame and frame.Tabs and frame.Tabs.send or nil
end

-- Rebuild the mail list now. Only the open path wants this: the list has to be
-- populated in the same frame the window appears in, or the player sees an empty
-- mailbox blink past.
local function RefreshCollectPanel()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RefreshMailList then
    collect.RefreshMailList(panel)
  end
end

-- Rebuild the mail list on the next frame, once, however many times this is
-- asked for in between. Everything driven by an event uses this rather than the
-- synchronous call above: MAIL_INBOX_UPDATE arrives in bursts -- the initial
-- inbox load, every body fetch, every CheckInbox -- so a single user-visible
-- change used to cost several complete list rebuilds inside a handful of frames.
-- The collect screen owns the dirty flag; it also drops the work entirely while
-- its panel is hidden.
local function QueueCollectRefresh()
  local panel, collect = CollectPanel(), ns.CollectTab
  if not panel or not collect then return end
  if collect.RequestRefresh then
    collect.RequestRefresh(panel)
  elseif collect.RefreshMailList then
    collect.RefreshMailList(panel)
  end
end

-------------------------------------------------------------
-- 1. Options
--
-- The switches on the profile, below; the settings that are a word or a
-- number (style, quality mark, read mail, History's days, the row and grid
-- arrangements...) have accessor pairs of their own after them. Reads go
-- through the store's non-creating accessor: merely asking whether a flag is
-- set must not write a node into saved variables. Defaults live here rather
-- than being seeded on first read, so an unset option and an option
-- explicitly set to its default behave identically and neither one costs a
-- write.
-------------------------------------------------------------

local OPTION_DEFAULTS = {
  gridDock        = true,
  -- (showTabCounts, Show mail counts, is retired: counts always show. A
  -- value an old profile saved for it is read by nothing.)
  -- The collect screen's single-line mail rows. On: with the figures packed
  -- to the right edge a one-line row carries everything a list is scanned
  -- for, and half again as many mails fit. The two-line row is one click away.
  compactRows     = true,
  -- (How a one-line row's figures stand, in columns or packed, is a word,
  -- not a switch: UI.GetRowPacking below. It was the lineUpColumns switch.)
  -- Swaps the two gestures on a to-collect row: on, a plain click OPENS the mail
  -- and shift/right-click collects it. Off, because the screen is a collect
  -- screen -- the common action is the one-click one -- and because a player who
  -- has used it for a while has the other mapping in their hands.
  previewOnClick  = false,
  -- Return and Delete with Alt on the Mail tab's list (CollectTab,
  -- RV.Marks). On: a feature nobody can find switched off does not exist.
  -- Off for a player whose Alt is busy (push-to-talk): Alt then does
  -- nothing on the list, and an Alt+click is the plain click.
  rowMarks        = true,
  -- Mail Memory (Core/MailMemory.lua): every character's last-seen mailbox,
  -- in its own window and in this one. On: the feature is capture-light and
  -- idle when unused, and a feature nobody can find switched off does not
  -- exist.
  mailMemory      = true,
  -- (mailWarnings, 1.50's switch for the chat line at login, is carried
  -- over at load as warnAtLogin: Postbox.lua.)
  -- Chat line at login: the one line in chat at login about expiring mail
  -- on your characters, by Warn about's rule (MailMemory.lua, MM.Warns).
  -- On: it is what the warning has always been.
  warnAtLogin     = true,
  -- The read mail folded away under its divider, by a click on it, and kept
  -- so between visits (Core/CollectTab.lua, RV.Folded). Off: it is simply
  -- the rest of the list, and the scroll bar is the whole list.
  readFolded      = false,
  -- Right-click-to-attach while the MAIL tab is showing (section 5b). Off,
  -- and this is the one default that was argued the other way first: it
  -- shipped as always-on in 1.24 on the grounds that with a mail window open,
  -- sending the clicked item is what the click means. In use it is not -- a
  -- mailbox visit is where auction wins get equipped and gear gets enchanted,
  -- and a right-click that silently becomes "send this" instead is a surprise
  -- to a player who has never heard of the feature. The Send tab attaches on
  -- right-click either way: that is the client's own behaviour and this
  -- setting neither adds nor removes it.
  attachFromMail  = false,
  -- The collect screen's one-click sweeps (bought, sold, canceled, expired,
  -- other, from alts, and each character group's) under the full-width
  -- Collect button. On since 1.70 (Elliott), for a fresh install and after
  -- every reset: the default grid is three buttons, All bought, All sold and
  -- All expired (GetGridLayout). Off from 1.50 to 1.60, and an install from
  -- then that never chose keeps them off, written out once at load
  -- (Postbox.lua, 4b). Off, the Character Groups window says that its
  -- groups have no button.
  showCategoryButtons = true,
  -- The totals band under the Mail tab's list: earned and spent across the
  -- mail listed. On: it is what the tab has always shown. Off, the blocks
  -- under the list close up and the window's floor comes down with them
  -- (CollectTab, CT.MinPanelHeight). The arrange mode hides and shows it too.
  showTotals      = true,
  -- (The free bag slots on the All mail button have an accessor pair of
  -- their own, UI.GetAllMailRoom, which reads the earlier saved forms.)
  -- (keepRecipient, "leave the recipient in the To: box after a send",
  -- became "After sending, keep", which the Send tab's pins replaced:
  -- neither is read now.)
  -- The stack count on a mail row's item icon, and the edge of a second card
  -- behind it when the mail holds more than one item (CollectTab,
  -- RV.PaintCount), in the Mail tab, History and Mail Memory. On: it is how
  -- bags and the game's own inbox show a stack, and it lets an auction
  -- mail's subject drop the count the icon already writes.
  iconCounts      = true,
  -- A sold auction's mail with no items (only its gold): its row wears the
  -- icon of the item that sold, where Postbox can tell it (CollectTab,
  -- RV.SoldIcon), in the Mail tab, History and Mail Memory. On: the 2.0
  -- look. Off, it wears the gold coin, as it did before 2.0 (the arrange
  -- mode's Item icon card, its AH Sold icon; RV.SoldShowsItem).
  soldItemIcon    = true,
  -- The expiry marks in front of a short mail's amber time left: an arrow
  -- when it goes back to its sender, a bin when it is deleted (CollectTab,
  -- RV.MarksShown), in the Mail tab and Mail Memory. On: it is the 1.60
  -- feature. Off, the time is amber alone; the tooltip still says it.
  expiryMarks     = true,
  -- Alternate rows a shade apart, under the Postbox style (its Row stripes
  -- row; Core/Skin_Postbox.lua). On: the mockups' rows. Off, every row wears
  -- one even shade. The Blizzard look and the host skins stripe as ever.
  rowStripes      = true,
  -- Ctrl+Enter in the Send tab's fields sends the draft, and the Send button
  -- shows the keys (Core/SendTab.lua, 8b). On: it is how the tab has always
  -- sent from the keyboard. Off, Ctrl+Enter is a plain Enter there.
  ctrlEnterSends  = true,
  -- Each list's order kept between visits (UI.GetListSort): on, as it has
  -- been since 1.50. Off, every list goes back to the newest first when the
  -- mailbox closes, and Mail Memory's when its window does
  -- (UI.LetGoListSort). Filters are let go at close either way.
  rememberSort    = true,
  -- The progress line under the title bar while All mail takes more than
  -- one thing (section 3b, UI.RunLineBegin). On: it is the 2.1
  -- feature. Off, no line is made or shown; the words beside it are the
  -- same either way.
  runLine         = true,
  -- The one line in chat after a collect run that moved gold, "Earned ...,
  -- spent ..." (CollectTab, ReportRunMoney). On: it is what a run has always
  -- said. Off, that line is left out; the words in the title bar and the
  -- C.O.D. receipt of a confirmed take (RV.SayCODPaid) are the same either way.
  runMoneyChat    = true,
  -- The Mail tab's list drawn as one bag of items (Core/BagView.lua, the
  -- switch after Sort). Off: the list, as it has always been.
  bagView         = false,
  -- That switch offered at all (Options > Mail tab, One-bag button). On:
  -- the button after Sort. Off, it is not in the row, Search and Sort stand
  -- where they stood before it, the bag is never drawn and bagView is kept
  -- for when it is on again (Core/BagView.lua, BV.Offered).
  bagButton       = true,
  -- Where the names the Send tab offers come from, one switch per source
  -- (the options' Send tab, Recipients): your alts, your guild, your friends,
  -- the people you have mailed, and those you recently grouped with.
  -- On: every source is offered, as it always has been, so a profile from
  -- before them reads as all on. Off, that source is left out of the To:
  -- box's suggestions, the contact picker and Manage Recipients
  -- (ContactService.SourceOn); favorites and names added by hand stay
  -- offered, and nothing saved about a name is touched.
  offerAlts       = true,
  offerGuild      = true,
  offerFriends    = true,
  offerRecent     = true,
  offerGrouped    = true,
  -- The names the game itself would complete for what is typed in the To:
  -- box, offered after every source above (ContactService's `other`), one
  -- switch per kind: the players you whispered with (offerWhispered), and
  -- the players near you right now (offerNear). Off, the game is not asked
  -- for that kind. They replace one switch, offerGame, which is carried
  -- over once at load (UI.Initialize).
  offerWhispered  = true,
  -- Players near you: OFF by default. This line is the one place that
  -- says so; true here offers them to everyone who has not chosen.
  offerNear       = false,
  -- Which of the Send tab's recipient bar buttons stand on the bar, one
  -- switch per button (the options' Send tab, Buttons on the bar, and a
  -- right-click on the bar). Off, only the button goes: its names are still
  -- offered as you type, under All and in Manage Recipients, as its Offer
  -- switch above says. A source switched off takes its button with it
  -- whatever this says. On: every button stands, as it always has, so a
  -- profile from before them reads as all shown. The star and All have none
  -- and always stand (UI.GetBarButton).
  barRecent       = true,
  barAlts         = true,
  barFriends      = true,
  barGuild        = true,
}
-- What a mail row shows, and in what order, is no longer three switches here
-- (rowGold, rowSlots, rowExpiry): it is the row's arrangement, UI.GetRowLayout
-- below, which reads those three switches only to carry an old profile over.

local OPTION_PATH = {}
for key in pairs(OPTION_DEFAULTS) do
  OPTION_PATH[key] = "profile." .. key
end

-- The settings a list refresh reads for every row -- these switches, and the
-- row arrangement, gold, time left and quality mark below, and the category
-- grid's arrangement -- answered from memory until one of them is written. Every write to them is one of this
-- section's setters or one of the resets below, and each of those calls
-- ForgetSettings; a saved-variables root or profile table other than the one
-- the answers were read from (the client restoring saved variables, anything
-- swapping the profile) forgets them as well. A new writer of any of these
-- keys, anywhere, has to go through a setter or call ForgetSettings too.
-- The gold's and the time left's answers are one per arrangement, kept
-- under each one's key (UI.GetGoldMode, UI.GetExpiryWhen).
local settingsMemo = { opt = {}, gold = {}, expiry = {} }

local function ForgetSettings()
  -- A mark that moves with every forgetting: the Mail tab's run binds a
  -- row again in full once it has moved (CollectTab, RV.SKIP).
  UI.settingsGen = (UI.settingsGen or 0) + 1
  local memo = settingsMemo
  local opt = memo.opt
  for key in pairs(opt) do opt[key] = nil end
  local gold, expiry = memo.gold, memo.expiry
  for key in pairs(gold) do gold[key] = nil end
  for key in pairs(expiry) do expiry[key] = nil end
  memo.root, memo.profile = nil, nil
  memo.qIcon, memo.qName = nil, nil
  memo.layout, memo.slots = nil, nil
  memo.packing, memo.barColor, memo.shadowColor, memo.words = nil, nil, nil, nil
  memo.barText, memo.barTextShown, memo.barIcon = nil, nil, nil
  memo.barLook, memo.barCount = nil, nil
  memo.history, memo.age, memo.large = nil, nil, nil
  memo.grid, memo.gridText = nil, nil
  memo.bagRoom = nil
end

-- The root is read off the global the store is bound to (Postbox.lua), not
-- through Store.Get: this runs for every setting a row asks for, and a call
-- per read was most of what the memo is here to save. Absent, it is nil, and
-- the first read through the store that creates it is a new root like any
-- other.
local function Settings()
  local memo = settingsMemo
  local root = PostboxDB
  local profile = type(root) == "table" and root.profile or nil
  if memo.root ~= root or memo.profile ~= profile then
    ForgetSettings()
    memo.root, memo.profile = root, profile
  end
  return memo
end

function UI.GetOption(key)
  local path = OPTION_PATH[key]
  if not path then return false end

  local memo = Settings()
  local known = memo.opt[key]
  if known ~= nil then return known end

  local store = ns.Store
  local stored = store and store.Get and store.Get(path)
  local value
  if stored == nil then
    value = OPTION_DEFAULTS[key] == true
  else
    value = stored == true
  end
  memo.opt[key] = value
  return value
end

function UI.SetOption(key, value)
  if not OPTION_PATH[key] then return end
  local store = ns.Store
  local profile = store and store.EnsurePath and store.EnsurePath("profile")
  -- Every profile value is coerced to a boolean here, which is why the
  -- recipient tables live at the saved-variables root instead (see Postbox.lua).
  if profile then profile[key] = value == true end
  ForgetSettings()
  -- Expiry marks are switched on the Time left card while arranging: the
  -- card shows it at once.
  if key == "expiryMarks" then
    local AR = ns.Arrange
    if AR and type(AR.ListWideChanged) == "function" then AR.ListWideChanged() end
  end
end

-- The Send tab's sources by the contact service's own names for them
-- (ContactService: "alts", "guild", "friends", "recent", "grouped", and
-- "whispered" and "near" for the two kinds of name the game itself
-- completes), each the switch above that offers it. A name not here has no
-- switch and is always offered.
local OFFER_KEYS = {
  alts = "offerAlts", guild = "offerGuild", friends = "offerFriends",
  recent = "offerRecent", grouped = "offerGrouped",
  whispered = "offerWhispered", near = "offerNear",
}

-- bucket -> the switch's key, or nil where the source has none.
function UI.OfferKey(bucket)
  return OFFER_KEYS[bucket]
end

-- bucket -> whether the Send tab offers that source's names: its switch, read
-- through the memo above, so asking costs nothing on a keystroke; true for a
-- source with no switch.
function UI.GetOfferSource(bucket)
  local key = OFFER_KEYS[bucket]
  if not key then return true end
  return UI.GetOption(key)
end

-- The recipient bar's buttons, in the bar's order (SendTab, BuildContactBar):
-- the star (Favorites), the four that can be hidden, and All. Each one's
-- name is its tile's word; the four have a switch above (barRecent...) and
-- an Offer switch (OFFER_KEYS), whose title says why the button cannot
-- stand while it is off.
UI.BAR_BUTTONS = { "favorites", "recent", "alts", "friends", "guild", "all" }
UI.BAR_KEYS = { recent = "barRecent", alts = "barAlts", friends = "barFriends", guild = "barGuild" }
UI.BAR_NAMES = {
  favorites = "CONTACT_FAVORITES", recent = "CONTACT_RECENT", alts = "CONTACT_ALTS",
  friends = "CONTACT_FRIENDS", guild = "CONTACT_GUILD", all = "RM_FILTER_ALL",
}
UI.BAR_OFFER_TITLES = {
  recent = "OPT_OFFER_RECENT", alts = "OPT_OFFER_ALTS", friends = "OPT_OFFER_FRIENDS", guild = "OPT_OFFER_GUILD",
}

-- id -> whether the player has the button on the bar: its switch, read
-- through the memo above (nil = shown); true for one with no switch (the
-- star and All). Says nothing of its source: UI.BarButtonShown does.
function UI.GetBarButton(id)
  local key = UI.BAR_KEYS[id]
  if not key then return true end
  return UI.GetOption(key)
end

-- id -> whether the button stands on the bar now: the star and All always;
-- any other while its source is offered and its switch is on.
function UI.BarButtonShown(id)
  if not UI.BAR_KEYS[id] then return true end
  return UI.GetOfferSource(id) and UI.GetBarButton(id)
end

-- A switch's default, for a reset of one part (the arrange mode's, which
-- puts the blocks' two switches back) that must not carry a copy of it.
function UI.GetOptionDefault(key)
  return OPTION_DEFAULTS[key] == true
end

-- RESET TO DEFAULTS (the options panel's footer).
--
-- Everything under `profile` is a setting except the keys named in
-- RESET_KEEP, which are the player's own data and survive. Clearing rather
-- than listing is the point: a setting added next month is reset by this
-- without anyone having to remember it exists, because every accessor reads
-- a missing value as its default. Player-made data belongs at the
-- saved-variables root (Postbox.lua, SCHEMA), where this never looks; data
-- that has to live under `profile` goes in RESET_KEEP or the first reset
-- deletes it.
--
-- A table is emptied where it stands, never replaced. The store memoises
-- every path it has resolved (Lib/Store.lua) and the windows hold their
-- position tables for the whole session (Lib/UI/Window.lua), so a fresh
-- table would leave the minimap icon reading, and both windows saving, into
-- a table nothing saves. The price is that an EMPTY table has to read as the
-- default too -- which the window, recipient-window and minimap tables all
-- do -- and so must any table-valued setting added after them.
local RESET_KEEP = {
  recipientHistory = true,  -- the Send tab's recent recipients (ContactService)
  -- (installStyle, kept here until 1.70, no longer means anything: the
  -- default style is the same for every profile, UI.DefaultStyle.)
  -- How many days History keeps. A setting, but History is kept through a
  -- reset (its dialog says so), and History is pruned to this: back on the
  -- default 7, a longer choice would delete every entry older than a week
  -- at the next read of it.
  historyDays      = true,
  -- How many mails History holds, for the same reason: back on the default
  -- 1000, a larger choice would cut every record down at its next read.
  historyCap       = true,
}

-- One step of the re-apply below. Every step runs whatever the one before it
-- did: the settings are already cleared, and a screen left half on the old
-- settings because an unrelated repaint threw is worse than the error. The
-- error is still reported, through the handler every other error reaches.
local function ResetStep(fn, ...)
  if type(fn) ~= "function" then return end
  local ok, err = pcall(fn, ...)
  if not ok and ns.NoteError then ns.NoteError(err) end
  if not ok and type(geterrorhandler) == "function" then
    local handler = geterrorhandler()
    if type(handler) == "function" then handler(err) end
  end
end

-- `profile` cleared as described above: a table emptied where it stands,
-- anything else removed. `keep` names the keys left alone, or is nil.
local function ClearProfile(profile, keep)
  for key, value in pairs(profile) do
    if not (keep and keep[key]) then
      if type(value) == "table" then
        for inner in pairs(value) do value[inner] = nil end
      else
        profile[key] = nil
      end
    end
  end
end

-- What is on screen, put onto the settings as they now stand: the second
-- half of every reset, once the first has cleared what it clears. `partial`:
-- the narrowest reset's (UI.ResetSettingKeys), which cleared only some
-- settings -- every repaint below still runs, reading them as they stand, but
-- nothing here clears a value of its own, and the windows' size and place,
-- which no tab of the options holds, stay where they are.
local function ApplyResetLive(partial)
  ForgetSettings()

  -- The arrange mode closes first: its strip, its card and the grid's
  -- handles were drawn from the arrangement just cleared.
  -- A press still held is let go where it is, first: the mode putting a
  -- drag back as it closes would write an arrangement into the settings
  -- just cleared.
  local arrange = ns.Arrange
  if arrange then
    ResetStep(arrange.CancelPress)
    ResetStep(arrange.Leave)
  end

  -- The performance record follows the saved choice, now its default: the
  -- one setting a reset would otherwise leave live until the next /reload.
  ResetStep(ns.SetPerfRecording)

  -- The chosen look's border, border size and opacity. Each Reset re-reads
  -- its value -- absent now, so the default -- and repaints every window the
  -- skin has painted. A style with none of the three has none to repaint.
  local skin = ns.Skin
  if skin then
    if partial then
      -- The same repaints without the clearing: the three Resets write the
      -- border and the opacity as well as painting them.
      ResetStep(skin.ApplyBorder)
      ResetStep(skin.ApplyBgOpacity)
      ResetStep(skin.ApplyAppearance)
    else
      ResetStep(skin.ResetBorder)
      ResetStep(skin.ResetBorderSize)
      ResetStep(skin.ResetBgOpacity)
    end
    -- The Postbox style's font and text size, back on the game's own.
    ResetStep(skin.ApplyFonts)
    -- And its colours, mode, edges and text colours: the palette resolved
    -- from the cleared settings and everything painted again.
    ResetStep(skin.ApplyLook, true)
  end
  -- The window scale, in every style: every window back to 100%.
  ResetStep(UI.ApplyWindowScale)

  -- The mail window's content, through the entry points the options use.
  -- The rows re-lay on the default arrangement wherever it applies: the
  -- Mail tab's list in every view, History and another character's box
  -- among them (row layout), the category grid (category buttons), and
  -- Mail Memory's own window (memory.Refresh, below).
  ResetStep(UI.RefreshCollectRowLayout)
  ResetStep(UI.RefreshCollectCategoryButtons)
  ResetStep(UI.RefreshCollectTabCounts)
  ResetStep(UI.RefreshMailTabAttach)
  ResetStep(UI.RefreshMemoryState)
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect then
    -- Read mail back under its divider, unfolded, and History's days --
    -- its view back in the row, if it was off -- and what it holds: a
    -- list built under another cap is built again, never narrowed.
    local memory = ns.MailMemory
    if memory and type(memory.recordWrites) == "number" then memory.recordWrites = memory.recordWrites + 1 end
    ResetStep(collect.RefreshReadMode, panel)
    ResetStep(collect.RefreshHistoryDays, panel)
  end
  -- The window's size and place last, onto the floor the settings above
  -- have just decided.
  if not partial then ResetStep(UI.ResetWindowGeometry) end

  local memory, icon, manager = ns.MailMemory, ns.MinimapButton, ns.RecipientManager
  if memory then ResetStep(memory.Refresh) end
  if icon then ResetStep(icon.Refresh) end
  if manager and not partial then ResetStep(manager.ResetWindow) end
  -- The Send button's keys, with Ctrl+Enter sends back on.
  local send = ns.SendTab
  if send then ResetStep(send.RefreshSendHint) end
  -- And the recipient pin, back on.
  if send then ResetStep(send.ApplyPinOption) end
  -- And Attach shortcuts, back on the menu (Core/KindLine.lua).
  local kindLine = ns.KindLine
  if kindLine then ResetStep(kindLine.Apply) end
  -- The Offer switches, back on: the Send tab's names and Manage
  -- Recipients follow them, as each switch's own setter has them do.
  local contacts = ns.ContactService
  if contacts then ResetStep(contacts.SourcesChanged) end
end

-- What stops a reset now: "collect" while Postbox is taking mail out of the
-- box (a collect run, or any sequence holding the mail channel), "send"
-- while a send is under way, nil when nothing is. Both resets wait: a run
-- reads the settings as it goes (what becomes of a read mail, the rows and
-- the grid it repaints) and writes the records Reset everything clears --
-- the History entry of the mail it is taking, the recipient a send saves.
function UI.ResetBlockedBy()
  local collect, mail, send = ns.CollectTab, ns.MailService, ns.SendTab
  if collect and type(collect.IsRunning) == "function" and collect.IsRunning() then return "collect" end
  if mail and type(mail.IsBusy) == "function" and mail.IsBusy() then return "collect" end
  if send and type(send.IsSending) == "function" and send.IsSending() then return "send" end
  return nil
end

-- Clears every setting, then puts what is on screen onto the defaults.
-- Returns true when the window style changed: the one part that waits for a
-- /reload, because the style is claimed once, at login. Refused, clearing
-- nothing, while UI.ResetBlockedBy answers: false, true.
function UI.ResetSettings()
  if UI.ResetBlockedBy() then return false, true end
  local store = ns.Store
  local profile = store and store.Get and store.Get("profile")
  if type(profile) ~= "table" then return false end

  local styleBefore = UI.GetStyleChoice()

  -- Whether the minimap icon is on survives: it is the player's choice of
  -- whether Postbox replaces the game's own new-mail icon at all, not a look,
  -- and a reset that silently brought the game's icon back read as broken.
  -- Everything else about the icon -- its art, size, place -- is reset.
  local minimap = profile.minimap
  local iconOn = type(minimap) == "table" and minimap.enabled or nil

  ClearProfile(profile, RESET_KEEP)
  if iconOn ~= nil and type(minimap) == "table" then minimap.enabled = iconOn end
  ApplyResetLive()

  return UI.GetStyleChoice() ~= styleBefore
end

-- Whether Reset to defaults keeps `key` -- with `sub`, the one entry `sub` of
-- the table at `key`: the player's own data under profile (RESET_KEEP), and
-- whether the minimap icon is on (UI.ResetSettings). The narrowest reset
-- keeps what this one keeps.
function UI.ResetKeeps(key, sub)
  if RESET_KEEP[key] then return true end
  return key == "minimap" and sub == "enabled"
end

-- The settings read from memory are read again from the profile. For the
-- options panel, which works out which settings each tab's rows read by
-- writing the profile directly and asking the rows (OptionsPanel, TabReset).
UI.ForgetSettings = ForgetSettings

-- RESET THIS TAB (the footer's narrowest choice): the settings `units`
-- names, and nothing else. The options panel works out which those are from
-- the rows of the tab the player is looking at (OptionsPanel, TabReset) and
-- hands them over as a list: { key } for a value of its own under profile,
-- { key, sub } for one entry of the table at `key` (the minimap icon's
-- settings share one). Each is cleared as the other resets clear -- a table
-- never replaced -- except what UI.ResetKeeps keeps; then what is on screen
-- is put onto the settings as they now stand, the windows left where they
-- are. Returns true when the window style changed, and is refused, as
-- UI.ResetSettings is.
function UI.ResetSettingKeys(units)
  if UI.ResetBlockedBy() then return false, true end
  local store = ns.Store
  local profile = store and store.Get and store.Get("profile")
  if type(profile) ~= "table" or type(units) ~= "table" then return false end

  local styleBefore = UI.GetStyleChoice()
  local docking = false
  for i = 1, #units do
    local unit = units[i]
    local key, sub = unit[1], unit[2]
    if key ~= nil and not UI.ResetKeeps(key, sub) then
      local value = profile[key]
      if sub ~= nil then
        if type(value) == "table" then value[sub] = nil end
      elseif type(value) == "table" then
        for inner in pairs(value) do value[inner] = nil end
      else
        profile[key] = nil
      end
      if key == "gridDock" then docking = true end
    end
  end
  ApplyResetLive(true)
  -- Docking back on, as its switch turns it on: a window moved off the grid
  -- this session goes back into its slot.
  if docking and UI.GetOption("gridDock") then
    UI._state.freeMoved = false
    ResetStep(UI.ApplyWindowLayout)
  end

  return UI.GetStyleChoice() ~= styleBefore
end

-- RESET EVERYTHING (the footer's other choice): Postbox as a first install
-- has it, but for the census of the player's own characters.
--
-- Every root of the saved variables (Postbox.lua, SCHEMA) is cleared except
-- the ones in CENSUS_KEEP. The census is facts, not choices: each character
-- writes its own entry only when it logs in, so a census cleared here would
-- stay empty for every alt until that alt was played again -- and From
-- alts, the groups window's list of characters and the Send tab's alts all
-- read it. As with the settings, clearing rather than listing is the point:
-- a root added later is cleared without anyone having to remember it, and
-- one that must survive this goes in CENSUS_KEEP.
--
-- Emptied where they stand, like the settings and for the same reasons: the
-- store has memoised every root (Postbox.lua, EnsureDB) and modules hold
-- theirs. Every root is still a table afterwards, as a first install's are.
local CENSUS_KEEP = {
  alts       = true,  -- realm -> the characters seen logging in
  altClasses = true,  -- realm -> name -> class
  altMeta    = true,  -- realm -> name -> level, faction, last seen
  -- Not the census, but a fact like it: which release last saved all this
  -- (Postbox.lua, 4b), which the next release's one-time steps go by.
  savedBy    = true,
  -- And which release's news What's new has shown (Core/WhatsNew.lua,
  -- section 5), so its dot does not come back after a reset.
  newsShown  = true,
  -- And the cogs' dot for that news, gone once the options were opened.
  newsHinted = true,
  -- And that the TradeSkillMaster notice has shown (Core/TSMNotice.lua):
  -- said once, not a setting.
  tsmNoticeShown = true,
  -- And that the category buttons' default was settled for this install
  -- (Postbox.lua, 4b), so a reset gives today's default and not the one an
  -- install from before it kept.
  gridDefault = true,
  -- And that the groups' buttons were settled into the order they were
  -- made in (Postbox.lua, 4b), for the same reason.
  groupOrder = true,
  -- And that an install from before the category buttons were on by
  -- default kept them as it had them (Postbox.lua, 4b), for the same reason.
  gridShown  = true,
  -- And that an install from before Fan out was the default kept the
  -- tooltip it had (Postbox.lua, 4b), for the same reason.
  attachHover = true,
  -- And that a player on Warn about's old Off had the warnings it silenced
  -- switched off where they live (Postbox.lua, 4b), for the same reason.
  warnSwitches = true,
  -- And that the Gold column's Written as was carried into one choice for
  -- every list (Postbox.lua, 4b), for the same reason.
  goldLookOne = true,
}

-- Clears everything but the census, tells the modules that remember what
-- they read, then puts what is on screen onto the defaults. Returns true
-- when the window style changed, and is refused, as UI.ResetSettings is.
function UI.ResetEverything()
  if UI.ResetBlockedBy() then return false, true end
  local root = PostboxDB
  if type(root) ~= "table" then return false end

  local styleBefore = UI.GetStyleChoice()

  for key, value in pairs(root) do
    if not CENSUS_KEEP[key] then
      if key == "profile" and type(value) == "table" then
        -- Every setting, and this time the recent recipients and the
        -- minimap icon's switch as well. Its own tables stay, emptied:
        -- they are the ones memoised and held (see RESET TO DEFAULTS).
        ClearProfile(value, nil)
      elseif type(value) == "table" then
        for inner in pairs(value) do value[inner] = nil end
      else
        root[key] = nil
      end
    end
  end

  -- What was remembered about the data just cleared. The contact lists,
  -- recent recipients among them, are built afresh on their next read; Mail
  -- Memory's character list and window, and the groups' member sets and
  -- window, are told. The Mail tab comes back to this character's own box:
  -- any other it was showing is gone. The grid, the lists and the windows
  -- are repainted by the re-apply that follows.
  local contacts, memory, groups = ns.ContactService, ns.MailMemory, ns.CharacterGroups
  if contacts then ResetStep(contacts.Invalidate) end
  if memory then ResetStep(memory.DataCleared) end
  if groups then ResetStep(groups.DataCleared) end
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect then ResetStep(collect.RefreshOthers, panel, true) end

  ApplyResetLive()

  -- The recipients last, on the contact lists rebuilt: the manager's list,
  -- when it is open, and the Send tab's favourites count.
  local manager, send = ns.RecipientManager, ns.SendTab
  if manager and type(manager.IsShown) == "function" and manager.IsShown() then
    ResetStep(manager.Refresh, true)
  end
  if send then ResetStep(send.RefreshRecipientBar) end

  return UI.GetStyleChoice() ~= styleBefore
end

-- The window style: which look paints Postbox's windows. A string with its own
-- accessors, like the tab caption below. Read once, at PLAYER_LOGIN, by each
-- skin's claim -- which is why a change needs a /reload and why these accessors
-- never repaint anything themselves.
--   host      the installed host UI's skin (EllesmereUI, or ElvUI)
--   blizzard  the game's own window art (Core/Skin_Blizzard.lua), the look
--             the game's own UI wears
--   postbox   Postbox's own flat look (Core/Skin_Postbox.lua), the look the
--             EllesmereUI skin wears, with no EllesmereUI needed
--
-- This setting now OUTRANKS a host UI. It did not always: the host skin used to
-- win structurally and this value was inert under one. A player who prefers
-- Postbox's own look to the one their UI pack imposes could not say so, which
-- is the whole reason for the change.
--
-- "host" is the default wherever a host is installed, so nothing changes for
-- anyone who does not go looking for this. With none, the default is the
-- Blizzard style, the game's own look beside the game's own windows, for
-- every profile, however old (UI.DefaultStyle). A saved "host" with no host
-- installed wears that default too, and is kept: the host's look comes back
-- by itself when the host is installed again. A saved "postbox" (or
-- "blizzard", or a creative key) is a look the player chose and outranks the
-- default; UI.SetStyleChoice is the only writer of `style`.
-- (profile.installStyle, once a profile's own default, means nothing now;
-- a stale one is left alone and cleared by the next Reset to defaults.)
--
-- "modern", Postbox Modern's key, reads as "postbox" and is never rewritten
-- here; a profile coming from 1.40 has it cleared by the 1.50 reset (see
-- MigrateModern).
--
-- "elvui" is ElvUI's look where EllesmereUI is loaded beside it: the one
-- host entry then names EllesmereUI, and this is the second (UI.GetStyleChoice
-- reads it as "host" where ElvUI is the only host). It is also the default
-- there while EllesmereUI's Blizz UI Enhanced is not loaded (UI.ElvUIDefault);
-- "host" saved from the list keeps meaning EllesmereUI. A profile that has
-- not chosen has no `styleHostAware` (SetStyleChoice sets it with every
-- choice, and a reset clears it with `style`), so the two never mix.
local STYLE_CHOICES = { host = true, elvui = true, blizzard = true, postbox = true }

-- The creative window styles (Core/Skin_Creative.lua) register their own keys.
-- Asked at call time: a saved creative key on a client whose files have not
-- loaded it (a /reload after an update, before the restart that finds a new
-- file) is simply not a choice, and the look falls back as for any unknown key.
local function IsStyleKey(style)
  if STYLE_CHOICES[style] then return true end
  local creative = ns.CreativeStyles
  return (creative and type(creative.Has) == "function" and creative.Has(style)) and true or false
end

local function HostInstalled()
  return (_G.EllesmereUI or _G.ElvUI) and true or false
end
UI.HostInstalled = HostInstalled

-- ElvUI and EllesmereUI both loaded: the default is the look the game's own
-- windows wear. EllesmereUI dresses them only through its Blizz UI Enhanced
-- module (EllesmereUIBlizzardSkin, an optional dependency, so settled before
-- this file loads); without it ElvUI does, and ElvUI's look is the default.
-- Its skin must have loaded to be worn; where it has not, EllesmereUI's is
-- the default, as before. Not a choice: a saved "host" keeps meaning
-- EllesmereUI (UI.GetStyleChoice).
function UI.ElvUIDefault()
  if not (_G.ElvUI and _G.EllesmereUI and ns.ElvUISkin) then return false end
  local probe = (C_AddOns and C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
  if type(probe) ~= "function" then return false end
  local ok, loaded = pcall(probe, "EllesmereUIBlizzardSkin")
  return ok and not loaded
end

-- The look of a profile that has not chosen one: the host's where a host UI
-- is installed (ElvUI's beside EllesmereUI without Blizz UI Enhanced, above),
-- the Blizzard style on the game's own UI.
function UI.DefaultStyle()
  if not HostInstalled() then return "blizzard" end
  return UI.ElvUIDefault() and "elvui" or "host"
end

function UI.GetStyleChoice()
  local store = ns.Store
  local profile = store and store.Get and store.Get("profile")
  local stored = profile and profile.style
  if stored == "modern" then stored = "postbox" end

  -- MIGRATION, and the reason this is not just a nil check. Before the setting
  -- could override a host UI it was inert under one, so an existing profile's
  -- "blizzard" or "modern" was never a statement about what that player wanted
  -- while running EllesmereUI -- it is whatever they last picked on a plain UI,
  -- or the old default. Honouring it now would silently strip the host skin
  -- from someone who never asked. Until they choose from the host-aware
  -- control, a detected host wins, which is exactly what they see today:
  -- the host's default look (ElvUI's, beside EllesmereUI without Blizz UI
  -- Enhanced: UI.DefaultStyle).
  local host = HostInstalled()
  if host and not (profile and profile.styleHostAware) then
    return UI.DefaultStyle()
  end

  -- ElvUI's look, saved beside EllesmereUI: with ElvUI the only host it is
  -- the host's own entry; with no ElvUI skin to wear it falls to the default
  -- below and stays saved, as "host" does.
  if stored == "elvui" then
    if _G.ElvUI and not _G.EllesmereUI then return "host" end
    if _G.ElvUI and ns.ElvUISkin then return "elvui" end
    return UI.DefaultStyle()
  end

  -- A saved "host" with no host to wear falls to the default below, and
  -- stays saved for the day the host is back.
  if IsStyleKey(stored) and (host or stored ~= "host") then return stored end
  return UI.DefaultStyle()
end

function UI.SetStyleChoice(style)
  if style == "modern" then style = "postbox" end
  if not IsStyleKey(style) then return end
  local store = ns.Store
  local profile = store and store.EnsurePath and store.EnsurePath("profile")
  if not profile then return end
  profile.style = style
  -- The choice was made with the host in view, so the migration above stops
  -- speaking for this profile from here on.
  profile.styleHostAware = true
end

-- Three settings of the Blizzard style alone (Core/Skin_Blizzard.lua), each
-- with its own accessors, nil on the profile meaning the default:
--   Row texture (`blizzRows`): what the mail rows stand on -- "light" (the
--     game's letter paper, the default), "dark" (the same paper shaded) or
--     "none" (the dark list);
--   Buttons (`blizzButtons`): which push buttons wear the game's red
--     button -- "mailred" (those that collect or send mail, the rest the
--     small dark button: the default), "red" (all of them) or "dark"
--     (none). The two that are not the default are stored by name;
--   Background opacity (`blizzOpacity`): how much of the window's stone
--     ground is drawn, a fraction under 1 (stored only below 1: solid, the
--     default, is nil).
-- The skin reads them when it dresses and again when one changes; every
-- other look keeps them and never reads them.
function UI.GetRowTexture()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.blizzRows")
  if stored == "dark" or stored == "none" then return stored end
  return "light"
end
function UI.SetRowTexture(choice)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.blizzRows = (choice == "dark" or choice == "none") and choice or nil end
end
function UI.GetButtonLook()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.blizzButtons")
  if stored == "red" or stored == "dark" then return stored end
  return "mailred"
end
function UI.SetButtonLook(choice)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.blizzButtons = (choice == "red" or choice == "dark") and choice or nil end
end
function UI.GetBlizzOpacity()
  local stored = tonumber(ns.Store and ns.Store.Get and ns.Store.Get("profile.blizzOpacity"))
  if stored and stored >= 0 and stored < 1 then return stored end
  return 1
end
function UI.SetBlizzOpacity(value)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  value = tonumber(value)
  if profile then profile.blizzOpacity = (value and value >= 0 and value < 1) and value or nil end
end

-- The gate both host skins consult before claiming. Kept here rather than
-- duplicated in each: they claim through different handshakes (EllesmereUI
-- defers behind a watchdog, ElvUI behind a timer) and the one thing they must
-- agree on is whether the player asked for them at all.
function UI.HostSkinAllowed()
  return UI.GetStyleChoice() == "host"
end

-- POSTBOX MODERN -> POSTBOX, once per profile, at load (UI.Initialize), before
-- any skin claims. A profile on Modern takes the Postbox style at its own
-- defaults, carrying over what the player chose on Modern and nothing else:
--   modernBgOpacity            -> pbOpacity (the same thing: the window's fill)
--   modernBorder none          -> pbBorder "none"
--   modernBorder light/strong  -> pbBorder "thin", pbBorderTone gray / light
--   modernBorderSize 2 or more -> pbBorder "thick" (unless the border was none)
-- An unset Modern value stays unset, so the Postbox default applies -- except
-- the fill, whose defaults differ (Modern's 94%, Postbox's 90%): an unset one
-- is carried as the 94% the player saw. This copy only reads
-- the Modern keys and `style = "modern"`; it removes nothing. A profile
-- coming from 1.40 loses them a moment later all the same: the 1.50 reset
-- runs after this (Postbox.lua, section 4b) and clears every setting but
-- its keep list -- the Modern keys, `style`, the values carried from them
-- and pbFromModern among them -- so that profile starts on the defaults,
-- the Blizzard style on a plain UI (UI.DefaultStyle). What is carried over here
-- lasts only where no reset follows: a profile already on 1.50 that an
-- older Postbox has since put on Modern. pbFromModern marks the copy as
-- made, so a Postbox value the player later resets is not copied over again.
local MODERN_DEFAULT_OPACITY = 0.94  -- Skin_Modern's window fill, 1.40
local function MigrateModern(profile)
  if type(profile) ~= "table" or profile.style ~= "modern" or profile.pbFromModern then return end
  profile.pbFromModern = true
  local opacity = tonumber(profile.modernBgOpacity) or MODERN_DEFAULT_OPACITY
  if profile.pbOpacity == nil then
    profile.pbOpacity = math.max(0, math.min(1, opacity))
  end
  if profile.pbBorder == nil then
    local border, size = profile.modernBorder, tonumber(profile.modernBorderSize)
    if border == "none" then
      profile.pbBorder = "none"
    elseif border == "light" or border == "strong" or (size and size >= 2) then
      profile.pbBorder = (size and size >= 2) and "thick" or "thin"
      if border == "strong" and profile.pbBorderTone == nil then
        profile.pbBorderTone = "light"
      end
    end
  end
end
UI._MigrateModern = MigrateModern

-- The window scale, in every style: a factor, 0.8 to 1.3 in steps of 0.05,
-- nil = 1. Read by Core/Theme.lua as each window is painted; a change is put
-- on every window at once, each kept where it stands, and the mail window is
-- docked again at its new size.
local WINDOW_SCALE_MIN, WINDOW_SCALE_MAX = 0.8, 1.3

function UI.GetWindowScale()
  local store = ns.Store
  local profile = store and store.Get and store.Get("profile")
  local saved = profile and tonumber(profile.windowScale)
  if not saved then return 1 end
  return max(WINDOW_SCALE_MIN, min(WINDOW_SCALE_MAX, saved))
end

function UI.SetWindowScale(value)
  local store = ns.Store
  local profile = store and store.EnsurePath and store.EnsurePath("profile")
  if not profile then return end
  value = tonumber(value)
  if value then value = max(WINDOW_SCALE_MIN, min(WINDOW_SCALE_MAX, value)) end
  if value == 1 then value = nil end
  profile.windowScale = value
  UI.ApplyWindowScale()
end

-- Every window onto the scale as it stands now (also the reset's re-apply,
-- which finds nothing to do when the scale was already 100%).
function UI.ApplyWindowScale()
  local theme = ns.Theme
  local moved = theme and type(theme.RescaleWindows) == "function" and theme.RescaleWindows() or 0
  if moved == 0 then return end
  -- A style drawing one-pixel lines sizes them to the new scale.
  local skin = ns.Skin
  if skin and type(skin.ApplyScale) == "function" then pcall(skin.ApplyScale) end
  local frame = UI._frame
  if not frame then return end
  UI.ApplyWindowLayout()
  local helpers = WindowHelpers()
  if helpers and helpers.SaveFramePosition and UI._windowStore and not (UI.GetOption("gridDock") and not UI._state.freeMoved)
      and not UI._state.previewPlaced then
    helpers.SaveFramePosition(frame, UI._windowStore)
  end
end

-- The crafting quality mark, two things a row may wear independently: the
-- badge on the corner of the item's icon (GetQualityIcon: on unless the
-- player turned it off, stored as profile.qualityIcon = false), and a mark
-- beside the item's name (GetQualityName: "before" it, with the room for it
-- kept on every row so the names stay in line; "after" it, as a chat link
-- has it; or "off", the default, stored as nothing).
--
-- They were one choice, profile.qualityMark ("icon", "name" after the name,
-- "both" the icon and after the name, "before", "off"), and before that the
-- rowQuality switch. A profile still holding either is carried over the
-- first time the mark is asked about, to exactly what it drew, and the old
-- keys are dropped: this is the one read here that writes, and only onto a
-- profile that already holds the old key.
local QUALITY_NAMES = { before = true, after = true, off = true }
-- old choice -> the icon's badge, the name's mark
local QUALITY_OLD = {
  icon   = { true,  "off" },
  name   = { false, "after" },
  both   = { true,  "after" },
  before = { false, "before" },
  off    = { false, "off" },
}

local function ReadQuality(memo)
  local profile = memo.profile
  if type(profile) == "table" and (profile.qualityMark ~= nil or profile.rowQuality ~= nil) then
    local old = QUALITY_OLD[profile.qualityMark]
      or (profile.rowQuality == false and QUALITY_OLD.off) or nil
    if old and profile.qualityIcon == nil and profile.qualityName == nil then
      if not old[1] then profile.qualityIcon = false end
      if old[2] ~= "off" then profile.qualityName = old[2] end
    end
    profile.qualityMark, profile.rowQuality = nil, nil
  end
  local icon, name
  if type(profile) == "table" then icon, name = profile.qualityIcon, profile.qualityName end
  memo.qIcon = icon ~= false
  memo.qName = (QUALITY_NAMES[name] and name) or "off"
end

function UI.GetQualityIcon()
  local memo = Settings()
  if memo.qName == nil then ReadQuality(memo) end
  return memo.qIcon
end
function UI.SetQualityIcon(on)
  UI.GetQualityIcon()
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then
    if on then profile.qualityIcon = nil else profile.qualityIcon = false end
  end
  ForgetSettings()
end

function UI.GetQualityName()
  local memo = Settings()
  if memo.qName == nil then ReadQuality(memo) end
  return memo.qName
end
function UI.SetQualityName(mode)
  if not QUALITY_NAMES[mode] then return end
  UI.GetQualityName()
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.qualityName = (mode ~= "off") and mode or nil end
  ForgetSettings()
end

-- The order a mail row's figures stood in before the row had an arrangement
-- of its own (UI.GetRowLayout, below): an array of the three ids "time",
-- "money" and "slots". Read now only to carry a profile that has never been
-- arranged across unchanged. Anything unreadable -- a missing id, a
-- duplicate, an unknown word -- falls back to the default whole rather than
-- being half-repaired.
local ROW_FIGURES = { time = true, money = true, slots = true }
local ROW_ORDER_DEFAULT = { "time", "money", "slots" }

function UI.GetRowOrder()
  local store = ns.Store
  local stored = store and store.Get and store.Get("profile.rowOrder")
  if type(stored) == "string" then
    local out, seen = {}, {}
    for id in stored:gmatch("[^,]+") do
      if ROW_FIGURES[id] and not seen[id] then
        seen[id] = true
        out[#out + 1] = id
      end
    end
    if #out == 3 then return out end
  end
  return { ROW_ORDER_DEFAULT[1], ROW_ORDER_DEFAULT[2], ROW_ORDER_DEFAULT[3] }
end

-- How a character's class is drawn on the Inbox button and in the
-- character list (Core/MailMemory.lua, MM.Icons): the style's id as saved,
-- "game" where none is. Whether the client can draw it now is the icons'
-- to say (a saved EllesmereUI set reads as game while EllesmereUI is not
-- loaded, and stays saved). Game is stored as nothing.
function UI.GetClassIcons()
  local store = ns.Store
  local stored = store and store.Get and store.Get("profile.classIcons")
  -- "square" was a style of its own until Game took its art: it is Game.
  if type(stored) == "string" and stored ~= "" and stored ~= "square" then return stored end
  return "game"
end

function UI.SetClassIcons(id)
  local store = ns.Store
  if not (store and store.EnsurePath) or type(id) ~= "string" then return end
  local profile = store.EnsurePath("profile")
  profile.classIcons = (id ~= "game") and id or nil
  local memory = ns.MailMemory
  if memory and memory.Icons and memory.Icons.Changed then memory.Icons.Changed() end
end

-- The order the character list (the Inbox button's, on the Mail tab and in
-- Mail Memory's window) offers the characters in, the one being played
-- always first (Core/MailMemory.lua, MM.CharactersInOrder): "warnings"
-- (the default, stored as nothing), "expiring", "mail", "name" or
-- "played". Only that list follows it.
do
  local ORDERS = { warnings = true, expiring = true, mail = true, name = true, played = true }
  function UI.GetCharacterOrder()
    local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.characterOrder")
    return (type(stored) == "string" and ORDERS[stored]) and stored or "warnings"
  end
  function UI.SetCharacterOrder(id)
    if type(id) ~= "string" or not ORDERS[id] then return end
    local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
    if profile then profile.characterOrder = (id ~= "warnings") and id or nil end
    -- An open list takes the new order where it stands.
    local memory = ns.MailMemory
    if memory and type(memory.ReloadPicker) == "function" then memory.ReloadPicker() end
  end
end

-- A column's choices -- which gold a row shows, when it shows the time
-- left, how it writes the slots -- belong to the arrangement the row
-- follows, as its columns do, so each list keeps its own:
--   rows     one-line rows: the Mail tab while Larger mail rows is off,
--            another character's box and Mail Memory (UI.GetRowLayout)
--   large    Larger mail rows (UI.GetLargeLayout)
--   history  History (UI.GetHistoryLayout)
-- The accessors take that word, as the arrange mode's AR.ListKind names
-- the list and each arrangement's table carries it (`arrangement`, below);
-- none is the one-line rows'.
--
-- Each is kept under its arrangement's own key, the layout's prefix and
-- the choice: rowGoldMode, largeGoldMode, historyGoldMode; rowExpiryWhen,
-- largeExpiryWhen; rowSlotsStyle. (rowGoldMode is not rowGold, the switch
-- the gold column had before it was arranged.) They were one choice for
-- every list, goldMode, expiryWhen and slotsStyle: an arrangement with
-- nothing of its own stored reads that one, so a profile carries across
-- unchanged, and a write to one arrangement never moves another's. The
-- shared keys are only read, as the old row switches are, so a profile
-- taken back to an older version still has them. A default is stored as
-- nothing only while there is no shared value it would read instead.
--
-- History's gold has no shared value to read: the shared goldMode was only
-- ever the mail rows' (History showed both golds whatever it said), so
-- History shows both until a choice is made for History itself.
--
-- History has no time left and no slots; a Larger row writes its slots in
-- words, on its second line as in its tooltip, so the slots' choice is the
-- one-line rows' alone.
do
  local GOLD_MODES = { both = true, earned = true, spent = true }
  local GOLD_KEY = { rows = "rowGoldMode", large = "largeGoldMode", history = "historyGoldMode" }
  local GOLD_SHARED = { rowGoldMode = "goldMode", largeGoldMode = "goldMode" }
  -- "always", or under "7", "3" or "1" days. Always by default: a column
  -- that fills in only for some mails reads as missing data to someone who
  -- never chose the threshold.
  local EXPIRY_WHEN = { always = true, ["7"] = true, ["3"] = true, ["1"] = true }
  local EXPIRY_KEY = { rows = "rowExpiryWhen", large = "largeExpiryWhen" }

  -- The arrangement's own value, else the shared one it had before (none:
  -- it had none).
  local function Stored(key, shared)
    local store = ns.Store
    local profile = store and store.Get and store.Get("profile")
    if type(profile) ~= "table" then return nil end
    local value = profile[key]
    if value == nil and shared then value = profile[shared] end
    return value
  end

  local function Keep(key, shared, value, default)
    local store = ns.Store
    local profile = store and store.EnsurePath and store.EnsurePath("profile")
    if profile then
      if value == default and (not shared or profile[shared] == nil) then value = nil end
      profile[key] = value
    end
    ForgetSettings()
  end

  -- Which gold the rows show while Gold is on: "both", "earned" or "spent".
  function UI.GetGoldMode(arrangement)
    local key = GOLD_KEY[arrangement] or GOLD_KEY.rows
    local memo = Settings().gold
    local mode = memo[key]
    if mode then return mode end
    mode = Stored(key, GOLD_SHARED[key])
    if not GOLD_MODES[mode] then mode = "both" end
    memo[key] = mode
    return mode
  end
  function UI.SetGoldMode(mode, arrangement)
    if not GOLD_MODES[mode] then return end
    local key = GOLD_KEY[arrangement] or GOLD_KEY.rows
    Keep(key, GOLD_SHARED[key], mode, "both")
  end

  -- How the rows write their sums: "letters" ("1373g", the default) or
  -- "coins", the band's coins after the figures (CollectTab, RV.RowCoins).
  -- One choice for every list, goldLook, stored only as "coins"; nil sets
  -- the default. The arrangement is taken and not read, so every caller
  -- asks as it did when each list kept its own (rowGoldLook, largeGoldLook,
  -- historyGoldLook: carried into goldLook once at load, Postbox.lua 4b,
  -- and left in place, only read there, so an older version still has
  -- them).
  function UI.GetGoldLook(arrangement)
    local memo = Settings().gold
    local look = memo.goldLook
    if look then return look end
    look = (Stored("goldLook") == "coins") and "coins" or "letters"
    memo.goldLook = look
    return look
  end
  function UI.SetGoldLook(look, arrangement)
    if look ~= nil and look ~= "letters" and look ~= "coins" then return end
    Keep("goldLook", nil, look or "letters", "letters")
  end

  -- (s32 widths) How far down a one-line row writes a sum under a thousand
  -- gold: "gold" ("8g"), "silver" ("8g 73s"; "73s" with no gold) or
  -- "copper" ("8g 73s 12c"). One choice (rowGoldDown) for the one-line rows
  -- and History, so a mail reads the same before and after it is taken;
  -- Larger mail rows write two coins. The
  -- default is the game's: silver on WoW Forever, where a sum's silver is
  -- worth reading, and gold on Retail; stored only where it differs from
  -- that. nil sets the default.
  function UI.GoldDownDefault()
    return ns.IsForever and "silver" or "gold"
  end
  function UI.GetGoldDown()
    local memo = Settings().gold
    local down = memo.rowGoldDown
    if down then return down end
    down = Stored("rowGoldDown")
    if down ~= "gold" and down ~= "silver" and down ~= "copper" then down = UI.GoldDownDefault() end
    memo.rowGoldDown = down
    return down
  end
  function UI.SetGoldDown(down)
    if down ~= nil and down ~= "gold" and down ~= "silver" and down ~= "copper" then return end
    local default = UI.GoldDownDefault()
    Keep("rowGoldDown", nil, down or default, default)
  end

  -- World of Warcraft: Forever: what the Sender column writes for a
  -- character, "full" ("Abla Stone", the default), "first" ("Abla") or
  -- "last" ("Stone"); a first name, or a surname, another sender in the
  -- list shares keeps the full name (CollectTab's RV.Firsts). One per
  -- arrangement, as how the gold is written: rowSenderName,
  -- largeSenderName, historySenderName; stored only as "first" or "last".
  -- nil sets the default. Asked only on Forever.
  local NAME_KEY = { rows = "rowSenderName", large = "largeSenderName", history = "historySenderName" }
  function UI.GetSenderName(arrangement)
    local key = NAME_KEY[arrangement] or NAME_KEY.rows
    local memo = Settings().gold
    local name = memo[key]
    if name then return name end
    name = Stored(key)
    if name ~= "first" and name ~= "last" then name = "full" end
    memo[key] = name
    return name
  end
  function UI.SetSenderName(name, arrangement)
    if name ~= nil and name ~= "full" and name ~= "first" and name ~= "last" then return end
    Keep(NAME_KEY[arrangement] or NAME_KEY.rows, nil, name or "full", "full")
  end

  -- When the rows show the time left. nil sets the default.
  function UI.GetExpiryWhen(arrangement)
    local key = EXPIRY_KEY[arrangement] or EXPIRY_KEY.rows
    local memo = Settings().expiry
    local when = memo[key]
    if when then return when end
    when = Stored(key, "expiryWhen")
    if not EXPIRY_WHEN[when] then when = "always" end
    memo[key] = when
    return when
  end
  function UI.SetExpiryWhen(when, arrangement)
    if when ~= nil and not EXPIRY_WHEN[when] then return end
    Keep(EXPIRY_KEY[arrangement] or EXPIRY_KEY.rows, "expiryWhen", when or "always", "always")
  end

  -- How a one-line row writes the slots a mail still holds in its column:
  -- "words" ("4 slots", the default) or "number" ("4"). nil sets the
  -- default. Remembered with the other row settings (ForgetSettings).
  function UI.GetSlotsStyle()
    local memo = Settings()
    if memo.slots then return memo.slots end
    memo.slots = (Stored("rowSlotsStyle", "slotsStyle") == "number") and "number" or "words"
    return memo.slots
  end
  function UI.SetSlotsStyle(style)
    if style ~= nil and style ~= "words" and style ~= "number" then return end
    Keep("rowSlotsStyle", "slotsStyle", style or "words", "words")
  end
end

-- How a one-line row's figures stand (CollectTab, RV.Place), in the Mail
-- tab, History and Mail Memory alike: "columns" (the default), every figure
-- in its own column on every row, gold under gold, a subject running on
-- through the columns its mail leaves empty; or "packed", each row closing
-- its gaps away from the subject -- the columns after it toward the row's
-- right edge, those before it toward its left -- and the subject given the
-- room. Stored only when packed (profile.rowPacking), so nothing stored is
-- columns. It was the lineUpColumns switch, false meaning packed: the first
-- read of a profile that still has it carries it over and drops it.
-- Remembered with the other row settings (ForgetSettings).
function UI.GetRowPacking()
  local memo = Settings()
  if memo.packing then return memo.packing end
  local store = ns.Store
  local profile = store and store.Get and store.Get("profile")
  if type(profile) == "table" and profile.lineUpColumns ~= nil then
    if profile.lineUpColumns == false and profile.rowPacking == nil then profile.rowPacking = "packed" end
    profile.lineUpColumns = nil
  end
  local stored = type(profile) == "table" and profile.rowPacking or nil
  memo.packing = (stored == "packed") and "packed" or "columns"
  return memo.packing
end
function UI.SetRowPacking(mode)
  if mode ~= nil and mode ~= "columns" and mode ~= "packed" then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then
    profile.rowPacking = (mode == "packed") and "packed" or nil
    profile.lineUpColumns = nil
  end
  ForgetSettings()
end

-- What happens to read mail with nothing left in it: "fold", listed after
-- the inbox under a divider (the default); "tab", listed under a Done
-- segment of its own; "delete", deleted the moment Postbox empties it or
-- the reading view closes on it -- History keeps what it said.
local READ_MODES = { fold = true, tab = true, delete = true }
function UI.GetReadMode()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.readMail")
  return READ_MODES[stored] and stored or "fold"
end
function UI.SetReadMode(mode)
  if not READ_MODES[mode] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.readMail = mode end
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RefreshReadMode then collect.RefreshReadMode(panel) end
end

-- The bar over the read mail (CollectTab, RV.PaintBar; Core/DividerNotch.lua
-- for the notch it waits as while its place is out of view). Its settings
-- are each remembered with the other row settings (ForgetSettings) and read
-- on every bind that shows the bar; a write draws the list again where it
-- stands.
--
-- What it says (profile.dividerWords): "read" (the default), "nothing"
-- (Nothing left), "collected", "letters", or "custom", the player's own words
-- (profile.dividerText, UI.GetDividerText; none stored is no words). The
-- number of finished mail follows it while the bar's own Count is on
-- (UI.GetBarCount). Stored only when it is not the default; "read" is the
-- id of the default words, whatever they say. What 1.60's alphas stored
-- before these is read as the nearest, once, and stored so: "full" (Read,
-- nothing left) and "count" (the number alone) as the default words;
-- "check" (a check mark, no words) as Custom with no words and the Check
-- mark icon (profile.dividerIcon), which draws the bar exactly as "check"
-- did.
--
-- How it looks (profile.dividerLook, UI.GetDividerLook): nothing stored is
-- the notch. What the alphas stored for the looks before it reads so too:
-- Hairline and Full row as themselves ("row" was Full row's name then, and
-- is stored as "full"), the notch trials ("stretch", "count", "scroll",
-- "drawer") as the notch, which they became.
UI.DIVIDER_WORDS = { read = true, nothing = true, collected = true, letters = true, custom = true }
local DIVIDER_WORDS_OLD = { full = "read", count = "read" }
UI.DIVIDER_LOOKS = { "notch", "hairline", "full" }
local DIVIDER_LOOK = { hairline = true, full = true }

-- The profile, with what the alphas stored for the bar read as the nearest
-- (above), whichever of the bar's settings is asked first; nil while there
-- is no profile.
local function DividerProfile()
  local profile = ns.Store and ns.Store.Get and ns.Store.Get("profile")
  if type(profile) ~= "table" then return nil end
  local stored = profile.dividerWords
  if DIVIDER_WORDS_OLD[stored] then
    profile.dividerWords = nil
  elseif stored == "check" then
    profile.dividerWords, profile.dividerText = "custom", nil
    if profile.dividerIcon == nil then profile.dividerIcon = "check" end
  end
  local look = profile.dividerLook
  if look == "row" then
    profile.dividerLook = "full"
  elseif look ~= nil and not DIVIDER_LOOK[look] then
    profile.dividerLook = nil
  end
  return profile
end

-- The bar's look: "notch", Island (the default: a little shorter than a
-- row, its words centred; out of view it waits at the list's foot as an
-- island over a see-through shadow, and opens into the bar,
-- Core/DividerNotch.lua), "hairline" (small words and a hairline to Delete
-- all on the list's own ground, a thin strip as tall as its words) or
-- "full" (Hairline at a row's height, in the rows' size); either of the
-- last two waits at the list's foot whole while its place is out of view
-- (CollectTab, RV.UpdatePin). Stored only when it is not the island; the
-- island's id stays "notch", its name in the alphas.
function UI.GetDividerLook()
  local memo = Settings()
  if memo.barLook then return memo.barLook end
  local profile = DividerProfile()
  local stored = profile and profile.dividerLook
  memo.barLook = DIVIDER_LOOK[stored] and stored or "notch"
  return memo.barLook
end
function UI.SetDividerLook(look)
  if look ~= nil and look ~= "notch" and not DIVIDER_LOOK[look] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.dividerLook = DIVIDER_LOOK[look] and look or nil end
  ForgetSettings()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RebindRows then collect.RebindRows(panel) end
end

-- Whether the bar shows the number of finished mail after its words
-- (profile.dividerCount), a switch of its own. Nothing stored (a new
-- profile, or one Reset to defaults cleared) reads as on, and is left
-- unstored: asking writes nothing.
function UI.GetBarCount()
  local memo = Settings()
  if memo.barCount ~= nil then return memo.barCount end
  local profile = DividerProfile()
  local stored = profile and profile.dividerCount
  if stored == nil then stored = true end
  memo.barCount = stored == true
  return memo.barCount
end
function UI.SetBarCount(on)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.dividerCount = on and true or false end
  ForgetSettings()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RebindRows then collect.RebindRows(panel) end
end

function UI.GetDividerWords()
  local memo = Settings()
  if memo.words then return memo.words end
  local profile = DividerProfile()
  local stored = profile and profile.dividerWords
  memo.words = UI.DIVIDER_WORDS[stored] and stored or "read"
  return memo.words
end
function UI.SetDividerWords(words)
  if words ~= nil and not UI.DIVIDER_WORDS[words] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.dividerWords = (words ~= nil and words ~= "read") and words or nil end
  ForgetSettings()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RebindRows then collect.RebindRows(panel) end
end

-- Custom's words (profile.dividerText), as the player typed them, in any
-- language: at most DIVIDER_TEXT_MAX letters (a letter is a character, not a
-- byte), no spaces at either end, no control characters. A bar ("|") is a
-- letter like any other and never one of the client's escapes (a colour, a
-- texture, a link): the edit box hands a typed bar over as "||", which is
-- read back as the one bar it is, and the bar's text and the box show each
-- one escaped again (UI.GetDividerTextShown). The cap keeps the words a
-- short label -- room for a phrase, more than any language's built-in
-- choice -- and the small tab at the list's foot small; past what the tab
-- or the bar has room for they are cut by measurement (CollectTab,
-- RV.BarText). Nothing stored is no words; "" is answered.
UI.DIVIDER_TEXT_MAX = 24
function UI.CleanDividerText(text)
  if type(text) ~= "string" then return "" end
  text = (text:gsub("||", "|"))
  text = (text:gsub("%c", ""))
  text = text:match("^%s*(.-)%s*$") or ""
  local letters, cap = 0, UI.DIVIDER_TEXT_MAX
  for i = 1, #text do
    local b = text:byte(i)
    -- A letter starts at every byte that is not a UTF-8 continuation.
    if b < 128 or b >= 192 then
      letters = letters + 1
      if letters > cap then
        text = text:sub(1, i - 1):match("^(.-)%s*$") or ""
        break
      end
    end
  end
  return text
end

function UI.GetDividerText()
  local memo = Settings()
  if memo.barText then return memo.barText end
  local profile = DividerProfile()
  memo.barText = UI.CleanDividerText(profile and profile.dividerText)
  return memo.barText
end

-- The words as the client is to draw them: every bar escaped, so it shows
-- as the bar it is. Made when the words are read, never per paint.
function UI.GetDividerTextShown()
  local memo = Settings()
  if memo.barTextShown then return memo.barTextShown end
  memo.barTextShown = (UI.GetDividerText():gsub("|", "||"))
  return memo.barTextShown
end

function UI.SetDividerText(text)
  local clean = UI.CleanDividerText(text)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.dividerText = (clean ~= "") and clean or nil end
  ForgetSettings()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RebindRows then collect.RebindRows(panel) end
end

-- The icon before the bar's words (profile.dividerIcon): "none" (the
-- default, stored as nothing) or one of the bar's own marks for finished
-- mail, each a glyph of that name (Theme.GLYPHS), drawn in the words' ink
-- (CollectTab, RV.BarText). In the order the options offer them.
UI.DIVIDER_ICONS = { "none", "check", "check-circle", "letter-open", "tray" }
local DIVIDER_ICON = {}
for i = 2, #UI.DIVIDER_ICONS do DIVIDER_ICON[UI.DIVIDER_ICONS[i]] = true end
function UI.GetDividerIcon()
  local memo = Settings()
  if memo.barIcon then return memo.barIcon end
  local profile = DividerProfile()
  local stored = profile and profile.dividerIcon
  memo.barIcon = DIVIDER_ICON[stored] and stored or "none"
  return memo.barIcon
end
function UI.SetDividerIcon(icon)
  if icon ~= nil and icon ~= "none" and not DIVIDER_ICON[icon] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.dividerIcon = (icon ~= nil and icon ~= "none") and icon or nil end
  ForgetSettings()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RebindRows then collect.RebindRows(panel) end
end

-- The bar's colours, two settings with the same choices: Bar color
-- (profile.dividerColor), the island and the bar, and Shadow color
-- (profile.dividerShadow), the island's shadow over the rows at the list's
-- foot. Each is Neutral, the list's own ground (the default, stored as
-- nothing); "accent", the live accent (the window style's or the host
-- UI's); "class", the character's class colour; "blue"; "violet"; or
-- "custom", a colour of the player's own from the game's colour picker
-- (UI.PickDividerColor, UI.PickShadowColor), saved beside it as "rrggbb"
-- (profile.dividerHex, profile.dividerShadowHex). Custom with no colour
-- saved, and Class color where the UI gives none, read as Neutral. Bar
-- color is mixed a little into the ground (CollectTab, RV.BarRGB), so the
-- bar stays dark and its words easy to read; Shadow color more
-- (Core/DividerNotch.lua, DN.ShadeRGB), so the shadow reads as its colour.
UI.DIVIDER_COLORS = { "neutral", "accent", "class", "blue", "violet", "custom" }
do
  local DIVIDER_RGB = {
    blue = { 0x17 / 255, 0x85 / 255, 0xd1 / 255 },
    violet = { 0xa7 / 255, 0x7b / 255, 0xff / 255 },
  }
  -- Each setting's paths, keys and memo, and its Custom colour as last
  -- parsed: every path whole, so a paint builds no string.
  local BAR = { mode = "profile.dividerColor", hex = "profile.dividerHex", modeKey = "dividerColor",
    hexKey = "dividerHex", memo = "barColor", custom = { hex = false, r = 1, g = 1, b = 1 } }
  local SHADOW = { mode = "profile.dividerShadow", hex = "profile.dividerShadowHex", modeKey = "dividerShadow",
    hexKey = "dividerShadowHex", memo = "shadowColor", custom = { hex = false, r = 1, g = 1, b = 1 } }

  -- r, g, b of a setting's saved Custom colour, or nil; parsed again only
  -- when it moves, so a paint makes nothing.
  local function Custom(p)
    local h = ns.Store and ns.Store.Get and ns.Store.Get(p.hex)
    local c = p.custom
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

  -- The character's class colour as the UI gives it (ContactService), or nil.
  local function ClassRGB()
    local CS = ns.ContactService
    if not (CS and type(CS.UIClassColour) == "function" and type(UnitClass) == "function") then return nil end
    local _, token = UnitClass("player")
    if type(token) ~= "string" then return nil end
    return CS.UIClassColour(token)
  end

  -- The choice that stands, answered from memory once read.
  local function Mode(p)
    local memo = Settings()
    local mode = memo[p.memo]
    if mode then return mode end
    local stored = ns.Store and ns.Store.Get and ns.Store.Get(p.mode)
    mode = "neutral"
    if stored == "custom" then
      if Custom(p) then mode = stored end
    elseif stored == "class" then
      if ClassRGB() then mode = stored end
    elseif stored == "accent" or DIVIDER_RGB[stored] then
      mode = stored
    end
    memo[p.memo] = mode
    return mode
  end

  -- r, g, b of a colour choice (nil: the one chosen) as it is before it is
  -- mixed into the ground, or nil for Neutral, which is the ground itself.
  local function RGB(p, mode)
    if mode == nil then mode = Mode(p) end
    if mode == "custom" then return Custom(p) end
    if mode == "class" then return ClassRGB() end
    if mode == "accent" then
      local T = ns.Theme
      if T and type(T.GetAccent) == "function" then
        local r, g, b = T.GetAccent()
        return r, g, b
      end
      return nil
    end
    local c = DIVIDER_RGB[mode]
    if c then return c[1], c[2], c[3] end
    return nil
  end

  local function Redraw()
    ForgetSettings()
    local panel, collect = CollectPanel(), ns.CollectTab
    if panel and collect and collect.RebindRows then collect.RebindRows(panel) end
  end

  -- Any choice but Custom, which only the picker sets.
  local function Set(p, mode)
    if mode ~= "neutral" and mode ~= "accent" and mode ~= "class" and not DIVIDER_RGB[mode] then return end
    local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
    if profile then profile[p.modeKey] = (mode ~= "neutral") and mode or nil end
    Redraw()
  end

  -- Custom: the game's colour picker (Theme.PickColor), open on the colour
  -- chosen now. Each colour picked is saved and worn at once; Cancel puts
  -- back the choice and the colour there were. `after` runs after each, for
  -- the options to repaint. Answers whether the picker opened.
  local function Pick(p, after)
    local T = ns.Theme
    if not (T and type(T.PickColor) == "function") then return false end
    local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
    if not profile then return false end
    local modeKey, hexKey = p.modeKey, p.hexKey
    local wasMode, wasHex = profile[modeKey], profile[hexKey]
    local r, g, b = RGB(p)
    if not r then r, g, b = 1, 1, 1 end
    local function Moved()
      Redraw()
      if after then after() end
    end
    local function Byte(v) return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5) end
    return T.PickColor(r, g, b, function(pr, pg, pb)
      profile[hexKey] = string.format("%02x%02x%02x", Byte(pr), Byte(pg), Byte(pb))
      profile[modeKey] = "custom"
      Moved()
    end, function()
      profile[modeKey], profile[hexKey] = wasMode, wasHex
      Moved()
    end)
  end

  function UI.GetDividerCustom() return Custom(BAR) end
  function UI.DividerColorRGB(mode) return RGB(BAR, mode) end
  function UI.GetDividerColor() return Mode(BAR) end
  function UI.SetDividerColor(mode) Set(BAR, mode) end
  function UI.PickDividerColor(after) return Pick(BAR, after) end

  function UI.GetShadowCustom() return Custom(SHADOW) end
  function UI.ShadowColorRGB(mode) return RGB(SHADOW, mode) end
  function UI.GetShadowColor() return Mode(SHADOW) end
  function UI.SetShadowColor(mode) Set(SHADOW, mode) end
  function UI.PickShadowColor(after) return Pick(SHADOW, after) end
end

-- The bar's type, for comparing the two in game: "quiet" (the words in the
-- secondary text colour, the number a step dimmer) or "caps" (small
-- capitals). Never stored: `/postbox debug divider caps` and `... quiet`
-- set it for the session (UI.TryDivider).
function UI.GetDividerStyle()
  return UI.tryStyle == "caps" and "caps" or "quiet"
end

-- `/postbox debug divider` says how the bar stands; `... caps` and
-- `... quiet` switch its type for this session, drawn at once where the
-- list stands. Not in the help.
function UI.TryDivider(arg)
  local L = ns.L
  arg = arg or ""
  if arg == "caps" then
    UI.tryStyle = "caps"
  elseif arg == "quiet" then
    UI.tryStyle = nil
  end
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RebindRows then collect.RebindRows(panel) end
  local notch = ns.DividerNotch
  local state = panel and notch and type(notch.State) == "function" and notch.State(panel) or "none"
  -- What it says: the choice, Custom's words, and the icon before them.
  local says = UI.GetDividerWords()
  if says == "custom" then says = says .. ' "' .. UI.GetDividerTextShown() .. '"' end
  local icon = UI.GetDividerIcon()
  if icon ~= "none" then says = says .. " + " .. icon end
  if UI.GetBarCount() then says = says .. " + count" end
  state = UI.GetDividerLook() .. ", " .. state
  ns.Print(L("DEBUG_DIVIDER", UI.GetDividerStyle(), says, UI.GetDividerColor(), state))
  if arg ~= "" and arg ~= "caps" and arg ~= "quiet" then ns.Print(L("DEBUG_DIVIDER_HELP", "caps quiet")) end
end

-- What resting the pointer on the item icon of a mail holding several items
-- shows (CollectTab, the fan): "fan", the items spread out beside the icon,
-- each taken by a click (the default from 2.0), or "tooltip", the list of
-- them. One behaviour for the Mail tab's rows, not a part of any
-- arrangement. Stored only when it is the tooltip, so nothing stored is the
-- fan, and a reset gives the fan; an install from before 2.0 that never
-- chose was written "tooltip" once at the update, so it keeps what it had
-- (Postbox.lua, SettleAttachHover). Read on hover, never on a bind, so it
-- keeps no memo.
function UI.GetAttachHover()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.attachHover")
  return (stored == "tooltip") and "tooltip" or "fan"
end
function UI.SetAttachHover(mode)
  if mode ~= nil and mode ~= "tooltip" and mode ~= "fan" then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.attachHover = (mode == "tooltip") and "tooltip" or nil end
  -- An open fan goes when the tooltip is chosen instead.
  local collect = ns.CollectTab
  if mode == "tooltip" and collect and collect.CloseFan then collect.CloseFan() end
end

-- How many days History keeps: 7 by default, up to 365 (a year). However
-- long, a record never holds much more than History holds
-- (UI.GetHistoryCap), so a longer keep costs no more saved file than a busy
-- month. 0 is "Never", which turns History off: nothing is recorded, every
-- character's record is emptied the moment it is chosen, and its view
-- leaves the Mail tab (Core/MailMemory.lua 2c, CT.RefreshHistoryDays).
local HISTORY_DAYS = { [0] = true, [7] = true, [14] = true, [21] = true, [30] = true,
  [60] = true, [90] = true, [180] = true, [365] = true }
function UI.GetHistoryDays()
  local stored = tonumber(ns.Store and ns.Store.Get and ns.Store.Get("profile.historyDays"))
  return (stored and HISTORY_DAYS[stored]) and stored or 7
end
function UI.SetHistoryDays(days)
  days = tonumber(days)
  if not (days and HISTORY_DAYS[days]) then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.historyDays = tostring(days) end
  local memory = ns.MailMemory
  -- What is counted within the days kept (the typing order's people you
  -- mail, ContactService's Rank.Counts) is counted again.
  if memory and type(memory.sentGen) == "number" then memory.sentGen = memory.sentGen + 1 end
  -- "Never" keeps nothing from the moment it is chosen: every character's
  -- record goes now, not at the next login. Once stored, so the pruning
  -- reads 0 days; a record already empty makes this a lookup.
  if days == 0 then
    if memory and type(memory.PruneAllHistory) == "function" then pcall(memory.PruneAllHistory) end
  end
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RefreshHistoryDays then collect.RefreshHistoryDays(panel) end
  -- Mail Memory's window: its History clock, and History's words and list
  -- where it shows (MailMemory 3g).
  if memory and type(memory.Refresh) == "function" then memory.Refresh() end
  -- The Send tab's way into Sent goes and comes back with History.
  local send = ns.SendTab
  if send and type(send.SyncSentClock) == "function" then send.SyncSentClock() end
end

-- How many mails History holds for each character, Received and Sent each:
-- 1000 by default (stored as nothing), 2500 or 5000. History lists at most
-- that many, the newest; a record holds a few more until its next trim
-- (Core/MailMemory.lua, PruneHistory). A lower choice is trimmed to as a
-- lower Keep History is: as each record is next read or written, and every
-- character's at the next login.
do
  local CAPS = { [1000] = true, [2500] = true, [5000] = true }
  function UI.GetHistoryCap()
    local stored = tonumber(ns.Store and ns.Store.Get and ns.Store.Get("profile.historyCap"))
    return (stored and CAPS[stored]) and stored or 1000
  end
  function UI.SetHistoryCap(cap)
    cap = tonumber(cap)
    if not (cap and CAPS[cap]) then return end
    local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
    if profile then profile.historyCap = (cap ~= 1000) and cap or nil end
    -- What History lists has changed: a list built from the records is
    -- built again, never narrowed from what the last cap let through.
    local memory = ns.MailMemory
    if memory and type(memory.recordWrites) == "number" then memory.recordWrites = memory.recordWrites + 1 end
    local panel, collect = CollectPanel(), ns.CollectTab
    if panel and collect and collect.RefreshHistoryDays then collect.RefreshHistoryDays(panel) end
    -- And Mail Memory's History, where it shows (MailMemory 3g).
    if memory and type(memory.Refresh) == "function" then memory.Refresh() end
  end
end

-- (What stays in the Send tab's form after a send is its pins' now, SendTab
-- 19a. The setting that said it before, profile.afterSendKeep, and its
-- older switch, profile.keepRecipient, are no longer read; a saved one is
-- left where it is.)

-- The Send tab's pins offered (Options > Send tab, Recipient and Subject pins): on
-- unless switched off, stored only as `false`. A setting, so under profile
-- and account-wide; the pins themselves are the root's `recipientPin` and
-- `subjectPin`, per character, which this never touches. Off, the pins are
-- not drawn and nothing pinned fills the Recipient or Subject box
-- (SendTab, 19a).
function UI.GetShowRecipientPin()
  local profile = ns.Store and ns.Store.Get and ns.Store.Get("profile")
  return not (type(profile) == "table" and profile.showRecipientPin == false)
end
function UI.SetShowRecipientPin(on)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if not profile then return end
  if on then profile.showRecipientPin = nil else profile.showRecipientPin = false end
end

-- The keys that send from the Send tab's fields (Options > Send tab, Keys):
-- a chord's id from SendTab's list (ST.CHORDS), "ctrl" (Ctrl+Enter, the
-- default), "shift" or "ctrlshift". Stored only when it is not Ctrl+Enter,
-- so nothing saved, a reset or anything unknown is Ctrl+Enter. Whether the
-- keys send at all is still the "Ctrl+Enter sends" tick (ctrlEnterSends).
function UI.GetSendKeys()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.sendKeys")
  local ST = ns.SendTab
  local known = ST and ST.CHORD_BY
  return (type(stored) == "string" and known and known[stored]) and stored or "ctrl"
end
function UI.SetSendKeys(id)
  local ST = ns.SendTab
  local known = ST and ST.CHORD_BY
  if not (known and known[id]) then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.sendKeys = (id ~= "ctrl") and id or nil end
end

-- Warn about: which mail the expiring-mail warnings speak of, all of them --
-- the line in chat at login, the minimap marker and the minimap icon
-- tooltip's words (Core/MailMemory.lua, MM.Warns, holds the rule): "any"
-- (the default: mail to be deleted or sent back, or long unopened on its
-- way) or "deleted" (only mail the server deletes, holding gold or items).
-- Stored only when it is not "any". Each warning is switched where it
-- lives (Chat line at login's tick, the marker's Shape); until 2.1 a third
-- choice, "off", silenced them all from here. A saved "off" stays saved, so
-- 2.0.0 reads the profile as before, and reads here as "any": the step at
-- load that came with 2.1 (Postbox.lua, SettleWarnSwitches) has switched
-- that player's chat line and marker off, which is what "off" showed.
-- (1.50's switch, profile.mailWarnings, spoke of the chat line alone and
-- is carried over at load as warnAtLogin: Postbox.lua.) Read at login and
-- when the minimap icon is worked out again: a few lookups, no memo.
local MEMORY_WARN = { deleted = true, any = true }
function UI.GetMemoryWarn()
  local profile = ns.Store and ns.Store.Get and ns.Store.Get("profile")
  if type(profile) ~= "table" then return "any" end
  local stored = profile.memoryWarn
  if MEMORY_WARN[stored] then return stored end
  return "any"
end
function UI.SetMemoryWarn(mode)
  if not MEMORY_WARN[mode] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if not profile then return end
  profile.memoryWarn = (mode ~= "any") and mode or nil
  profile.mailWarnings = nil
end

-- How many general bag slots a collect run leaves free: 0 (the default,
-- runs go until the bags are full) to 12, the most items one mail holds. A
-- run stops before the take that would leave fewer (MailService, RunPlan).
-- Stored only when it is not 0; a stored value past the most reads as the
-- most. Read once per run and per All mail tooltip, so no memo.
UI.KEEP_FREE_MAX = 12
function UI.GetKeepFreeSlots()
  local n = tonumber(ns.Store and ns.Store.Get and ns.Store.Get("profile.keepFreeSlots"))
  if not n then return 0 end
  n = math.floor(n)
  if n < 0 then return 0 end
  if n > UI.KEEP_FREE_MAX then return UI.KEEP_FREE_MAX end
  return n
end
function UI.SetKeepFreeSlots(n)
  n = tonumber(n)
  if not n then return end
  n = math.max(0, math.min(UI.KEEP_FREE_MAX, math.floor(n)))
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.keepFreeSlots = (n > 0) and n or nil end
end

-- The free bag slots on the All mail button, at its right end (Options >
-- Mail tab, under the list; the All mail card while arranging; CollectTab,
-- RV.SLOTS): off, the default, or on. Stored only while on
-- (profile.allMailRoom). The one place the earlier saved forms are read:
-- a profile whose button showed something (allMailFigure "need", "room" or
-- "both", or the slot count's tick allMailSlots before it) reads as on
-- until the tick is set, and setting it lets them go. Asked on every list
-- refresh, so answered from the settings memo.
function UI.GetAllMailRoom()
  local memo = Settings()
  local known = memo.bagRoom
  if known ~= nil then return known end
  local get = ns.Store and ns.Store.Get
  local on = false
  if get then
    local stored = get("profile.allMailRoom")
    if stored ~= nil then
      on = stored == true
    else
      local old = get("profile.allMailFigure")
      on = old == "need" or old == "room" or old == "both"
        or (old == nil and get("profile.allMailSlots") == true)
    end
  end
  memo.bagRoom = on
  return on
end
function UI.SetAllMailRoom(on)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if not profile then return end
  profile.allMailRoom = on and true or nil
  profile.allMailFigure, profile.allMailSlots = nil, nil
  ForgetSettings()
end

-- What All mail takes, by who sent it (Options > Mail tab, "All mail
-- takes"): nil, the default, for every mail, or the sender kinds it takes
-- as a set (kind -> true; MailService's Mail.SenderKind tells them apart),
-- mail of any other kind staying in the box for the player's own hand.
-- Stored as the kinds taken, in UI.SENDER_KINDS' order with commas between
-- ("ah,game,own"), and only when that is not every kind. So a profile that
-- is reset takes every mail again, and a kind a later version adds is one
-- no stored choice names: it is left until the player says otherwise. A
-- stored word that is not a kind is passed over. The options' row ticks
-- the kinds (OptionsPanel's State.TakesRow) and never stores none: an
-- empty value saved by hand still reads as a set of no kinds.
-- The set is made once per stored value and is the caller's to read, never
-- to write: the list walk asks on every refresh and gets the same table, or
-- nil.
UI.SENDER_KINDS = { "ah", "game", "own", "players" }
do
  local madeFrom, made = nil, nil
  function UI.GetAllMailTakes()
    local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.allMailTakes")
    if type(stored) ~= "string" then return nil end
    if stored == madeFrom then return made end
    local kinds = UI.SENDER_KINDS
    local set, n = {}, 0
    for word in stored:gmatch("[^,%s]+") do
      for i = 1, #kinds do
        if kinds[i] == word and not set[word] then
          set[word] = true
          n = n + 1
        end
      end
    end
    madeFrom, made = stored, (n < #kinds) and set or nil
    return made
  end
  -- takes: the kinds as a set (kind -> true), or nil for every mail.
  function UI.SetAllMailTakes(takes)
    local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
    if not profile then return end
    local text = nil
    if type(takes) == "table" then
      local kinds, parts = UI.SENDER_KINDS, {}
      for i = 1, #kinds do
        if takes[kinds[i]] then parts[#parts + 1] = kinds[i] end
      end
      if #parts < #kinds then text = table.concat(parts, ",") end
    end
    profile.allMailTakes = text
    -- All mail's count on the Mail tab is of what it takes: counted again
    -- where a mailbox is open (the list's own coalesced refresh).
    local collect = ns.CollectTab
    if collect and type(collect.RequestRefresh) == "function" then collect.RequestRefresh(CollectPanel()) end
  end
end

-- Performance recording for the bug report (Postbox.lua, 5b): "off" (the
-- default), "on" or "detail". Saved, because the open a report is wanted for
-- is often the first after a /reload. This pair only reads and stores: the
-- record follows the choice through ns.SetPerfRecording, which is the way to
-- change it.
local PERF_RECORD = { off = true, on = true, detail = true }
function UI.GetPerfRecord()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.perfRecord")
  return PERF_RECORD[stored] and stored or "off"
end
function UI.SetPerfRecord(mode)
  if not PERF_RECORD[mode] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.perfRecord = mode end
end

-- The order a list is shown in, from the sort beside its search: "mailbox",
-- as the box holds them (the default), or "expiry", the least time left
-- first. One for the Mail tab ("inbox": this character's box, another's
-- picked from the list, every box's matches) and one for Mail Memory
-- ("memory"), kept as profile.inboxSort and profile.memorySort and stored
-- only when it is expiry, so nothing stored is the mailbox's. Read once per
-- refresh through the store's cached path, so no memo.
-- The Mail tab's sort-and-filter menu adds two more orders to "inbox":
-- "gold", the most gold first, and "sender", senders A to Z; and History
-- keeps one for each half, "history" (Received) and "sent"
-- (profile.historySort, profile.sentSort): "mailbox" there is the newest
-- first, "oldest" the oldest first, "gold" the most gold first. Each list
-- stores only what is not its default; anything else stored reads as the
-- default.
-- Every order turns round (a sort row clicked again), and each order turned
-- is an order of its own, stored as any is, so a value stored before keeps
-- its meaning: "oldest" (the box's order turned, now on every list),
-- "expirylast" (the most time left first), "goldleast" (the least gold
-- first) and "senderza" (senders Z to A).
-- The Mail tab's Done list ("done", profile.doneSort) follows the inbox's
-- order until an order is picked on it (LIST_FOLLOWS): its default is no
-- order of its own, so GetListSort answers nil for it while it follows,
-- and its newest first, once picked, is stored as "mailbox". Anything else
-- stored there reads as following.
local LIST_SORT_KEY = { inbox = "inboxSort", memory = "memorySort", history = "historySort", sent = "sentSort",
  done = "doneSort" }
local LIST_SORTS = {
  inbox = { oldest = true, expiry = true, expirylast = true, gold = true, goldleast = true, sender = true,
    senderza = true },
  memory = { oldest = true, expiry = true, expirylast = true },
  history = { oldest = true, gold = true, goldleast = true },
  sent = { oldest = true, gold = true, goldleast = true },
  done = { mailbox = true, oldest = true, expiry = true, expirylast = true, sender = true, senderza = true },
}
local LIST_FOLLOWS = { done = "inbox" }
function UI.GetListSort(list)
  local key = LIST_SORT_KEY[list]
  local profile = key and ns.Store and ns.Store.Get and ns.Store.Get("profile")
  local stored = type(profile) == "table" and profile[key] or nil
  if stored and LIST_SORTS[list][stored] then return stored end
  if LIST_FOLLOWS[list] then return nil end
  return "mailbox"
end
-- `order` nil: a list that follows another follows it again.
function UI.SetListSort(list, order)
  local key = LIST_SORT_KEY[list]
  if not key then return end
  local follows = LIST_FOLLOWS[list] ~= nil
  if order == nil then
    if not follows then return end
  elseif order ~= "mailbox" and not LIST_SORTS[list][order] then
    return
  end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile[key] = (follows or order ~= "mailbox") and order or nil end
end
-- A visit over (the mailbox closed: CollectTab's CT.ClearSearch; Mail
-- Memory's window closed): `list` back to the newest first, or a list that
-- follows another back to following it, while Remember sort order is off.
-- A list already there writes nothing.
function UI.LetGoListSort(list)
  if UI.GetOption("rememberSort") then return end
  if LIST_FOLLOWS[list] then
    if UI.GetListSort(list) ~= nil then UI.SetListSort(list, nil) end
  elseif UI.GetListSort(list) ~= "mailbox" then
    UI.SetListSort(list, "mailbox")
  end
end

-- Whose last seven days the options' General tab adds up (OptionsPanel's
-- Week card, its link): "all", every character (the default, as the summary
-- over it counts every box), or "me", the character being played.
-- profile.weekScope, stored only when it is "me"; a profile that chose
-- "all" before this was the default keeps "all", which reads the same.
function UI.GetWeekScope()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.weekScope")
  return stored == "me" and "me" or "all"
end
function UI.SetWeekScope(who)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.weekScope = (who == "me") and "me" or nil end
end

-- A mail row's columns: which it shows, and in what order, left to right.
-- One string on the profile -- "read,icon,sender,subject,time,money,slots",
-- a leading "-" on a column it hides -- and one arrangement for every list
-- that draws mail: the Mail tab in both row sizes and Mail Memory in both
-- windows. History has one of its own (UI.GetHistoryLayout, below). Both
-- are arranged in the window itself (Core/Arrange.lua). The subject is the
-- one column that cannot be hidden: it takes whatever room the others
-- leave.
--
-- A profile that has never been arranged reads exactly as it did under the
-- three switches and the figure order it had before (rowGold, rowSlots,
-- rowExpiry, rowOrder): the name columns first, then the figures in their
-- order, each hidden where its switch was off. Those keys are only read, so
-- a profile taken back to an older version still has them.
--
-- Anything unreadable -- a missing column, a duplicate, an unknown word -- is
-- not half-repaired: the old keys decide, and failing those the default.
--
-- The answer is shared and must not be written to: { {id=, shown=}, ...,
-- shown = { [id] = bool }, arrangement = "rows" } -- "large" and "history"
-- on the other two, so a row's choices go with its columns. It is kept until one of the keys it was read
-- from changes, so the row binder can ask on every row for the price of a
-- few field reads -- and a profile cleared from under it is noticed.
local ROW_COLUMNS = { "read", "icon", "sender", "subject", "time", "money", "slots" }
local ROW_COLUMN_KNOWN = {}
for i = 1, #ROW_COLUMNS do ROW_COLUMN_KNOWN[ROW_COLUMNS[i]] = true end
local ROW_LAYOUT_DEFAULT = "read,icon,sender,subject,time,money,slots"
-- The switch each figure had before it had a place in the arrangement.
local LEGACY_SWITCH = { time = "rowExpiry", money = "rowGold", slots = "rowSlots" }

-- An arrangement's string read against the columns its list has (`known`,
-- `count` of them: the mail rows' above, or History's below).
local function ParseLayout(text, known, count)
  if type(text) ~= "string" then return nil end
  -- A column read twice is caught by its own entry in `shown`, which every
  -- column read has, true or false.
  local out = { shown = {} }
  local shownOf = out.shown
  for token in text:gmatch("[^,]+") do
    local hidden = token:sub(1, 1) == "-"
    local id = hidden and token:sub(2) or token
    if not known[id] or shownOf[id] ~= nil then return nil end
    local shown = (not hidden) or id == "subject"
    out[#out + 1] = { id = id, shown = shown }
    shownOf[id] = shown
  end
  if #out ~= count then return nil end
  return out
end

local function ParseRowLayout(text)
  return ParseLayout(text, ROW_COLUMN_KNOWN, #ROW_COLUMNS)
end

-- History's columns (UI.GetHistoryLayout, below).
local HISTORY_COLUMNS = { "age", "icon", "sender", "subject", "money" }
local HISTORY_COLUMN_KNOWN = {}
for i = 1, #HISTORY_COLUMNS do HISTORY_COLUMN_KNOWN[HISTORY_COLUMNS[i]] = true end
local HISTORY_LAYOUT_DEFAULT = "icon,sender,subject,money,age"

local function ParseHistoryLayout(text)
  return ParseLayout(text, HISTORY_COLUMN_KNOWN, #HISTORY_COLUMNS)
end

-- An arrangement written as its string, or nil where it would not read back:
-- each of the list's columns (`known`, `count` of them) once. Checked on
-- the list itself rather than by reading the string back, and written
-- through tables kept for it, so a drag's every change of place makes its
-- string and nothing else. A hidden column's word is made once ("-money").
local formatParts, formatSeen = {}, {}
local HIDDEN_TOKEN = setmetatable({}, { __index = function(tokens, id)
  local token = "-" .. id
  tokens[id] = token
  return token
end })
local function FormatLayout(layout, known, count)
  if type(layout) ~= "table" or #layout ~= count then return nil end
  local parts, seen = formatParts, formatSeen
  local text
  for i = 1, count do
    local entry = layout[i]
    local id = type(entry) == "table" and entry.id or nil
    if not (id and known[id]) or seen[id] then
      count = i - 1
      break
    end
    seen[id] = true
    parts[i] = (entry.shown == false and id ~= "subject") and HIDDEN_TOKEN[id] or id
    if i == count then text = table.concat(parts, ",", 1, count) end
  end
  for id in pairs(seen) do seen[id] = nil end
  for i = 1, count do parts[i] = nil end
  return text
end

local function FormatRowLayout(layout)
  return FormatLayout(layout, ROW_COLUMN_KNOWN, #ROW_COLUMNS)
end

local function FormatHistoryLayout(layout)
  return FormatLayout(layout, HISTORY_COLUMN_KNOWN, #HISTORY_COLUMNS)
end

-- What an unarranged profile's rows showed: the names, then the figures in
-- the old order, each with its old switch (unset was on).
local function LegacyRowLayout(profile)
  local order = UI.GetRowOrder()
  local parts = { "read", "icon", "sender", "subject" }
  for i = 1, #order do
    local id = order[i]
    -- Not `profile and profile[...] or nil`: the switch is false exactly
    -- when it matters.
    local switch = nil
    if type(profile) == "table" then switch = profile[LEGACY_SWITCH[id]] end
    parts[#parts + 1] = ((switch ~= nil and switch ~= true) and "-" or "") .. id
  end
  return table.concat(parts, ",")
end

local rowLayoutMemo = {}

-- Read through the settings memo above (UI.GetRowLayout, below): this one is
-- asked only after a write, and keeps the answer's identity when a write left
-- the arrangement's own keys as they were.
local function ReadRowLayout()
  local store = ns.Store
  local profile = store and store.Get and store.Get("profile")
  if type(profile) ~= "table" then profile = nil end
  local a = profile and profile.rowLayout
  local b = profile and profile.rowOrder
  local c = profile and profile.rowExpiry
  local d = profile and profile.rowGold
  local e = profile and profile.rowSlots
  local memo = rowLayoutMemo
  if memo.layout and memo.a == a and memo.b == b and memo.c == c and memo.d == d and memo.e == e then
    return memo.layout
  end
  memo.a, memo.b, memo.c, memo.d, memo.e = a, b, c, d, e
  memo.layout = ParseRowLayout(a) or ParseRowLayout(LegacyRowLayout(profile))
    or ParseRowLayout(ROW_LAYOUT_DEFAULT)
  -- Which arrangement it is, for the choices a row reads with it (UI.GetGoldMode).
  memo.layout.arrangement = "rows"
  return memo.layout
end

function UI.GetRowLayout()
  local memo = Settings()
  local layout = memo.layout
  if not layout then
    layout = ReadRowLayout()
    memo.layout = layout
  end
  return layout
end

-- layout: { {id=, shown=}, ... } in the new order, or nil for the default.
-- History's rows and Larger mail rows follow this arrangement until each
-- has one stored (UI.GetHistoryLayout, UI.GetLargeLayout): what they show
-- is stored for them first, so arranging the one-line rows never moves
-- theirs.
function UI.SetRowLayout(layout)
  local text = (layout == nil) and ROW_LAYOUT_DEFAULT or FormatRowLayout(layout)
  if not text then return false end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if not profile then return false end
  if profile.historyLayout == nil then
    profile.historyLayout = FormatHistoryLayout(UI.GetHistoryLayout())
  end
  if profile.largeLayout == nil then
    profile.largeLayout = FormatRowLayout(UI.GetLargeLayout())
  end
  profile.rowLayout = text
  ForgetSettings()
  return true
end

-- Larger mail rows' columns: an arrangement of their own, in the one-line
-- rows' string ("read,icon,sender,subject,time,money,slots", a leading "-"
-- on a hidden column), arranged when the arrange mode is opened over the
-- Mail tab while its rows are the two-line ones. A two-line row reads from
-- it only what it can show (CollectTab's RV.Place): which side of the
-- subject the read mark and the icon stand on, and their order there; the
-- sender before the subject, at the end of the first line, or -- where a
-- figure stands between the two in the order -- on the second line among
-- the figures; the figures' order along the second line; what is hidden.
--
-- Nothing stored reads as the two-line rows drew the one-line rows'
-- arrangement until now: the same order, with a sender that stood beyond a
-- figure moved beside the subject on its own side, which is where those
-- rows drew it. The first change to the one-line rows' arrangement stores
-- it (UI.SetRowLayout), so from then on each size keeps its own. Shared and
-- read-only, and kept until the keys it was read from change, as the
-- others are.
do
  local largeLayoutMemo = {}

  -- The one-line rows' arrangement as a two-line row drew it (above).
  local function DeriveLarge(rows)
    local s, d = nil, nil
    for i = 1, #rows do
      if rows[i].id == "subject" then s = i elseif rows[i].id == "sender" then d = i end
    end
    local between = false
    if s and d then
      for i = math.min(s, d) + 1, math.max(s, d) - 1 do
        if ROW_FIGURES[rows[i].id] then between = true end
      end
    end
    local parts = {}
    local senderToken = d and ((rows[d].shown and "" or "-") .. "sender") or nil
    for i = 1, #rows do
      local id = rows[i].id
      local token = (rows[i].shown and "" or "-") .. id
      if between and id == "subject" then
        if d < s then parts[#parts + 1] = senderToken end
        parts[#parts + 1] = token
        if d > s then parts[#parts + 1] = senderToken end
      elseif not (between and id == "sender") then
        parts[#parts + 1] = token
      end
    end
    return table.concat(parts, ",")
  end

  local function ReadLargeLayout()
    local store = ns.Store
    local profile = store and store.Get and store.Get("profile")
    local a = type(profile) == "table" and profile.largeLayout or nil
    local rows = (a == nil) and UI.GetRowLayout() or nil
    local memo = largeLayoutMemo
    if memo.layout and memo.a == a and memo.rows == rows then return memo.layout end
    memo.a, memo.rows = a, rows
    memo.layout = ParseRowLayout(a) or (rows and ParseRowLayout(DeriveLarge(rows)))
      or ParseRowLayout(ROW_LAYOUT_DEFAULT)
    memo.layout.arrangement = "large"
    return memo.layout
  end

  function UI.GetLargeLayout()
    local memo = Settings()
    local layout = memo.large
    if not layout then
      layout = ReadLargeLayout()
      memo.large = layout
    end
    return layout
  end

  -- layout: { {id=, shown=}, ... } in the new order, or nil for the default.
  function UI.SetLargeLayout(layout)
    local text = (layout == nil) and ROW_LAYOUT_DEFAULT or FormatRowLayout(layout)
    if not text then return false end
    local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
    if not profile then return false end
    profile.largeLayout = text
    ForgetSettings()
    return true
  end
end

-- History's columns: the mail rows' columns History has -- the icon, the
-- sender, what came out (the subject) and the money; no read mark, no time
-- left, no slots -- and the age it was collected, last by default, at the
-- row's far end where the Inbox keeps its time. Its own string, as the mail
-- rows' is ("icon,sender,subject,money,age", a leading "-" on a hidden
-- column), arranged when the arrange mode is opened over History.
--
-- Nothing stored reads as the mail rows' arrangement in its order and with
-- its hidden columns, less the ones History has not, then the age -- on a
-- profile that never arranged anything, the default. The first write to the mail rows'
-- arrangement stores it (UI.SetRowLayout), so from then on History keeps
-- its own.
--
-- The answer is shared and must not be written to, as the mail rows' is,
-- and kept until the keys it was read from change.
local historyLayoutMemo = {}

-- Read through the settings memo (UI.GetHistoryLayout): after a write only.
local function ReadHistoryLayout()
  local store = ns.Store
  local profile = store and store.Get and store.Get("profile")
  local a = type(profile) == "table" and profile.historyLayout or nil
  local rows = (a == nil) and UI.GetRowLayout() or nil
  local memo = historyLayoutMemo
  if memo.layout and memo.a == a and memo.rows == rows then return memo.layout end
  memo.a, memo.rows = a, rows
  local layout = ParseHistoryLayout(a)
  if not layout and rows then
    local parts = {}
    for i = 1, #rows do
      local id = rows[i].id
      if HISTORY_COLUMN_KNOWN[id] then parts[#parts + 1] = (rows[i].shown and "" or "-") .. id end
    end
    parts[#parts + 1] = "age"
    layout = ParseHistoryLayout(table.concat(parts, ","))
  end
  memo.layout = layout or ParseHistoryLayout(HISTORY_LAYOUT_DEFAULT)
  memo.layout.arrangement = "history"
  return memo.layout
end

function UI.GetHistoryLayout()
  local memo = Settings()
  local layout = memo.history
  if not layout then
    layout = ReadHistoryLayout()
    memo.history = layout
  end
  return layout
end

-- layout: { {id=, shown=}, ... } in the new order, or nil for the default.
function UI.SetHistoryLayout(layout)
  local text = (layout == nil) and HISTORY_LAYOUT_DEFAULT or FormatHistoryLayout(layout)
  if not text then return false end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if not profile then return false end
  profile.historyLayout = text
  ForgetSettings()
  return true
end

-- How History writes when a mail was collected: how long ago, "plain"
-- ("3d"), "short" ("3d ago", the default) or "long" ("3 days ago"); or
-- the day it was, "date_dm" ("30 Sep", the day first) or "date_md" ("Sep
-- 30", the month first), or in numbers, "num_dm" ("30/09") or "num_md"
-- ("09/30"). Stored as its word but for short, so nothing stored is short.
-- Remembered with the other row settings.
--
-- The two kinds, how long ago ("ago") and the day ("date"), each with its
-- own formats, the first of each list its default. Switching kind brings
-- back the format that kind last had: the one left behind is kept as
-- profile.historyAgeOther, nothing while it is its kind's default, and
-- cleared with the choice by a reset (SetHistoryAge(nil)).
local HISTORY_AGES = { plain = "ago", short = "ago", long = "ago",
  date_dm = "date", date_md = "date", num_dm = "date", num_md = "date" }
UI.HISTORY_AGE_KINDS = {
  ago  = { "plain", "short", "long" },
  date = { "date_dm", "date_md", "num_dm", "num_md" },
}
local HISTORY_AGE_FIRST = { ago = "short", date = "date_dm" }
function UI.GetHistoryAge()
  local memo = Settings()
  if memo.age then return memo.age end
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.historyAge")
  memo.age = (HISTORY_AGES[stored] and stored) or "short"
  return memo.age
end
function UI.SetHistoryAge(style)
  if style ~= nil and not HISTORY_AGES[style] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then
    if style == nil then
      profile.historyAgeOther = nil
    else
      local was = UI.GetHistoryAge()
      local kind = HISTORY_AGES[was]
      if kind ~= HISTORY_AGES[style] then
        profile.historyAgeOther = (was ~= HISTORY_AGE_FIRST[kind]) and was or nil
      end
    end
    profile.historyAge = (style ~= "short") and style or nil
  end
  ForgetSettings()
end
-- The kind shown now, "ago" or "date".
function UI.GetHistoryAgeKind()
  return HISTORY_AGES[UI.GetHistoryAge()] or "ago"
end
-- The format a kind would show: the one on screen if it is that kind's,
-- else the one it last had, else its first.
function UI.HistoryAgeFor(kind)
  local current = UI.GetHistoryAge()
  if HISTORY_AGES[current] == kind then return current end
  local kept = ns.Store and ns.Store.Get and ns.Store.Get("profile.historyAgeOther")
  if HISTORY_AGES[kept] == kind then return kept end
  return HISTORY_AGE_FIRST[kind]
end
function UI.SetHistoryAgeKind(kind)
  if not HISTORY_AGE_FIRST[kind] or UI.GetHistoryAgeKind() == kind then return end
  UI.SetHistoryAge(UI.HistoryAgeFor(kind))
end

-- The category buttons under the list: their order and which are hidden, as
-- "bought,sold,-canceled,...". The ids are CollectTab's built-in sweeps and
-- "group:<key>" for a character group's own button (ns.CharacterGroups).
-- Only the stored list is read here; which of those ids still exist, and
-- where a new one goes, is the grid's to decide (CollectTab, "The category
-- grid"), because only the grid knows what can be shown. An id is written
-- with its commas and percent signs escaped, so a group's key can be
-- anything. Unset or unreadable is the default, GRID_DEFAULT: All bought,
-- All sold and All expired, then All canceled, Other and From alts hidden,
-- listed with the hidden in the arrange mode for a right-click to show; a
-- group's button, which it does not name, comes after them all, shown, as
-- after any stored list. Every reset leaves it unset. A profile that had
-- Postbox before this default keeps the one it had, written out once at
-- load (Postbox.lua, 4b: every button, in the grid's own order).
local GRID_DEFAULT = "bought,sold,expired,-canceled,-other,-alts"

local function GridEscape(id)
  return (id:gsub("%%", "%%25"):gsub(",", "%%2C"))
end

local function GridUnescape(text)
  return (text:gsub("%%2C", ","):gsub("%%25", "%%"))
end

-- The answer is shared, like the row arrangement's, and must not be written
-- to: it is the same table for as long as the stored string is the same one
-- (the settings memo above, and the string itself compared, since the grid
-- asks for it on every list refresh).
function UI.GetGridLayout()
  local memo = Settings()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.gridLayout")
  if memo.grid and memo.gridText == stored then return memo.grid end
  local out = {}
  local text = stored
  if type(text) ~= "string" then text = GRID_DEFAULT end
  do
    local seen = {}
    for token in text:gmatch("[^,]+") do
      local hidden = token:sub(1, 1) == "-"
      local id = GridUnescape(hidden and token:sub(2) or token)
      if id ~= "" and not seen[id] then
        seen[id] = true
        out[#out + 1] = { id = id, shown = not hidden }
      end
    end
  end
  memo.grid, memo.gridText = out, stored
  return out
end

-- Whether the arrangement hides the category button `id` ("bought",
-- "group:<key>"...): its stored entry says so. An id it does not name is
-- shown, as the grid places any id it has not seen.
function UI.GridIdHidden(id)
  local layout = UI.GetGridLayout()
  for i = 1, #layout do
    if layout[i].id == id then return layout[i].shown == false end
  end
  return false
end

-- list: { {id=, shown=}, ... }, or nil to forget the arrangement.
function UI.SetGridLayout(list)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if not profile then return end
  if type(list) ~= "table" then
    profile.gridLayout = nil
    ForgetSettings()
    return
  end
  local parts = {}
  for i = 1, #list do
    local entry = list[i]
    if type(entry) == "table" and type(entry.id) == "string" and entry.id ~= "" then
      parts[#parts + 1] = (entry.shown == false and "-" or "") .. GridEscape(entry.id)
    end
  end
  profile.gridLayout = table.concat(parts, ",")
  ForgetSettings()
end

-- The blocks under the Mail tab's list, top down: the totals ("band"), the
-- full-width All mail ("all") and the category buttons ("grid"), as
-- "band,all,grid". Moved in the arrange mode (CollectTab, "The blocks under
-- the list"). Unset -- as Reset leaves it -- or unreadable (a block missing
-- or repeated, an unknown word) is the default order, so it never needs
-- seeding. The answer is shared, like the grid's, and must not be written
-- to: the same table for as long as the stored string is the same one.
local STACK_BLOCKS = { band = true, all = true, grid = true }
local STACK_DEFAULT = { "band", "all", "grid" }

function UI.GetStackOrder()
  local memo = Settings()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.stackOrder")
  if memo.stack and memo.stackText == stored then return memo.stack end
  local out
  if type(stored) == "string" then
    out = {}
    for id in stored:gmatch("[^,]+") do
      if not STACK_BLOCKS[id] then out = nil break end
      for i = 1, #out do
        if out[i] == id then out = nil break end
      end
      if not out then break end
      out[#out + 1] = id
    end
    if out and #out ~= #STACK_DEFAULT then out = nil end
  end
  memo.stack, memo.stackText = out or STACK_DEFAULT, stored
  return memo.stack
end

-- order: the three ids in their new order, or nil for the default. The
-- default is stored as nothing at all.
function UI.SetStackOrder(order)
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if not profile then return end
  local text
  if type(order) == "table" and #order == #STACK_DEFAULT then
    local seen, same = {}, true
    for i = 1, #order do
      local id = order[i]
      if not STACK_BLOCKS[id] or seen[id] then return end
      seen[id] = true
      if id ~= STACK_DEFAULT[i] then same = false end
    end
    if not same then text = table.concat(order, ",") end
  elseif order ~= nil then
    return
  end
  profile.stackOrder = text
  ForgetSettings()
end

-------------------------------------------------------------
-- 2. The native mail frame
--
-- Postbox replaces the native mailbox rather than decorating it, so MailFrame
-- stays loaded (the send-mail plumbing needs it) but invisible.
--
-- The alpha write below is one of the two writes left to MailFrame (the
-- other is its width while docked, section 4); it taints MailFrame for the
-- session, which is structural and documented in COMBAT_TAINT.md 4. What matters here is that no
-- write happens from a path where it would be *blocked*, and that the frame is
-- never made visible at a moment when we are not allowed to hide it again.
-------------------------------------------------------------

-- Somebody else's SetAlpha on MailFrame, and the answer to it.
--
-- Reported from the wild: a player with a mail notifier, a bag addon, a UI
-- pack and a few more all loaded saw Blizzard's mail window standing beside
-- Postbox's -- the native frame at full alpha with ours docked over it. The
-- only thing that can undo the alpha above is another SetAlpha, so that is
-- what is watched: a post-hook, which runs after the caller's call has
-- completed and never touches the caller's execution. While Postbox's window
-- is up, an alpha that is not zero is put back to zero on the spot, and the
-- addon on the stack at the time is written down ONCE for the diagnostic
-- report -- so the next report of this names the culprit instead of the
-- symptom. Idle in every session where nothing fights: the hook costs one
-- comparison per SetAlpha call on a frame nothing calls SetAlpha on.
--
-- The guard is against our own reassert re-entering the hook, not against a
-- loop with the other addon: their next call is their business, and answered
-- the same way.
local alphaHooked = false
local reasserting = false
local ADDON_NAME = "Postbox"

-- The first addon folder on the stack that is not this one.
local function AddonOnStack(stack)
  for folder in string.gmatch(stack or "", "AddOns[/\\]([^/\\]+)[/\\]") do
    if folder ~= ADDON_NAME then return folder end
  end
  return nil
end

local function OnNativeAlphaSet(frame, alpha)
  if reasserting then return end
  if (tonumber(alpha) or 0) == 0 then return end
  if not UI._state.mailboxOpen or not UI._state.visible then return end

  UI._state.alphaFights = (UI._state.alphaFights or 0) + 1
  if not UI._state.alphaCulprit and type(debugstack) == "function" then
    -- Skip this hook and the secure wrapper that called it; a few frames of
    -- caller is enough to find the folder.
    local ok, stack = pcall(debugstack, 3, 6, 0)
    UI._state.alphaCulprit = (ok and AddonOnStack(stack)) or "unknown"
  end

  reasserting = true
  frame:SetAlpha(0)
  reasserting = false
end

local function HideNativeMailFrame()
  if not (MailFrame and type(MailFrame.SetAlpha) == "function") then return end
  MailFrame:SetAlpha(0)
  if not alphaHooked and type(hooksecurefunc) == "function" then
    alphaHooked = true
    hooksecurefunc(MailFrame, "SetAlpha", OnNativeAlphaSet)
  end
end

-- Controller players on World of Warcraft: Forever. Under its Gamepad
-- interface style (C_InputInterfaceStyle) Blizzard drives its windows from
-- the controller -- its own focus, bindings and navigation -- and Postbox's
-- window is steered by a mouse: with MailFrame hidden under it, a controller
-- player would be moving through a mailbox they cannot see. So under that
-- style Postbox steps aside for the visit: Blizzard's mailbox shows as it is,
-- Postbox's window does not open, and nothing of Postbox's touches MailFrame
-- or the panel layout on the way (that navigation's secure code is where
-- EllesmereUI saw a hook of its own turn into blocked actions). Decided as
-- the mailbox opens and kept until it closes: a style changed with the
-- mailbox open applies at the next open. Only an earlier visit's hide is
-- undone, once, so Blizzard's window is not left invisible. Retail has no
-- such style, and this answers false there at once.
function UI.StepsAside()
  local st = UI._state
  if st.mailboxOpen then return false end
  if st.aside then return true end
  if not ns.IsForever then return false end
  local style = C_InputInterfaceStyle
  local types = type(Enum) == "table" and Enum.InputDeviceInterfaceType or nil
  if type(style) ~= "table" or type(style.GetCurrentStyle) ~= "function"
     or type(types) ~= "table" or types.Gamepad == nil then
    return false
  end
  local ok, current = pcall(style.GetCurrentStyle)
  if not ok or current ~= types.Gamepad then return false end
  st.aside = true
  if alphaHooked and MailFrame and type(MailFrame.SetAlpha) == "function" then MailFrame:SetAlpha(1) end
  -- And its own width, should a close in combat have left it Postbox's, or
  -- docking off have kept it narrow (section 4): with no mailbox open the
  -- layout pass does only that.
  UI.ApplyWindowLayout()
  return true
end

-- Enum.PlayerInteractionType.MailInfo. The numeric value is the fallback for a
-- client that does not publish the enum; section 9 matches incoming interaction
-- events against the same constant.
local MAIL_INTERACTION = 17

local function MailInteractionType()
  local enum = type(Enum) == "table" and Enum.PlayerInteractionType or nil
  local kind = enum and enum.MailInfo
  if type(kind) == "number" then return kind end
  return MAIL_INTERACTION
end

-- Ends the mail session -- in combat and out of it -- without ever writing to
-- MailFrame. COMBAT_TAINT.md 7 fix #3.
--
-- CloseMail() ends the interaction. The interaction manager then runs Blizzard's
-- own MailFrame_Hide, which reaches exactly the HideUIPanel(MailFrame) this
-- function used to call -- but from secure execution, so the panel is released
-- from the layout without the frame being tainted. Calling HideUIPanel ourselves
-- bought nothing even out of combat: MailFrame's own OnHide handler calls
-- CloseMail(), so the old path looped straight back into this one, having
-- tainted the frame on the way past. The emote, the close sound, the bags and
-- the send-mail edit boxes are all cleared by that same Blizzard handler, so
-- none of it is lost.
local function CloseMailbox()
  if type(CloseMail) == "function" then
    CloseMail()
    return
  end

  -- The same end, one layer down, if a client ever stops exporting the global.
  local manager = C_PlayerInteractionManager
  if type(manager) == "table" and type(manager.ClearInteraction) == "function" then
    manager.ClearInteraction(MailInteractionType())
    return
  end

  -- Unreachable on any client that can open a mailbox at all, and kept only so
  -- that "close" still means close if both of the above ever vanish. This is the
  -- one branch that touches the protected frame; nothing above it may.
  if MailFrame and type(HideUIPanel) == "function" then
    HideUIPanel(MailFrame)
  end
end

-------------------------------------------------------------
-- 3. Status line
--
-- Three different things compete for one label, and they are not
-- interchangeable:
--
--   activity  transient, while a collection run is in progress ("Remaining: 4")
--   outcome   sticky, what a finished run actually did ("Incomplete: 3 left")
--   summary   what is WRONG while nothing is running, and nothing otherwise
--
-- Priority is activity > outcome > summary, and an outcome is cleared only by
-- the next run, by the mailbox closing, or by an explicit clear. That is the
-- whole fix for the defect this replaced: the inbox-update handler recomputed
-- the idle summary and wrote it straight over the label, so a run that stopped
-- with mail still in the mailbox announced it for a fraction of a second and
-- was then overwritten by an unrelated event. An outcome the player needs to
-- read now outlives every event that did not produce it.
--
-- Whichever of the three shows, the mails sent this visit follow it, and
-- stand alone on an otherwise blank line (UI.NoteSent).
--
-- The summary layer used to state "N to collect / M total", under an option.
-- The collect screen's segments now carry Collect / Done / All with those exact
-- numbers on them, so the line was restating what was already on screen a
-- centimetre below it -- and an option existed only to turn the restatement off.
-- What is left is the one thing the segments cannot say: that some of that mail
-- will not come out. A healthy idle mailbox therefore has a BLANK status line,
-- and that blank is the message.
--
-- The collect screen reports run state through the three setters below; it must
-- not reach into `frame.Status` itself. If something does anyway, the write is
-- adopted as an outcome rather than being silently clobbered on the next
-- render -- see AdoptForeignText.
-------------------------------------------------------------

local STATUS_DEFAULT_TONE = "textSecondary"

local status = {
  activity = nil, activityTone = nil,
  outcome  = nil, outcomeTone  = nil,
  -- What the outcome reports, where it is something that can stop being true
  -- by itself: "bags" for a run's "Bags full: N left", which comes down when
  -- no mail waits for room any more, "stuck" for its "Stuck: N", which comes
  -- down when no mail is stuck any more (both UI.UpdateStatusSummary). nil
  -- for an ordinary outcome.
  -- outcomeAfter is the line once it has; read only while outcomeKind is set.
  -- A line can report both: outcomeKind2 is the second, outcomeAfter2 the
  -- line once only it has stopped, outcomeAfterBoth the line once both
  -- have. Read only while outcomeKind is set (UI.TagStatusOutcome).
  outcomeKind = nil, outcomeAfter = nil,
  outcomeKind2 = nil, outcomeAfter2 = nil, outcomeAfterBoth = nil,
  -- The outcome names slots "Keep bag slots free" kept: the chat's sentence
  -- for that stop, which the words' tooltip says under the whole line, with
  -- where the setting is (UI.TagStatusKept). nil for any other outcome.
  kept = nil,
  summary  = nil,
  -- The mails sent this visit (UI.NoteSent), and what the line says of
  -- them: after whatever else it says (sentTail), or on its own
  -- (sentAlone). Made once per send; nil before the first.
  sent = 0, sentTail = nil, sentAlone = nil,
  -- The mails sent back and deleted by hand this visit (UI.NoteMarked).
  returned = 0, deleted = 0,
  rendered = "",             -- what we last put on the label
  full = "",                  -- the whole line it stands for (section 3a: rendered can say less)
}

local function StatusLabel()
  local frame = UI._frame
  return frame and frame.Status or nil
end

-- The label no longer holds what we last rendered, so somebody wrote it
-- directly. Take that text over as an outcome instead of erasing it on the next
-- render: an unexplained blank status is worse than a status we did not author.
-- A live activity is authoritative, so a foreign write during a run is only
-- re-synced, not adopted.
local function AdoptForeignText()
  local label = StatusLabel()
  if not label or type(label.GetText) ~= "function" then return end

  local shown = label:GetText() or ""
  if shown == status.rendered then return end

  status.rendered = shown
  if status.activity then return end

  status.outcome = (shown ~= "" and shown) or nil
  status.outcomeTone = nil
  status.outcomeKind = nil
  status.kept = nil
end

-------------------------------------------------------------
-- 3a. The line at the width it has
--
-- The line has what the title bar leaves between the title and the close
-- button: what the window's width (520 to 750), the face and its size, and
-- the locale make of it. It shows its whole text whenever that fits -- the
-- normal case, exactly as before. When it does not, it gives way a whole
-- piece at a time, each candidate measured on the label itself, in the face
-- it is drawn in, and never cut inside a part:
--
--   0. A note with a part after it goes whole, first. A note is a part the
--      line names as one (UI.SetStatusNote): what a run left for who sent
--      it, "Not taken: 3", said before what went wrong. The
--      line is then what it was before there were notes ("Collected: 19 —
--      Stuck: 1") and gives way from there as below. A note the line ends
--      on is a part like any other: it is what stayed behind.
--   1. The numbers stay longest. A part that says "word: N more" says
--      "word: N" -- "Kept free: 6 slots" is "Kept free: 6", "Bags full: 4
--      left" is "Bags full: 4" -- every such part at once. A part whose
--      number does not follow its word (Spanish "quedan 3") keeps its text.
--   2. Still too long: whole parts go -- what was sent, the line's tail,
--      first, then from the line's start -- each time the rest whole, then
--      as in 1, so what it ends on, what stayed behind and how many, is
--      what stays: "Collected: 11 — Kept free: 6", "Stuck: 2 — Bags full:
--      4 left", "Bags full: 4". The last part alone, wider still: its word
--      ("Cut short: the mailbox closed" is "Cut short").
--   3. One part left, of more than one sentence, with no word: its first
--      sentence, as Test mail's "Sample mail. None of it can be collected."
--      gives way to "Sample mail." (". ", or the CJK full stop).
--   4. One part left with no word to keep and wider than the room: the
--      client cuts it at its end, as before. Measured in seven locales, the
--      one that could be was "Stopped to keep N bag slots free", near the
--      narrowest width in French and German; it is "Kept free: N slots"
--      now, whose word stays (f54 B01, 11-23).
--
-- The parts are the line's own, joined by " — " (a run's outcome) and
-- " · " (what was sent); a part's colour is kept on its word. The tooltip
-- says the whole line whenever the label says less (section 3's hover).
--
-- Nothing here runs per frame: the line is fitted when it is written, when
-- its room changes (the window resized: the hover frame over the label
-- hears its size) and when the face moves (UI.RefreshCollectTabCounts, which
-- both skins call after one). The shorter candidates are made only for a
-- line that does not fit, once per line; each one's width is kept for the
-- face it was measured in, so a resize measures nothing again.
-------------------------------------------------------------
local StatusFit = {
  text = nil,        -- the line the candidates are of
  n = 0,             -- how many candidates are made (1: only the line itself)
  built = false,     -- whether the shorter ones are made
  cands = {},        -- the candidates, longest first
  widths = {},       -- each one's measured width, in the face below
  path = false, size = false, flags = false, shadow = false,
  -- The line in parts, the join before each, each part's word and number
  -- form (rule 1), and the parts
  -- as a candidate has them: m of each, kept from the last line built.
  parts = {}, seps = {}, words = {}, nums = {}, cur = {}, buf = {}, m = 0,
  -- The part that is a note (rule 0), as written into the line, or nil.
  note = nil,
}

do
  local SF = StatusFit
  local JOIN, DOT = " \226\128\148 ", " \194\183 "
  local COLON, WIDE_COLON = ": ", "\239\188\154"
  -- The CJK full stop, which ends a sentence with no space after it.
  local FULL_STOP = "\227\128\130"

  -- "word: what" (or the CJK "word：what") -> the part with only its word,
  -- in the part's colour; nil for a part with no word to keep, or nothing
  -- after it to drop.
  local function Word(part)
    local at, len = part:find(COLON, 1, true), #COLON
    local wide = part:find(WIDE_COLON, 1, true)
    if wide and (not at or wide < at) then at, len = wide, #WIDE_COLON end
    if not at then return nil end
    local rest = part:sub(at + len):gsub("|r", "")
    if rest:find("^%s*$") then return nil end
    local head = part:sub(1, at - 1):match("^(.-)%s*$")
    local open = head:match("^|c%x%x%x%x%x%x%x%x") or ""
    if head:sub(#open + 1) == "" then return nil end
    if open ~= "" and part:sub(-2) == "|r" then head = head .. "|r" end
    return head
  end

  -- "word: N more" (or "word：N more") -> "word: N", in the part's colour;
  -- nil where no number follows the word, or nothing follows the number.
  local function Number(part)
    if not Word(part) then return nil end
    local at, len = part:find(COLON, 1, true), #COLON
    local wide = part:find(WIDE_COLON, 1, true)
    if wide and (not at or wide < at) then at, len = wide, #WIDE_COLON end
    local _, to = part:find("^ *%d+%+?", at + len)
    if not to then return nil end
    local rest = (part:sub(to + 1):gsub("|r", ""))
    if not rest:find("^%s+%S") then return nil end
    local head = part:sub(1, to)
    if head:find("^|c%x%x%x%x%x%x%x%x") and part:sub(-2) == "|r" then head = head .. "|r" end
    return head
  end

  -- The parts `first`..`last` as they stand now, with their joins.
  local function Join(first, last)
    local buf, n = SF.buf, 0
    for i = first, last do
      if i > first then
        n = n + 1
        buf[n] = SF.seps[i]
      end
      n = n + 1
      buf[n] = SF.cur[i]
    end
    local s = table.concat(buf, "", 1, n)
    for i = n, 1, -1 do buf[i] = nil end
    return s
  end

  local function Add(s)
    if s ~= SF.cands[SF.n] then
      SF.n = SF.n + 1
      SF.cands[SF.n] = s
    end
  end

  -- The parts `first`..`last` whole, then each in its number form (rule 1).
  local function Forms(first, last)
    for i = first, last do SF.cur[i] = SF.parts[i] end
    Add(Join(first, last))
    for i = first, last do SF.cur[i] = SF.nums[i] or SF.parts[i] end
    Add(Join(first, last))
  end

  -- The shorter candidates of SF.text, in the order the line gives way.
  local function Build()
    SF.built = true
    local text, parts, seps = SF.text, SF.parts, SF.seps
    -- 0. The note, where it is a whole part with another after it: the
    -- line without it, and the rest is made from that.
    local note = SF.note
    if note then
      local at, to = text:find(note, 1, true)
      if at and text:sub(to + 1, to + #JOIN) == JOIN
          and (at == 1 or (at > #JOIN and text:sub(at - #JOIN, at - 1) == JOIN)) then
        text = text:sub(1, at - 1) .. text:sub(to + #JOIN + 1)
        Add(text)
      end
    end
    local count, pos = 0, 1
    while true do
      local j = text:find(JOIN, pos, true)
      local d = text:find(DOT, pos, true)
      local at, sep = j, JOIN
      if d and (not j or d < j) then at, sep = d, DOT end
      count = count + 1
      parts[count] = text:sub(pos, (at or 0) - 1)
      if not at then break end
      seps[count + 1] = sep
      pos = at + #sep
    end
    for i = 1, count do
      SF.words[i] = Word(parts[i])
      SF.nums[i] = Number(parts[i])
    end
    -- 1. Every part's number form.
    Forms(1, count)
    -- 2. Whole parts: the sent tail, then from the start, each time the
    -- rest whole and then in its number forms.
    local first, last = 1, count
    if count > 1 and seps[count] == DOT then
      last = count - 1
      Forms(first, last)
    end
    while first < last do
      first = first + 1
      Forms(first, last)
    end
    -- The last part alone, wider than the room: its word.
    if SF.words[last] then
      Add(SF.words[last])
    else
      -- 3. The part left, where it says more than one sentence: its first
      -- (Test mail's "Test mail."), the sentence's stop kept. Plain words
      -- only: a part with a colour or a link keeps its client cut.
      local left = SF.cands[SF.n]
      if not left:find("|", 1, true) then
        local stop = left:find(". ", 1, true)
        local wide = left:find(FULL_STOP, 1, true)
        if wide and (not stop or wide < stop) then
          Add(left:sub(1, wide + #FULL_STOP - 1))
        elseif stop and stop < #left - 1 then
          Add(left:sub(1, stop))
        end
      end
    end
    for i = count + 1, SF.m do parts[i], seps[i], SF.words[i], SF.nums[i], SF.cur[i] = nil, nil, nil, nil, nil end
    SF.m = count
  end

  -- A new line: the old one's candidates and widths let go.
  local function Reset(text)
    for i = SF.n, 1, -1 do SF.cands[i], SF.widths[i] = nil, nil end
    SF.text, SF.built = text, false
    SF.n = 1
    SF.cands[1] = text
  end

  -- The width of candidate k on the label, measured once per face.
  local function Width(label, k)
    local w = SF.widths[k]
    if w then return w end
    label:SetText(SF.cands[k])
    w = tonumber((label:GetStringWidth())) or 0
    -- Nothing measured is a face still loading, not an answer: kept for
    -- nothing, asked again next time.
    if w > 0 then SF.widths[k] = w end
    return w
  end

  -- Puts `text` on `label` as much of it as fits in `room` (0: not known
  -- yet, and the whole text goes on); -> what it shows.
  function SF.Fit(label, text, room)
    text = text or ""
    if text ~= SF.text then Reset(text) end
    -- The face the widths were measured in: another one, and every width
    -- is measured again, the label first laid out afresh (an object
    -- changed in place under it is not news to the client by itself). Its
    -- drop shadow is part of it: the shadow takes a unit of room past the
    -- words, and Text outline moves it alone.
    local path, size, flags = label:GetFont()
    local shadow = label.GetShadowOffset and label:GetShadowOffset() or 0
    if path ~= SF.path or size ~= SF.size or flags ~= SF.flags or shadow ~= SF.shadow then
      SF.path, SF.size, SF.flags, SF.shadow = path, size, flags, shadow
      for i = SF.n, 1, -1 do SF.widths[i] = nil end
      label:SetText("")
      label:GetStringWidth()
    end
    local pick = 1
    room = tonumber(room) or 0
    if text ~= "" and room > 0 then
      local w = Width(label, 1)
      if w > room then
        if not SF.built then Build() end
        for k = 2, SF.n do
          pick = k
          if Width(label, k) <= room then break end
        end
      end
    end
    local shown = SF.cands[pick] or text
    if label:GetText() ~= shown then label:SetText(shown) end
    return shown
  end

  -- The room the line has: the width its anchors give it, read off the
  -- hover frame laid over it (section 6), whose size is also what calls
  -- for a fit when it changes.
  function SF.Room()
    local frame = UI._frame
    local hover = frame and frame.StatusHover
    return hover and tonumber((hover:GetWidth())) or 0
  end
end

local function RenderStatus()
  local label = StatusLabel()
  if not label then return end

  local text, tone
  if UI._state.preview then
    -- The preview window (section 5c) has no mailbox to report on: it says
    -- what it shows instead, its name first, so the name is what a narrow
    -- line keeps (StatusFit's first sentence).
    text, tone = L("TEST_MAIL_STATUS_AWAY"), "warning"
  elseif UI.IsTestMail() then
    -- Test mail at a mailbox (section 5c): nothing is collected while it is
    -- on, so there is nothing else to report, and the line says why.
    text, tone = L("TEST_MAIL_STATUS"), "warning"
  else
    if status.activity then
      text, tone = status.activity, status.activityTone
    elseif status.outcome then
      text, tone = status.outcome, status.outcomeTone
    else
      text, tone = status.summary or "", nil
    end
    -- What was sent this visit stays on the line whatever else comes and
    -- goes on it: after it, or alone.
    if status.sentTail then
      if text == "" then text = status.sentAlone else text = text .. status.sentTail end
    end
  end

  -- As much of it as fits (section 3a); the whole line is kept for the
  -- tooltip and for the next fit.
  status.full = text
  status.rendered = StatusFit.Fit(label, text, StatusFit.Room())

  local theme = ns.Theme
  if theme and theme.SetColor then
    theme.SetColor(label, tone or STATUS_DEFAULT_TONE)
  end
end

-- The line fitted again to the room it has now: the window was resized, or
-- the face moved. Not over a line someone else wrote since (AdoptForeignText
-- takes that over at the next write).
function UI.RefitStatus()
  local label = StatusLabel()
  if not label or status.full == "" then return end
  if (label:GetText() or "") ~= status.rendered then return end
  status.rendered = StatusFit.Fit(label, status.full, StatusFit.Room())
end

-- What a run is doing right now. `tone` is an optional palette token. Passing
-- nil ends the activity without asserting an outcome.
function UI.SetStatusActivity(text, tone)
  AdoptForeignText()
  if type(text) == "string" and text ~= "" then
    status.activity, status.activityTone = text, tone
    -- A new run supersedes the previous run's verdict, and the line held
    -- under it goes with it (3b).
    status.outcome, status.outcomeTone, status.outcomeKind = nil, nil, nil
    status.kept = nil
    UI.RunLineDrop()
  else
    status.activity, status.activityTone = nil, nil
  end
  RenderStatus()
end

-- What a run ended up doing. Sticky: nothing but another run, an explicit
-- clear, or the mailbox closing takes it off the label.
function UI.SetStatusOutcome(text, tone)
  AdoptForeignText()
  -- An outcome is a report on the activity it replaces, so the activity ends.
  status.activity, status.activityTone = nil, nil
  status.outcomeKind, status.kept = nil, nil
  if type(text) == "string" and text ~= "" then
    status.outcome, status.outcomeTone = text, tone
  else
    status.outcome, status.outcomeTone = nil, nil
  end
  -- Another outcome's words: a line held under the last one goes (3b). A
  -- run's own outcome is written first and its line held after it.
  UI.RunLineDrop()
  RenderStatus()
end

-- Says what the outcome just set reports, where it can stop being true by
-- itself ("bags": see status.outcomeKind), and what the line reads once it
-- has (`after`: the same outcome without that part, or nil for nothing).
-- A line reporting two such things names the second as well: `kind2`, the
-- line without its part (`after2`), and the line without either (`both`).
-- Each part then comes down by itself, in whichever order. Called right
-- after SetStatusOutcome; a later outcome, activity or clear forgets it.
function UI.TagStatusOutcome(kind, after, kind2, after2, both)
  if not status.outcome then return end
  status.outcomeKind, status.outcomeAfter = kind, after
  status.outcomeKind2, status.outcomeAfter2, status.outcomeAfterBoth = kind2, after2, both
end

-- The outcome just set names slots "Keep bag slots free" kept ("Kept free: 6
-- slots"): `said` is the sentence the chat printed for that stop ("9 mails
-- are still in your mailbox: ..."), which the words' tooltip says under the
-- whole line, with where the setting is (section 3's hover). Called right
-- after SetStatusOutcome; a later outcome, activity or clear forgets it.
function UI.TagStatusKept(said)
  if not status.outcome or type(said) ~= "string" or said == "" then return end
  status.kept = said
end

-- The outcome about to be written holds a note (section 3a, rule 0): `text`
-- is that part as it is written into the line, nil for none. Only a change
-- is acted on: the line's shorter forms are then made again when next
-- wanted. A run with nothing to note leaves everything as it was.
function UI.SetStatusNote(text)
  if type(text) ~= "string" or text == "" then text = nil end
  if StatusFit.note == text then return end
  StatusFit.note, StatusFit.text = text, nil
end

-- One part of the outcome says something else now, or is no longer so:
-- `old`, the part exactly as it was written into the line, becomes `new`,
-- or with nil goes with its dash. In the line and in what the line reads
-- once a tagged part has come down (above), so the two never disagree. For
-- a part that follows the inbox without being a state of its own: a run's
-- "Not taken: 3", counted down as the player takes them
-- (CollectTab's RV.OthersFollow). An outcome that does not hold the part is
-- left as it is, and the answer is false.
do
  local JOIN = " \226\128\148 "
  local function Swap(text, old, new)
    if type(text) ~= "string" then return text end
    local at, to = text:find(old, 1, true)
    if not at then return text end
    if new then return text:sub(1, at - 1) .. new .. text:sub(to + 1) end
    -- With the dash after it, or the one before it where it ends the line.
    if text:sub(to + 1, to + #JOIN) == JOIN then
      to = to + #JOIN
    elseif at > #JOIN and text:sub(at - #JOIN, at - 1) == JOIN then
      at = at - #JOIN
    end
    text = text:sub(1, at - 1) .. text:sub(to + 1)
    return text ~= "" and text or nil
  end
  function UI.SwapStatusPart(old, new)
    if type(old) ~= "string" or old == "" or not status.outcome then return false end
    if not status.outcome:find(old, 1, true) then return false end
    -- The note, where this part is it, is the part as it now reads.
    if StatusFit.note == old then StatusFit.note = new end
    status.outcome = Swap(status.outcome, old, new)
    status.outcomeAfter = Swap(status.outcomeAfter, old, new)
    status.outcomeAfter2 = Swap(status.outcomeAfter2, old, new)
    status.outcomeAfterBoth = Swap(status.outcomeAfterBoth, old, new)
    if not status.outcome then
      status.outcomeTone, status.outcomeKind = nil, nil
      status.outcomeKind2, status.kept = nil, nil
      UI.RunLineDrop()
    end
    RenderStatus()
    return true
  end
end

-- What the outcome reports as `kind` is no longer so: its part comes down,
-- and a part the line still reports stays, tagged as before.
local function OutcomePartDown(kind)
  if status.outcomeKind == nil then return end
  if status.outcomeKind == kind then
    status.outcome = status.outcomeAfter
    status.outcomeKind, status.outcomeAfter = status.outcomeKind2, status.outcomeAfterBoth
  elseif status.outcomeKind2 == kind then
    status.outcome, status.outcomeAfter = status.outcomeAfter2, status.outcomeAfterBoth
  else
    return
  end
  status.outcomeTone = nil
  status.outcomeKind2, status.outcomeAfter2, status.outcomeAfterBoth = nil, nil, nil
end

-- Blizzard's own dialog asks about something of Postbox's: gold from a
-- stranger in a take (Core/MailService.lua, "Gold from a stranger") or a
-- send to one (Core/SendTab.lua, 8c). It opens in the middle of the screen
-- at the DIALOG layer, where the window lives too and comes to the front
-- when clicked: while it asks, the window sits one layer below it, so it
-- can never cover the question. The window goes back only once neither
-- question stands, whichever ended first, so each caller just says its own
-- question is over. Postbox's own frame only; set, never read
-- (GetFrameStrata can answer a secret value on Forever).
function UI.YieldToDialog(yield)
  local frame = UI._frame
  if not frame then return end
  if not yield then
    local Mail, ST = ns.MailService, ns.SendTab
    if (Mail and type(Mail.StrangerAsking) == "function" and Mail.StrangerAsking())
       or (ST and type(ST.AnyAsking) == "function" and ST.AnyAsking()) then
      return
    end
  end
  frame:SetFrameStrata(yield and "HIGH" or "DIALOG")
end

-- The mailbox opening or closing: the visit's line starts again, what was
-- sent in it included.
function UI.ClearStatus()
  status.activity, status.activityTone = nil, nil
  status.outcome, status.outcomeTone, status.outcomeKind = nil, nil, nil
  status.kept = nil
  status.sent, status.sentTail, status.sentAlone = 0, nil, nil
  status.returned, status.deleted = 0, 0
  -- The run's line too, at once, whatever it was doing (3b).
  UI.RunLineDrop(true)
  RenderStatus()
end

-- The server took a mail Postbox sent (Core/SendTab.lua, on its
-- MAIL_SEND_SUCCESS): one per mail, so a press that posts three counts
-- three as each arrives. The line says so for the rest of the visit, after
-- what it says of the run ("Collected: 20 · Sent: 1"), or alone ("Sent:
-- 2"). In the positive tone Collected wears: a mail gone where it was
-- meant to is the same kind of fact as one taken. The middle dot carries
-- no colour, as the em dash inside a run's outcome carries none.
function UI.NoteSent()
  AdoptForeignText()
  status.sent = status.sent + 1
  local said = LF("STATUS_SENT", status.sent)
  local theme = ns.Theme
  if theme and theme.Colorize then said = theme.Colorize("positive", said, "strip") end
  status.sentAlone, status.sentTail = said, " \194\183 " .. said
  RenderStatus()
end

-- Mail sent back or deleted by hand at a mailbox (CollectTab's RV.Returned
-- and RV.Deleted: a row's Return and Delete with Alt, the reading view's
-- Return and its Delete of finished mail; BagView's "Return these mails"
-- adds its whole sweep): counted for the visit and said as the outcome,
-- "Returned: 3 · Deleted: 2", each part only where it is not 0 ("Returned:
-- 0" where both are, as the bag's sweep has always said an empty one). The
-- counts start again where every outcome does: a run starting
-- (UI.TallyReset, from CollectTab's BeginRun) and the mailbox opening or
-- closing (UI.ClearStatus). `quiet`: counted, the line left as it is (a
-- sweep that stopped says so itself); and while a collect run goes, its
-- line stays and the count waits under it. Two numbers on the status table; one string
-- built per answer.
function UI.NoteMarked(returned, deleted, quiet)
  local r = status.returned + (tonumber(returned) or 0)
  local d = status.deleted + (tonumber(deleted) or 0)
  status.returned, status.deleted = r, d
  if quiet then return end
  local collect = ns.CollectTab
  if collect and type(collect.IsRunning) == "function" and collect.IsRunning() then return end
  local text
  if r > 0 or d == 0 then text = LF("STATUS_RETURNED_N", r) end
  if d > 0 then
    local said = LF("STATUS_DELETED_N", d)
    text = text and (text .. " \194\183 " .. said) or said
  end
  UI.SetStatusOutcome(text)
end

-- A run starts: the visit's count of mail sent back or deleted by hand
-- starts again, as the run's activity takes the outcome off the line.
function UI.TallyReset()
  status.returned, status.deleted = 0, 0
end

-- The domain's bags-full state (Core/MailService.lua, "Bags full") was set,
-- or has cleared because the bags have room. The buttons count again -- the
-- mails with items leave their counts while it holds and return when it
-- clears -- and the status line follows (UI.UpdateStatusSummary): a run's
-- "Bags full: N left" comes down with the state, since what it said is no
-- longer so, and the rest of the outcome stays ("Collected: 41").
function UI.OnBagsFullChanged()
  local collect = ns.CollectTab
  if collect and type(collect.RequestRefresh) == "function" then collect.RequestRefresh(CollectPanel()) end
  UI.UpdateStatusSummary()
end

-- Recomputes the idle line and repaints. Safe to call from anywhere at any time:
-- it only ever touches the lowest-priority layer, so it cannot overwrite a run's
-- activity or its outcome -- but for taking down a part of the outcome that is
-- no longer so (below).
--
-- Says two things, each only when it is true: the bags are full and mail with
-- items is waiting for room ("Bags full: 6 left"), and some mail in this inbox
-- will not come out ("Stuck: 2"). A mail the server refused this visit still
-- counts as to-collect on the segment above, and trying again will not empty
-- it until whatever the game objected to is dealt with -- which is precisely
-- the fact a count cannot carry. Both count mails, one per inbox index.
-- Everything healthy renders as nothing at all.
--
-- No extra event traffic: this rides the same MAIL_INBOX_UPDATE the counts
-- already follow, and the domain answers 0 without touching the inbox whenever
-- nothing has been refused and the bags are not full.
function UI.UpdateStatusSummary()
  AdoptForeignText()

  status.summary = nil
  local mail = ns.MailService
  local stuck = (mail and type(mail.StuckCount) == "function" and mail.StuckCount()) or 0
  local waiting = (mail and type(mail.BagsFull) == "function" and mail.BagsFull()
    and type(mail.BagsWaiting) == "function" and mail.BagsWaiting()) or 0
  -- A run's outcome names the stuck mail and the mail waiting for room only
  -- while there is some (status.outcomeKind): however the last of it came
  -- free -- the bags have room, the character holds fewer of what was
  -- refused, a click took it, its mail went -- that part of the line comes
  -- down here, and the rest of it stays.
  if stuck == 0 then OutcomePartDown("stuck") end
  if waiting == 0 then OutcomePartDown("bags") end
  -- Every part that could come down by itself has: a line held for them
  -- goes with them (3b). One comparison when none is held.
  if status.outcomeKind == nil then UI.RunLinePartsDown() end
  -- Inline escapes rather than a tone: RenderStatus paints the whole label
  -- one colour from the layer that won, and this layer has no tone of its own
  -- to pass. Colouring the text itself keeps the warning with the warning.
  local theme = ns.Theme
  local colorize = theme and theme.Colorize
  -- First, an open whose list the game has not sent (InboxAsk, state.late):
  -- the line says so, in its own gray while Postbox asks again ("No list
  -- yet: about 197 more", the gap Mail Memory expects, or "asking again"),
  -- in the warning tone once that ask has brought nothing too. It stands
  -- alone: the bags and stuck parts below would count a list that is not
  -- the box. The visit's first update takes it down (inboxSeen). One
  -- comparison on every other visit.
  local state = UI._state
  local late = state.late ~= nil and state.mailboxOpen and not state.inboxSeen and state.late or nil
  if late == "failed" then
    local text = L("STATUS_LIST_OLD")
    if colorize then text = colorize("warning", text, "strip") end
    status.summary = text
  elseif late then
    status.summary = state.lateGap and LF("STATUS_LIST_GAP", state.lateGap) or L("STATUS_LIST_ASKING")
  end
  if waiting > 0 and not late then
    local text = LF("STATUS_BAGS_FULL", waiting)
    if colorize then text = colorize("warning", text, "strip") end
    status.summary = text
  end
  if stuck > 0 and not late then
    local text = LF("STATUS_STUCK", stuck)
    -- In the accent while it is filtering the inbox: a pressed control, not
    -- a warning, for as long as the list shows only these.
    local panel = CollectPanel()
    local filtering = ns.CollectTab and ns.CollectTab.StuckFilterOn and ns.CollectTab.StuckFilterOn(panel)
    if colorize then text = colorize(filtering and "accent" or "warning", text, "strip") end
    -- After the bags, em dash between: the bags line is the one a player acts
    -- on first, and it clears by itself.
    status.summary = status.summary and (status.summary .. " \226\128\148 " .. text) or text
  end
  -- The count is a control only while there is one to click; otherwise the
  -- title bar drags from under it like anywhere else.
  local frame = UI._frame
  local hover = frame and frame.StatusHover
  if hover and hover.SetMouseClickEnabled then hover:SetMouseClickEnabled(stuck > 0 and not late and not UI._state.preview) end

  -- The saved record renders NOTHING of its own. Its stuck fingerprints were
  -- seeded into the live registry at mail open, so anything that still
  -- matters is already the "Stuck: N" line above, with its triangles and its
  -- tooltip -- one presentation for one situation, whether the run was this
  -- session or last. A separate "Last visit: N could not be taken" sentence
  -- fired precisely when the seeded fingerprints matched nothing, which
  -- almost always means the problem resolved itself -- stale numbers shown
  -- at the one moment they stopped being true. The record's remaining jobs
  -- are the revival payload and the /postbox debug report; housekeeping
  -- below erases it once the inbox is VERIFIABLY empty.
  if not status.summary then
    local collect = ns.CollectTab
    local record = collect and type(collect.GetLastRunRecord) == "function"
      and collect.GetLastRunRecord()
    if record then
      local numItems = (type(GetInboxNumItems) == "function" and GetInboxNumItems()) or 0
      -- "Empty" is only believable after a real MAIL_INBOX_UPDATE this
      -- visit: before the first update the client's inbox cache reads 0
      -- while a request for it is out (and the game's last list when none
      -- went out; documented at MailService's registry and CollectTab's run
      -- start), and erasing on that cold read would delete the record
      -- before its fingerprints had a chance to revive anything.
      if numItems == 0 and UI._state.inboxSeen
        and type(collect.ClearLastRunRecord) == "function" then
        collect.ClearLastRunRecord()
      end
    end
  end

  RenderStatus()
end

-------------------------------------------------------------
-- 3b. The run's line
--
-- While a run with more than one thing to take collects, a thin line on the
-- seam under the title bar fills from the left by the items and gold the
-- run has taken out of all it queued to take, read from the mails' headers
-- as it begins:
-- each stack one step, a mail's gold one, a mail it passes without taking
-- all of it its whole share (CollectTab, Run.Shares and Run.Took), so a
-- mail of many stacks moves the line with each one and the line is never
-- ahead of the run and never a guess. The words beside it still count
-- mails ("Remaining: N"). A take of one whole mail that is no run -- a
-- click on its row, the reading view's Take all, a C.O.D. mail's tile in
-- the one bag -- draws it as a run of that one mail would, by the same
-- count and ending by the same rule (CollectTab, RV.OneLineBegin; his note
-- of 12-05). A take of one thing does not, a run's or a tile's: one stack
-- or one mail's gold alone (one comparison, at its start). One mail of
-- twelve stacks draws it (his note on f98).
-- A press of Send that posts two mails or more draws it too (SendTab's
-- ST.LineBegin, his f89 F05 answer), by the mails the server has taken; one
-- run's line at a time (RunLineBegin's `who`).
--
-- Its look is the window's: two units in the accent with a small light on
-- its leading edge in the Postbox style, EllesmereUI and ElvUI (the accent
-- is the host's there), one unit of the game's gold with the cast bar's
-- spark in the game's own look. Where it lies is the skin's to say
-- (Skin.RunLinePlace: the seam under its title strip, inside its edge); 25
-- under the top and one in where a skin says nothing.
--
-- How it moves. The game answers each take in its own time, so the steps
-- come unevenly, and slowly at a busy hour or on a slow machine. The shown
-- fraction follows the true one as a critically damped spring. It never
-- passes it: from rest, and with a target that only rises, such a follower
-- cannot overshoot (its speed is also capped at what keeps that so when its
-- rate changes). Its speed carries over from one step to the next, so at a
-- steady pace the line glides on through each step rather than stopping at
-- it; and its rate comes from the pace measured so far, each step settling
-- in about the time a step has been taking, never quicker than a quarter of
-- a second nor slower than one: a slow take is a slower glide. At a steady
-- pace it trails the truth by about half a step. All mail's line is softer
-- (RL.Rate, his pick on f98): 1.6 over the pace where Send's is 4, trailing
-- by one and a half to two takes, sliding on into a slow answer.
--
-- How it ends. A run that took all it queued: the line reaches the end,
-- glows along its length for a moment, softly, and fades out, slowing as it
-- goes (1.35 s; f64 E01). A run stopped
-- short with nothing to say: it fades where it stands (0.1 s, then half a
-- second). A run whose words name something (bags full, slots kept free,
-- stuck mail, incomplete, the mailbox closed): it takes the colour those
-- words wear where it stopped -- its own where they wear none, as "Kept
-- free: 6 slots" does; the game's red in the game's look where they wear a
-- tone -- holds it a beat (1.5 s) and fades with the same half second (f54
-- A01, 11-23). The words stay (section 3); only the line goes. It goes
-- sooner with its words, if they go first (another run or outcome, the
-- parts that come down by themselves, UI.UpdateStatusSummary), and at once
-- with the mailbox.
--
-- Cost. One frame of six textures, made at the first run that draws it. Its
-- OnUpdate is set only while it moves -- a step gliding in, the glow, a fade
-- -- and taken off when that settles, as the fan's plate's is; a frame of it
-- is one exp() and a width. The beat is no motion: the held line is still,
-- with no OnUpdate, and one C_Timer.After on a shared function ends it,
-- told apart from an older one by the time it is due rather than by a
-- closure (as the fan's dwell is). Nothing runs once a step has arrived,
-- between runs or away from a mailbox, and nothing is made per mail or per
-- frame.
-------------------------------------------------------------
do
  local MEDIA = "Interface\\AddOns\\Postbox\\Media\\"
  local WHITE, LIGHT = MEDIA .. "white8x8.tga", MEDIA .. "minimap-glow.tga"
  local SPARK = "ui-castingbar-pip"
  local exp, min, max = math.exp, math.min, math.max
  -- How long a held line holds its colour, still, and how long it then
  -- takes to fade: the plain stop's half second.
  local BEAT, FADE = 1.5, 0.5

  local RL = {
    frame = nil,
    -- nil: not shown. "run": following a run. "whole": the run took all it
    -- queued: on to the end, the glow, the fade. "fade": stopped with
    -- nothing to say: fades where it stands. "hold": settling where it
    -- stopped into the held colour; "held": settled, still, no OnUpdate,
    -- for the beat. "leave": a held line going.
    phase = nil,
    -- The fraction shown, its speed (fractions a second), the true one; the
    -- steps done and queued it is of.
    s = 0, v = 0, target = 0, done = 0, total = 0,
    w = 0,              -- the track's width, in units
    k = 16,             -- the spring's rate (1/s): 4 over the settling time
    pace = 0, at = 0,   -- seconds a step, smoothed; when the last step came
    -- Seconds since it came in, since its phase began, and since it arrived
    -- where that phase takes it.
    born = 0, t = 0, e = 0,
    warn = 0,           -- how far into the held colour
    lasting = false,    -- held for words that never come down by themselves
    due = 0,            -- when a held line's beat is over (GetTime)
    from = 1,           -- the alpha a leaving line starts from
    moving = false,     -- its OnUpdate is set
    on = nil, alpha = -1, rw = -1,
    thread = false,     -- the game's look
    -- The line's colour, its lit tone, and the held colour.
    r = 1, g = 1, b = 1, br = 1, bg = 1, bb = 1, hr = 1, hg = 1, hb = 1,
  }
  -- For /postbox debug and the harness: read, never written from outside.
  UI._runLine = RL

  local function Mix(a, b, t) return a + (b - a) * t end

  local function Tex(f, layer, sub, add)
    local t = f:CreateTexture(nil, layer, nil, sub)
    t:SetTexture(WHITE)
    if add then t:SetBlendMode("ADD") end
    return t
  end

  -- The frame and its textures, once: the fill from the left, a unit of
  -- shade under what is filled (it reads over any backdrop at any window
  -- opacity), the lit ramp on the fill's last units, the head's light or
  -- spark on its leading edge, and the glow above and below the whole track.
  function RL.Make(window)
    local f = CreateFrame("Frame", nil, window)
    f:SetHeight(2)
    f:Hide()
    RL.frame = f
    local fill = Tex(f, "ARTWORK", 0)
    fill:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    fill:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    RL.fill = fill
    RL.shade = Tex(f, "ARTWORK", -1)
    RL.shade:SetPoint("TOPLEFT", fill, "BOTTOMLEFT", 0, 0)
    RL.shade:SetPoint("TOPRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    RL.shade:SetHeight(1)
    RL.ramp = Tex(f, "ARTWORK", 1)
    RL.ramp:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
    RL.ramp:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    RL.head = f:CreateTexture(nil, "OVERLAY")
    RL.head:SetBlendMode("ADD")
    RL.up = Tex(f, "OVERLAY", 1, true)
    RL.up:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, 0)
    RL.up:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, 0)
    RL.down = Tex(f, "OVERLAY", 1, true)
    RL.down:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, 0)
    RL.down:SetPoint("TOPRIGHT", f, "BOTTOMRIGHT", 0, 0)
    -- A gradient takes colour objects: two, made once and set in place.
    if RL.ramp.SetGradient and type(CreateColor) == "function" then
      RL.c1, RL.c2 = CreateColor(1, 1, 1, 1), CreateColor(1, 1, 1, 1)
    end
    f:SetScript("OnSizeChanged", RL.Sized)
    f:SetScript("OnHide", RL.Settle)
  end

  function RL.Arm()
    if RL.moving or not RL.frame then return end
    RL.moving = true
    RL.frame:SetScript("OnUpdate", RL.Step)
  end

  function RL.Halt()
    if not RL.moving then return end
    RL.moving = false
    RL.frame:SetScript("OnUpdate", nil)
  end

  function RL.Hide()
    RL.phase = nil
    RL.Halt()
    if RL.frame then RL.frame:Hide() end
  end

  -- A held line goes: the half-second fade from where it stands.
  function RL.Leave()
    RL.phase, RL.t, RL.e = "leave", 0, 0
    RL.from = RL.alpha > 0 and RL.alpha or 1
    RL.Arm()
  end

  -- The beat is over (C_Timer.After, one per held line). Only for the line
  -- it was set for: one dropped, taken over by a new run or held again
  -- since is no longer "held", or is held to a later time.
  function RL.Beat()
    if RL.phase ~= "held" or GetTime() < RL.due - 0.05 then return end
    RL.Leave()
  end

  -- The spring's rate from the pace: a step settles in about the time a
  -- step has been taking, bounded. All mail's line glides softer (his pick
  -- on f98, "soft"): 1.6 over the pace, the pace bounded 0.3 .. 1 s, so it
  -- trails its takes by about one and a half and keeps sliding on into a
  -- slow answer rather than stopping at each take. A press of Send's line
  -- keeps the brisker 4 over the pace, bounded 0.25 .. 1 s, and so does All
  -- mail's once its run has stopped short or is held for its words
  -- (`brisk`, UI.RunLineEnd): the line settles where it stopped, and takes
  -- its held colour, at the rate it always has.
  function RL.Rate(brisk)
    local d = RL.pace
    if RL.who == "mail" and not brisk then
      if d < 0.3 then d = 0.3 elseif d > 1 then d = 1 end
      RL.k = 1.6 / d
      return
    end
    if d < 0.25 then d = 0.25 elseif d > 1 then d = 1 end
    RL.k = 4 / d
  end

  -- One frame of the follow: the exact critically damped step toward the
  -- target, never past it. -> whether it is still on its way.
  function RL.Glide(dt)
    local x = RL.s - RL.target
    if x >= 0 then
      RL.s, RL.v = RL.target, 0
      return false
    end
    local k, v = RL.k, RL.v
    -- No faster than the rate can stop short of the target.
    if v > -k * x then v = -k * x end
    local e = exp(-k * dt)
    local c = (v + k * x) * dt
    x, v = (x + c) * e, (v - k * c) * e
    -- Arrived: within a quarter of a unit.
    if x >= 0 or -x * RL.w < 0.25 then
      RL.s, RL.v = RL.target, 0
      return false
    end
    RL.s, RL.v = RL.target + x, v
    return true
  end

  -- Width and alpha: what a frame of motion moves.
  function RL.Draw(alpha)
    if alpha ~= RL.alpha then
      RL.alpha = alpha
      RL.frame:SetAlpha(alpha)
    end
    local fw = RL.s * RL.w
    local on = fw >= 0.5
    if on ~= RL.on then
      RL.on = on
      RL.fill:SetShown(on)
      RL.shade:SetShown(on)
      RL.head:SetShown(on)
    end
    -- The lit ramp lies over the fill's last units. Opaque, the two read as
    -- one; while the line fades in or out the overlap shows through twice
    -- and reads as a brighter stub behind the head (his note of 11-23). So
    -- the ramp is drawn only at full strength and while the head is lit,
    -- which is the only time it differs from the fill at all.
    local ramp = on and not RL.thread and RL.c1 ~= nil and alpha >= 1 and RL.lit ~= false
    if ramp ~= RL.rampOn then
      RL.rampOn = ramp
      RL.ramp:SetShown(ramp)
    end
    if not on then return end
    RL.fill:SetWidth(fw)
    if not RL.thread then
      local rw = fw < 22 and fw or 22
      if rw ~= RL.rw then
        RL.rw = rw
        RL.ramp:SetWidth(rw)
      end
    end
  end

  -- Colours: the held colour as far as it has come, the glow's light over
  -- it, the head's light at `head`, the glow above and below at `flash`.
  function RL.Paint(head, flash)
    RL.lit = head > 0
    local w = RL.warn
    local r, g, b = Mix(RL.r, RL.hr, w), Mix(RL.g, RL.hg, w), Mix(RL.b, RL.hb, w)
    if flash > 0 then
      local f = (RL.thread and 0.9 or 0.85) * flash
      r, g, b = Mix(r, RL.br, f), Mix(g, RL.bg, f), Mix(b, RL.bb, f)
    end
    RL.fill:SetVertexColor(r, g, b, 1)
    RL.up:SetAlpha(flash)
    RL.down:SetAlpha(flash)
    if RL.thread then
      RL.head:SetAlpha(head)
      return
    end
    -- The light at the drawing's 0.6 (his note of 11-23: the head as the
    -- mockup has it), on a texture drawn wider than the drawing's 22 x 12
    -- (below) because it falls off faster than its soft ellipse; the ramp to
    -- nine tenths of the lit tone.
    RL.head:SetAlpha(0.6 * head)
    if RL.c1 then
      local t = 0.9 * head
      RL.c1:SetRGBA(r, g, b, 1)
      RL.c2:SetRGBA(Mix(r, RL.br, t), Mix(g, RL.bg, t), Mix(b, RL.bb, t), 1)
      RL.ramp:SetGradient("HORIZONTAL", RL.c1, RL.c2)
    end
  end

  -- The glow's two bands in the lit tone, `near` strong at the line and
  -- fading away from it: `below`, the band under the line (its top meets
  -- it), else the band over it (its bottom does).
  local function Band(tex, near, below)
    if not RL.c1 then
      tex:SetVertexColor(RL.br, RL.bg, RL.bb, near * 0.5)
      return
    end
    -- VERTICAL: the first colour is the bottom's.
    RL.c1:SetRGBA(RL.br, RL.bg, RL.bb, below and 0 or near)
    RL.c2:SetRGBA(RL.br, RL.bg, RL.bb, below and near or 0)
    tex:SetGradient("VERTICAL", RL.c1, RL.c2)
  end

  -- The OnUpdate, only while something moves.
  function RL.Step(_, elapsed)
    local dt = tonumber(elapsed) or 0
    if dt > 0.1 then dt = 0.1 end
    local gliding = RL.Glide(dt)
    RL.born, RL.t = RL.born + dt, RL.t + dt
    if not gliding then RL.e = RL.e + dt end
    local alpha = RL.born < 0.15 and RL.born / 0.15 or 1
    local ph = RL.phase
    if ph == "run" then
      RL.Draw(alpha)
      if not gliding and alpha >= 1 then RL.Halt() end
      return
    end
    local head, flash, e = 1, 0, RL.e
    if ph == "whole" then
      -- On its way to the end, lit as it ran.
      if gliding then return RL.Draw(alpha) end
      if e >= 1.35 then return RL.Hide() end
      -- There: the glow along the whole line, at 0.6 of full strength, then
      -- a soft fade. Each fall is eased, (1 - u)^2: it leaves at the speed
      -- a straight fall over half the time would, and slows to nothing
      -- (his pick on f64): the glow from 0.3 s over 0.7, the line from
      -- 0.45 s over 0.9, gone at 1.35 s.
      if e < 0.12 then
        flash = e / 0.12
      elseif e < 0.3 then
        flash = 1
      else
        local u = min(1, (e - 0.3) / 0.7)
        flash = (1 - u) * (1 - u)
      end
      flash = 0.6 * flash
      head = max(0, 1 - e / 0.12)
      if e > 0.45 then
        local u = min(1, (e - 0.45) / 0.9)
        alpha = min(alpha, (1 - u) * (1 - u))
      end
    elseif ph == "fade" then
      head = max(0, 1 - RL.t / 0.25)
      if not gliding then
        if e >= 0.6 then return RL.Hide() end
        if e > 0.1 then alpha = min(alpha, 1 - (e - 0.1) / 0.5) end
      end
    elseif ph == "hold" then
      head = max(0, 1 - RL.t / 0.25)
      if not gliding then RL.warn = min(1, e / 0.25) end
      if not gliding and RL.warn >= 1 and head <= 0 and alpha >= 1 then
        -- In its colour: still for the beat, with nothing running, and
        -- then it goes (RL.Beat).
        RL.phase, RL.due = "held", GetTime() + BEAT
        RL.Paint(0, 0)
        RL.Draw(1)
        RL.Halt()
        C_Timer.After(BEAT, RL.Beat)
        return
      end
    elseif ph == "leave" then
      if RL.t >= FADE then return RL.Hide() end
      head, alpha = 0, RL.from * (1 - RL.t / FADE)
    end
    RL.Paint(head, flash)
    RL.Draw(alpha)
  end

  -- The window resized: the track's width, and the line on it again.
  function RL.Sized(_, w)
    w = tonumber(w)
    if not w or w <= 0 then return end
    RL.w = w
    if RL.phase then RL.Draw(RL.alpha >= 0 and RL.alpha or 1) end
  end

  -- Hidden with the window: a run's line settles where it was going, with
  -- no OnUpdate left behind. A finished line's ending is over, a held one's
  -- beat included: it is gone, and the beat's timer finds nothing to end.
  function RL.Settle()
    local ph = RL.phase
    if not ph then return end
    RL.Halt()
    RL.s, RL.v = RL.target, 0
    if ph == "run" then
      RL.Draw(1)
    else
      RL.phase = nil
      RL.frame:Hide()
    end
  end

  -- A run starts on `total` steps: All mail's items and gold, a press of
  -- Send's mails. `count`, what the floor is counted in (nil: `total`), and
  -- `floor`, the fewest it draws for (nil: three). All mail gives two
  -- against its steps, so any run with more than one thing to take draws
  -- it, one mail of many stacks included (his note on f98); a press of
  -- Send gives two mails, his f89 F05 answer. `who` names
  -- the run ("send"; nil is All mail's): the line follows one run at a
  -- time, and every step and end must name it. All mail and a press of
  -- Send can overlap (the tabs switch freely while a run goes on), so
  -- while one run's line is running, a second run draws none rather than
  -- take the line over with a count that is not the first's; a line
  -- already ending is taken over.
  function UI.RunLineBegin(total, floor, who, count)
    total = tonumber(total) or 0
    if (tonumber(count) or total) < (tonumber(floor) or 3) then return end
    if RL.phase == "run" and RL.who ~= (who or "mail") then return end
    -- Progress line (Options > General > Alerts) off: no line at all.
    if not UI.GetOption("runLine") then return end
    local window = UI._frame
    if not window then return end
    RL.who = who or "mail"
    if not RL.frame then RL.Make(window) end
    local f = RL.frame
    -- Where it lies and what it wears: the skin's, else 25 down and 1 in.
    local skin = ns.Skin
    local top, inset, kind, r, g, b, hr, hg, hb
    if skin and type(skin.RunLinePlace) == "function" then
      top, inset, kind, r, g, b, hr, hg, hb = skin.RunLinePlace(window)
    end
    top, inset = tonumber(top) or 25, tonumber(inset) or 1
    local thread = kind == "thread"
    RL.thread = thread
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", window, "TOPLEFT", inset, -top)
    f:SetPoint("TOPRIGHT", window, "TOPRIGHT", -inset, -top)
    f:SetHeight(thread and 1 or 2)
    f:SetFrameLevel(window:GetFrameLevel() + 11)
    RL.w = max(0, (tonumber((window:GetWidth())) or 0) - 2 * inset)
    local head = RL.head
    head:ClearAllPoints()
    if thread then
      -- The game's gold, its spark and its light; held, the game's red.
      RL.r, RL.g, RL.b = r or 1, g or 0.82, b or 0
      RL.br, RL.bg, RL.bb = 1, 0.957, 0.69
      RL.hr, RL.hg, RL.hb = hr or 1, hg or 0.125, hb or 0.125
      local T = ns.Theme
      if T and type(T.AtlasExists) == "function" and T.AtlasExists(SPARK) and pcall(head.SetAtlas, head, SPARK) then
        head:SetTexCoord(0, 1, 0, 1)
        head:SetVertexColor(1, 1, 1, 1)
        head:SetSize(3, 9)
      else
        head:SetTexture(LIGHT)
        head:SetTexCoord(0, 1, 0, 1)
        head:SetVertexColor(RL.br, RL.bg, RL.bb, 1)
        head:SetSize(8, 6)
      end
      head:SetPoint("CENTER", RL.fill, "RIGHT", 0, 0)
      RL.shade:SetVertexColor(0, 0, 0, 0.3)
      -- The end glow as tall and as strong over the line as under it, a
      -- step softer than it was (3 at 0.25; his pick on f58).
      RL.up:SetHeight(2)
      RL.down:SetHeight(2)
      Band(RL.up, 0.15, false)
      Band(RL.down, 0.15, true)
    else
      -- The accent as a mark, and its lit tone (the open tab's caption).
      local T = ns.Theme
      if T and type(T.GetAccentTone) == "function" then
        RL.r, RL.g, RL.b = T.GetAccentTone("mark")
        RL.br, RL.bg, RL.bb = T.GetAccentTone("bright")
        -- A light palette's "bright" is its ink: there the light is the
        -- accent as picked, which its mark is darkened from.
        if type(T.IsLight) == "function" and T.IsLight() then RL.br, RL.bg, RL.bb = T.GetAccent() end
      end
      head:SetTexture(LIGHT)
      head:SetTexCoord(0, 1, 0, 1)
      head:SetVertexColor(RL.br, RL.bg, RL.bb, 1)
      head:SetSize(38, 22)
      head:SetPoint("CENTER", RL.fill, "RIGHT", -1, 0)
      RL.shade:SetVertexColor(0, 0, 0, 0.5)
      -- The end glow as tall and as strong over the line as under it, a
      -- step softer than it was (4 at 0.22, itself under the drawing's 0.34;
      -- his notes of 11-23 and his pick on f58).
      RL.up:SetHeight(3)
      RL.down:SetHeight(3)
      Band(RL.up, 0.13, false)
      Band(RL.down, 0.13, true)
    end
    RL.s, RL.v, RL.target, RL.done, RL.total = 0, 0, 0, 0, total
    RL.pace, RL.at, RL.k = 0, GetTime(), 16
    RL.born, RL.t, RL.e, RL.warn, RL.lasting = 0, 0, 0, 0, false
    RL.phase = "run"
    RL.muted = false
    RL.on, RL.alpha, RL.rw, RL.rampOn = nil, -1, -1, nil
    RL.Paint(1, 0)
    RL.Draw(0)
    f:Show()
    RL.Arm()
  end

  -- The run has done `done` of its `total` steps (CollectTab, once per take
  -- that lands, once per mail and on each list refresh: the same count
  -- twice is one comparison; SendTab, once per mail the server takes).
  -- `who` as RunLineBegin's.
  function UI.RunLineStep(done, total, who)
    if RL.phase ~= "run" or RL.who ~= (who or "mail") then return end
    done, total = tonumber(done) or 0, tonumber(total) or 0
    if total <= 0 then return end
    if done > total then done = total end
    if done == RL.done and total == RL.total then return end
    local frac = done / total
    -- The frame probe's "no Progress line" mode (Postbox.lua, "The frame
    -- probe"; Perf.lean is nil but during a probed run): the line is told
    -- where it is and not drawn, its OnUpdate off; out of the mode it is
    -- drawn again from where the run then is.
    local lean = ns.Perf and ns.Perf.lean
    if lean and lean.noline then
      if not RL.muted then
        RL.muted = true
        RL.Halt()
        RL.alpha = 0
        RL.frame:SetAlpha(0)
      end
      RL.done, RL.total, RL.target, RL.s, RL.v, RL.at = done, total, frac, frac, 0, GetTime()
      return
    end
    if RL.muted then RL.muted, RL.alpha = false, -1 end
    if done > RL.done then
      -- The pace: seconds a step since the last one, smoothed.
      local now = GetTime()
      local each = (now - RL.at) / (done - RL.done)
      RL.pace = RL.pace > 0 and (RL.pace + each) / 2 or each
      RL.at = now
      RL.Rate()
    elseif RL.s > frac then
      -- Fewer done than said before: the line is never ahead, not for a
      -- frame.
      RL.s, RL.v = frac, 0
      RL.Draw(RL.alpha >= 0 and RL.alpha or 1)
    end
    RL.done, RL.total, RL.target = done, total, frac
    RL.Arm()
  end

  -- The run ended, `done` of its `total` places passed (nil: where the line
  -- was told last). `said`: its words name something, and the line holds
  -- where it stopped for a beat, then fades: in `tone`, the palette token
  -- those words wear (the game's red in the game's look), or in its own
  -- colour where they wear none (nil: "Kept free: 6 slots", in the status
  -- line's own gray). `lasting`: those words never come down by themselves
  -- (incomplete, slots kept free, the mailbox closed), so nothing but the
  -- beat ends the line before another run or outcome. Otherwise a run that
  -- passed every place runs out to the end and glows, and one that did not
  -- fades where it stands. `who` as RunLineBegin's: another run's end is
  -- not this line's.
  function UI.RunLineEnd(done, total, said, tone, lasting, who)
    if RL.phase ~= "run" or RL.who ~= (who or "mail") then return end
    if done and total then UI.RunLineStep(done, total, who) end
    local whole = RL.total > 0 and RL.done >= RL.total
    -- All mail's softer glide is for a run under way: stopped short or held
    -- for its words, its line settles at the brisk rate (RL.Rate).
    if RL.who == "mail" and (said or not whole) and RL.pace > 0 then RL.Rate(true) end
    if said then
      if not tone then
        RL.hr, RL.hg, RL.hb = RL.r, RL.g, RL.b
      elseif not RL.thread then
        local T = ns.Theme
        if T and type(T.Ink) == "function" then
          local r, g, b = T.Ink(tone, "strip")
          RL.hr, RL.hg, RL.hb = r, g, b
        end
      end
      RL.phase, RL.lasting = "hold", lasting and true or false
    elseif whole then
      -- The last mail is in: the line goes on to the end briskly (a
      -- quicker rate still keeps it short of the end until it arrives).
      if RL.k < 16 then RL.k = 16 end
      RL.phase = "whole"
    else
      RL.phase = "fade"
    end
    RL.t, RL.e = 0, 0
    RL.Arm()
  end

  -- A held line goes before its beat is over: its words did (another run
  -- or outcome). `now`: the mailbox opened or closed, and the line goes at
  -- once whatever it was doing.
  function UI.RunLineDrop(now)
    local ph = RL.phase
    if not ph then return end
    if now then return RL.Hide() end
    if ph ~= "hold" and ph ~= "held" then return end
    RL.Leave()
  end

  -- Every part of the outcome that comes down by itself has come down: a
  -- line held for those parts goes.
  function UI.RunLinePartsDown()
    if (RL.phase == "hold" or RL.phase == "held") and not RL.lasting then UI.RunLineDrop() end
  end
end

-------------------------------------------------------------
-- 4. Position, docking and size
--
-- Grid docking (option `gridDock`, default on) puts the window where the
-- client's UI-panel layout put the invisible MailFrame, by anchoring Postbox's
-- own frame to it. That only reads MailFrame and is always safe.
--
-- Three states, and they are easy to collapse into two by accident:
--   docked        grid docking on, window sitting in the slot
--   dragged       grid docking on, user has moved it -- honour the new position
--                 for this session only, return to the slot on the next open
--   free-floating grid docking off -- hold the position
--
-- Postbox never writes the panel layout: no SetUIPanelAttribute, no
-- UpdateUIPanelPositions. The first leaves MailFrame's layout width tainted;
-- the second runs Blizzard's panel manager from addon code, which leaves the
-- manager's own state tainted for the session, and a later window shown
-- through it (the bank on WoW Forever, GitHub issue 5) is then refused a
-- protected call. The room beside the window comes from MailFrame's own
-- width instead: while docked, the invisible frame is as wide as Postbox
-- (SyncSlotWidth), and the manager, which measures a panel by its frame
-- when no width attribute is set, places the next window beside it clear of
-- Postbox the next time it lays out on its own. With docking off the same
-- width is made as narrow as a frame can be, so the game's windows open
-- where they would with no mailbox at all, bar the manager's own spacing.
-- COMBAT_TAINT.md section 4.
--
-- SIZE. The minimum height is DERIVED, never chosen: it is the shell's own
-- chrome plus whatever the tab panels say they need right now. BOTH screens
-- answer, and the floor is the taller answer:
--
--   compose  the fixed bands plus a message body at its own floor, and it moves
--            with the attachment rows (Core/SendTab.lua section 1 states the
--            invariant and owns the sum)
--   collect  the fixed furniture plus a list tall enough for five compact mail
--            rows or three standard ones -- one number covering both layouts, so
--            the compact-rows option never moves the window (Core/CollectTab.lua,
--            CT.MinPanelHeight)
--
-- The window therefore cannot be dragged -- or restored from saved variables --
-- small enough to crush the message box or reduce the mail list to a peephole,
-- which is what a hardcoded 480x400 floor allowed. The minimum also SHIPS AS THE
-- DEFAULT: the window opens at its floor, so that floor has to be comfortable.
-------------------------------------------------------------

-- The height of the window template's title-bar art. A platform constant.
local TITLE_BAR_HEIGHT = 24

-- Width's floor is a chosen number, and the default width is that minimum:
-- everything on both tabs fits it and measures itself to it. The one exception
-- is an edge case of the Mail tab's top row -- counts in the thousands beside a
-- long translation, a wide host font, another character's box with a long name
-- -- which can need more than 520 however its parts give way; for exactly as
-- long as that lasts the floor is raised to what the row needs (MinWindowWidth,
-- below). There is deliberately no minimum or default HEIGHT here: both are
-- computed below. One number on both games: 520 gives an item name about six
-- letters more than 480 did, and a status line or a totals band in the
-- game's own font its whole words.
local MIN_WIDTH, DEFAULT_WIDTH = 520, 520
-- The ceilings are taste, not structure: past this the window is bigger than the
-- content it holds.
local MAX_WIDTH, MAX_HEIGHT = 750, 600

-- Only reached if a tab module is missing entirely, in which case there is no
-- screen to protect. Every real floor comes from the panels themselves.
local FALLBACK_PANEL_HEIGHT = 300

-- TRANSIENT HEIGHT, and the reason there is a word for it.
--
-- Two things layer height on top of the size the user actually chose, and
-- NEITHER is ever persisted:
--
--   extraH  a second row of attachment slots appeared (SetAttachmentRows)
--   bodyH   the message being typed outgrew its box (SetMessageExtraHeight)
--
-- The BASE height -- what the resize grip sets, what saved variables hold, what
-- the window reopens at -- is therefore always the window's height less this
-- sum. Every reader of "the user's height" goes through here, and the
-- persistence layer subtracts exactly this before it writes, so no combination
-- of a tall message and a second attachment row can ever be saved as a size the
-- user never chose.
local function TotalExtra()
  return UI._state.extraH + UI._state.bodyH
end

-- How much taller the window may get before its bottom edge leaves the screen.
-- Negative when it is already over the edge, which is what lets the elastic
-- extension give height BACK rather than only take it.
--
-- The window and UIParent are measured in their own effective scales, so the
-- screen's bottom is converted into the window's before the subtraction: a host
-- UI that scales either one would otherwise have us clamping against a number
-- in the wrong units.
local SCREEN_EDGE_PAD = 4

local function GrowthRoom(frame)
  local top = frame:GetTop()
  if type(top) ~= "number" then return 0 end

  local scale = frame:GetEffectiveScale()
  if type(scale) ~= "number" or scale <= 0 then scale = 1 end
  local parentScale = UIParent:GetEffectiveScale()
  if type(parentScale) ~= "number" or parentScale <= 0 then parentScale = 1 end

  local bottom = ((UIParent:GetBottom() or 0) * parentScale) / scale
  return (top - (bottom + SCREEN_EDGE_PAD)) - (frame:GetHeight() or 0)
end

-- THE VERTICAL CHAIN, top to bottom. One function answers it, so the two places
-- that care -- the height floor and the anchors themselves -- cannot disagree,
-- and so the whole of it can be read in one place:
--
--   frame top
--     TITLE_BAR_HEIGHT   24, the template's title-bar art
--     titleGap           = inset, the same margin the window gives up on every
--                         other side. Previously this was zero: the bar was
--                         anchored straight to the bottom of the title art, so
--                         two 28px tabs sat hard against the window's own
--                         caption with nothing between them, which is what made
--                         them look crushed rather than placed. (The bar's
--                         HORIZONTAL margin is wider -- see ContentInset.)
--   tab bar              = tabHeight (28)
--     tabGap             = snug (6), deliberately one step BELOW the general
--                         sibling gap and below titleGap. A tab and the panel
--                         it opens are one thing; the asymmetry is what says
--                         so. Grouping by proximity only works if the gaps
--                         actually differ.
--   content
--     inset              the bottom margin, as on the other three sides
--
-- The fallbacks are the live metrics, not older ones: a missing theme must
-- degrade to the same layout rather than to a subtly different one.
--
-- Returns inset, titleGap, tabHeight, tabGap.
local function ChromeChain()
  local metrics = (ns.Theme and ns.Theme.Metrics) or {}
  local space   = metrics.space or {}
  local inset   = tonumber(metrics.inset) or 10
  return inset,
         inset,
         tonumber(metrics.tabHeight) or 28,
         tonumber(space.snug) or 6
end

-- THE HORIZONTAL INSET OF THE CONTENT COLUMN, measured from the window's edge.
--
-- Two margins, not one, and that is the whole point: the shell gives up `inset`
-- to frame.Content, and each tab panel then gives up its own Theme.Metrics.inset
-- to its first control -- the collect screen's Mail/Read segments, the compose
-- screen's recipient caption. So everything a player actually reads starts one
-- inset further in than the window edge suggests.
--
-- The tab bar is anchored here rather than at the window's own inset, so the two
-- big tab buttons line up with the column they open instead of overhanging it by
-- a margin on each side. Derived from the one token both halves read, so moving
-- the panel margin moves the tabs with it.
local function ContentInset()
  local shellInset = ChromeChain()
  local metrics = (ns.Theme and ns.Theme.Metrics) or {}
  return shellInset + (tonumber(metrics.inset) or shellInset)
end

-- Everything the shell puts above and below a tab panel.
local function ChromeHeight()
  local inset, titleGap, tabHeight, tabGap = ChromeChain()
  return TITLE_BAR_HEIGHT + titleGap + tabHeight + tabGap + inset
end

-- Both tabs share one window, so the floor is the taller of the two demands.
-- A tab module that publishes no minimum simply does not raise it.
--
-- Only ONE of the two moves: the compose screen's answer takes `rows` and grows
-- with the attachment band, while the collect screen's is a constant of the
-- theme's metrics -- it deliberately does not consult the compact-rows option,
-- so toggling that option cannot resize the window. Which of the two wins at one
-- attachment row is close enough to depend on the client's measured font
-- heights, and nothing here needs to know: the max is the answer either way, and
-- a second attachment row puts the compose screen ahead regardless.
local function MinWindowHeight(rows)
  local panel = FALLBACK_PANEL_HEIGHT

  local send = ns.SendTab
  if send and type(send.MinPanelHeight) == "function" then
    -- Parenthesised: a cross-module call that grew a second return value would
    -- otherwise spill it into tonumber's base argument, which throws.
    panel = max(panel, tonumber((send.MinPanelHeight(rows))) or 0)
  end

  -- The collect screen is told the compose screen's need and answers with a
  -- whole-row height that clears it, so the floor shows whole rows whichever
  -- screen set it.
  local collect = ns.CollectTab
  if collect and type(collect.MinPanelHeight) == "function" then
    panel = max(panel, tonumber((collect.MinPanelHeight(panel))) or 0)
  end

  return ceil(ChromeHeight() + panel)
end

-- The floor with no extra attachment rows: the size the window opens at, the
-- size a saved height is clamped up to, and the bound the persistence layer
-- clamps to when it writes (it subtracts the transient extra height first, so
-- the base floor is the right bound for it).
local function BaseMinHeight()
  return MinWindowHeight(1)
end

-- THE WIDTH FLOOR: 520, or what the Mail tab's top row needs where that is
-- more (Core/CollectTab.lua, CT.MinPanelWidth -- the row with every part at
-- its narrowest), plus the shell's own margin either side of the panel. Never
-- past the ceiling.
--
-- TRANSIENT WIDTH is the width a raised floor LENDS the window (`extraW`),
-- the way the compose screen lends it height: the width the player chose is
-- the window's less it, it is what persists, and it is what the window goes
-- back to when the floor comes down. A drag or a reset on the grip makes the
-- window's width the player's own again (AdoptTransientHeight).
local function MinWindowWidth()
  local need = MIN_WIDTH
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and type(collect.MinPanelWidth) == "function" then
    -- Parenthesised: the shell's inset is ChromeChain's first return.
    local width = tonumber((collect.MinPanelWidth(panel))) or 0
    if width > 0 then need = max(need, ceil(width + 2 * (ChromeChain()))) end
  end
  return min(need, MAX_WIDTH)
end

-- How much wider than the smallest window the player has made it: the
-- window's width less the floor's loan (extraW), past MIN_WIDTH; 0 at the
-- smallest, or with no window. The Mail tab's Sender column grows by half of
-- it where a name listed is wider than the column (CollectTab, RV.SenderCol).
function UI.WidthPastMinimum()
  local frame = UI._frame
  if not frame then return 0 end
  local width = tonumber((frame:GetWidth())) or 0
  local past = floor(width - (UI._state.extraW or 0) - MIN_WIDTH + 0.5)
  return past > 0 and past or 0
end

-- The ceiling, from the one place that owns it. MAX_HEIGHT is taste, so the
-- derived floor overrides it wherever the two would cross -- a window that
-- cannot be as tall as its own content needs is not a matter of taste.
--
-- Read by the resize grip's bounds AND by the message box's elastic extension:
-- the window must never end up at a height the user could not have dragged it
-- to, or the next grab of the grip would snap it back down to one.
-- WHOLE ROWS ABOVE THE FLOOR. The floor shows exactly its rows (see
-- CT.MinPanelHeight), and the list is the one band that grows, so a height
-- shows whole rows exactly when what stands above the floor is a multiple
-- of a row's pitch. This puts `height` on the nearest such step -- down,
-- unless `nearest` asks for the closest, which is what a live drag wants
-- so the window steps a row at a time under the cursor. `body` is the
-- message box's elastic extension, which rides above the rows and is left
-- exactly as it is.
local function SnapHeight(height, floorHeight, body, nearest)
  local collect = ns.CollectTab
  local stride = (collect and type(collect.RowStride) == "function")
    and tonumber((collect.RowStride())) or 0
  if stride <= 0 then return height end
  local above = height - (body or 0) - floorHeight
  if above <= 0 then return height end
  local steps = nearest and floor(above / stride + 0.5) or floor(above / stride + 0.001)
  return floorHeight + (body or 0) + steps * stride
end

-- The ceiling, on the same steps as everything else: the tallest whole-row
-- height at or under the taste limit, and never under the floor.
local function MaxWindowHeight()
  local floorHeight = MinWindowHeight(UI._state.attachRows)
  return SnapHeight(max(MAX_HEIGHT, floorHeight), floorHeight, 0, false)
end

-- THE FLOOR FOR ONE DRAG, which is not the same thing as the window's floor.
--
-- MinWindowHeight above is derived from an EMPTY compose screen: it guarantees
-- the bands cannot collide and nothing more. A message already in the box is a
-- second claim on the height, and it is the grip -- and only the grip -- that
-- has to honour it: dragging the window down to its structural floor with ten
-- lines standing put a scroll bar over text the user could read a moment before.
--
-- Deliberately NOT folded into MinWindowHeight, which is also the clamp
-- ApplyResizeBounds applies to the window itself and the bound the persistence
-- layer writes against. A floor that moved with the draft would GROW the window
-- on the next attachment row and would write a height nobody chose; this one
-- only ever stops a drag early, and only while the grip is held.
--
-- The Collect tab has no message box, so its drag floor is the derived one
-- unchanged.
local function DragMinHeight(frame)
  local floorHeight = MinWindowHeight(UI._state.attachRows)
  if UI._state.activeTab ~= "send" then return floorHeight end

  local send = ns.SendTab
  if not (send and type(send.MessageFloorExtra) == "function") then return floorHeight end

  local height = (frame and frame.GetHeight) and tonumber((frame:GetHeight())) or 0
  -- What the drag could take off before it meets the derived floor. At or below
  -- the floor already there is nothing to withhold.
  local room = height - floorHeight
  if room <= 0 then return floorHeight end

  -- Parenthesised: a cross-module call that grew a second return value would
  -- otherwise spill it into tonumber's base argument, which throws.
  local extra = tonumber((send.MessageFloorExtra(room))) or 0
  if extra <= 0 then return floorHeight end

  return floorHeight + extra
end

-- Applies the current floor to the resize grip AND to the window itself.
--
-- The second half is what makes a stored size safe: Lib/UI/Window.lua clamps on
-- SAVE, so a height saved under an older, lower floor would otherwise be
-- restored intact and reopen the window in the broken state. Nothing else in
-- this file is allowed to call SetResizeBounds.
local function ApplyResizeBounds()
  local frame = UI._frame
  if not frame then return end

  local minHeight = MinWindowHeight(UI._state.attachRows)
  local maxHeight = MaxWindowHeight()
  local minWidth = MinWindowWidth()
  -- Remembered, so an option that moves the floor can tell whether the
  -- window was standing on the old one (FollowFloor).
  UI._state.floorH = minHeight

  if type(frame.SetResizeBounds) == "function" then
    frame:SetResizeBounds(minWidth, minHeight, MAX_WIDTH, maxHeight)
  elseif type(frame.SetMinResize) == "function" then
    frame:SetMinResize(minWidth, minHeight)
    if type(frame.SetMaxResize) == "function" then
      frame:SetMaxResize(MAX_WIDTH, maxHeight)
    end
  end

  local width  = tonumber(frame:GetWidth()) or 0
  local height = tonumber(frame:GetHeight()) or 0
  -- The width the player chose, held to the chosen bounds, and the floor's
  -- loan on top of it where the floor stands higher: raised, the window
  -- grows to it; lowered, the loan is given back, down to their width.
  local chosen = max(MIN_WIDTH, min(MAX_WIDTH, width - UI._state.extraW))
  local clampedW = max(chosen, minWidth)
  UI._state.extraW = clampedW - chosen
  -- The message box's elastic extension rides on top of BOTH bounds. It is
  -- content the window is showing right now rather than a size anybody chose,
  -- so the clamp must neither claw it back nor let the floor drop through it.
  -- (The attachment rows need no such term: the floor above already grew by
  -- exactly their height, which is why they are absent from this line.)
  local body = UI._state.bodyH
  local clampedH = max(minHeight + body, min(maxHeight + body, height))
  if clampedW ~= width or clampedH ~= height then
    -- Pin first, so the correction grows the window down and right rather than
    -- moving the corner the user placed.
    local helpers = WindowHelpers()
    if helpers and helpers.PinFrameTopLeft then helpers.PinFrameTopLeft(frame) end
    frame:SetSize(clampedW, clampedH)
  end
end

-- (s32 widths, f78 "shift") A SIZE OF THE PLAYER'S OWN. Shift-click on
-- the grip keeps the window's size as it stands: the width the player chose
-- (less a raised floor's loan, extraW) and the height without the compose
-- screen's transient extra (TotalExtra), held to the bounds, kept in the
-- window's store beside its saved size (keptW, keptH), so Reset settings
-- clears it with them; an older build reads neither. A right-click then goes
-- back to it, and from it to Postbox's size (OnResizeReset, in BuildFrame).
-- -> width, height held to today's bounds, or nil with nothing kept. A size
-- kept on a larger screen, or under another floor, comes back clamped.
function UI.KeptWindowSize()
  local store = UI._windowStore
  local w, h = store and tonumber(store.keptW), store and tonumber(store.keptH)
  if not (w and h) then return nil end
  local baseMin = BaseMinHeight()
  w = max(MIN_WIDTH, min(MAX_WIDTH, w))
  h = max(baseMin, min(max(MAX_HEIGHT, baseMin), h))
  return w, h
end

-- frame -> its size as the player chose it: the width less the floor's loan,
-- the height less the transient extra.
local function ChosenSize(frame)
  local width = (tonumber((frame:GetWidth())) or 0) - (UI._state.extraW or 0)
  local height = (tonumber((frame:GetHeight())) or 0) - TotalExtra()
  return width, height
end

-- Whether the window stands at the kept size (within half a unit).
function UI.AtKeptSize(frame)
  local keptW, keptH = UI.KeptWindowSize()
  if not (keptW and frame) then return false end
  local width, height = ChosenSize(frame)
  return math.abs(width - keptW) < 0.5 and math.abs(height - keptH) < 0.5
end

function UI.KeepWindowSize(frame)
  local store = UI._windowStore
  if not (store and frame) then return end
  local width, height = ChosenSize(frame)
  local baseMin = BaseMinHeight()
  store.keptW = floor(max(MIN_WIDTH, min(MAX_WIDTH, width)) + 0.5)
  store.keptH = floor(max(baseMin, min(max(MAX_HEIGHT, baseMin), height)) + 0.5)
end

-- A grip's hint, `grip` pointed at (his f89 F03 pick, "Your size, else
-- reset"): Drag; the right-click's line, which says where it goes, "your
-- size (W × H)" while a size is kept and the window stands elsewhere, else
-- "reset size" (nothing kept, or at it, where a right-click goes to
-- Postbox's size, so "reset" keeps one meaning); Shift-click.
-- `saved`, the moment after a Shift-click kept the size: its last
-- line says "Saved: W × H" in the accent instead. Nothing remembers it:
-- the keep's own redraw passes it, and the next redraw comes only from a
-- right-click (which moves the window) or from the pointer coming back
-- onto the grip, so it stands until the pointer leaves. Every grip that
-- keeps a size of the player's own says it through this (the mail window,
-- Mail Memory, Manage Recipients), each with a table of its own, `H`,
-- that holds its lists, made the first time, and the size's lines, made
-- again only when its kept size changes. `keptW`/`keptH` are the window's
-- kept size (nil with nothing kept); `atKept`, whether it stands at it.
-- Shown only while the pointer is on the grip.
function UI.ShowGripHint(grip, H, keptW, keptH, atKept, saved)
  local T = ns.Theme
  if not (grip and H and T and T.ShowHint) then return end
  if grip.IsMouseOver and not grip:IsMouseOver() then return end
  if not H.plain then
    H.plain = { L("GRIP_TIP_DRAG"), L("GRIP_TIP_RESET"), L("GRIP_TIP_KEEP") }
    H.yours = { L("GRIP_TIP_DRAG"), "", L("GRIP_TIP_KEEP") }
    H.saved = { L("GRIP_TIP_DRAG"), L("GRIP_TIP_RESET"), "" }
  end
  local lines = H.plain
  if keptW then
    if H.w ~= keptW or H.h ~= keptH then
      H.w, H.h = keptW, keptH
      H.yours[2] = string.format(L("GRIP_TIP_YOURS"), keptW, keptH)
      H.said = string.format(L("GRIP_TIP_SAVED"), keptW, keptH)
    end
    if saved then
      -- The accent as it is now (Theme.GetAccent: the host's, where it
      -- publishes one); the card is dark on every palette.
      local r, g, b = 1, 0.82, 0
      if type(T.GetAccent) == "function" then r, g, b = T.GetAccent() end
      H.saved[3] = string.format("|cff%02x%02x%02x%s|r", floor(r * 255 + 0.5), floor(g * 255 + 0.5),
        floor(b * 255 + 0.5), H.said)
      lines = H.saved
    elseif not atKept then
      lines = H.yours
    end
  end
  T.ShowHint(grip, lines)
end

-- The mail window's grip's hint (UI.ShowGripHint, on its kept size);
-- `saved` is "saved" just after a Shift-click kept it, as Mail
-- Memory's and Manage Recipients' grips pass it.
function UI.GripHint(grip, saved)
  if not grip then return end
  local H = UI._gripHint
  if not H then
    H = {}
    UI._gripHint = H
  end
  local keptW, keptH = UI.KeptWindowSize()
  UI.ShowGripHint(grip, H, keptW, keptH, keptW ~= nil and UI.AtKeptSize(grip:GetParent()), saved == "saved")
end

-- When a grip's hint shows, the one place for all three grips (the mail
-- window, Mail Memory, Manage Recipients): `show(grip)` is the grip's own
-- (UI.GripHint, MM.Grip.Hint, the recipients' GripHint). It shows as the
-- pointer arrives and goes on a press, as before, and two more:
--  * A press let go with the pointer still on the grip shows it again (the
--    pointer never left, so no OnEnter would). A hint the gesture itself
--    just put up stands: a right-click's, and the Shift-click's
--    "Saved: W × H" (Theme.HintShownFor).
--  * Arriving while a button is held, the hint is refused (Theme.ShowHint:
--    never during a drag); it is tried once more when that button comes up
--    with the pointer still on the grip. GLOBAL_MOUSE_UP is heard only
--    while a grip waits so, and let go on leaving it, on a press on it and
--    once it has been heard. Nothing runs otherwise. The handlers are made
--    once, for every grip.
UI.GripFollow = UI.GripFollow or {}
do
  local GF = UI.GripFollow

  local function Held()
    return type(IsMouseButtonDown) == "function"
      and (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) or false
  end

  function GF.Stop()
    local w = GF.watch
    if w and w.grip then
      w.grip = nil
      w:UnregisterEvent("GLOBAL_MOUSE_UP")
    end
  end

  -- Shows `grip`'s hint; refused under a held button, waits for its release.
  function GF.Show(grip)
    local show = grip and grip.__pbHintShow
    if not show then return end
    show(grip)
    local T = ns.Theme
    if T and T.HintShownFor and T.HintShownFor(grip) then return end
    if not Held() or not (grip.IsMouseOver and grip:IsMouseOver()) then return end
    local w = GF.watch
    if not w then
      w = CreateFrame("Frame")
      w:SetScript("OnEvent", function(self)
        local g = self.grip
        GF.Stop()
        if g and g:IsVisible() and g:IsMouseOver() then GF.Show(g) end
      end)
      GF.watch = w
    end
    if w.grip ~= grip then
      w.grip = grip
      w:RegisterEvent("GLOBAL_MOUSE_UP")
    end
  end

  function GF.Enter(grip) GF.Show(grip) end

  function GF.Leave()
    GF.Stop()
    if ns.Theme then ns.Theme.HideHint() end
  end

  -- Gone the moment the grip is pressed: a drag moves the window from
  -- under it, and it has said what it had to.
  function GF.Down()
    GF.Stop()
    if ns.Theme then ns.Theme.HideHint() end
  end

  -- After the grip's own OnMouseUp (a hook runs after the script), so a
  -- right-click's reset or keep has already said its own.
  function GF.Up(grip)
    if not (grip:IsVisible() and grip:IsMouseOver()) then return end
    local T = ns.Theme
    if T and T.HintShownFor and T.HintShownFor(grip) then return end
    GF.Show(grip)
  end
end

function UI.FollowGripHint(grip, show)
  if not grip or type(show) ~= "function" or grip.__pbHintShow then return end
  local GF = UI.GripFollow
  grip.__pbHintShow = show
  grip:HookScript("OnEnter", GF.Enter)
  grip:HookScript("OnLeave", GF.Leave)
  grip:HookScript("OnMouseDown", GF.Down)
  grip:HookScript("OnMouseUp", GF.Up)
end

-- Taint-free: this reads MailFrame's position and writes only our own anchor.
local function DockToSlot()
  local frame = UI._frame
  if not frame or not MailFrame then return end
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", MailFrame, "TOPLEFT", 0, 0)
end

-- Only inside a mail session: every caller is in one (the open's re-dock, the
-- layout pass and its next-frame follow-up), and the follow-up must never
-- anchor the preview window (section 5c) to MailFrame should it outlive the
-- session that queued it.
local function ShouldDock()
  return UI._state.mailboxOpen and UI.GetOption("gridDock") and not UI._state.freeMoved
end

-- THE ROOM BESIDE THE WINDOW. Blizzard's panel manager places a window
-- opened beside the mailbox at MailFrame's left edge plus GetUIPanelWidth
-- (MailFrame), which is the "width" layout attribute when one is set and
-- otherwise MailFrame:GetWidth(). Postbox sets no attribute, so while it is
-- docked it makes the invisible MailFrame as wide as its own window, and the
-- manager -- reading the frame's width itself, in its own secure pass, the
-- next time a window is shown -- leaves the room. Nothing of the manager's is
-- called or written; the one write is the frame's width, a widget setter
-- like the SetAlpha(0) in section 2. COMBAT_TAINT.md section 4.
--
-- With docking on, dragged off the slot and at the close, the width goes
-- back to what it was before the first write -- unless something else has
-- resized MailFrame since, whose width is then left alone.
--
-- With docking off, the window is its own and the game's windows should
-- open as if no mailbox were there: the manager puts one beside the mailbox
-- at LEFT_OFFSET + MailFrame's width + PANEl_SPACING_X (16 + w + 32; with
-- no mailbox, at 16). So the invisible frame is made SLOT_NARROW_W wide,
-- the least that keeps it a rect, and the gap left is 33 units: the 32 of
-- spacing is the manager's own layout attribute, which Postbox never
-- writes. The width is kept narrow between visits, so a window already open
-- when the mailbox opens, which the manager lays out before Postbox's open
-- runs, finds it narrow from the session's second visit on. Nothing is
-- written before the first (`mailSeen`), and a visit Postbox steps aside
-- from (UI.StepsAside), where the player uses the game's own mailbox,
-- gets the width back. Turning docking on hands over to the docked rule,
-- which widens from the true width kept in slotNativeW.
--
-- SetWidth is a protected call on a protected frame, so in combat nothing
-- is written either way: the width stays as it stands until combat ends.
-- Whenever a write is skipped that would have changed something -- a docked
-- window's width, one Postbox set that is still to be given back (an
-- undock, a drag off the slot or a close in combat), or the narrow width
-- not yet set -- PLAYER_REGEN_ENABLED is listened for, on Postbox's own
-- bus, and only until it comes (UI.SyncAfterCombat), which syncs the width
-- once, either way. Writes only on a change of half a unit or more.
local SLOT_NARROW_W = 1
local function SyncSlotWidth()
  local native = MailFrame
  if not (native and type(native.SetWidth) == "function" and type(native.GetWidth) == "function") then return end
  local st = UI._state
  local narrow = st.mailSeen and not st.aside and not UI.GetOption("gridDock")
  if type(InCombatLockdown) == "function" and InCombatLockdown() then
    local held = st.slotNativeW ~= nil
    if (ShouldDock() or (held and not (narrow and st.slotSetW == SLOT_NARROW_W)) or (narrow and not held))
        and not st.regenSync then
      local bus = ns.Events
      if bus and bus.Register("PLAYER_REGEN_ENABLED", UI.SyncAfterCombat) then st.regenSync = true end
    end
    return
  end
  local current = native:GetWidth()
  if type(current) ~= "number" or (type(issecretvalue) == "function" and issecretvalue(current)) then return end
  local frame = UI._frame
  local want
  if ShouldDock() and not st.preview and frame and frame:IsShown() then
    -- In MailFrame's units: under a window scale Postbox's are its own.
    local width, own, slot = frame:GetWidth(), frame:GetEffectiveScale(), native:GetEffectiveScale()
    -- MailFrame's scale (and, for its part, the window's) is never compared
    -- while the client marks it secret: read as 1. A secret width sets
    -- nothing.
    if type(issecretvalue) == "function" then
      if issecretvalue(slot) then slot = 1 end
      if issecretvalue(own) then own = 1 end
      if issecretvalue(width) then width = nil end
    end
    if type(width) == "number" and type(own) == "number" and type(slot) == "number" and slot > 0 then
      want = width * own / slot
    end
  end
  if want then
    local base = st.slotNativeW
    -- The first write of a visit, or somebody else's resize since ours:
    -- what stands now is the width to give back.
    if base == nil or (st.slotSetW and math.abs(current - st.slotSetW) >= 0.5) then base = current end
    st.slotNativeW = base
    -- Never narrower than the game made it.
    want = max(want, base)
    if math.abs(current - want) >= 0.5 then
      native:SetWidth(want)
      current = want
    end
    st.slotSetW = current
  elseif narrow then
    local base = st.slotNativeW
    if base == nil or (st.slotSetW and math.abs(current - st.slotSetW) >= 0.5) then base = current end
    st.slotNativeW = base
    if math.abs(current - SLOT_NARROW_W) >= 0.5 then
      native:SetWidth(SLOT_NARROW_W)
      current = SLOT_NARROW_W
    end
    st.slotSetW = current
  elseif st.slotNativeW ~= nil then
    if st.slotSetW and math.abs(current - st.slotSetW) < 0.5
        and math.abs(current - st.slotNativeW) >= 0.5 then
      native:SetWidth(st.slotNativeW)
    end
    st.slotNativeW, st.slotSetW = nil, nil
  end
end

-- Combat over, after a width skipped in it: the listener goes, and the
-- width is synced once as things stand now -- Postbox's width while the
-- mailbox is open and docked, the narrow one with docking off, else the
-- width given back. Nothing of
-- Blizzard's panel layout is called (COMBAT_TAINT.md section 4).
function UI.SyncAfterCombat()
  UI._state.regenSync = nil
  local bus = ns.Events
  if bus then bus.Unregister("PLAYER_REGEN_ENABLED", UI.SyncAfterCombat) end
  SyncSlotWidth()
end

function UI.ApplyWindowLayout()
  local frame = UI._frame
  if not frame then return end

  -- First, and also with no mailbox open: the closing path and the docking
  -- switch arrive here with none, and both give MailFrame its width back
  -- (or, with docking off, keep it narrow).
  SyncSlotWidth()

  -- Only while a mail session is live. Every caller is inside one except the
  -- CLOSING path, which reaches this through SetAttachmentRows(1) on its way
  -- out: without the guard, shutting the mailbox would anchor or pin a window
  -- that is already being hidden.
  --
  -- The options panel's grid-dock toggle is the other caller that can arrive
  -- with no mailbox open, and it loses nothing either: the next open runs the
  -- full layout.
  if not UI._state.mailboxOpen then return end

  if UI.GetOption("gridDock") then
    if not UI._state.freeMoved then
      DockToSlot()
      -- One deferred pass, in addition to the synchronous one above, purely to
      -- follow MailFrame once the panel system has finished positioning it.
      -- Never instead of the synchronous pass.
      if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0, function()
          if ShouldDock() then DockToSlot() end
        end)
      end
    end
  else
    -- Free-floating: hold the window's current screen position.
    local helpers = WindowHelpers()
    if helpers and helpers.PinFrameTopLeft then helpers.PinFrameTopLeft(frame) end
  end
end

-- The compose screen reveals a second row of attachment slots as attachments
-- are added. Its message body is anchored above the attachment area, so without
-- this the body would shrink underneath the user. Instead the window itself
-- gets the row's height, pinned by its top-left so it grows downward only.
--
-- The row raises the FLOOR by the same amount as the height, which is the half
-- that was missing: growing the window alone still left it draggable back down
-- to a floor computed for one row, and the message box paid for the difference.
--
-- The persisted height is the base size the user chose with the resize grip;
-- this extra is layered on top and subtracted again before saving (the
-- foundation layer's persistence takes extraHeightFn for exactly that).
local function AttachmentRowHeight()
  local metrics = ns.Theme and ns.Theme.Metrics
  if not metrics then return 40 end
  -- One slot plus the tight gap that separates two rows of them -- the same two
  -- numbers the compose screen lays its slots out from, so the window grows by
  -- exactly the height that appeared inside it.
  return (tonumber(metrics.slotSize) or 36) + (tonumber(metrics.tightGap) or 4)
end

function UI.SetAttachmentRows(rows)
  local frame = UI._frame
  if not frame then return end

  rows = max(1, floor(tonumber(rows) or 1))
  if rows == UI._state.attachRows then return end

  -- A row that comes adds its own height; rows that go take back everything
  -- the rows above `rows` had been given (their height and any lift of the
  -- floor's, below), so the clamp starts again from the rows' own height.
  local rowH = AttachmentRowHeight()
  local old = UI._state.attachRows
  local delta = (rows > old) and (rows - old) * rowH or ((rows - 1) * rowH - UI._state.extraH)
  UI._state.attachRows = rows
  UI._state.extraH = UI._state.extraH + delta

  local helpers = WindowHelpers()
  if helpers and helpers.PinFrameTopLeft then helpers.PinFrameTopLeft(frame) end
  local asked = frame:GetHeight() + delta
  frame:SetHeight(asked)
  -- Then the floor, which reads the row count set above -- so when a row goes
  -- away the floor has already dropped by the time the clamp inside runs, and
  -- the window keeps the smaller height it was just given.
  ApplyResizeBounds()
  -- The floor at more rows is whole list rows over the compose screen's need
  -- (CT.MinPanelHeight), so it can rise by more than the row did, and the
  -- clamp above then lifts the window the rest of the way (or a ceiling takes
  -- some off). That difference belongs to the rows as much as the row's own
  -- height does: it joins extraH, so it is never saved as the player's height
  -- and the row's going gives it back, and the window stands where it stood
  -- before the row came.
  UI._state.extraH = UI._state.extraH + ((tonumber((frame:GetHeight())) or asked) - asked)
  -- The row just moved the window's bottom edge, so an elastic extension
  -- granted a moment ago may now hang off the bottom of the screen. Asking for
  -- the same extension re-runs the clamp and gives back whatever no longer fits.
  if UI._state.bodyH > 0 then UI.SetMessageExtraHeight(UI._state.bodyH) end
  UI.ApplyWindowLayout()
end

-- THE MESSAGE BOX'S ELASTIC EXTENSION.
--
-- The compose screen asks for `pixels` of extra window height so that what is
-- being typed fits without scrolling, and asks again on every reflow: it is a
-- desired total, not an increment. Everything about it is transient. It is
-- layered on the user's base height rather than replacing it, it is subtracted
-- again before every save, it is dropped the moment the compose screen goes
-- away, and it MOVES neither the resize floor nor the ceiling -- it obeys them.
--
-- Growth is DOWNWARD: the window is pinned by its top-left, and in grid mode it
-- is anchored there to the panel slot, so the corner the user placed does not
-- move. Two things stop it: the bottom of the screen, and the same ceiling the
-- resize grip enforces (a window auto-grown past a height the grip allows would
-- be snapped back down the instant the grip was next grabbed, and the saved
-- base would disagree with what was on screen).
--
-- A clamp is not a refusal: the message box scrolls for whatever it did not
-- get, which is the only state in which its scroll bar is on screen at all.
--
-- Returns the extension actually applied, so the caller measures against what
-- it was given rather than against what it asked for.
function UI.SetMessageExtraHeight(pixels)
  local frame = UI._frame
  if not frame then return 0 end

  pixels = max(0, floor(tonumber(pixels) or 0))
  -- Only the compose screen has a message box. Every other state -- the collect
  -- screen, a closing mailbox -- is the base height and nothing else.
  if UI._state.activeTab ~= "send" then pixels = 0 end

  local current = UI._state.bodyH
  -- Both limits are computed for EVERY request rather than only for a growing
  -- one, because either can tighten under a standing extension: the window can
  -- be dragged down the screen, and an attachment row can raise the floor.
  local screenRoom = current + floor(GrowthRoom(frame))
  local ceilingRoom = MaxWindowHeight() - ((frame:GetHeight() or 0) - current)
  local allowed = max(0, min(screenRoom, ceilingRoom))
  if pixels > allowed then pixels = allowed end
  if pixels == current then return current end

  UI._state.bodyH = pixels

  -- Docked, the window's own top-left IS the anchor and re-pinning it to the
  -- screen would take it out of the panel slot; free-floating, the pin is what
  -- makes SetHeight grow downward instead of symmetrically from the centre.
  if not ShouldDock() then
    local helpers = WindowHelpers()
    if helpers and helpers.PinFrameTopLeft then helpers.PinFrameTopLeft(frame) end
  end
  frame:SetHeight(frame:GetHeight() + (pixels - current))

  -- Deliberately no ApplyWindowLayout: the top-left has not moved, so there is
  -- nothing to re-dock on a keystroke.
  return pixels
end

-- What the message extension is contributing to the window's height right now.
--
-- The compose screen measures its own field against this to recover the room
-- the user's base height gives it, so the two must never hold separate copies:
-- the setter above clamps, the attachment rows re-clamp, and a remembered
-- answer would be wrong from the first clamp onwards.
function UI.GetMessageExtraHeight()
  return UI._state.bodyH
end

-- The resize grip has taken hold. Whatever height the window is showing right
-- now becomes the base: the message extension is folded into it rather than
-- dropped, so nothing moves under the cursor at the instant of the grab and the
-- drag starts from exactly the size the user can see. The compose screen is told
-- to stand down for the duration, and re-reads its own baseline on release --
-- which is what stops the window growing straight back and undoing a drag that
-- made it shorter.
--
-- The attachment rows are NOT adopted: a row is still on screen after the drag
-- and still owns its height.
--
-- The width a raised floor lent the window is adopted the same way: whatever
-- width the drag leaves is the player's, and stays when the floor comes down.
local function AdoptTransientHeight(frame)
  -- Remembered so a press that never becomes a drag can be undone on release:
  -- adopting on a bare click would otherwise fold the extension into the base
  -- and write it to the saved height (see the release callback in section 4).
  UI._state.adoptedBodyH = UI._state.bodyH
  UI._state.adoptedAtHeight = (frame and frame.GetHeight) and frame:GetHeight() or nil
  UI._state.bodyH = 0
  UI._state.adoptedExtraW = UI._state.extraW
  UI._state.adoptedAtWidth = (frame and frame.GetWidth) and frame:GetWidth() or nil
  UI._state.extraW = 0
  local send = ns.SendTab
  if send and send.SuspendElastic then send.SuspendElastic(true) end
end

-- Reset to defaults (UI.ResetSettings): the size and place a first open
-- uses. The stored ones are already cleared; this moves the window still
-- standing on them, which would otherwise write them straight back the next
-- time it hides. The message extension is folded away the way the grip does
-- it and the compose screen re-reads its baseline at the new size; an
-- attachment row keeps its height, being still on screen. Docked, the window
-- goes back into its slot.
function UI.ResetWindowGeometry()
  local frame = UI._frame
  if not frame then return end
  local state = UI._state
  AdoptTransientHeight(frame)
  state.adoptedBodyH, state.adoptedAtHeight = nil, nil
  state.adoptedExtraW, state.adoptedAtWidth = nil, nil
  state.freeMoved = false

  if state.preview then
    -- The preview window (section 5c) stands beside the options, which is
    -- not the window's own place: at the new size, beside them again.
    frame:SetSize(DEFAULT_WIDTH, BaseMinHeight() + state.extraH)
    ApplyResizeBounds()
    UI.PlacePreviewAgain(frame)
  else
    -- Where BuildFrame first puts it.
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
    local helpers = WindowHelpers()
    if helpers and helpers.PinFrameTopLeft then helpers.PinFrameTopLeft(frame) end
    frame:SetSize(DEFAULT_WIDTH, BaseMinHeight() + state.extraH)
    ApplyResizeBounds()
    UI.ApplyWindowLayout()
  end

  local send = ns.SendTab
  if send and send.SuspendElastic then send.SuspendElastic(false) end
end

-------------------------------------------------------------
-- 5. Tabs
--
-- Flat plates drawn by the theme, not PanelTabButtonTemplate: that template's
-- art is a Left/Middle/Right assembly only Blizzard's own resize helper
-- stretches, so a bare SetWidth widened the clickable area while the graphic
-- stayed put. See the commentary in Core/Theme.lua. This file owns only their
-- position and width.
-------------------------------------------------------------

local TAB_ORDER = { "collect", "send" }
local TAB_LABEL_KEY = { collect = "TAB_COLLECT", send = "TAB_SEND" }

-- What the Mail tab wears while mail is waiting (profile.tabIndicator): the
-- dot after its name, "Mail •" (the default, stored as nothing); the dot
-- before it, "• Mail" ("before"); or the name alone ("none"). Its own
-- setting, whatever Show mail counts says: the tab's one job is to say, from
-- the Send tab, that mail is waiting, and the numbers are the list's.
local TAB_DOT = "\226\128\162"
local TAB_INDICATORS = { dot = true, before = true, none = true }

function UI.GetTabIndicator()
  local stored = ns.Store and ns.Store.Get and ns.Store.Get("profile.tabIndicator")
  return TAB_INDICATORS[stored] and stored or "dot"
end

-- The Mail tab's caption as `mode` has it: its name, and the dot where the
-- mode puts it when `dot` is given -- a colour ("|cffrrggbb"), or true for
-- the dot in the caption's own colour. The tab's caption and the options'
-- pictures of it (Core/OptionsPanel.lua) come from the one name and the one
-- dot, in every language.
function UI.TabCaption(mode, dot)
  local name = L("TAB_COLLECT")
  if not dot or mode == "none" then return name end
  local mark = (dot == true) and TAB_DOT or (dot .. TAB_DOT .. "|r")
  if mode == "before" then return mark .. " " .. name end
  return name .. " " .. mark
end

-- The Mail tab's caption while the mailbox is open: "Mail •", an accent dot
-- while anything is still to collect, so the Send tab shows at a glance that
-- mail is waiting -- or where UI.GetTabIndicator puts it. No number, and
-- nothing on hover: the Inbox segment right under the tab counts the whole
-- box and each button what it would collect, and a copy of one of those on
-- the tab read as a duplicate. (It once had a dropdown of its own -- dot,
-- count, none -- beside "Show counts"; a stored tabCaption is ignored.)
local function UpdateCollectTabText()
  local frame = UI._frame
  local tab = frame and frame.TabButtons and frame.TabButtons.collect
  if not tab then return end

  local mode = UI.GetTabIndicator()
  local dot
  local collect = ns.CollectTab
  if UI._state.mailboxOpen and mode ~= "none" and collect and type(collect.AnyToCollect) == "function" then
    -- Only whether anything is to collect (CT.AnyToCollect): the caption
    -- carries no number, so it reads no further down the box than that.
    local waiting = collect.AnyToCollect()

    local theme = ns.Theme
    -- The lightest possible "you've got mail": one dot, gone the moment
    -- nothing is left to collect -- and it carries the STATE, not just the
    -- fact. Orange when the server refused something (the same orange the row
    -- marker and the status line wear), otherwise the live accent -- under a
    -- host skin the user's own colour is the accent.
    if waiting and theme then
      local r, g, b
      local mailApi = ns.MailService
      local stuck = (mailApi and type(mailApi.StuckCount) == "function"
        and mailApi.StuckCount()) or 0
      if stuck > 0 and theme.Colors and theme.Colors.warning then
        local warn = theme.Colors.warning
        r, g, b = warn[1], warn[2], warn[3]
      elseif theme.GetAccentTone then
        -- A mark: the accent's mark tone, 3:1 on the plate it sits on.
        r, g, b = theme.GetAccentTone("mark")
      end
      if r then
        dot = ("|cff%02x%02x%02x"):format(
          math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
          math.floor(b * 255 + 0.5))
      end
    end
  end
  local text = UI.TabCaption(mode, dot)

  -- Never a bare SetText: the skins hide or recolour this label, and SetText
  -- alone undoes that (see Theme.SetTabText).
  local theme = ns.Theme
  if theme and theme.SetTabText then
    theme.SetTabText(tab, text)
  else
    tab:SetText(text)
  end

  -- A creative window style shows the same state in its art (the post box's
  -- flag, the tank by the title): told here, on the pass that already
  -- follows the inbox, and nowhere else.
  local skin = ns.Skin
  if skin and type(skin.OnMailState) == "function" then skin.OnMailState(UI._state.mailboxOpen) end
end

-- nil sets the default, the dot after the name.
function UI.SetTabIndicator(mode)
  if mode ~= nil and not TAB_INDICATORS[mode] then return end
  local profile = ns.Store and ns.Store.EnsurePath and ns.Store.EnsurePath("profile")
  if profile then profile.tabIndicator = (mode ~= nil and mode ~= "dot") and mode or nil end
  UpdateCollectTabText()
end

-- What the shell does about an inbox update, once per frame however many
-- updates arrive in it. MAIL_INBOX_UPDATE comes in bursts -- the initial load,
-- every body fetch, every CheckInbox -- and each of the three steps below can
-- walk the whole inbox: the stuck prune, the stuck count behind the status
-- line (both whenever anything has been refused), and the tab caption's counts
-- (with the collect panel hidden, the one case that caption is FOR, nothing
-- else has walked). Run per event, a burst of N paid N walks of each; run
-- here, it pays one, a frame later, the same pattern as the list's own refresh.
local inboxPassQueued = false

local function InboxPass()
  inboxPassQueued = false
  -- Timed with the rest of an open's work, or a collect run's (Postbox.lua, 5b).
  local perf = ns.Perf
  local perfAt = perf and (perf.cur or perf.run) and type(perf.Begin) == "function" and perf.Begin() or nil

  -- Refusals whose mail has gone are forgotten first, where the whole inbox
  -- can be seen (the service decides whether it can): before the summary
  -- below counts them.
  local service = ns.MailService
  if service and type(service.PruneStuck) == "function" then
    service.PruneStuck(UI._state.inboxSeen)
  end
  -- The frame probe's "icon and words wait" mode (Postbox.lua, "The frame
  -- probe"; Perf.lean is nil but during a probed run): the words and the
  -- dot are owed, and written when the mode ends (UI.LeanPass).
  local lean = perf and perf.lean
  if lean and lean.quiet then
    lean.pass = true
    if perfAt then perf.End("summary", perfAt) end
    return
  end
  -- Safe unconditionally: this only recomputes the idle summary, which is the
  -- lowest-priority layer and can never displace a run's status.
  UI.UpdateStatusSummary()
  -- The tab caption's numbers moved with the inbox.
  UpdateCollectTabText()

  if perfAt then perf.End("summary", perfAt) end
end

local function QueueInboxPass()
  if inboxPassQueued then return end
  inboxPassQueued = true
  local ok = pcall(C_Timer.After, 0, InboxPass)
  -- The flag is a latch; a pass that could not be scheduled runs now instead.
  if not ok then InboxPass() end
end

-- The pass the frame probe's quiet mode held back (InboxPass), once it ends.
function UI.LeanPass() QueueInboxPass() end

-- The domain's stuck registry let refusals go by itself (Core/MailService.lua:
-- the character now holds fewer of what was refused, so the mail may come out).
-- The repaint an inbox update brings, through the same two coalesced paths:
-- the list's rows, marks and button counts, then the pass's status line --
-- where a run's "Stuck: N" comes down once no mail is stuck any more
-- (UI.UpdateStatusSummary) -- and the Mail tab's dot.
function UI.OnStuckLifted()
  QueueCollectRefresh()
  QueueInboxPass()
end

-- The Mail tab's half of right-click-to-attach, in one place because two
-- callers need the same decision: the tab switch below, and the option itself
-- being changed with the mailbox already open.
--
-- The two branches are not symmetrical, and deliberately so. Arming is the
-- flag alone -- the compose screen's padlock overlays do not belong on the
-- Mail tab -- so the overlays are cleared separately. Disarming is one call
-- that drops the flag AND clears the overlays, which is a single container
-- repaint rather than two.
local function ApplyMailTabAttach()
  local send = ns.SendTab
  if not send then return end

  if UI.GetOption("attachFromMail") then
    if send.ArmNativeSendMail then send.ArmNativeSendMail() end
    if send.ClearBagOverlays then send.ClearBagOverlays() end
  elseif send.DeactivateNativeSendMail then
    send.DeactivateNativeSendMail()
  end
end

function UI.SelectTab(tabId)
  if not TAB_LABEL_KEY[tabId] then return end
  -- The preview window has no mailbox to send from (section 5c).
  if tabId == "send" and UI._state.preview then return end

  -- A switch, timed on the visit's record (Postbox.lua, 5b) with everything
  -- it sets off: the panels' own show and hide, and the bags' repaints. The
  -- open's re-assertion of the same tab is part of the open's own stages.
  local perf = ns.Perf
  local perfAt = perf and perf.visit and UI._state.activeTab ~= tabId and perf.Mark() or nil

  UI._state.activeTab = tabId

  local frame = UI._frame
  if frame then
    local theme = ns.Theme
    for i = 1, #TAB_ORDER do
      local id = TAB_ORDER[i]
      local button, panel = frame.TabButtons[id], frame.Tabs[id]
      -- Selection goes through the theme, which hands over entirely to a
      -- skin-installed override when there is one. Painting here as well means
      -- the two fight on every switch.
      if button and theme and theme.SetTabSelected then
        theme.SetTabSelected(button, id == tabId)
      end
      if panel then panel:SetShown(id == tabId) end
    end
  end

  local send = ns.SendTab
  if tabId == "send" then
    -- Right-click-to-attach from the bags depends solely on this flag. It is a
    -- plain non-frame API; showing SendMailFrame is what used to taint, and is
    -- not needed for any of it (COMBAT_TAINT.md 4).
    if send and send.ActivateNativeSendMail then send.ActivateNativeSendMail() end
  else
    -- Called AFTER the panel loop, because hiding the compose panel above ran
    -- its OnHide, which dropped the attach flag -- so an arming decision made
    -- before this point would be undone by it either way. Never in the
    -- preview window: with no mail session there is no send-mail state to
    -- arm, and the bags are left as they are.
    if not UI._state.preview then ApplyMailTabAttach() end
    -- The window's compose-only extra height belongs to the compose screen --
    -- both kinds of it. Dropping them here rather than trusting the screen to
    -- remember means the window can never be left tall on the collect tab,
    -- which has neither an attachment row nor a message box to justify it.
    -- (activeTab is already the new tab, so the message extension would refuse
    -- to grow again from here anyway; this is what gives back the standing one.)
    UI.SetMessageExtraHeight(0)
    UI.SetAttachmentRows(1)
  end

  if perfAt then perf.Done(tabId == "send" and "send" or "mail", perfAt) end
end

-------------------------------------------------------------
-- 5b. Quick attach
--
-- Off by default; the "Attach from the Mail tab" option is what arms any of
-- this (see OPTION_DEFAULTS.attachFromMail).
--
-- With the client's right-click-to-attach armed on the collect tab (SelectTab
-- above), a bag click attaches to the hidden draft exactly as it does on the
-- compose tab -- the client does the attaching, we never touch the container
-- buttons. The client then announces it with MAIL_SEND_INFO_UPDATE, and when
-- that reports MORE attachments than the last look while the compose tab is
-- not on screen, the player just aimed an item at the draft from the collect
-- tab, and the window follows them to it. Growth only: removals, refreshes
-- and the send itself all fire the same event, and none of them is a reason
-- to change tabs. Nothing in this path touches a protected frame or API, so
-- it works in combat like the rest of the window.
-------------------------------------------------------------

local lastAttachmentCount = 0

local function ReadAttachmentCount()
  local send = ns.SendTab
  if send and type(send.GetAttachmentCount) == "function" then
    return send.GetAttachmentCount()
  end
  return 0
end

-- The watcher measures growth, so its baseline is re-read at the session
-- boundary (OnMailShow) rather than trusted across one.
local function SyncQuickAttachBaseline()
  lastAttachmentCount = ReadAttachmentCount()
end

local function OnSendAttachmentsChanged()
  local count = ReadAttachmentCount()
  local grew = count > lastAttachmentCount
  -- The baseline is kept up to date whether the feature is on or not, so
  -- switching it on mid-session compares against what the draft holds NOW
  -- rather than against a number from before it was off.
  lastAttachmentCount = count

  if not grew or not UI._state.mailboxOpen then return end
  if UI._state.activeTab == "send" then return end
  -- With the option off the flag is not armed, so nothing SHOULD be able to
  -- grow the draft from here. Stated rather than inferred: whether the
  -- feature is on is a question this file can answer, and the alternative is
  -- reading a flag two files away to find out.
  if not UI.GetOption("attachFromMail") then return end
  UI.SelectTab("send")
end

-- Frozen: Core/OptionsPanel.lua calls this when the attach option changes.
-- A setting that only took effect at the next mailbox visit would look broken
-- to someone who switched it on while standing at one.
function UI.RefreshMailTabAttach()
  if not UI._state.mailboxOpen then return end
  -- The Send tab arms the flag on its own account and this option cannot
  -- reach it; re-deciding here would disarm the tab the player is looking at.
  if UI._state.activeTab == "send" then return end
  ApplyMailTabAttach()
end

-- Frozen: Core/OptionsPanel.lua calls this when the tab-count option changes.
function UI.RefreshCollectTabCounts()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.UpdateTabCounts then
    collect.UpdateTabCounts(panel)
  end
  -- The divider's count and another character's plate follow it too.
  if panel and collect and collect.RepaintBoxCounts then
    collect.RepaintBoxCounts(panel)
  end
  -- The category buttons carry the same switch's counts.
  if panel and collect and collect.RefreshCategoryButtons then
    collect.RefreshCategoryButtons(panel)
  end
  UpdateCollectTabText()
  -- Both skins call this after the face moved (their RefitScreens): the
  -- title bar's status line is measured text too (section 3a).
  UI.RefitStatus()
end

-- Frozen: Core/OptionsPanel.lua calls this when the category-buttons option
-- changes. Synchronous, like the two around it.
-- An option moved the window's floor. A window STANDING on the old floor --
-- which is where a window that has never been resized stands, and where the
-- list shows exactly its whole rows -- goes with it, up or down, and the
-- height is saved so the next open agrees. A window the player dragged
-- taller keeps its height; the bounds alone lift it if the floor rose past
-- it. The old floor is the one ApplyResizeBounds last recorded, BEFORE the
-- option flipped -- comparing floors computed after the flip finds them
-- equal, which is the bug the first attempt at this had.
local function FollowFloor()
  local frame = UI._frame
  if not frame then return end
  local before = UI._state.floorH
  local after = MinWindowHeight(UI._state.attachRows)
  if before and after ~= before then
    local height = tonumber(frame:GetHeight()) or 0
    local standing = height - (UI._state.bodyH or 0)
    if standing - before < 0.5 and before - standing < 0.5 then
      local helpers = WindowHelpers()
      if helpers and helpers.PinFrameTopLeft then helpers.PinFrameTopLeft(frame) end
      frame:SetHeight(height + (after - before))
      if helpers and helpers.SaveFramePosition and UI._windowStore and not UI._state.previewPlaced then
        helpers.SaveFramePosition(frame, UI._windowStore)
      end
    end
  end
  ApplyResizeBounds()
  UI.ApplyWindowLayout()
end

function UI.RefreshCollectCategoryButtons()
  local panel, collect = CollectPanel(), ns.CollectTab
  if not (panel and collect and collect.RefreshCategoryButtons) then return end
  collect.RefreshCategoryButtons(panel)
  FollowFloor()
end

-- The category grid grew or lost a row of buttons without an option moving
-- -- a button hidden or shown in the arrange mode, a character group's
-- button come or gone -- and the window's floor moves with it, exactly as
-- it does for the option above. Called by the grid itself (CollectTab, "The
-- category grid"), which remembers the rows the floor was last taken at, so
-- this runs only when that number changes.
function UI.RefreshCollectFloor()
  FollowFloor()
end

-- The Mail tab's top row needs a different width (CT.MinPanelWidth): another
-- character's box came or went, a count gained or lost a digit, the fonts
-- changed. Called by the row only when that number moves. The floor follows
-- it, and the window with it -- grown to a raised floor, and given back to the
-- player's own width as the floor comes down (MinWindowWidth). Docked, the
-- window is docked again.
function UI.RefreshCollectWidth()
  local frame = UI._frame
  -- Not while the screens are still being built: the build's own bounds pass
  -- comes after the saved size is restored.
  if not (frame and CollectPanel()) then return end
  local before = frame:GetWidth()
  ApplyResizeBounds()
  if frame:GetWidth() ~= before then UI.ApplyWindowLayout() end
end

-- Frozen: Core/OptionsPanel.lua calls this when the compact-row option changes.
-- Synchronous, not queued: this one answers a click the player just made on a
-- list they are looking at, and the collect screen's own entry point is what
-- preserves their place in it across the change of row height.
function UI.RefreshCollectRowLayout()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.ApplyRowLayout then
    collect.ApplyRowLayout(panel)
  end
  -- The floor moved with the row pitch.
  FollowFloor()
end

-------------------------------------------------------------
-- 5c. Test mail, and the preview window
--
-- Test mail lists sample mail in the Mail tab in the inbox's place, so a
-- player can see how their settings look without collecting anything. One
-- switch, in two places: the options' Mail page and the arrange mode's
-- overview (Arrange.lua, AR.Test), each showing what the other did. It is
-- session state, never saved, and off at every login; it goes off with the
-- window it shows in.
--
-- It ends with what turned it on (`testBy`). Turned on from the options, it
-- stays while they are open -- and while they only stand aside for the
-- arrange mode (OptionsPanel.StepAside) -- and ends when the player closes
-- them (UI.OptionsClosed); finishing the mode leaves it on. Turned on from
-- the mode's overview, it ends when the mode ends (Arrange.lua, AR.Leave).
-- A mailbox opening or closing ends it either way.
--
-- At a mailbox it is the Mail tab's list alone (CollectTab, CT.SetSamples),
-- and the window stays the game's and grid docking's. Away from a mailbox
-- it is the preview window: this same window, opened with no mail session
-- over the samples, beside the options that opened it (left of them, else
-- right), every time. While docking is on the options then follow it
-- (OptionsPanel.StandBeside): it is the preview that resizes, and the
-- options that move to stay beside it, never the other way. Arranging from the
-- options away from a mailbox opens it arranging; Done leaves it up as Test
-- mail's, and turning Test mail off, closing the options, its close button,
-- Escape, or anything else that hides it closes it. It is always the
-- options' Test mail: away from a mailbox the overview's switch is held.
--
-- It has its own flag and never sets mailboxOpen, so everything that asks
-- whether a mailbox is open (collecting, Mail Memory's capture, the tab's
-- counts, quick attach, the layout pass) still hears no. It is never docked,
-- and none of its places is saved as the window's own (`previewPlaced`); when
-- it ends the window goes back, hidden, to where it is kept. Nothing on its
-- path reads or writes MailFrame, calls a UI-panel function or anything
-- protected, so it opens, arranges and closes in combat like the rest of the
-- window (COMBAT_TAINT.md). Its close only hides it; there is no mailbox to
-- close. It says what it is in words: the title (FRAME_TITLE_PREVIEW), the
-- status line, Test mail held on beside the overview's title with its
-- tooltip saying why (Arrange.lua, PutTest), the Send tab greyed with its
-- reason. A mailbox opening meanwhile ends it first (OnMailShow), and the
-- mailbox then opens as it always does.
-------------------------------------------------------------

-- What the preview put aside, given back when it ends: the tab the next
-- mailbox opens on, and the per-session drag override (a drag of the preview
-- window is not one). And the options' window it opened beside, which a
-- reset places it beside again (UI.ResetWindowGeometry).
local previewKeep = { tab = nil, freeMoved = false, opener = nil }

local function PreviewSendEnter(self)
  if not UI._state.preview then return end
  -- A tab that does nothing does not light up.
  local theme = ns.Theme
  if theme and theme.SetPlateHover and not self.__setSelectedOverride then
    theme.SetPlateHover(self, false)
    if theme.DimCaption then theme.DimCaption(self) end
  end
  if not (GameTooltip and theme) then return end
  theme.TipBegin(self, "ANCHOR_BOTTOM")
  theme.TipTitle(L("PREVIEW_SEND_OFF"))
  GameTooltip:Show()
end

local function PreviewSendLeave(self)
  if not UI._state.preview then return end
  local theme = ns.Theme
  if theme and theme.DimCaption and not self.__setSelectedOverride then theme.DimCaption(self) end
  if GameTooltip then GameTooltip:Hide() end
end

-- The words that say the window is the preview, on (`on`) or off: the title,
-- and the Send tab greyed in its caption and its alpha together. A skin that
-- owns the tabs' look (a host UI's override) keeps its caption and the alpha
-- alone greys it. Its tooltip hooks go on at the first preview, after every
-- skin has dressed the tab.
local function MarkPreview(frame, on)
  local theme = ns.Theme
  if frame.TitleText then
    frame.TitleText:SetText(L(on and "FRAME_TITLE_PREVIEW" or "FRAME_TITLE"))
    -- A creative style sizes art to the title (a nameplate, whether an
    -- emblem fits beside it): laid out again for the new width.
    local styles, art = ns.CreativeStyles, frame.__pbCreativeArt
    if styles and type(styles.Layout) == "function" and art then pcall(styles.Layout, art) end
  end
  local tab = frame.TabButtons and frame.TabButtons.send
  if not tab then return end
  if on and not tab.__pbPreviewHooked then
    tab.__pbPreviewHooked = true
    tab:HookScript("OnEnter", PreviewSendEnter)
    tab:HookScript("OnLeave", PreviewSendLeave)
  end
  tab:SetAlpha(on and 0.45 or 1)
  if on then
    if theme and theme.DimCaption and not tab.__setSelectedOverride then theme.DimCaption(tab) end
  elseif theme and theme.SetTabSelected then
    -- Its own look back, through whoever paints it.
    theme.SetTabSelected(tab, tab.isSelected)
  end
end

-- The window back where it is kept, once the preview that stood it beside
-- the options is over: the spot the player keeps it at when it floats free,
-- or where BuildFrame first puts it. Hidden, and no mailbox open: the next
-- open docks it or holds it there, as it would have.
local function KeptPlace(frame)
  local store = UI._windowStore
  frame:ClearAllPoints()
  if store and type(store.x) == "number" and type(store.y) == "number" then
    frame:SetPoint("CENTER", UIParent, "CENTER", store.x, store.y)
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
  end
  local helpers = WindowHelpers()
  if helpers and helpers.PinFrameTopLeft then helpers.PinFrameTopLeft(frame) end
  if helpers and helpers.KeepOnScreen then helpers.KeepOnScreen(frame) end
end

-- The preview ends: the mode first, while the window is still the preview,
-- then the samples (without the list being drawn again for a window about
-- to close; its next show draws it), then the marks, then the window.
-- Idempotent, and safe from inside the window's own OnHide and from the
-- mode's own end.
local previewEnding = false
local function EndPreview()
  local st = UI._state
  if not st.preview or previewEnding then return end
  previewEnding = true
  local arrange, panel, collect = ns.Arrange, CollectPanel(), ns.CollectTab
  local ok, err = true, nil
  if arrange and arrange.LeaveIf and panel then ok, err = pcall(arrange.LeaveIf, panel) end
  -- The samples go, unseen: the window is going with them.
  if panel and collect and collect.SetSamples then
    local done, why = pcall(collect.SetSamples, panel, false, true)
    if ok and not done then ok, err = done, why end
  end
  previewEnding = false
  st.preview = false
  if previewKeep.tab then st.activeTab = previewKeep.tab end
  st.freeMoved = previewKeep.freeMoved and true or false
  previewKeep.tab, previewKeep.freeMoved, previewKeep.opener = nil, false, nil
  local frame = UI._frame
  if frame then
    MarkPreview(frame, false)
    st.visible = false
    if frame:IsShown() then frame:Hide() end
    -- Back where it is kept, after the hide. `previewPlaced` stays set until
    -- a mailbox shows the window (OnMailShow): this can run inside the hide
    -- (Escape), before the persistence's own hide hook, which must not write
    -- the preview's place as the window's.
    KeptPlace(frame)
  end
  UI.TestMailChanged()
  -- A failed leave is said where errors are read, once the preview is put
  -- away regardless.
  if not ok and ns.NoteError then ns.NoteError(err) end
  if not ok and type(geterrorhandler) == "function" then geterrorhandler()(err) end
end

function UI.IsPreview()
  return UI._state.preview == true
end

-- The arrange mode ended (Core/Arrange.lua, through the Mail tab's host).
-- The preview window stays, as Test mail's: nothing to do but say so where
-- it is said.
function UI.PreviewModeEnded()
  if UI._state.preview then UI.TestMailChanged() end
end

-- Whether the Mail tab lists sample mail: the preview window, or Test mail
-- at a mailbox.
function UI.IsTestMail()
  if UI._state.preview then return true end
  local panel = CollectPanel()
  return panel ~= nil and panel._preview == true
end

-- Test mail switched, from the options (`opener`: their window, which the
-- preview opens beside) or the arrange mode's overview (no `opener`): the
-- one that turned it on is what ends it (section 5c, `testBy`). Away from a
-- mailbox, on opens the preview window and off closes it. At a mailbox it
-- is the Mail tab's list, brought forward to show it; while Postbox is
-- collecting or deleting it waits, as Reset does, and says so in chat.
-- Answers whether Test mail now stands as asked.
function UI.SetTestMail(on, opener)
  on = on and true or false
  local st = UI._state
  if UI.IsTestMail() == on then return true end
  if not st.mailboxOpen then
    if on then
      UI.OpenPreview(false, opener)
    else
      EndPreview()
    end
    return UI.IsTestMail() == on
  end
  if on and UI.ResetBlockedBy() == "collect" then
    if ns.Print then ns.Print(L("MSG_TEST_MAIL_WAIT")) end
    UI.TestMailChanged()
    return false
  end
  local panel, collect = CollectPanel(), ns.CollectTab
  if not (panel and collect and collect.SetSamples) then return false end
  if on and st.activeTab ~= "collect" then UI.SelectTab("collect") end
  if on then st.testBy = opener and "options" or "arrange" end
  collect.SetSamples(panel, on)
  UI.TestMailChanged()
  return UI.IsTestMail() == on
end

-- The options closed (OptionsPanel, PanelHide), not merely stepped aside
-- for the arrange mode: Test mail they turned on ends with them -- away
-- from a mailbox, the preview window with it.
function UI.OptionsClosed()
  if UI._state.testBy ~= "options" or not UI.IsTestMail() then return end
  UI.SetTestMail(false)
end

-- Whether `window` is the Postbox window put away for good: hidden, with
-- neither a mailbox nor the preview keeping it. The arrange mode asks as it
-- ends (AR.Leave): the options it stepped aside for then close rather than
-- come back over an empty screen.
function UI.WindowGone(window)
  local frame, st = UI._frame, UI._state
  if not frame or window ~= frame then return false end
  return not frame:IsShown() and not st.mailboxOpen and not st.preview
end

-- Test mail came on or went off, however: the arrange mode's overview, the
-- options' switch and the status line show it as it now is. Off, nothing
-- turned it on any more.
function UI.TestMailChanged()
  local on = UI.IsTestMail()
  if not on then UI._state.testBy = nil end
  local arrange = ns.Arrange
  if arrange and arrange.PreviewChanged then arrange.PreviewChanged(CollectPanel(), on) end
  local options = ns.OptionsPanel
  if options and type(options.RefreshControls) == "function" then options.RefreshControls() end
  RenderStatus()
end

-------------------------------------------------------------
-- 6. Construction
--
-- The main window must keep using a Blizzard window template that supplies
-- TitleText, CloseButton, Inset and NineSlice: both skins re-point or strip
-- those by name, and the options panel and the recipient manager use the same
-- template, which is what makes the three windows match. Compatibility
-- constraint, not a design preference.
-------------------------------------------------------------

local WINDOW_TEMPLATE = "BasicFrameTemplateWithInset"

local function OpenOptions()
  -- Postbox's own window, never a Blizzard context menu: menu frames are
  -- Compositor-guarded (CreateTexture is disallowed on them) and the only route
  -- to their submenu panels taints Blizzard's menu pipeline. See COMBAT_TAINT.md.
  -- Right of this window, where it stands now: in its panel slot when docked.
  -- While a window arranges, the click finishes arranging first and the
  -- options come back where they stood, or open (OptionsPanel.Toggle).
  local panel = ns.OptionsPanel
  if panel and panel.Toggle then panel.Toggle(UI._frame, "main") end
end

-- The cog, on `frame`'s title bar; `onClick` what a click on it does, the
-- options right of this window where it is not given. Mail Memory's window
-- wears the same one (UI.BuildOptionsButton), so the two cogs look and
-- answer alike in every style.
local function BuildOptionsButton(frame, theme, onClick)
  local button = CreateFrame("Button", nil, frame)
  button:SetSize(18, 18)
  -- Two different title bars, two different centres: a HOST skin rebuilds
  -- the bar and -4 sits level with its title text, while the stock template
  -- keeps its own TitleText higher and -4 reads a couple of pixels low
  -- beside it.
  --
  -- The test is the host UI, not ns.Skin: the Postbox style claims ns.Skin
  -- too and seats the cog on its own title strip (Core/Skin_Postbox.lua), so
  -- it belongs with the stock case -- reading ns.Skin alone dropped the
  -- cog two pixels. Host globals are settled at login, well before a
  -- mailbox can build this frame. The Blizzard style's skin seats it as the
  -- stock case too (Theme.NativeLook).
  local hostBar = (not ns.Theme.NativeLook() and (_G.EllesmereUI or _G.ElvUI)) and true or false
  button:SetPoint("TOPLEFT", frame, "TOPLEFT", 5, hostBar and -4 or -2)
  button:SetFrameLevel(frame:GetFrameLevel() + 20)

  -- The game's gear, where no style dresses the windows (the Blizzard look,
  -- or a host skin standing down), and the house cog (Theme.GLYPHS "cog",
  -- its 12-unit master at 12, three units in on the 18-unit button, level
  -- with the arrange mark beside it) where one does. Theme.PaintCog shows
  -- the one in force.
  button.icon = button:CreateTexture(nil, "ARTWORK")
  button.icon:SetAllPoints()
  button.icon:SetTexture("Interface\\Buttons\\UI-OptionsButton")
  button.glyph = theme and theme.Glyph and theme.Glyph(button, "cog", 12, "ARTWORK") or nil
  if button.glyph then
    -- Centred on the button on whole screen pixels wherever the button
    -- stands (Theme.SeatGlyph), at any UI scale.
    if theme.SeatGlyph then
      theme.SeatGlyph(button.glyph, button)
    else
      button.glyph:SetPoint("CENTER", button, "CENTER", 0, 0)
    end
    button.glyph:Hide()
  end

  -- The game's glow on the gear shape itself rather than a square box round
  -- a round icon: shown only where no style dresses the windows (Theme.PaintCog).
  button:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton")
  local highlight = button:GetHighlightTexture()
  if highlight then highlight:SetBlendMode("ADD") end

  -- While this release's What's new is unread (Core/WhatsNew.lua, section
  -- 5): the Mail tab's own dot (TAB_DOT, in the tab caption's font) in the
  -- accent's mark tone, its middle 2 units in from the cog's top right
  -- corner, so its ink stays on the cog's own box, clear of the arrange
  -- key beside it. A string on the cog itself: no frame, no size, no
  -- anchor of the cog's changes, and it never takes the pointer.
  -- Theme.PaintCog shows, tints or hides it with the cog; a skin restyles
  -- it there, as `button.newsDot`.
  button.newsDot = theme and theme.CreateText and theme.CreateText(button, "tab", "OVERLAY") or nil
  if button.newsDot then
    button.newsDot:SetText(TAB_DOT)
    button.newsDot:SetPoint("CENTER", button, "TOPRIGHT", -2, -2)
    button.newsDot:Hide()
  end

  -- Chrome, as the arrange mark beside it: grey at rest, brighter under the
  -- pointer, and the accent only while the options window is open
  -- (Theme.PaintCog, which Theme.RepaintCog runs again for both cogs as
  -- that window opens and closes, and after the palette, the accent or the
  -- strip moved).
  button.hover = false
  if theme and theme.PaintCog then theme.PaintCog(button) end

  button:SetScript("OnClick", onClick or OpenOptions)
  button:SetScript("OnEnter", function(self)
    local T = ns.Theme
    self.hover = true
    if T and T.PaintCog then T.PaintCog(self) end
    UI.CogTip(self)
  end)
  button:SetScript("OnLeave", function(self)
    self.hover = false
    local T = ns.Theme
    if T and T.PaintCog then T.PaintCog(self) end
    if GameTooltip then GameTooltip:Hide() end
  end)

  return button
end
UI.BuildOptionsButton = BuildOptionsButton

-- A cog's tooltip, from the state as it is now: built as the pointer
-- arrives, and again by Theme.RepaintCog as the options window opens or
-- closes under a pointer resting on it, so the click's hint always says
-- what the next click does, however the window came or went.
function UI.CogTip(self)
  local T = ns.Theme
  if not (GameTooltip and T) then return end
  T.TipBegin(self, "ANCHOR_RIGHT")
  T.TipTitle(L("OPTIONS_TITLE"))
  -- What the dot means, while it shows: the dot, then "What's new?
  -- Postbox 2.0", from the window's own title and release heading.
  local dot = self.newsDot
  local news = ns.WhatsNew
  if dot and dot:IsShown() and news and news.NewsKey and T.GetAccentTone then
    local r, g, b = T.GetAccentTone("mark")
    T.TipLine(("|cff%02x%02x%02x%s|r %s %s"):format(
      math.floor((r or 1) * 255 + 0.5), math.floor((g or 1) * 255 + 0.5),
      math.floor((b or 1) * 255 + 0.5), TAB_DOT,
      L("WHATSNEW_TITLE"), LF("WHATSNEW_RELEASE", news.NewsKey())))
  end
  -- The gesture, muted after the blank line as the arrange mark's is: the
  -- title already says what opens. The click toggles: with the options
  -- on screen it closes them (OptionsPanel.Toggle; options stepped aside
  -- for the arrange mode are hidden, and come back).
  local open = _G.PostboxOptionsFrame
  T.TipHint(L((open and open:IsShown()) and "OPTIONS_COG_TOOLTIP_CLOSE" or "OPTIONS_COG_TOOLTIP"))
  GameTooltip:Show()
end

-- The cog on a style's own title strip (the Postbox style's, on this
-- window and Mail Memory's): 5 units in, its top on a whole unit, the
-- strip's spare height split with an odd unit under it (on the 25-unit
-- strip, 3 above and 4 below). Centred by its middle it stood on half a
-- unit, and its 12-unit glyph, and the arrange mark anchored beside it,
-- on half a pixel. The arrange key follows it (BuildArrangeButton).
function UI.SeatCog(button, strip)
  if not (button and strip) then return end
  local spare = (strip:GetHeight() or 0) - (button:GetHeight() or 18)
  button:ClearAllPoints()
  button:SetPoint("TOPLEFT", strip, "TOPLEFT", 5, -math.floor(spare / 2))
  -- Its glyph, and the arrange key's mark beside it, where they stand now.
  local T = ns.Theme
  if T and T.ReseatGlyphs then T.ReseatGlyphs() end
end

-- The cog key, right of the cog and anchored TO it by its left edge, so it
-- stands level with the cog in every look -- the skins move the cog, and it
-- follows -- and widens to the right into Done while the mode is open. It
-- arranges the Mail tab's rows and buttons, bringing that tab forward from
-- the Send tab first (Core/Arrange.lua). Nothing at all without that file:
-- it is new in 1.50, and a /reload does not load a new file.
local function BuildArrangeButton(frame)
  local arrange = ns.Arrange
  if not (arrange and arrange.BuildToggle and frame.OptionsButton) then return nil end
  return arrange.BuildToggle(frame, function(button)
    -- AR.COG_GAP clear of the cog's box (the key at rest is Arrange's
    -- AR.KEY_W, its mark centred on it).
    button:SetPoint("LEFT", frame.OptionsButton, "RIGHT", arrange.COG_GAP or 1, 0)
  end, function()
    if UI._state.activeTab ~= "collect" then UI.SelectTab("collect") end
    local panel, collect = CollectPanel(), ns.CollectTab
    if not (panel and collect and collect.ArrangeHost) then return nil end
    return collect.ArrangeHost(panel)
  end)
end

-- Every way into Mail Memory, while a mailbox is open (Core/MailMemory.lua's
-- Toggle): this window's Mail tab already shows the other characters, so it
-- comes forward with the character list open under its button.
-- Frozen: Core/OptionsPanel.lua calls this when Mail Memory is switched on
-- or off. The Mail tab's picker and search toggle come and go with it, and
-- the memory's own window closes when there is no memory to show.
function UI.RefreshMemoryState()
  local panel, collect = CollectPanel(), ns.CollectTab
  if panel and collect and collect.RefreshOthers then collect.RefreshOthers(panel) end
  local memory = ns.MailMemory
  if memory and memory._frame and not UI.GetOption("mailMemory") then memory._frame:Hide() end
  -- s43: switched off, the visits it does not record leave no auction's end
  -- countable as ended later (MailMemory's MM.Owned.Forget).
  if memory and memory.Owned and memory.Owned.Forget and not UI.GetOption("mailMemory") then
    pcall(memory.Owned.Forget)
  end
end

function UI.ShowCharacterPicker()
  local frame = UI._frame
  if not (frame and frame:IsShown()) then return end
  if UI._state.activeTab ~= "collect" then UI.SelectTab("collect") end
  local panel, collect = CollectPanel(), ns.CollectTab
  if not (panel and collect and collect.OpenPicker) then return end
  -- A frame later: the tab has only just been laid out, and the list hangs
  -- from its button.
  C_Timer.After(0, function() collect.OpenPicker(panel) end)
end

local function BuildFrame()
  if UI._frame then return end

  local theme = ns.Theme
  local helpers = WindowHelpers()
  local metrics = (theme and theme.Metrics) or {}
  -- The vertical chain, from the one function that owns it (section 4).
  local inset, titleGap, tabHeight, tabGap = ChromeChain()
  -- `gap` is now horizontal only: the space BETWEEN the two tabs. The vertical
  -- gaps have their own names above, because they mean different things.
  local gap = tonumber(metrics.gap) or 8

  local store = ns.Store
  local windowStore = (store and store.EnsurePath and store.EnsurePath("profile.window", {})) or {}
  -- Published for the one write outside this function: a floor change
  -- (RefreshCollectCategoryButtons) that moves the window has to save the
  -- height it moved to, or the next open clamps back to the old one.
  UI._windowStore = windowStore

  local frame = CreateFrame("Frame", "PostboxFrame", UIParent, WINDOW_TEMPLATE)
  -- The default size IS the derived minimum: the window opens at its floor.
  -- Nothing here is free to choose a height.
  frame:SetSize(DEFAULT_WIDTH, BaseMinHeight())
  frame:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  frame:SetScript("OnMouseDown", function(self) self:Raise() end)
  frame:Hide()

  -- The resize bounds are applied once the panels exist, at the foot of this
  -- function, because they are derived from what those panels need.

  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(self)
    self:StartMoving()
    -- In grid mode a drag is a per-session override: honour the new spot until
    -- the mailbox is reopened, then return to the slot.
    UI._state.freeMoved = true
    -- Off the slot, the slot keeps no room for it.
    SyncSlotWidth()
  end)
  -- The foundation layer's persistence replaces this handler and chains to it,
  -- so the window still stops moving if that layer is ever unavailable.
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

  if theme and theme.ApplyFrameTheme then theme.ApplyFrameTheme(frame) end
  if helpers and helpers.RegisterEscClose then helpers.RegisterEscClose(frame) end

  -- Escape closes Postbox through UISpecialFrames, which only hides our overlay
  -- -- the mailbox interaction would otherwise stay open invisibly (and in
  -- combat stay stuck until combat ends). So a hide while the mailbox is still
  -- open closes the mailbox too, exactly as the close button does.
  --
  -- Crucially the close is DEFERRED by a frame. Escape runs through Blizzard's
  -- secure CloseSpecialWindows, which calls our insecure OnHide inline; closing
  -- the mailbox synchronously from there taints that secure keypath and breaks
  -- the NEXT in-combat mailbox open. A zero-second timer decouples it from the
  -- keypress. OnMailClosed clears mailboxOpen before it hides the frame, so a
  -- normal close never schedules a redundant one.
  frame:HookScript("OnHide", function()
    UI._state.visible = false
    -- The preview window (section 5c) ends however it is hidden, and has no
    -- mailbox to close.
    if UI._state.preview then
      EndPreview()
      return
    end
    if not UI._state.mailboxOpen then return end
    if C_Timer and type(C_Timer.After) == "function" then
      C_Timer.After(0, function()
        if UI._state.mailboxOpen then CloseMailbox() end
      end)
    else
      CloseMailbox()
    end
  end)

  -- Title.
  if frame.TitleText then
    frame.TitleText:SetText(L("FRAME_TITLE"))
    frame.TitleText:ClearAllPoints()
    if frame.TitleBg then
      frame.TitleText:SetPoint("CENTER", frame.TitleBg, "CENTER", 0, 0)
    else
      frame.TitleText:SetPoint("TOP", frame, "TOP", 0, -11)
    end
  end

  -- The close button ends the mail session rather than just hiding the overlay;
  -- in the preview window (section 5c) it only closes the window.
  if frame.CloseButton then
    frame.CloseButton:SetScript("OnClick", function()
      if UI._state.preview then
        EndPreview()
        return
      end
      CloseMailbox()
    end)
  end

  -- Status line: top-right of the title bar, left of the close button. Secondary
  -- metadata, so it takes the secondary text role -- never the disabled font,
  -- which would render the most informative line on screen as inactive. No
  -- width is set: an unconstrained font string cannot clip a long translation.
  if theme and theme.CreateText then
    frame.Status = theme.CreateText(frame, "secondary", "OVERLAY")
  end
  if frame.Status then
    frame.Status:SetJustifyH("RIGHT")
    frame.Status:SetWordWrap(false)
    if frame.CloseButton then
      frame.Status:SetPoint("RIGHT", frame.CloseButton, "LEFT", -8, 0)
    else
      frame.Status:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -30, -10)
    end
    -- Bounded on the left as well: an unconstrained string cannot clip, but
    -- it CAN run leftward under the centred window title -- which the
    -- last-visit summary, the longest line this label ever carries, did.
    -- Bounded, it says as much of itself as fits (section 3a).
    if frame.TitleText then
      frame.Status:SetPoint("LEFT", frame.TitleText, "RIGHT", 10, 0)
    else
      frame.Status:SetPoint("LEFT", frame, "CENTER", 30, 0)
    end
    frame.Status:SetText("")
    -- It stands on the title strip, which the window's opacity can make
    -- nearly clear: a plate of its own under its words where the strip
    -- cannot carry it (Theme.OnWindow), none where it can.
    if theme.OnWindow then theme.OnWindow(frame.Status, "strip", "RIGHT") end

    -- What the line leaves out where it is short is still worth reading, so
    -- a hover region over the label offers the full line. Inert whenever
    -- the text fits.
    local statusHover = CreateFrame("Frame", nil, frame)
    statusHover:SetAllPoints(frame.Status)
    -- The label's room moves with the window's width (and the title's):
    -- the frame laid over it hears that, and the line is fitted again.
    statusHover:SetScript("OnSizeChanged", function() UI.RefitStatus() end)

    -- Motion only, and NEVER EnableMouse: this frame lies across the right
    -- half of the title bar, and the window is dragged from the title bar.
    -- `EnableMouse(true)` turns on clicks AND motion, and following it with
    -- SetMouseClickEnabled(false) does not reliably give the mouse-down
    -- back to the parent -- so the one strip of title bar this frame covers
    -- was the one strip the window could not be dragged by. The granular
    -- setters alone leave the click path untouched from the start.
    --
    -- Guarded, and with a propagation fallback: both setters are modern
    -- additions, and a client with neither must end up with a frame that
    -- takes no mouse at all rather than one that eats drags.
    if statusHover.SetMouseMotionEnabled and statusHover.SetMouseClickEnabled then
      statusHover:SetMouseClickEnabled(false)
      statusHover:SetMouseMotionEnabled(true)
      -- Refused in combat: a window built mid-fight is given it as the
      -- fight ends (Helpers.PassClicks).
      ns.Core.UI.Helpers.PassClicks(statusHover)
    else
      statusHover:EnableMouse(false)
    end
    statusHover:SetScript("OnEnter", function(self)
      local label = frame.Status
      local text = label and label:GetText() or ""
      if text == "" then return end
      -- The whole line where the label says less of it (section 3a).
      local short = text == status.rendered and status.full ~= text
      if short then text = status.full end

      -- A list the game has not sent, while the line says so (its summary
      -- layer shows: no run's line over it, no Test mail, no preview): why,
      -- what the list is, what Postbox does, how much Mail Memory expects,
      -- and once asking again has failed, what a /reload does. Nothing else
      -- is said with it, as the line says nothing else.
      local state = UI._state
      local late = state.late ~= nil and state.mailboxOpen and not state.inboxSeen and state.late or nil
      if late and not status.activity and not status.outcome and not state.preview and not UI.IsTestMail() then
        theme.TipBegin(self, "ANCHOR_BOTTOMRIGHT")
        theme.TipTitle(text)
        theme.TipLine(L(late == "failed" and "LIST_TIP_NOT_SENT" or "LIST_TIP_NOT_YET"))
        theme.TipLine(L("LIST_TIP_LAST"))
        if late ~= "failed" then theme.TipLine(L("LIST_TIP_ASKING")) end
        if state.lateExpect then theme.TipLine(ns.Plural("LIST_TIP_EXPECT", state.lateExpect)) end
        if late == "failed" then theme.TipNote(L("LIST_TIP_RELOAD")) end
        GameTooltip:Show()
        return
      end

      -- Four things worth a tooltip: a line said in part or cut (the whole
      -- text), full bags (what waits for room, and what brings it back),
      -- a stuck count (WHICH mails, one line each, in the same words the
      -- row tooltips use), and slots kept free (how many mails wait, and
      -- where the setting is). The details come from the registry's
      -- validated read, so this list and the row triangles can never
      -- disagree.
      local mail = ns.MailService
      local details = mail and type(mail.StuckDetails) == "function"
        and mail.StuckDetails() or nil
      local full = mail and type(mail.BagsFull) == "function" and mail.BagsFull()
      local truncated = short or (label.IsTruncated and label:IsTruncated())
      -- The kept slots' sentence only under the outcome it was said for:
      -- Test mail and the preview write their own line over it.
      local kept = status.kept
      if kept and (UI._state.preview or UI.IsTestMail()) then kept = nil end
      -- The mail All mail left by "All mail takes" ("Not taken: 3", the
      -- line's note, section 3a): where the setting is, while the line says
      -- it. Found in the line as it is now, so a later outcome, a run or
      -- Test mail's own line never carries it.
      local left = StatusFit.note
      if left and not (status.full or ""):find(left, 1, true) then left = nil end
      if not details and not full and not truncated and not kept and not left then return end

      -- The house's (Theme section 5b): what waits for room muted, as All
      -- mail's tooltip says it; each stuck mail's reason in the warning
      -- tone, as its row's says it; the click muted after the blank line.
      theme.TipBegin(self, "ANCHOR_BOTTOMRIGHT")
      theme.TipTitle(text)
      -- Why that mail stayed (one sentence, true of both forms: only other
      -- players' kind unticked, or any other), then where the setting is, a
      -- footnote under it (Theme.TipNote), as the kept slots' is.
      if left then
        theme.TipLine(L("STATUS_LEFT_WHY"))
        theme.TipNote(L("STATUS_LEFT_WHERE"))
      end
      if full then
        local muted = theme.TIP_MUTED
        GameTooltip:AddLine(L("BAGS_FULL_TIP"), muted, muted, muted, true)
      end
      if details then
        for i = 1, #details do
          local d = details[i]
          local line = d.subject
          if line == "" then line = d.sender
          elseif d.sender ~= "" then line = d.sender .. " - " .. d.subject end
          theme.TipLine(line)
          if d.reason then
            theme.TipLine(theme.TipTone("warning", LF("STUCK_LINE", d.reason)))
          end
        end
      end
      -- The kept slots: the chat's sentence, then where the setting is, a
      -- footnote under it (Theme.TipNote: muted, a size under).
      if kept then
        theme.TipLine(kept)
        theme.TipNote(L("STATUS_KEPT_FREE_WHERE"))
      end
      if details then
        local collect = ns.CollectTab
        local on = collect and collect.StuckFilterOn and collect.StuckFilterOn(CollectPanel())
        theme.TipHint(L(on and "STUCK_FILTER_OFF_TIP" or "STUCK_FILTER_ON_TIP"))
      end
      GameTooltip:Show()
    end)
    statusHover:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- A click on "Stuck: N" narrows the inbox to those mails, and back. The
    -- press also reaches the title bar, which drags the window from it: a
    -- press that moved is a drag, and a drag is not a click.
    statusHover:SetScript("OnMouseDown", function(self)
      self._downX, self._downY = GetCursorPosition()
    end)
    statusHover:SetScript("OnMouseUp", function(self, button)
      if button ~= "LeftButton" then return end
      local x, y = GetCursorPosition()
      local dx, dy = (x or 0) - (self._downX or x or 0), (y or 0) - (self._downY or y or 0)
      self._downX, self._downY = nil, nil
      if dx * dx + dy * dy > 16 then return end
      local mail = ns.MailService
      local stuck = mail and type(mail.StuckCount) == "function" and mail.StuckCount() or 0
      if stuck == 0 then return end
      local collect = ns.CollectTab
      if not (collect and collect.ToggleStuckFilter) then return end
      -- From the Send tab the click means "show me them": the Mail tab comes
      -- forward with the filter on, never off where nobody can see it.
      if UI._state.activeTab ~= "collect" then
        UI.SelectTab("collect")
        collect.ToggleStuckFilter(CollectPanel(), true)
      else
        collect.ToggleStuckFilter(CollectPanel())
      end
      -- The tooltip, still up under the pointer, says what the next click
      -- does: built again from the filter as it is now.
      if GameTooltip:IsOwned(self) then
        local enter = self:GetScript("OnEnter")
        if enter then enter(self) end
      end
    end)
    frame.StatusHover = statusHover
  end

  frame.OptionsButton = BuildOptionsButton(frame, theme)
  frame.ArrangeButton = BuildArrangeButton(frame)

  -- Resize grip. The foundation layer debounces the size write, so a drag does
  -- not write saved variables sixty times a second; the stop callback only runs
  -- on release. The start callback is what makes the GRIP WIN over the message
  -- box's elastic extension: see AdoptTransientHeight.
  if helpers and helpers.CreateResizeButton then
    local function OnResizeStop(resized)
      -- A press that never moved is not a resize. Give the adopted extension
      -- back BEFORE anything saves -- otherwise a mis-click on the grip while a
      -- long message stands writes base+extension to disk as the chosen height
      -- -- and tell the compose screen its baseline is unchanged, so the
      -- release does not convert the standing extension into slack either.
      local st = UI._state
      local h = (resized and resized.GetHeight) and resized:GetHeight() or nil
      local bareClick = st.adoptedAtHeight ~= nil and h ~= nil
        and h - st.adoptedAtHeight < 0.5 and st.adoptedAtHeight - h < 0.5
      if bareClick then st.bodyH = st.adoptedBodyH or 0 end
      st.adoptedBodyH, st.adoptedAtHeight = nil, nil
      -- The same for the width a raised floor lent: a drag that left the
      -- width as it was leaves it on loan, and it still goes back.
      local w = (resized and resized.GetWidth) and resized:GetWidth() or nil
      if st.adoptedAtWidth ~= nil and w ~= nil
          and w - st.adoptedAtWidth < 0.5 and st.adoptedAtWidth - w < 0.5 then
        st.extraW = st.adoptedExtraW or 0
      end
      st.adoptedExtraW, st.adoptedAtWidth = nil, nil
      -- The drag was held to the floor as it stood at the press; one raised
      -- since (a count gaining a digit mid-drag) is met now.
      if w ~= nil and w < MinWindowWidth() then ApplyResizeBounds() end
      if helpers.SaveFramePosition and not UI._state.previewPlaced then
        helpers.SaveFramePosition(resized, windowStore)
      end
      UI.ApplyWindowLayout()
      -- Last, and after the re-dock: the compose screen re-reads its baseline
      -- from the size the user settled on, at the position it settled at.
      local send = ns.SendTab
      if send and send.SuspendElastic then send.SuspendElastic(false, bareClick) end
    end

    -- Right-click on the grip: the size the window opens at for a player who
    -- has never touched it -- the default width and the derived floor, which
    -- is the smallest size the screens fit in -- through the same release
    -- path a drag takes, so it is saved, re-docked and re-read the same way.
    -- Where the Mail tab's top row has raised the width's floor, the window
    -- stands on that instead, on loan, and comes back to the default width
    -- when the floor does.
    --
    -- (s32 widths, f78 "shift") A size the player kept (Shift-click,
    -- UI.KeepWindowSize) comes first: a right-click goes back to it, and
    -- from it, one more goes to the size above. Read before the extension
    -- is folded away, so "at it" is the size the player chose.
    local function OnResizeReset(target)
      local keptW, keptH = UI.KeptWindowSize()
      local toKept = keptW ~= nil and not UI.AtKeptSize(target)
      AdoptTransientHeight(target)
      helpers.PinFrameTopLeft(target)
      local chosen = toKept and keptW or DEFAULT_WIDTH
      local width = max(chosen, MinWindowWidth())
      target:SetSize(width, toKept and keptH or BaseMinHeight())
      UI._state.extraW = width - chosen
      -- A right-click is never a bare click: the height it sets is the
      -- player's even where it equals the one the press found (the kept
      -- height on the Send tab with the message box grown), so the box's
      -- extension is not handed back over it.
      UI._state.adoptedAtWidth, UI._state.adoptedAtHeight = nil, nil
      OnResizeStop(target)
      UI.GripHint(target.ResizeButton)
    end

    -- Shift-click on the grip: the window's size as it stands is kept
    -- as the player's own (UI.KeepWindowSize). Nothing moves; the hint says
    -- what was saved until the pointer leaves the grip.
    local function OnResizeKeep(target)
      UI.KeepWindowSize(target)
      UI.GripHint(target.ResizeButton, "saved")
    end

    -- The drag is free between the bounds. It stepped a row at a time for a
    -- while, so the window never stopped on part of one -- and it felt like
    -- a window that would not do what the hand asked. The floor and the
    -- ceiling are whole rows; between them the height is the player's.
    local function OnResizeSnap(_, height)
      return height
    end

    frame.ResizeButton = helpers.CreateResizeButton(frame, OnResizeStop,
      AdoptTransientHeight, DragMinHeight, OnResizeReset, OnResizeSnap, OnResizeKeep)
    -- The right-click cannot be discovered by looking: a small hint of the
    -- theme's own says the gestures, one to a line, quieter than a full
    -- tooltip (UI.GripHint: its lines made once, the kept size's line when
    -- the kept size changes). When it shows: UI.FollowGripHint.
    local grip = frame.ResizeButton
    if grip and ns.Theme and ns.Theme.ShowHint then
      UI.FollowGripHint(grip, UI.GripHint)
    end
  end

  -- Tab bar. One inset below the title bar, and the CONTENT inset on the left
  -- and right: the tabs share their edges with the screen they open (section 4,
  -- ContentInset) rather than running the full width of the window, which left
  -- them visibly wider than everything underneath them.
  local tabBarTop = TITLE_BAR_HEIGHT + titleGap
  local tabInset = ContentInset()
  frame.TabBar = CreateFrame("Frame", nil, frame)
  frame.TabBar:SetPoint("TOPLEFT", frame, "TOPLEFT", tabInset, -tabBarTop)
  frame.TabBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -tabInset, -tabBarTop)
  frame.TabBar:SetHeight(tabHeight)
  frame.TabBar:SetFrameLevel(frame:GetFrameLevel() + 9)
  if theme and theme.ApplyTabBarBg then theme.ApplyTabBarBg(frame.TabBar) end

  -- Content area: one tab panel at a time, filling everything below the bar.
  frame.Content = CreateFrame("Frame", nil, frame)
  frame.Content:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -(tabBarTop + tabHeight + tabGap))
  frame.Content:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)

  frame.TabButtons = {}
  frame.Tabs = {}

  for i = 1, #TAB_ORDER do
    local id = TAB_ORDER[i]
    local tab = theme and theme.CreateTab and theme.CreateTab("PostboxFrameTab" .. i, frame.TabBar)
    if tab then
      tab:SetText(L(TAB_LABEL_KEY[id]))
      tab:SetFrameLevel(frame:GetFrameLevel() + 10)
      -- Both skins match tabs by `tabId` and maintain `isSelected`; the theme
      -- gives every tab an `__activeBg` texture they can hide.
      tab.tabId = id
      if theme.StyleTab then theme.StyleTab(tab) end
      tab:SetScript("OnClick", ns.Guard(function() UI.SelectTab(id) end))
      frame.TabButtons[id] = tab
    end
  end

  -- The tabs divide the bar evenly at every window width. Edges are derived
  -- from the usable width rather than one width rounded and repeated: rounding
  -- discards up to a pixel per tab, so the last one stops short of the bar's
  -- edge and the row visibly drifts off-centre as the window is resized.
  local columns = {}
  local function LayoutTabs()
    local bar = frame.TabBar
    if not bar then return end

    local width = bar:GetWidth() or 0
    if width < 10 then
      -- The bar is anchored to the window's edges, so its measured width reads
      -- zero until the first layout pass. The window's own width is explicitly
      -- set, so derive from that and the very first paint is already correct --
      -- nothing may be positioned only by a deferred callback.
      width = (frame:GetWidth() or 0) - tabInset * 2
    end
    if width < 10 then return end

    local edges = theme and theme.ColumnEdges
        and theme.ColumnEdges(width, #TAB_ORDER, gap, columns)
    if not edges then return end

    for i = 1, #TAB_ORDER do
      local tab, column = frame.TabButtons[TAB_ORDER[i]], edges[i]
      if tab and column then
        tab:ClearAllPoints()
        tab:SetWidth(max(1, column.width))
        tab:SetPoint("TOPLEFT", bar, "TOPLEFT", column.left, 0)
      end
    end
  end

  frame.TabBar:SetScript("OnSizeChanged", LayoutTabs)
  frame:HookScript("OnShow", function()
    LayoutTabs()
    -- In addition to the synchronous pass, never instead of it: this one exists
    -- only to absorb a width change from the grid dock settling.
    if C_Timer and type(C_Timer.After) == "function" then C_Timer.After(0, LayoutTabs) end
  end)
  LayoutTabs()

  -- Published before the screens are built: a screen may reach the shell (for
  -- the status line, or to grow the window) from its own construction, and by
  -- this point every field it can legitimately want exists.
  UI._frame = frame

  local collect, send = ns.CollectTab, ns.SendTab
  frame.Tabs.collect = collect and collect.Build and collect.Build(frame.Content) or nil
  frame.Tabs.send    = send and send.Build and send.Build(frame.Content) or nil

  -- A SAVED size predates the current floor -- it was written by an older build,
  -- or under a locale whose fonts were shorter -- so it is clamped before it is
  -- restored as well as when it is written. Clamping only on save is what would
  -- let a user with a small stored size reopen straight back into the broken
  -- layout; ApplyResizeBounds below is the second line of the same defence, for
  -- a size that reaches the frame by any other route.
  local baseMin = BaseMinHeight()
  if type(windowStore.width) == "number" then
    local width = max(MIN_WIDTH, min(MAX_WIDTH, windowStore.width))
    -- The place is kept by the window's centre: a width raised to the floor
    -- (480 from before 2.1) moves the centre by half of what it gained, so
    -- the window keeps its left edge and grows to the right, as a drag does.
    if width > windowStore.width and type(windowStore.x) == "number" then
      windowStore.x = floor(windowStore.x + (width - windowStore.width) / 2 + 0.5)
    end
    windowStore.width = width
  end
  if type(windowStore.height) == "number" then
    windowStore.height = max(baseMin, min(max(MAX_HEIGHT, baseMin), windowStore.height))
  end

  if helpers and helpers.ApplyWindowPersistence then
    helpers.ApplyWindowPersistence(frame, windowStore, {
      minW = MIN_WIDTH, maxW = MAX_WIDTH,
      -- The base floor, not the current one: the persistence layer subtracts
      -- ALL of the compose screen's transient height -- the attachment row and
      -- the message extension both -- before it clamps and writes.
      minH = baseMin, maxH = max(MAX_HEIGHT, baseMin),
      extraHeightFn = TotalExtra,
      -- And the width a raised floor lent, so what is saved is the player's.
      extraWidthFn = function() return UI._state.extraW end,
      -- The preview beside the options is not where the window is kept.
      savePlace = function() return not UI._state.previewPlaced end,
    })
  end

  -- After the panels and after the restore: the floor is derived from the former
  -- and has to be able to correct the latter.
  ApplyResizeBounds()

  UI.SelectTab(UI._state.activeTab)

  -- Optional host-UI skin; a no-op unless EllesmereUI or ElvUI is installed.
  -- EllesmereUI decides at PLAYER_LOGIN on either backend, except when its
  -- skinning dispatcher is loaded and has not answered: then its watchdog
  -- decides five seconds on, and a mailbox opened sooner builds this window
  -- before the claim. A claim that lands late skins every window already
  -- built (Skin_EllesmereUI's Activate). The refresh hook is installed unconditionally and guarded inside, so a
  -- skin that arrives after the window was built still gets its passes.
  if ns.Skin and ns.Skin.Apply then ns.Skin.Apply(frame) end
  -- A skin that keeps a skin generation walks the window only when something
  -- new was tagged since its last walk (RefreshWindow); one without, every
  -- open, as before.
  frame:HookScript("OnShow", function(self)
    local skin = ns.Skin
    if not skin then return end
    if skin.RefreshWindow then skin.RefreshWindow(self)
    elseif skin.Refresh then skin.Refresh(self) end
  end)
end

-------------------------------------------------------------
-- 7. Mailbox session lifecycle
-------------------------------------------------------------

-- `reason` is "open" or "close": the compose screen keeps an unsent draft
-- across the gap between the two, and it needs to know which side of it this
-- is. The collect screen's search is cleared on the same close.
local function ResetDraft(reason)
  local panel, send = SendPanel(), ns.SendTab
  if panel and send and send.Reset then send.Reset(panel, reason) end
  if reason == "close" then
    local collectPanel, collect = CollectPanel(), ns.CollectTab
    if collectPanel and collect and collect.ClearSearch then collect.ClearSearch(collectPanel) end
  end
end

-- An open whose list never comes. The game's mail frame asks the server for
-- the inbox as it shows, and on a later open it asks again only once the
-- answer to its last request has landed: an answer that never lands leaves
-- every later open serving the game's last list, unasked, until a /reload.
-- So each open checks once, AFTER seconds on: when no MAIL_INBOX_UPDATE has
-- come by then and the visit is still open, Postbox asks once itself, with
-- the CheckInbox it already sends after a run (MailService.
-- RequestInboxRefresh, which keeps to the server's throttle). The answer is a
-- MAIL_INBOX_UPDATE that every listener receives, the game's own frame
-- included. Nothing of the game's mail code is written or hooked.
--   AFTER: 5 s, comfortably longer than a healthy first answer (a fraction of
--   a second), so a healthy open never asks; short enough that a list that
--   is not coming is asked for before the player reaches for /reload.
--   pending: checks started and not yet run. One function serves every open,
--   so no closure is made per open: a check that finds a later open's check
--   still to come belongs to a visit that has ended, and does nothing. Equal
--   waits run in the order they began, so the last to run is the current
--   open's, which then checks for itself.
--
-- An open that asks says so on the status line (UI.UpdateStatusSummary,
-- state.late) until its first update comes, and looks once more, AFTER
-- seconds after the ask has really gone out (at once, or when the
-- server's throttle lets the waiting retry send it): still nothing, and the
-- line names the /reload. A healthy open runs none of this.
--   lateVisit / lateDue: the visit that look is for and the GetTime() it is
--   due at. One function serves every stuck open, as Check does; the waits
--   differ (the throttle), so a look that runs early for the visit named, or
--   for another visit, is an ended visit's, and does nothing.
local InboxAsk = { AFTER = 5, pending = 0, lateVisit = nil, lateDue = 0 }

-- Mail Memory's count of this character's box (MM.Tally: with no list yet
-- this visit, the last visit's record and what was noted since) against the
-- game's own total, once per stuck open: kept only when Mail Memory is on
-- and expects more. A prediction, so the line says "about".
function InboxAsk.Gap(state)
  state.lateGap, state.lateExpect = nil, nil
  if not UI.GetOption("mailMemory") or type(GetInboxNumItems) ~= "function" then return end
  local memory = ns.MailMemory
  if not (memory and type(memory.Tally) == "function") then return end
  local tally = memory.Tally()
  local expect = tally and tonumber(tally.count) or 0
  local total = tonumber((select(2, GetInboxNumItems()))) or 0
  if expect > total then state.lateGap, state.lateExpect = expect - total, expect end
end

function InboxAsk.Check()
  local pending = InboxAsk.pending - 1
  InboxAsk.pending = pending
  if pending > 0 then return end
  local state = UI._state
  if not state.mailboxOpen or state.inboxSeen then return end
  local service = ns.MailService
  if service and type(service.RequestInboxRefresh) == "function" then
    local asked, wait = service.RequestInboxRefresh(state.visit)
    state.asked = asked
    if not asked then return end
    InboxAsk.Gap(state)
    state.late = "asking"
    local after = (tonumber(wait) or 0) + InboxAsk.AFTER
    InboxAsk.lateVisit, InboxAsk.lateDue = state.visit, GetTime() + after
    C_Timer.After(after, InboxAsk.Late)
    UI.UpdateStatusSummary()
  end
end

function InboxAsk.Late()
  local state = UI._state
  if InboxAsk.lateVisit ~= state.visit or GetTime() < InboxAsk.lateDue - 0.25 then return end
  InboxAsk.lateVisit = nil
  if not state.mailboxOpen or state.inboxSeen then return end
  state.late = "failed"
  UI.UpdateStatusSummary()
end

-- Mail that arrives while the window is open. The game lists the inbox as
-- the server last sent it, and the server sends it again only when asked
-- (CheckInbox), so a mail landing at an open mailbox is not listed until
-- something asks. UPDATE_PENDING_MAIL is the client's word that its
-- new-mail state changed; when it comes with HasNewMail() true, with the
-- window open on this visit's list and nothing at work on the mail, the
-- inbox is asked for once, through MailService.RequestInboxRefresh: the
-- server's throttle and its one waiting retry are that path's, and an
-- arrival inside the throttle joins the retry already waiting. No timer,
-- no repeat of its own.
--   Not asked: the window closed or hidden, the visit's first list not yet
--   come (the open's own request brings it), anything at work
--   (Mail.AtWork: a collect run, which asks again as it ends; a take, a
--   sweep, a return or delete pass; a command out with the server; a
--   send), Test mail, and HasNewMail() false or unreadable (the event also
--   comes when mail is read, and away from an arrival).
--   Nothing new since the last arrival's ask this visit: the same three
--   latest senders, the same total in the box, and HasNewMail() not seen
--   false in between. A CheckInbox and its answer change none of these --
--   they read no mail and bring none -- so an event the answer itself
--   might raise asks nothing, and the path cannot feed itself: every ask
--   after the visit's first needs mail come, read, taken or gone.
--   On the Send tab it asks: the Mail tab's dot says there that mail is
--   waiting, and the list is right the moment the tab is back. With
--   History, another box or a selection on the Mail tab (CT.ArrivalWaits)
--   it waits: History and another box until the way back to this box's
--   list (UI.ArrivalOwed); a selection, which the new count would let go,
--   until a collect of it asks as its run ends.
-- `arr`: the visit of the last ask (nil: none yet), what was read then
-- (total, a, b, c) and whether HasNewMail() has been read false since
-- (unread). `owed`: the visit an arrival waits in (nil: none).
InboxAsk.arr = { visit = nil, total = 0, a = nil, b = nil, c = nil, unread = false }
InboxAsk.owed = nil

-- -> HasNewMail() (true, false, or nil when unreadable) and the three
-- latest senders, read the one protected, secret-checked way Mail Memory
-- reads them (MM.ReadMailFlags).
function InboxAsk.Flags()
  local memory = ns.MailMemory
  if memory and type(memory.ReadMailFlags) == "function" then
    local hasNew, a, b, c = memory.ReadMailFlags()
    return hasNew, a, b, c
  end
  if type(HasNewMail) ~= "function" then return nil end
  local ok, flag = pcall(HasNewMail)
  if not ok or (type(issecretvalue) == "function" and issecretvalue(flag)) then return nil end
  return flag and true or false
end

-- The ask itself, once every rule has said yes.
function InboxAsk.Ask(state, service, total, a, b, c)
  local arr = InboxAsk.arr
  InboxAsk.owed = nil
  arr.visit, arr.total, arr.a, arr.b, arr.c, arr.unread = state.visit, total, a, b, c, false
  service.RequestInboxRefresh(nil, true)
end

-- -> the service, when the window is open on a live visit's list and
-- nothing is at work on the mail; else nil.
function InboxAsk.Free(state)
  if not (state.mailboxOpen and state.visible and state.inboxSeen) then return nil end
  local service = ns.MailService
  if not service or type(service.AtWork) ~= "function" then return nil end
  if service.AtWork() or service.Held() then return nil end
  return service
end

function InboxAsk.Arrived()
  local state = UI._state
  local service = InboxAsk.Free(state)
  if not service or type(GetInboxNumItems) ~= "function" then return end
  local arr = InboxAsk.arr
  local hasNew, a, b, c = InboxAsk.Flags()
  if hasNew ~= true then
    if hasNew == false and arr.visit == state.visit then arr.unread = true end
    return
  end
  local total = tonumber((select(2, GetInboxNumItems()))) or 0
  if arr.visit == state.visit and not arr.unread and total == arr.total
      and a == arr.a and b == arr.b and c == arr.c then
    return
  end
  local collect = ns.CollectTab
  local waits = collect and type(collect.ArrivalWaits) == "function" and collect.ArrivalWaits(CollectPanel())
  if waits then
    if waits == "view" then InboxAsk.owed = state.visit end
    return
  end
  InboxAsk.Ask(state, service, total, a, b, c)
end

-- The Mail tab back on this box's own list (CT.ArrivalBack): an arrival
-- that waited for it this visit is asked for, if nothing else keeps it.
function UI.ArrivalOwed()
  local state = UI._state
  if InboxAsk.owed == nil or InboxAsk.owed ~= state.visit then return end
  local service = InboxAsk.Free(state)
  if not service or type(GetInboxNumItems) ~= "function" then return end
  local collect = ns.CollectTab
  if collect and type(collect.ArrivalWaits) == "function" and collect.ArrivalWaits(CollectPanel()) then return end
  local _, a, b, c = InboxAsk.Flags()
  InboxAsk.Ask(state, service, tonumber((select(2, GetInboxNumItems()))) or 0, a, b, c)
end

-- A mailbox opened. Three different triggers report it -- MAIL_SHOW, the
-- interaction manager's show event for the mail interaction, and the native
-- frame being shown -- and they fire in different orders, and more than one of
-- them fires on a single open. They all converge here, and the full open path
-- runs once per session: a second trigger only re-asserts the two things a
-- second trigger can legitimately change.
local function OnMailShow()
  HideNativeMailFrame()

  -- A mailbox opening under the preview window (section 5c): the preview ends
  -- first -- its mode, its marks, the window -- and the open below runs from a
  -- closed window, exactly as any other.
  if UI._state.preview then EndPreview() end
  -- The window is itself again, its place its own to save.
  UI._state.previewPlaced = false

  if UI._state.mailboxOpen then
    -- Re-dock only: the full layout already ran for this open.
    if ShouldDock() then DockToSlot() end
    return
  end

  -- /postbox debug's record of this open (Postbox.lua, 5b): each stage's time,
  -- then what the next half minute of inbox updates costs. `mark` is nil when
  -- the record is unavailable, and every Stage call below is skipped with it.
  local perf = ns.Perf
  local mark = perf and type(perf.Open) == "function" and perf.Open() or nil

  UI._state.mailboxOpen = true
  -- From here on MailFrame's width may be Postbox's to keep (section 4).
  UI._state.mailSeen = true
  -- Until this visit's first MAIL_INBOX_UPDATE the client's inbox is not yet
  -- this visit's: it reads empty while a request for it is out, and when no
  -- request went out it is the game's last list, however old. Anything that
  -- would treat what it reads as a fact about the mailbox must wait until
  -- this flips (see UpdateStatusSummary's erasure).
  local state = UI._state
  state.inboxSeen = false
  state.visit = (state.visit or 0) + 1
  state.inboxUpdates, state.inboxFirst, state.asked, state.late = 0, nil, nil, nil
  state.openedAt = GetTime()
  -- One check of this open's list, later (InboxAsk, above).
  if C_Timer and type(C_Timer.After) == "function" then
    InboxAsk.pending = InboxAsk.pending + 1
    C_Timer.After(InboxAsk.AFTER, InboxAsk.Check)
  end
  SyncQuickAttachBaseline()
  BuildFrame()
  if mark then mark = perf.Stage("build", mark) end

  UI.ClearStatus()
  ResetDraft("open")
  if mark then mark = perf.Stage("draft", mark) end
  -- Re-assert the active tab on every open so the native send-mail state is
  -- re-armed; BuildFrame only selects a tab on the very first open.
  UI.SelectTab(UI._state.activeTab)
  UI.Show(true)
  -- Showing the window runs its OnShow hooks: the skin's refresh pass and the
  -- visible panel's own OnShow, which for the collect screen is a list refresh.
  if mark then mark = perf.Stage("select", mark) end
  -- Before the list refresh: the revived registry is what paints the row
  -- triangles on the very first build after a relog.
  local collectTab = ns.CollectTab
  if collectTab and type(collectTab.SeedStuckFromRecord) == "function" then
    collectTab.SeedStuckFromRecord()
  end
  -- Then what was refused for what the character held, weighed against what
  -- it holds now (MailService, the stuck registry's LIFETIME): a refusal
  -- that may no longer hold is let go before any row is drawn.
  local service = ns.MailService
  if service and type(service.StuckVisit) == "function" then service.StuckVisit() end
  if mark then mark = perf.Stage("seed", mark) end
  RefreshCollectPanel()
  UI.UpdateStatusSummary()
  -- After the refresh, which records the inbox counts this reads.
  UpdateCollectTabText()
  if mark then mark = perf.Stage("refresh", mark) end
  -- Dock last, now that both our window and the invisible MailFrame are shown
  -- and positioned.
  UI.ApplyWindowLayout()
  if mark then perf.Stage("layout", mark, true) end
  -- The update notice, beside the window where it now stands, when an update
  -- has one waiting (Core/WhatsNew.lua); otherwise one read, and nothing
  -- built. What's new never opens by itself: a dot on the cog points at it.
  local news = ns.WhatsNew
  if news and news.WindowShown then news.WindowShown(UI._frame) end
end

-- The mail session ended. MAIL_CLOSED and the interaction manager's hide event
-- both fire for one close, so this is idempotent.
local function OnMailClosed()
  -- A visit Postbox stepped aside from (UI.StepsAside) is over; the next
  -- open decides afresh.
  UI._state.aside = nil
  -- A close signal while the preview window is up closes no session: there is
  -- none (section 5c), and the preview is not a mailbox to put away.
  if UI._state.preview and not UI._state.mailboxOpen then return end

  -- The open's measuring window ends with the session (Postbox.lua, 5b). First,
  -- while the inbox can still be read, and a no-op on the second close signal.
  -- The close itself is timed too, in parts, on the same open's record: it
  -- began with Mail Memory's save if that ran first, and ends below.
  local perf = ns.Perf
  if perf and type(perf.CloseBegin) == "function" then perf.CloseBegin() end
  if perf and type(perf.Settle) == "function" then perf.Settle("closed") end

  if not UI._state.mailboxOpen and not UI._state.visible then return end

  -- Cleared before the frame is hidden: the OnHide hook reads this to decide
  -- whether Escape orphaned an open mailbox, and a normal close must not
  -- schedule a redundant one.
  UI._state.mailboxOpen = false
  UI._state.inboxSeen = false
  -- The per-session drag override ends with the session, so the window returns
  -- to its grid slot next time.
  UI._state.freeMoved = false

  -- Test mail goes with the window it shows in (section 5c), unseen: the
  -- inbox's own list is there again for the next open.
  local testPanel, testTab = CollectPanel(), ns.CollectTab
  local wasTest = testPanel ~= nil and testPanel._preview == true
  if wasTest and testTab and testTab.SetSamples then testTab.SetSamples(testPanel, false, true) end

  -- The stuck registry deliberately SURVIVES this boundary (see
  -- .dev/SPEC-RunMemory.md). It was once cleared here, on the argument that a
  -- stale "your bags are full" is worse than no marker; in practice the
  -- opposite bit harder -- reopen the mailbox and every warning was gone, so
  -- the one mail that would not come out looked exactly like the ones that
  -- would. The marker is a reminder that an attempt failed, phrased in the
  -- game's own words; a retry re-establishes the truth in one click, and a
  -- collected mail already drops its entry via ForgetStuck. Entries die with
  -- the session -- nothing is saved.

  -- Mail arrives while the player is away from the
  -- mailbox, so the counts from this visit describe an inbox that no longer
  -- exists. The next read walks rather than trusting them.
  local collect = ns.CollectTab
  if collect and collect.InvalidateCounts then collect.InvalidateCounts() end

  -- The session boundary for run memory's saved half: whatever the registry
  -- holds now is what a relog must be able to revive, however the refusals
  -- got there -- a finished run, an abandoned one, or a single take.
  if collect and type(collect.SyncStuckRecord) == "function" then
    collect.SyncStuckRecord()
  end

  -- mailboxOpen is already false, so this strips the count suffix -- the
  -- numbers describe an inbox the player has walked away from.
  UpdateCollectTabText()

  local send = ns.SendTab
  if send then
    if send.ClearBagOverlays then send.ClearBagOverlays() end
    if send.DeactivateNativeSendMail then send.DeactivateNativeSendMail() end
    local draftAt = perf and perf.visit and perf.Mark()
    ResetDraft("close")
    if draftAt then perf.ClosePart("draft", draftAt) end
  end

  -- Give back the compose screen's transient extra height -- the attachment row
  -- and the message extension both -- before anything persists a size, so the
  -- window reopens at the size the user chose. The compose screen drops them on
  -- reset too; doing it here as well means the window can never carry either
  -- into the next session if that ever stops.
  UI.SetMessageExtraHeight(0)
  UI.SetAttachmentRows(1)

  -- Hiding the window runs every panel's OnHide, the compose screen's bag
  -- clearing among them when that screen was up.
  local hideAt = perf and perf.visit and perf.Mark()
  if UI._frame then UI._frame:Hide() end
  if hideAt then perf.ClosePart("hide", hideAt) end
  UI._state.visible = false
  -- MailFrame's own width back (section 4), when SetAttachmentRows above
  -- has not already given it: now out of combat, in combat at the next
  -- layout out of it. With docking off it stays narrow for the next visit.
  SyncSlotWidth()
  UI.ClearStatus()
  if wasTest then UI.TestMailChanged() end
  if perf and type(perf.CloseEnd) == "function" then perf.CloseEnd() end

  -- MailFrame is otherwise deliberately not touched here: beyond its width
  -- above (given back, or kept narrow), nothing. Blizzard's own secure hide runs
  -- from the interaction manager and puts the frame away for us, so restoring
  -- its alpha and hiding it were two more writes to a protected frame in aid of
  -- a "tidy default state" nothing reads -- and making it visible in order to
  -- hide it again is precisely the sequence that is not guaranteed to be allowed
  -- a moment later. It stays at alpha 0, which is what the next open wants
  -- anyway, and a /reload restores it. COMBAT_TAINT.md 7 fix #3.
end

-- The preview window beside the options that opened it (`opener`), left of
-- them first. Where neither side has the room but the two fit across the
-- screen, the options move along the least that makes it
-- (Helpers.MakeRoomBeside): the two never stand over each other while the
-- screen can hold both. The options let go of whatever they stood by
-- first: they are about to stand by this window instead (StandBeside).
-- Answers the side taken.
local function PreviewBeside(frame, opener, helpers)
  local options = ns.OptionsPanel
  if options and type(options.LetGo) == "function" then options.LetGo() end
  if helpers.MakeRoomBeside then helpers.MakeRoomBeside(frame, opener, "left") end
  return helpers.PlaceBeside(frame, opener, "left")
end

-- The preview window opens (section 5c), from the options away from a
-- mailbox -- their Test mail, or their "Arrange..." (`arrange`) -- beside
-- `opener`, the options' window: the Mail tab forward over the samples, the
-- window free of MailFrame, and with `arrange` the arrange mode entered
-- through the window's own mark, as its click enters it. Answers whether
-- the window is up. At a mailbox the window is the real one and this does
-- nothing.
function UI.OpenPreview(arrange, opener)
  local st = UI._state
  if st.mailboxOpen or not st.ready then return false end
  local mode = ns.Arrange
  if st.preview then
    -- Already up: raised, and arranging where that was asked.
    local frame = UI._frame
    if frame then frame:Raise() end
    local toggle = frame and frame.ArrangeButton
    if arrange and toggle and mode and not (mode.host and mode.host.toggle == toggle) then
      local click = toggle:GetScript("OnClick")
      if click then click(toggle, "LeftButton") end
    end
    return true
  end

  st.preview = true
  -- Always the options' Test mail (section 5c): closing them closes it.
  st.testBy = "options"
  previewKeep.tab, previewKeep.freeMoved, previewKeep.opener = st.activeTab, st.freeMoved, opener
  st.activeTab = "collect"
  BuildFrame()
  local frame = UI._frame
  local panel, collect = CollectPanel(), ns.CollectTab
  if not (frame and panel and collect and collect.SetSamples) then
    st.preview, st.testBy = false, nil
    st.activeTab = previewKeep.tab or st.activeTab
    previewKeep.tab, previewKeep.opener = nil, nil
    return false
  end
  UI.SelectTab("collect")
  collect.SetSamples(panel, true)

  -- Beside the options, left of them first, every time (the window's place
  -- is its own business: nothing of the preview is saved as it). Without
  -- them, where the player keeps the window when it floats free (the spot
  -- it was last put away at), or centred, where the default spot is, when
  -- it docks -- the preview never docks. Anchored to the screen either way,
  -- so no anchor to MailFrame survives from the last visit.
  local helpers = WindowHelpers()
  st.previewPlaced = true
  local took
  if opener and helpers and helpers.PlaceBeside then
    took = PreviewBeside(frame, opener, helpers)
  else
    local store = UI._windowStore
    frame:ClearAllPoints()
    if not UI.GetOption("gridDock") and store and type(store.x) == "number" and type(store.y) == "number" then
      frame:SetPoint("CENTER", UIParent, "CENTER", store.x, store.y)
    else
      frame:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
    end
    if helpers and helpers.KeepOnScreen then helpers.KeepOnScreen(frame) end
  end

  st.visible = true
  local was = frame:IsShown()
  frame:SetAlpha(1)
  frame:Show()
  frame:Raise()
  -- Fades in as the mailbox's window does (UI.Show).
  local skin = ns.Skin
  if not was and skin and type(skin.ArriveWindow) == "function" then skin.ArriveWindow(frame) end
  -- The options it opened beside stand by it from now on: on the side
  -- opposite the one it took, following it while docking is on.
  local options = ns.OptionsPanel
  if took and options and type(options.StandBeside) == "function" then
    options.StandBeside(frame, helpers.OppositeSide(took))
  end
  -- After the show: the skins' refresh pass on it repaints the tabs.
  MarkPreview(frame, true)
  UI.UpdateStatusSummary()

  local toggle = frame.ArrangeButton
  local click = toggle and toggle:GetScript("OnClick")
  if arrange and click and mode and not (mode.host and mode.host.toggle == toggle) then
    click(toggle, "LeftButton")
  end
  UI.TestMailChanged()
  return true
end

-- A reset while the preview is up (UI.ResetWindowGeometry): the window,
-- at its new size, beside the options that opened it again, as it opened
-- (PreviewBeside, which first lets the options go of it: held by its edge,
-- they would move with it while it is placed beside them), and the options
-- standing by it. Without them on screen it stays where it stands, whole
-- on the screen.
function UI.PlacePreviewAgain(frame)
  local opener, helpers, options = previewKeep.opener, WindowHelpers(), ns.OptionsPanel
  previewKeep.freeMoved = false
  if not (opener and opener:IsShown() and helpers and helpers.PlaceBeside) then
    if helpers and helpers.KeepOnScreen then helpers.KeepOnScreen(frame) end
    return
  end
  local took = PreviewBeside(frame, opener, helpers)
  if took and options and type(options.StandBeside) == "function" then
    options.StandBeside(frame, helpers.OppositeSide(took))
  end
end

-------------------------------------------------------------
-- 8. Public API
-------------------------------------------------------------

function UI.Show(shouldShow)
  -- The window is only ever up while a mailbox is open; it is not a standalone
  -- screen and there is nothing useful in it away from a mailbox. (The one
  -- exception, the preview window, is shown by UI.OpenPreview and never
  -- through here.)
  local show = shouldShow == true and UI._state.mailboxOpen
  UI._state.visible = show and true or false

  local frame = UI._frame
  if not frame then return end

  if show then
    HideNativeMailFrame()
    local was = frame:IsShown()
    frame:SetAlpha(1)
    frame:Show()
    -- A window that was not up fades in where EllesmereUI's Blizzard
    -- Windows animation asks it and nothing of EllesmereUI's does it already
    -- (Skin_EllesmereUI: the compat backend only); elsewhere nothing.
    local skin = ns.Skin
    if not was and skin and type(skin.ArriveWindow) == "function" then skin.ArriveWindow(frame) end
  else
    -- Deliberately does not restore MailFrame: hiding our window while the
    -- session is live routes through the OnHide hook, which ends the session,
    -- and OnMailClosed owns the native frame's visibility.
    frame:Hide()
  end
end

function UI.IsMailboxOpen()
  return UI._state.mailboxOpen == true
end

-- There is deliberately no Toggle/IsVisible/GetActiveTab here. All three were
-- uncalled: the window is not a standalone screen anything toggles -- it lives
-- and dies with the mail session -- and the two skins read `_state.activeTab`
-- directly, which is the documented, frozen contract. An accessor nothing calls
-- is a second definition of the same state to keep true.

-------------------------------------------------------------
-- 9. Diagnostics
--
-- Two lines for the bug report (Postbox.lua section 6). Both are built from
-- live state rather than from a list kept alongside it: the settings line
-- walks OPTION_DEFAULTS, so a switch added in six months' time appears in
-- every report from the day it ships without anyone remembering this
-- function exists. (A setting that is a word or a number has to be named in
-- it, below.) A report that quietly stops covering a setting is worse than
-- no report, because it reads as a setting that was checked.
-------------------------------------------------------------

-- Every profile option, with a "*" against any value the player has moved
-- off its default -- so a report full of defaults can be dismissed at a
-- glance and the two settings someone actually changed stand out.
function UI.DiagnoseOptions()
  local keys = {}
  for key in pairs(OPTION_DEFAULTS) do keys[#keys + 1] = key end
  -- Sorted, so two reports of the same bug are diffable.
  table.sort(keys)

  local parts = {}
  for i = 1, #keys do
    local key = keys[i]
    local on = UI.GetOption(key)
    parts[i] = string.format("%s=%s%s", key, on and "on" or "off",
      (on ~= (OPTION_DEFAULTS[key] == true)) and "*" or "")
  end
  -- The settings that are a word or a number are not in OPTION_DEFAULTS, so
  -- each is named here: the value its accessor answers with -- the one in
  -- force, whatever is stored -- and the same "*" off its default.
  local function Named(key, value, default)
    value = tostring(value)
    parts[#parts + 1] = string.format("%s=%s%s", key, value, (value ~= default) and "*" or "")
  end
  local profile = ns.Store and ns.Store.Get and ns.Store.Get("profile")
  local styleNow = UI.GetStyleChoice()
  Named("style", styleNow, UI.DefaultStyle())
  -- A saved choice the look does not wear (a host's, with no host): named,
  -- so the report says why the two differ.
  local styleSaved = profile and profile.style
  if type(styleSaved) == "string" and styleSaved ~= styleNow and styleSaved ~= "modern" then
    parts[#parts + 1] = "styleSaved=" .. styleSaved
  end
  Named("windowScale", UI.GetWindowScale(), "1")
  -- EllesmereUI's own look, and the skin standing down, where its skin says.
  local eui = ns.SkinEllesmere
  if eui and type(eui.Diagnose) == "function" then
    local ok, report = pcall(eui.Diagnose)
    if ok and type(report) == "table" then
      if report.look then parts[#parts + 1] = "look=" .. tostring(report.look) end
      if report.standDown then parts[#parts + 1] = "standdown=" .. tostring(report.standDown) end
    end
  end
  Named("qualityIcon", UI.GetQualityIcon() and "on" or "off", "on")
  Named("qualityName", UI.GetQualityName(), "off")
  Named("readMail", UI.GetReadMode(), "fold")
  Named("dividerLook", UI.GetDividerLook(), "notch")
  Named("dividerWords", UI.GetDividerWords(), "read")
  Named("dividerCount", UI.GetBarCount() and "on" or "off", "on")
  Named("dividerText", UI.GetDividerTextShown(), "")
  Named("dividerIcon", UI.GetDividerIcon(), "none")
  Named("dividerColor", UI.GetDividerColor(), "neutral")
  Named("dividerShadow", UI.GetShadowColor(), "neutral")
  Named("tabIndicator", UI.GetTabIndicator(), "dot")
  Named("historyDays", UI.GetHistoryDays(), "7")
  Named("historyCap", UI.GetHistoryCap(), "1000")
  Named("characterOrder", UI.GetCharacterOrder(), "warnings")
  Named("keepFree", UI.GetKeepFreeSlots(), "0")
  Named("allMailRoom", UI.GetAllMailRoom() and "on" or "off", "off")
  -- All mail takes: the kinds as stored, "all" for every mail.
  do
    local takes = UI.GetAllMailTakes()
    local said = "all"
    if takes then
      said = ""
      for i = 1, #UI.SENDER_KINDS do
        if takes[UI.SENDER_KINDS[i]] then said = said .. (said ~= "" and "+" or "") .. UI.SENDER_KINDS[i] end
      end
      if said == "" then said = "none" end
    end
    Named("allMailTakes", said, "all")
  end
  -- Each arrangement's own choices: the one-line rows' under the names
  -- they had while they were everyone's.
  Named("gold", UI.GetGoldMode("rows"), "both")
  Named("expiry", UI.GetExpiryWhen("rows"), "always")
  Named("slots", UI.GetSlotsStyle(), "words")
  Named("largeGold", UI.GetGoldMode("large"), "both")
  Named("largeExpiry", UI.GetExpiryWhen("large"), "always")
  Named("historyGold", UI.GetGoldMode("history"), "both")
  Named("rows", FormatRowLayout(UI.GetRowLayout()) or "?", ROW_LAYOUT_DEFAULT)
  Named("largeRows", FormatRowLayout(UI.GetLargeLayout()) or "?", ROW_LAYOUT_DEFAULT)
  Named("historyRows", FormatHistoryLayout(UI.GetHistoryLayout()) or "?", HISTORY_LAYOUT_DEFAULT)
  Named("historyAge", UI.GetHistoryAge(), "short")
  do
    local other = ns.Store and ns.Store.Get and ns.Store.Get("profile.historyAgeOther")
    if other ~= nil then Named("historyAgeOther", other, "") end
  end
  -- The grid as stored: its group buttons are ids ("group:3"), never names.
  local grid = ns.Store and ns.Store.Get and ns.Store.Get("profile.gridLayout")
  Named("grid", (type(grid) == "string" and grid ~= "") and grid or "default", "default")
  local icon = ns.MinimapButton
  if icon and type(icon.GetEnabled) == "function" then
    Named("minimap", icon.GetEnabled() and "on" or "off", "off")
  end
  return table.concat(parts, " ")
end

-- Where the window is and what it is doing. Reported even with no window
-- built, because "the mailbox never opened" is itself a bug report.
function UI.Diagnose()
  local state = UI._state
  local frame = UI._frame

  local geometry = "no window yet"
  if frame then
    -- pcall'd, and GetPoint is the reason: on a frame with no anchor points
    -- it is not a dependable nil -- some clients raise instead -- and there
    -- is one moment, between construction and the first layout, when that is
    -- exactly the frame's state. A bug report must not be the second thing
    -- to break.
    local ok, text = pcall(function()
      -- Rounded: a fractional pixel here is UI scale, not information, and
      -- the scale is already on the report's second line.
      local point, _, _, x, y = frame:GetPoint()
      return string.format("%dx%d at %s %d,%d",
        math.floor(frame:GetWidth() + 0.5), math.floor(frame:GetHeight() + 0.5),
        tostring(point), math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5))
    end)
    geometry = ok and text or "window built, geometry unreadable"
  end

  -- The inbox size is the difference between "Postbox showed me nothing" and
  -- "there was nothing to show", and only the client can settle it.
  local inbox = "?"
  if type(GetInboxNumItems) == "function" then
    local ok, shown, total = pcall(GetInboxNumItems)
    if ok then inbox = string.format("%s/%s", tostring(shown), tostring(total)) end
  end

  -- The native frame's own state, because "both windows are open" is the one
  -- report this addon cannot see from its own side. Alpha and shown, and --
  -- when the alpha hook in section 2 has had to act -- how often and who.
  local native = "native ?"
  if MailFrame and type(MailFrame.GetAlpha) == "function" then
    local ok, alpha, shown, width = pcall(function()
      return MailFrame:GetAlpha(), MailFrame:IsShown(), math.floor(MailFrame:GetWidth() + 0.5)
    end)
    if ok then
      -- The width is the room the panel layout keeps beside it (section 4);
      -- "of N" names the width it goes back to while Postbox holds it.
      native = string.format("native %s alpha %.2f width %d%s", shown and "shown" or "hidden", alpha or 0,
        width or 0,
        state.slotNativeW and string.format(" of %d", math.floor(state.slotNativeW + 0.5)) or "")
    end
  end
  if (state.alphaFights or 0) > 0 then
    native = string.format("%s | alpha restored %dx after %s", native,
      state.alphaFights, tostring(state.alphaCulprit))
  end

  -- Whether the list on screen is this visit's: the visit's (or the last
  -- one's) MAIL_INBOX_UPDATEs and when the first came after the open, whether
  -- Postbox asked again (InboxAsk), the two flags the game's mail frame keeps
  -- about its own request, and whether the server would take a request now.
  -- The frame's fields are only read, each in a pcall and checked for a
  -- secret value before use: a read does not taint the frame
  -- (COMBAT_TAINT.md 3.1). "-" where a value is absent (the flags are the
  -- Forever frame's), unreadable or secret.
  local answers
  do
    local secret = type(issecretvalue) == "function" and issecretvalue or nil
    local function Shown(ok, value)
      -- The secret test first: nothing else may touch a secret value.
      if not ok or (secret and secret(value)) or value == nil then return "-" end
      return tostring(value)
    end
    local function Field(key) return MailFrame[key] end
    local checking, queued = "-", "-"
    if MailFrame ~= nil then
      checking = Shown(pcall(Field, "inboxBeingChecked"))
      queued = Shown(pcall(Field, "refreshQueued"))
    end
    local canCheck = "-"
    if type(C_Mail) == "table" and type(C_Mail.CanCheckInbox) == "function" then
      local ok, can, wait = pcall(C_Mail.CanCheckInbox)
      canCheck = Shown(ok, can)
      if canCheck == "false" and type(wait) == "number" and not (secret and secret(wait)) then
        canCheck = string.format("false %ds", ceil(wait))
      end
    end
    -- The status line's word on it (InboxAsk): "asking" or "failed", with
    -- Mail Memory's gap where it expects more; "-" on a visit that never
    -- asked.
    answers = string.format("updates %d, first %s, asked %s, line %s%s, blizz checking %s/%s, canCheck %s",
      state.inboxUpdates or 0,
      state.inboxFirst and string.format("%.1fs", state.inboxFirst) or "-",
      state.asked or "no", state.late or "-",
      state.late and state.lateGap and string.format(" (gap %d)", state.lateGap) or "",
      checking, queued, canCheck)
  end

  return string.format(
    "mailbox %s | window %s | tab %s | inbox %s | %s | free-moved %s | %s | %s",
    state.mailboxOpen and "open" or "closed",
    state.visible and (state.preview and "preview" or "shown") or "hidden",
    tostring(state.activeTab),
    inbox, answers,
    tostring(state.freeMoved),
    geometry, native)
end

-------------------------------------------------------------
-- 10. Event plumbing
-------------------------------------------------------------

function UI.Initialize()
  if UI._state.ready then return end
  UI._state.ready = true

  -- Before PLAYER_LOGIN, where the skins read the style: Postbox Modern's
  -- settings carried onto the Postbox style.
  local store = ns.Store
  local profile = store and store.EnsurePath and store.EnsurePath("profile")
  if profile then
    MigrateModern(profile)
    -- Offer names the game knows (offerGame) became two switches, Offer
    -- players you whispered and Offer players near you: a player who had
    -- unticked it has both unticked; any other takes their defaults. Once:
    -- the old key goes.
    if profile.offerGame ~= nil then
      if profile.offerGame == false then
        if profile.offerWhispered == nil then profile.offerWhispered = false end
        if profile.offerNear == nil then profile.offerNear = false end
      end
      profile.offerGame = nil
      ForgetSettings()
    end
  end

  local bus = ns.Events
  if not bus then return end

  -- There is deliberately no MailFrame:HookScript("OnShow", ...) here. It was a
  -- third route into OnMailShow, and it was both redundant and expensive:
  -- installing a script handler on a protected frame from insecure code is
  -- itself a write to that frame, so it tainted MailFrame at login, before a
  -- mailbox had even been opened. The one path that shows MailFrame is the
  -- interaction manager's ShowFrame -> MailFrame_Show, which is driven by the
  -- interaction event registered below, and MAIL_SHOW fires for the same
  -- session -- so both an initial open and every repeat open are already
  -- covered twice over, and OnMailShow is idempotent by design.
  -- COMBAT_TAINT.md 4.
  bus.Register("MAIL_SHOW", function()
    -- A controller player's visit on Forever is Blizzard's (UI.StepsAside).
    if UI.StepsAside() then return end
    HideNativeMailFrame()
    OnMailShow()
  end)

  bus.Register("MAIL_CLOSED", function()
    OnMailClosed()
  end)

  -- Quick attach (section 5b). Registered on the bus rather than on the
  -- compose panel: the whole point is noticing an attachment land while that
  -- panel is hidden, which is exactly when its own registration is off.
  bus.Register("MAIL_SEND_INFO_UPDATE", OnSendAttachmentsChanged)

  bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind)
    if not ns.Helpers.IsMailInteraction(kind) then return end
    if UI.StepsAside() then return end
    HideNativeMailFrame()
    OnMailShow()
  end)

  bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
    if ns.Helpers.IsMailInteraction(kind) then OnMailClosed() end
  end)

  bus.Register("MAIL_INBOX_UPDATE", function()
    -- Counted, with this handler's own time, while an open's record is
    -- measuring, and timed while a collect run is recorded (Postbox.lua,
    -- 5b); nil otherwise.
    local perf = ns.Perf
    local perfAt = perf and (perf.cur or perf.run) and type(perf.InboxEvent) == "function" and perf.InboxEvent() or nil

    -- Only two flags are set here, per event; everything that reads the inbox
    -- waits for the next frame, once, however many events arrive in this one.

    -- The inbox moved, so what the collect screen last counted is no longer
    -- true. Said now, before anything can read it: the refresh recounts and
    -- records as it rebuilds, but it is coalesced to the next frame AND skipped
    -- entirely while its panel is hidden -- so the caption, which shows on
    -- every tab, would otherwise be reporting the last visit's numbers.
    local collect = ns.CollectTab
    if collect and collect.InvalidateCounts then collect.InvalidateCounts() end

    -- Only a live visit's updates count as having seen the inbox: a stray
    -- MAIL_INBOX_UPDATE away from the mailbox reads a cleared cache and must
    -- not license the last-run record's erasure. Counted for /postbox debug
    -- (the Window line): how many came this visit, and when the first did.
    local state = UI._state
    if state.mailboxOpen then
      if not state.inboxSeen then state.inboxFirst = GetTime() - (state.openedAt or 0) end
      state.inboxSeen = true
      state.inboxUpdates = (state.inboxUpdates or 0) + 1
    end

    -- A run refreshes the list itself as it goes; refreshing again from here
    -- would be a second pass per mail over the same data. Anything else --
    -- a single take, the gold, a delete holding the channel included -- is
    -- refreshed, so no row, fan tile or reading view stays bound to an index
    -- the update moved (the collect screen's binding rule, RV.Acting).
    if UI._state.visible and not (collect and type(collect.IsRunning) == "function" and collect.IsRunning()) then
      QueueCollectRefresh()
    end
    -- The stuck prune, the status summary and the tab caption (InboxPass,
    -- section 5): after the list refresh queued above, so its recorded counts
    -- are what the caption reads. The refresh re-renders the summary itself,
    -- and reads the registry through the same live-inbox filter the prune
    -- applies, so a refresh that runs first shows nothing the prune would
    -- have taken away.
    QueueInboxPass()

    if perfAt then perf.End("sync", perfAt) end
  end)

  -- Mail arriving while the window is open: the list is asked for once
  -- (InboxAsk.Arrived, section 7). Mail Memory and the minimap icon hear
  -- the same event for their own ends.
  bus.Register("UPDATE_PENDING_MAIL", InboxAsk.Arrived)

  bus.Register("MAIL_SUCCESS", function()
    -- Until the domain publishes a run observable the collect screen still
    -- wants this nudge, so the list follows each collected mail rather than
    -- waiting for the next inbox update.
    local collect = ns.CollectTab
    if collect and collect.OnMailSuccess then collect.OnMailSuccess() end
  end)
end
