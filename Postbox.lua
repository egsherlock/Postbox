local ADDON_NAME, ns = ...

-- Postbox :: the entry point.
--
-- Everything here happens because it has to happen before anything else can:
-- the addon's identity, the two foundation bindings that give the rest of the
-- tree a saved-variables root and a chat printer, the shape of the saved
-- variables themselves, the running census of the player's own characters, the
-- error trap that has to be in place before there is anything to catch, the
-- timing record the bug report carries, the slash command, and the event bus
-- every other module registers on.
--
-- Two ordering rules govern this file, and both are easy to break by moving a
-- line a few rows up:
--
--   * Downwards, inside the file. Store.Bind is what tells the store which
--     global is ours, so no EnsurePath anywhere in the addon may run before it;
--     Logger.Bind creates ns.Print, and the event bus is handed that function
--     BY VALUE, so binding after the bus would leave the bus logging nowhere.
--   * Outwards, across the TOC. Postbox.lua loads after Lib\ and Core\Locales
--     and before the rest of Core\, so ns.Core.* and ns.L are available while
--     ns.Recipients, ns.MailboxUI, ns.RecipientManager and ns.SkinEllesmere are
--     not. Every reference to those is resolved at call time and type-guarded.
--     None of them may be captured into a local at file scope.

-------------------------------------------------------------
-- 1. Identity
-------------------------------------------------------------

ns.ADDON_NAME = ADDON_NAME

-- The TOC carries "@project-version@" as a substitution token that only the
-- release packager fills in. Anyone running the addon straight out of the
-- repository therefore gets the token itself, which would be shown to players
-- and pasted into bug reports as though it were a version number. Treat every
-- unsubstituted or unusable value as the honest answer instead.
local function CurrentVersion()
  local metadata = C_AddOns and C_AddOns.GetAddOnMetadata
  local value = metadata and metadata(ADDON_NAME, "Version")
  if type(value) ~= "string" or value == "" or value:sub(1, 1) == "@" then
    return "dev"
  end
  return value
end

ns.VERSION = CurrentVersion()

-- World of Warcraft: Forever runs the same Mainline client as retail, so
-- almost nothing needs telling apart. Where something does (two-part names,
-- realms, a reload, a few Midnight-only goods), it asks this. Forever's
-- project id is its own since build 70170; the interface bracket is the
-- fallback a client without the constant still answers.
ns.IsForever = (function()
  if type(WOW_PROJECT_CAMELOT) == "number" and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT then
    return true
  end
  local interface = select(4, GetBuildInfo())
  return type(interface) == "number" and interface >= 16000 and interface < 20000
end)()

-------------------------------------------------------------
-- 2. Foundation bindings
--
-- PostboxDB is declared by the TOC and restored by the client just before
-- ADDON_LOADED, so there is deliberately no assignment to it here: the store
-- creates the table lazily on the first EnsurePath and adopts whatever the
-- client restored if that came first.
-------------------------------------------------------------

ns.Core.Store.Bind(ns, "PostboxDB")
ns.Core.Logger.Bind(ns, "Postbox", "d3a44a")

-------------------------------------------------------------
-- 3. Saved-variable schema
--
-- Every path an existing installation may already contain. Ensuring them all up
-- front means no reader further down the tree has to invent a missing table,
-- and the list doubles as the one place the layout is written out.
--
-- Two of these look like they belong under `profile` and deliberately do not:
-- MailboxUI's GetOption/SetOption coerce every profile value to a boolean, so a
-- profile key cannot carry a table. Recipient curation state and alt metadata
-- live at the root for that reason alone.
--
-- Realm keys throughout are the RAW GetRealmName() -- spaces, apostrophes and
-- all. Core/ContactService.lua and Core/Recipients.lua both index with exactly
-- that, so alts, altClasses and altMeta line up character for character.
-- On Forever the realm key is the ruleset (PvE, PvP, RP, Hardcore) and the
-- name is the full name, "Abla Stone": ns.Helpers.PlayerRealm/PlayerName.
--
-- The options' Reset everything (Core/MailboxUI.lua) empties every root here
-- but the census of the player's characters -- alts, altClasses, altMeta. A
-- new root is cleared by it too, unless it is added to CENSUS_KEEP there.
-------------------------------------------------------------

local PROFILE = "profile"

local SCHEMA = {
  PROFILE,                    -- account-wide settings, which Reset to defaults
                              -- clears: switches (MailboxUI.GetOption), and
                              -- words and numbers, each with an accessor pair
                              -- of its own in Core/MailboxUI.lua
  PROFILE .. ".recipientHistory",
  PROFILE .. ".minimap",      -- minimap mail icon; a table, so its module owns
                              -- it directly (see the note above on booleans)
  "alts",                     -- realm -> array of character names
  "altClasses",               -- realm -> name -> class token
  "recipients",               -- recipient key -> curation state
  "altMeta",                  -- realm -> name -> { level, faction, lastSeen }
  "charGroups",               -- the player's character groups (Core/CharacterGroups.lua)
  "lastRun",                  -- realm -> name -> last bad collect run
                              -- (see Core/CollectTab.lua, run memory)
  "mailMemory",               -- realm -> name -> last-seen inbox snapshot
                              -- (see Core/MailMemory.lua)
  "mailWatch",                -- realm -> name -> mail known to be on the way
                              -- since the last visit (Core/MailMemory.lua, 2b)
  "mailHistory",              -- realm -> name -> a week of what was collected
                              -- (Core/MailMemory.lua, 2c)
  "mailSent",                 -- realm -> name -> what was sent, kept as History
                              -- is (Core/MailMemory.lua, 2d)
  "mailVisits",               -- realm -> name -> the last ten mailbox visits,
                              -- numbers only, for /postbox debug
                              -- (Core/MailMemory.lua, MM.VisitLog)
  "mailReturned",             -- realm -> name -> mail returned to the player's
                              -- own characters, kept as Sent is
                              -- (Core/MailMemory.lua, 2d, MM.ReturnRecord)
  "mailSentHeld",             -- realm -> name -> Sent and Returned entries
                              -- History let go of while that mail may still
                              -- be in one of the player's characters' boxes
                              -- (Core/MailMemory.lua, 2d, MM.SentHold)
  "auctionPosts",             -- realm -> name -> item name -> { item id, when }:
                              -- what was put up for auction, so a sold
                              -- auction's row shows its item (Core/MailMemory.lua, 2e)
  "auctionDeposits",          -- realm -> name -> hour, copper pairs: deposits
                              -- paid on posts, for the 7-day card (Core/MailMemory.lua, 2f)
  "hiddenChars",              -- realm -> name -> true: hidden from the lists
                              -- of other characters (Core/MailMemory.lua, 2b);
                              -- "recipient" from an early 1.70 build, settled
                              -- to true once at load (section 4b)
  "recipientPin",             -- realm -> name -> the name that character's
                              -- Recipient box starts with (Core/SendTab.lua,
                              -- ST.Pin); Reset everything clears it
  "subjectPin",               -- realm -> name -> the subject that character's
                              -- Subject box starts with (Core/SendTab.lua,
                              -- ST.Pin); Reset everything clears it
}

local function EnsureDB()
  for i = 1, #SCHEMA do
    ns.Store.EnsurePath(SCHEMA[i])
  end
  return ns.Store.EnsurePath(PROFILE)
end

-------------------------------------------------------------
-- 4. Census of the player's own characters
--
-- Nothing in the API will tell one character about another, so the roster is
-- built the only way it can be: each character writes itself down as it logs
-- in, into an account-wide table the others can read. That is why an alt only
-- becomes mailable once it has been played with Postbox installed.
-------------------------------------------------------------

-- The roster is an array rather than a set because it is presented in the order
-- the characters were first seen, which is stable and means something to the
-- player. Duplicates are prevented by scanning it; these lists are one entry per
-- character per realm, so the scan is not worth trading for a second index.
local function RememberName(realm, name)
  local byRealm = ns.Store.EnsurePath("alts")
  local names = byRealm[realm]
  if type(names) ~= "table" then
    names = {}
    byRealm[realm] = names
  end

  for i = 1, #names do
    if names[i] == name then return end
  end
  names[#names + 1] = name
  -- The census was written (CS.ClassesChanged moves its generation).
  local CS = ns.ContactService
  if CS and type(CS.ClassesChanged) == "function" then CS.ClassesChanged() end
end

-- The class token is kept beside the name so contact lists can tint an alt in
-- its class colour. It has to be recorded here because it is unrecoverable
-- afterwards: once you are logged out of a character, nothing on the client
-- knows what class it was.
local function RememberClass(realm, name, classToken)
  if type(classToken) ~= "string" or classToken == "" then return end

  local byRealm = ns.Store.EnsurePath("altClasses")
  local classes = byRealm[realm]
  if type(classes) ~= "table" then
    classes = {}
    byRealm[realm] = classes
  end
  if classes[name] == classToken then return end
  classes[name] = classToken
  -- The mail rows colour this character's name from the census.
  local CS = ns.ContactService
  if CS and type(CS.ClassesChanged) == "function" then CS.ClassesChanged() end
end

-- Both of these return EXACTLY ONE value, deliberately: UnitFactionGroup also
-- hands back the localised name, and letting the second value through would
-- append a stray argument wherever the call sat last in a list -- the trap
-- Core/Helpers.lua documents at length.
local function CurrentLevel(levelOverride)
  if type(levelOverride) == "number" then return levelOverride end
  if type(UnitLevel) ~= "function" then return nil end
  return (UnitLevel("player"))
end

local function CurrentFaction()
  if type(UnitFactionGroup) ~= "function" then return nil end
  return (UnitFactionGroup("player"))
end

-- Level, faction and last-seen belong to the recipient manager, which owns its
-- own table and its own staleness rules. Best-effort by design: on a cold login
-- ADDON_LOADED can arrive before Core/Recipients.lua has run, and missing that
-- one write costs nothing -- PLAYER_LOGIN repeats it a moment later, by which
-- point the module certainly exists and UnitLevel is dependable.
local function ShareWithRecipients(name, realm, classToken, levelOverride)
  local Recipients = ns.Recipients
  if not (Recipients and type(Recipients.RecordAlt) == "function") then return end

  local level = CurrentLevel(levelOverride)
  local faction = CurrentFaction()
  Recipients.RecordAlt(name, realm, level, classToken, faction)
end

-- levelOverride: PLAYER_LEVEL_UP hands us the new level as its payload, and
-- UnitLevel("player") can still be reporting the old one at that instant.
-- Forever: a full name is one character across the region, so the census
-- holds it under one ruleset only. A character written under another (moved
-- there, or seen there before) is taken out of it, with its class and level.
local function ForgetOnOtherRulesets(realm, name)
  local CS
  for _, root in ipairs({ "alts", "altClasses", "altMeta" }) do
    local byRealm = ns.Store.Get(root)
    if type(byRealm) == "table" then
      for bucket, held in pairs(byRealm) do
        if bucket ~= realm and type(held) == "table" then
          if root == "alts" then
            for i = #held, 1, -1 do
              if held[i] == name then
                table.remove(held, i)
                CS = ns.ContactService
              end
            end
          elseif held[name] ~= nil then
            held[name] = nil
            CS = ns.ContactService
          end
          if next(held) == nil then byRealm[bucket] = nil end
        end
      end
    end
  end
  if CS and type(CS.ClassesChanged) == "function" then CS.ClassesChanged() end
end

local function RegisterCurrentAlt(levelOverride)
  EnsureDB()

  -- Resolved now, not at file scope: Core/Helpers.lua loads after this file.
  local H = ns.Helpers
  if not (H and type(H.PlayerName) == "function") then return end
  local name = H.PlayerName()
  local realm = H.PlayerRealm()
  -- Either half missing means a half-formed identity, and half a record is
  -- worse than none: it would be indistinguishable from a real character and
  -- would never be corrected.
  if type(name) ~= "string" or name == "" then return end
  if type(realm) ~= "string" or realm == "" then return end

  if ns.IsForever then
    -- A name without its second half is half an identity too, and the
    -- ruleset is only certain once the player is in the world: PLAYER_LOGIN
    -- writes the character then.
    if not name:find(H.NameSeparator(), 1, true) then return end
    if type(IsLoggedIn) == "function" and not IsLoggedIn() then return end
    ForgetOnOtherRulesets(realm, name)
  end

  local _, classToken = UnitClass("player")

  RememberName(realm, name)
  RememberClass(realm, name, classToken)
  ShareWithRecipients(name, realm, classToken, levelOverride)
end

ns.EnsureDB = EnsureDB
ns.RegisterCurrentAlt = RegisterCurrentAlt

-------------------------------------------------------------
-- 4b. Which release saved them, and the steps that run once
--
-- `savedBy`, at the root: the version of the Postbox that last loaded these
-- saved variables, as the TOC gives it ("v1.50.0", "v1.50.0-beta.1", a dev
-- build's "v1.50.0-dev67"), written at every load from 1.50 on. An
-- unpackaged checkout's "dev" is not a version and is never written.
--
-- Before 1.50 nothing said so, and the saved variables' own shape does:
-- every 1.50 build makes the charGroups and hiddenChars roots at load
-- (SCHEMA, above), and no earlier release made either. Settings with neither
-- root beside them were last saved by 1.40.x or earlier, the 1.40.2 beta
-- included.
--
-- A release that has to do something once, for players coming to it from an
-- older one, adds a step to UPGRADES. A step runs at the first load that
-- finds saved variables older than its release, before any window is built
-- or any skin has claimed; the stamp written after it keeps it from running
-- again. Never on a first install: with nothing saved there is nothing to
-- carry over. And only on a build at least as new as the step's release (an
-- unpackaged checkout counts as the newest), so a build whose TOC names an
-- older version can never run a step and then stamp that older version,
-- which would run it again at every load.
-------------------------------------------------------------

local SAVED_BY = "savedBy"

-- A version as one number to compare, "v1.50.0-beta.1" -> 1050000; nil for
-- anything that is not a version.
local function ReleaseNumber(version)
  if type(version) ~= "string" then return nil end
  local major, minor, patch = version:match("^v?(%d+)%.(%d+)%.?(%d*)")
  if not major then return nil end
  return tonumber(major) * 1000000 + tonumber(minor) * 1000 + (tonumber(patch) or 0)
end

-- 1.50.0, the first release to make those two roots.
local RELEASE_150 = 1050000

-- The release that saved `db`, read before this load writes to it: the
-- stamp's; 1.50's for a 1.50 build's from before the stamp; 0 for an older
-- release's, which nothing names; nil for nothing to go on -- no saved
-- variables, a root that is not a table, or no settings in it.
local function SavedByRelease(db)
  if type(db) ~= "table" then return nil end
  local stamped = ReleaseNumber(db[SAVED_BY])
  if stamped then return stamped end
  if type(db.charGroups) == "table" or type(db.hiddenChars) == "table" then return RELEASE_150 end
  local profile = db.profile
  if type(profile) == "table" and next(profile) ~= nil then return 0 end
  return nil
end

-- 1.50.0: so many settings were renamed, moved or remade that a player
-- coming from 1.40 starts on 1.50's defaults, by the options' own Reset
-- settings (Core/MailboxUI.lua) and its keep list: recipients and recent
-- recipients, character groups, hidden characters, Mail Memory, History and
-- how long it keeps mail, whether the minimap icon is on, the characters.
-- The reset clears the saved style with the rest, so the look is the
-- default one: the Blizzard style on a plain UI, the host's under a host UI
-- (MailboxUI, UI.DefaultStyle).
-- The mail window says so the first time it opens, until the notice is
-- answered (Core/WhatsNew.lua).
local function ResetForRelease150()
  local UI = ns.MailboxUI
  if not (UI and type(UI.ResetSettings) == "function") then return end
  UI.ResetSettings()
  PostboxDB.notice = "1.50"
end

local UPGRADES = {
  { before = RELEASE_150, run = ResetForRelease150 },
}

-- `savedBy`: SavedByRelease's answer for what the client restored. A step
-- that fails is reported and the rest go on; the stamp is written either
-- way, so a step can never repeat at every login.
local function Upgrade(savedBy)
  local own = ReleaseNumber(ns.VERSION)
  if savedBy then
    for i = 1, #UPGRADES do
      local step = UPGRADES[i]
      if savedBy < step.before and step.before <= (own or math.huge) then
        local ok, err = pcall(step.run)
        if not ok and ns.NoteError then ns.NoteError(err) end
        if not ok and type(geterrorhandler) == "function" then
          local handler = geterrorhandler()
          if type(handler) == "function" then handler(err) end
        end
      end
    end
  end
  if own and type(PostboxDB) == "table" then PostboxDB[SAVED_BY] = ns.VERSION end
end

-- 1.70: the category buttons have a new default (Core/MailboxUI.lua,
-- GetGridLayout: three in a row, the other three hidden), which a profile
-- without an arrangement of its own reads. One last saved by 1.50 to 1.60,
-- or by a 1.70 build from before this default, keeps what it had: its
-- arrangement as the old default laid it, every button in the grid's own
-- order (a group's after them, as before), written out once. A profile from
-- 1.40 or earlier takes the new default: the 1.50 step (UPGRADES) has just
-- put it on today's defaults. Settled once per install, by its own mark at
-- the root, since a 1.70 build from before this default also stamps
-- `savedBy`; the mark stays through Reset everything (CENSUS_KEEP), so every
-- reset after it gives the new default. `fresh`: no saved variables at all
-- (ns.freshInstall), which starts on the new default; `savedBy`:
-- SavedByRelease's answer, read before this load stamped it.
local GRID_SETTLED = "gridDefault"
local GRID_BEFORE_170 = "bought,sold,canceled,expired,other,alts"

local function SettleGridDefault(fresh, savedBy)
  local db = PostboxDB
  if type(db) ~= "table" or db[GRID_SETTLED] ~= nil then return end
  db[GRID_SETTLED] = "1.70"
  if fresh or not (savedBy and savedBy >= RELEASE_150) then return end
  local profile = db.profile
  if type(profile) == "table" and profile.gridLayout == nil then profile.gridLayout = GRID_BEFORE_170 end
end

-- 1.70: the category buttons are on by default (Core/MailboxUI.lua,
-- showCategoryButtons), for a fresh install and after every reset. Off was
-- the default only from 1.50 to 1.60 (on from 1.35, when the switch came,
-- and always shown before it), so a profile last saved by one of those, or
-- by a 1.70 build from before this default, that never chose keeps them
-- off, as it showed them: written out once, through the setting's own
-- accessor (which forgets what the settings memo read). A profile from
-- 1.40 or earlier showed them, as 1.70 does by default, and the 1.50 step
-- (UPGRADES) has just put it on today's defaults anyway: left to the
-- default. Its own mark at the root, kept through Reset everything
-- (CENSUS_KEEP), so a reset after it gives the new default; not
-- SettleGridDefault's, which 1.70 builds from before this default already
-- stamped. `fresh`: no saved variables, which starts on the new default;
-- `savedBy`: SavedByRelease's answer, read before this load stamped it.
local GRID_SHOWN = "gridShown"

local function SettleGridShown(fresh, savedBy)
  local db = PostboxDB
  if type(db) ~= "table" or db[GRID_SHOWN] ~= nil then return end
  if not fresh and savedBy and savedBy >= RELEASE_150 then
    local profile = db.profile
    if type(profile) ~= "table" or profile.showCategoryButtons == nil then
      local UI = ns.MailboxUI
      if not (UI and type(UI.SetOption) == "function") then return end
      UI.SetOption("showCategoryButtons", false)
    end
  end
  db[GRID_SHOWN] = "1.70"
end

-- 1.70: a character group's button the arrangement does not name stands
-- after the rest in the order the groups were made (CollectTab,
-- RV.ReconcileGrid); before, it stood in the Character Groups list's order,
-- which is now that list's own. A player whose unnamed buttons stood in
-- another order keeps them where they were: every button the arrangement
-- leaves out written into it, after it, in the order the grid drew them --
-- the built-ins', then the groups' in the list's order -- once. Its own
-- mark at the root, kept through Reset everything (CENSUS_KEEP) as the
-- grid's is; run after SettleGridDefault, which may have written the
-- arrangement out first. `fresh`: no saved variables, so no groups.
-- 1.70: hiding a character no longer hides it as a recipient
-- (Core/MailMemory.lua, 2b). A 1.70 build from before that marked each
-- character whose hide had hidden its recipient too ("recipient" in
-- hiddenChars); every such recipient is offered again and its mark made
-- plain, once (MM.SettleRecipientMarks). A recipient hidden by hand stays
-- hidden. No release made those marks, so for a player coming from 1.60 or
-- earlier there is nothing to do. Its own mark at the root, written after
-- the work, and only once every mark was settled (a recipient that could
-- not be named yet waits for the next load). `fresh`: no saved variables.
local HIDDEN_SETTLED = "hiddenRecipients"

local function SettleHiddenRecipients(fresh)
  local db = PostboxDB
  if type(db) ~= "table" or db[HIDDEN_SETTLED] ~= nil then return end
  if not fresh then
    local MM = ns.MailMemory
    if not (MM and type(MM.SettleRecipientMarks) == "function") then return end
    if not MM.SettleRecipientMarks() then return end
  end
  db[HIDDEN_SETTLED] = "1.70"
end

local GROUPS_SETTLED = "groupOrder"

-- 2.0: Attachments on hover is Fan out by default (Core/MailboxUI.lua,
-- GetAttachHover), for a fresh install and after every reset; the tooltip
-- was the default until now and was stored as nothing, so a player who
-- chose it and one who never chose look the same. Every install that is
-- not fresh, a 2.0 dev build's included, keeps what it had: a profile with
-- no choice saved is written "tooltip", once; one that saved the fan keeps
-- it. Its own mark at the root, kept through Reset everything
-- (CENSUS_KEEP), so a reset after it gives the fan. `fresh`: no saved
-- variables, which starts on the new default.
local function SettleAttachHover(fresh)
  local db = PostboxDB
  if type(db) ~= "table" or db.attachHover ~= nil then return end
  db.attachHover = "2.0"
  if fresh then return end
  local profile = db.profile
  if type(profile) == "table" and profile.attachHover == nil then profile.attachHover = "tooltip" end
end

local function SettleGroupOrder(fresh)
  local db = PostboxDB
  if type(db) ~= "table" or db[GROUPS_SETTLED] ~= nil then return end
  db[GROUPS_SETTLED] = "1.70"
  if fresh then return end
  local CG, CT, UI = ns.CharacterGroups, ns.CollectTab, ns.MailboxUI
  if not (CG and type(CG.List) == "function" and CT and type(CT.GroupsByCreation) == "function"
      and type(CT.BuiltinGridIds) == "function" and UI and type(UI.GetGridLayout) == "function"
      and type(UI.SetGridLayout) == "function") then
    return
  end
  local stored = UI.GetGridLayout()
  local named = {}
  for i = 1, #stored do named[stored[i].id] = true end
  -- The groups with a button that the arrangement leaves out, in the
  -- list's order: where they stood until now.
  local listed, list = {}, CG.List()
  for i = 1, #list do
    local group = list[i]
    local id = "group:" .. tostring(group.id)
    if #group.members > 0 and not named[id] then listed[#listed + 1] = id end
  end
  local made = {}
  for i = 1, #listed do made[i] = listed[i] end
  table.sort(made, CT.GroupsByCreation)
  local moved = false
  for i = 1, #listed do
    if listed[i] ~= made[i] then moved = true end
  end
  if not moved then return end
  local entries = {}
  for i = 1, #stored do entries[i] = { id = stored[i].id, shown = stored[i].shown } end
  local builtins = CT.BuiltinGridIds()
  for i = 1, #builtins do
    if not named[builtins[i]] then entries[#entries + 1] = { id = builtins[i], shown = true } end
  end
  for i = 1, #listed do entries[#entries + 1] = { id = listed[i], shown = true } end
  UI.SetGridLayout(entries)
end

-- 2.1: a History, Sent or Returned entry keeps what it carried in itself
-- (Core/MailMemory.lua, 2c: MM.Stack), not in two tables of its own, so
-- every character's entries are made lean, once, here, before anything
-- reads them (MM.LeanRecords): nothing is dropped or changed but where the
-- stacks are kept. Its own mark at the root, written after the work; and
-- done again at the first load after an older Postbox saved these
-- (`savedBy` before 2.1), which keeps a new entry the old way. An entry
-- already lean is passed over, so doing it again changes nothing, and one
-- stopped short reads as it was (MM.LeanEntry). `fresh`: no saved
-- variables; `savedBy`: SavedByRelease's answer, read before this load
-- stamped it.
local HISTORY_SHAPE = "historyShape"
local RELEASE_210 = 2001000

local function SettleHistoryShape(fresh, savedBy)
  local db = PostboxDB
  if type(db) ~= "table" then return end
  if db[HISTORY_SHAPE] == 2 and not (savedBy and savedBy < RELEASE_210) then return end
  if not fresh then
    local MM = ns.MailMemory
    if not (MM and type(MM.LeanRecords) == "function") then return end
    MM.LeanRecords()
  end
  db[HISTORY_SHAPE] = 2
end

-- 2.1: each expiring-mail warning is switched where it lives -- Chat line
-- at login by its tick, the minimap marker by its Shape -- and Warn about
-- expiring mail only says which mail counts (Core/MailboxUI.lua,
-- GetMemoryWarn). Until now its Off silenced both, and the minimap icon
-- tooltip's warning words, and put Character order's Warnings first by
-- name. A player on Off sees after the update what they saw before: their
-- chat line and marker switched off, each as its own row writes it, and
-- Warnings first written as Name; the tooltip's words follow the two
-- (MinimapButton, TIP.Warned). memoryWarn itself stays "off", so 2.0.0
-- reads the profile as before: these are all 2.0.0's keys, with the same
-- meaning there. Everyone else has nothing written.
-- Its own mark at the root, written after the work and kept through Reset
-- everything (CENSUS_KEEP); and done again at the first load after an
-- older Postbox saved these (`savedBy` before 2.1), where Off silenced
-- everything again. Doing it again changes nothing. `fresh`: no saved
-- variables, so nothing to carry; `savedBy`: SavedByRelease's answer, read
-- before this load stamped it.
local WARN_SWITCHES = "warnSwitches"

local function SettleWarnSwitches(fresh, savedBy)
  local db = PostboxDB
  if type(db) ~= "table" then return end
  if db[WARN_SWITCHES] ~= nil and not (savedBy and savedBy < RELEASE_210) then return end
  local profile = db.profile
  if not fresh and type(profile) == "table" and profile.memoryWarn == "off" then
    local UI, MB, Store = ns.MailboxUI, ns.MinimapButton, ns.Store
    if not (UI and type(UI.GetOption) == "function" and type(UI.SetOption) == "function"
        and type(UI.GetCharacterOrder) == "function" and MB and type(MB.GetMarkerOn) == "function"
        and Store and type(Store.EnsurePath) == "function") then
      return
    end
    -- Chat line at login unticked, through its own setter (which forgets
    -- what the settings memo read).
    if UI.GetOption("warnAtLogin") then UI.SetOption("warnAtLogin", false) end
    -- The marker off, as Shape's Off writes it where it was on.
    if MB.GetMarkerOn() then Store.EnsurePath("profile.minimap").expiry = "off" end
    -- Warnings first (chosen, or the default) as the Name it sorted by.
    if UI.GetCharacterOrder() == "warnings" then profile.characterOrder = "name" end
  end
  db[WARN_SWITCHES] = "2.1"
end

-- 2.2: the Gold column's Written as is one choice for every list
-- (Core/MailboxUI.lua, GetGoldLook: goldLook), where each list kept its
-- own (rowGoldLook, largeGoldLook, historyGoldLook, saved only as
-- "coins"). A player who chose Coins on any list has Coins on every list;
-- anyone else has Letters, which is saved as nothing. The old keys are
-- left as they are, only read here, so an older version still reads them.
-- Once only, by its own mark at the root, kept through Reset everything
-- (CENSUS_KEEP): a later choice of Letters stays, and so does any choice
-- made in 2.2 by a player who goes back to an older Postbox for a while.
-- `fresh`: no saved variables, so nothing to carry.
local function SettleGoldLook(fresh)
  local db = PostboxDB
  if type(db) ~= "table" then return end
  if db.goldLookOne ~= nil then return end
  local profile = db.profile
  if not fresh and type(profile) == "table" then
    local coins = profile.rowGoldLook == "coins" or profile.largeGoldLook == "coins"
      or profile.historyGoldLook == "coins"
    local UI = ns.MailboxUI
    if not (UI and type(UI.SetGoldLook) == "function") then return end
    -- Through the setter, which forgets what the settings memo read.
    UI.SetGoldLook(coins and "coins" or nil)
  end
  db.goldLookOne = "2.2"
end

-- 2.2: and what the lists show is set once for every list too: which gold,
-- when the time left shows, and on WoW Forever which part of a sender's
-- name (Core/MailboxUI.lua: goldShow, expiryShow, senderNames), where each
-- list kept its own. Every list takes the choice of the mail rows the player
-- uses, one-line or Larger; none made there is the default, saved as
-- nothing. The old keys stay, only read here. Its own mark, and once only,
-- as SettleGoldLook.
local function SettleArrange(fresh)
  local db = PostboxDB
  if type(db) ~= "table" then return end
  if db.arrangeOne ~= nil then return end
  local profile = db.profile
  if not fresh and type(profile) == "table" then
    local UI = ns.MailboxUI
    if not (UI and type(UI.SetGoldMode) == "function" and type(UI.SetExpiryWhen) == "function"
        and type(UI.SetSenderName) == "function") then
      return
    end
    local rows = UI.GetOption("compactRows") and "row" or "large"
    -- Through the setters, which refuse a value they do not know (the
    -- default first, so it is what stands then).
    UI.SetGoldMode("both")
    UI.SetGoldMode(profile[rows .. "GoldMode"] or profile.goldMode or "both")
    UI.SetExpiryWhen(nil)
    UI.SetExpiryWhen(profile[rows .. "ExpiryWhen"] or profile.expiryWhen)
    UI.SetSenderName(nil)
    UI.SetSenderName(profile[rows .. "SenderName"])
    -- Larger mail rows wrote two coins ("8g 73s") whatever Down to said, and
    -- follow it now: a player on them who never chose keeps their silver,
    -- where Down to starts at gold (Retail).
    if rows == "large" and profile.rowGoldDown == nil and type(UI.SetGoldDown) == "function"
        and type(UI.GetGoldDown) == "function" and UI.GetGoldDown() == "gold" then
      UI.SetGoldDown("silver")
    end
  end
  db.arrangeOne = "2.2"
end

-- 2.2: the Offer switches (Options > Send tab) choose only what is suggested
-- as you type, and Buttons on the bar alone which buttons stand on the
-- recipient bar (Core/MailboxUI.lua, UI.GetBarButton). Until now an Offer
-- switch that was off took its button off the bar too, so a player with one
-- off has that button unticked, and the bar after the update is the bar
-- before it. A button with a choice saved keeps it. Once only, by its own
-- mark at the root, kept through Reset everything (CENSUS_KEEP): after it,
-- an Offer switch turned off leaves the bar alone at every load. `fresh`:
-- no saved variables, so nothing to carry.
local BAR_SETTLED = "barButtons"

local function SettleBarButtons(fresh)
  local db = PostboxDB
  if type(db) ~= "table" or db[BAR_SETTLED] ~= nil then return end
  local profile = db.profile
  if not fresh and type(profile) == "table" then
    local UI = ns.MailboxUI
    if not (UI and type(UI.SetOption) == "function" and type(UI.OfferKey) == "function"
        and type(UI.BAR_KEYS) == "table") then
      return
    end
    for id, key in pairs(UI.BAR_KEYS) do
      -- Through the setter, which forgets what the settings memo read.
      if profile[UI.OfferKey(id)] == false and profile[key] == nil then UI.SetOption(key, false) end
    end
  end
  db[BAR_SETTLED] = "2.2"
end

-- 2.2: the side rack takes the "+"'s place and is always out on the Send
-- tab (Core/KindLine.lua); the "+" no longer shows or hides it. Where a 2.2
-- build before that hid it (profile.kindLineHidden), the saved choice goes,
-- so the rack shows. Nothing reads or writes the key any more, so it is
-- cleared wherever it stands, with no mark of its own: a load with nothing
-- there writes nothing. `fresh`: no saved variables.
local function SettleRackShown(fresh)
  local profile = type(PostboxDB) == "table" and PostboxDB.profile
  if fresh or type(profile) ~= "table" or profile.kindLineHidden == nil then return end
  profile.kindLineHidden = nil
end

-- 2.2.1: a new setup starts with the side rack, right, from the bottom
-- (Core/KindLine.lua), where it started with the menu under the "+", and
-- the rack, once chosen, from the top. Both defaults are saved as nothing,
-- so a player of before has what they had written down: the menu where they
-- never chose, and the rack's place where they had the rack and never moved
-- it. Once only, by its own mark at the root, kept through Reset everything
-- (CENSUS_KEEP), which gives them the new defaults as any reset does.
-- `fresh`: no saved variables, so nothing to carry.
local function SettleRackDefault(fresh)
  local db = PostboxDB
  if type(db) ~= "table" or db.rackDefault ~= nil then return end
  if not fresh then
    local Store = ns.Store
    local profile = Store and Store.EnsurePath and Store.EnsurePath("profile")
    if not profile then return end
    local mode = profile.attachShortcuts
    if mode == nil then
      profile.attachShortcuts = "menu"
    elseif mode ~= "off" and mode ~= "menu" and profile.rackPlace == nil then
      profile.rackPlace = "right-start"
    end
  end
  db.rackDefault = "2.2.1"
end

-------------------------------------------------------------
-- 5. Error capture
--
-- A Lua error is announced once and then gone. By the time the player who
-- hit it gets round to writing the bug report, the single most useful thing
-- about it has scrolled out of the chat frame -- so what arrives instead is
-- "it broke", and the report is unactionable. Postbox's own are kept here for
-- the diagnostic snapshot to carry.
--
-- Only Postbox's OWN errors, and only where Postbox catches them itself:
--
--   * Postbox installs no error handler. The game's handler -- BugSack's,
--     where it is installed -- is the one every addon's errors reach, and
--     another addon's error never runs a line of Postbox.
--   * Where Postbox catches an error and carries on -- the event bus's
--     handlers, and the few places that pcall a step and pass what it threw
--     to the game's handler -- the error is noted here first (ns.NoteError),
--     then passed on exactly as before.
--   * The clicks on Postbox's own buttons that do real work (a collect, a
--     take, a return or delete and its question's Accept, the Send button,
--     the attachment slots) run through ns.Guard (section 5a): an error in
--     one is noted here, then handed to the game's handler where it was
--     raised, as the game would have handed it. So a report has those even
--     with the game's error display off and no BugSack.
--   * The rest of Postbox's errors reach the game's handler on their own.
--     Where BugSack's grabber keeps them, the report reads its list for the
--     ones naming Postbox when it is built (section 6, BugGrabberLines);
--     nothing of it is read before that.
--   * Nothing here runs until something has already gone wrong.
-------------------------------------------------------------

-- Twenty different errors at most, kept in the order first seen: the first
-- is almost always the one that matters and the rest are its wreckage, and
-- this text is meant to be pasted into an issue by hand. A repeat counts on
-- its first line wherever it falls; one past the twentieth is only counted.
local ERROR_LIMIT = 20
-- The lines of stack kept with an error: where Postbox caught it and the two
-- calls that led there. The message itself names the line that failed.
local STACK_LINES = 3
local errorLog = {}       -- first seen first; {text, count, when, stack}
local errorIndex = {}     -- text -> its entry in errorLog
local errorsSeen = 0      -- everything noted this session, repeats and dropped ones too

-- An addon path in a message is spelled with backslashes on one client and
-- forward slashes on another, and the prefix is the same for every line --
-- so it is worth neither the width nor the reader's attention.
local function ShortenPath(text)
  text = text:gsub("[Ii]nterface[\\/][Aa]dd[Oo]ns[\\/]Postbox[\\/]", "")
  return text
end

-- A repeat is counted, not appended. One error inside an OnUpdate or a list
-- refresh fires every frame, and twenty identical lines would push out the
-- different errors that came before it -- which are the interesting ones.
-- The count is itself a diagnosis: "x412" says this fires constantly.
--
-- `level`: where the stack starts, counted from here (1 is this function),
-- read once, for an error's first time; nil records no stack (the bus's
-- handlers have already unwound by the time it logs, so its stack would
-- only ever name the bus).
local function RecordError(text, level)
  errorsSeen = errorsSeen + 1

  local entry = errorIndex[text]
  if entry then
    entry.count = entry.count + 1
    return
  end
  if #errorLog >= ERROR_LIMIT then return end

  entry = {
    text  = text,
    count = 1,
    when  = (type(date) == "function" and date("%H:%M:%S")) or "?",
  }
  if level and type(debugstack) == "function" then
    local stack = debugstack(level, STACK_LINES, 0)
    -- The game may hand insecure code a secret in place of a stack; a secret
    -- cannot be searched or joined, so it is left out.
    if not (type(issecretvalue) == "function" and issecretvalue(stack)) and type(stack) == "string" then
      entry.stack = ShortenPath(stack)
    end
  end
  errorLog[#errorLog + 1] = entry
  errorIndex[text] = entry
end

-- What a catch of Postbox's calls with the error it caught, on the line
-- before it passes the error to the game's handler as it always has, so the
-- handler sees the same error from the same place. Noting never raises, so
-- it can never be the reason an error goes unreported.
--
-- Level 4 is the catch that called this: RecordError 1, pcall 2, NoteError
-- 3. Not a tail call, so this frame stays on the stack and the count holds.
-- `skip`: levels past the catch to start at (ns.Guard's handler, 1: the
-- stack is still standing there, so it starts where the error was raised).
local function NoteError(err, skip)
  local text
  if type(issecretvalue) == "function" and issecretvalue(err) then
    text = "(an error whose message the game keeps secret)"
  else
    text = ShortenPath(tostring(err))
  end
  pcall(RecordError, text, 4 + (skip or 0))
end
ns.NoteError = NoteError

-------------------------------------------------------------
-- 5a. Guarded clicks
--
-- ns.Guard(fn) -> a script for one of Postbox's own frames that runs fn and,
-- if fn raises, notes the error (NoteError) and hands it to the game's
-- handler -- BugSack's where it is installed -- from xpcall's handler,
-- where the error was raised and the stack still stands, as the game hands
-- a script's error itself and as Blizzard's own xpcall(f, CallErrorHandler)
-- does. Nothing is swallowed: the game's handler sees each error once, and
-- the click after it runs as any other. What fn returns is returned.
--
-- For Postbox's own scripts only, set where they are made. Never a frame,
-- script or function of the game's (COMBAT_TAINT.md): the guard changes no
-- one's taint, it only stands between a Postbox click and its own code.
--
-- Nothing per call: no table, no closure, no string. One wrapper per
-- function, made where the script is set and shared by every frame that
-- sets the same function (a list's rows share one).
-------------------------------------------------------------
do
  -- WoW's xpcall hands a call's arguments on to the function; stock Lua
  -- 5.1's drops them. Asked once, here. A client whose xpcall drops them
  -- gets each handler unwrapped, working exactly as before and reported as
  -- before, only not noted: a wrapper that put the arguments aside instead
  -- would have to choose how many a script is given, and a click must never
  -- lose one to be watched.
  local function Echo(a) return a end
  local probed, ran, echoed = pcall(xpcall, Echo, Echo, 1)
  local passesArgs = probed and ran == true and echoed == 1

  -- The game's handler raising inside this one would have Lua call this
  -- again for that error, and again; once is enough, so the second is let
  -- through. Cleared as the guarded call returns.
  local catching = false

  -- xpcall's message handler. A tail call into the game's handler, as
  -- CallErrorHandler's, so the stack it reads is the one it would read with
  -- Blizzard's own guard.
  local function Caught(err)
    if catching then return err end
    catching = true
    NoteError(err, 1)
    local handler = type(geterrorhandler) == "function" and geterrorhandler() or nil
    if type(handler) == "function" then return handler(err) end
    return err
  end

  local function Settle(ok, ...)
    catching = false
    if ok then return ... end
  end

  -- fn -> its wrapper. Weak both ways: an entry goes with the frames that
  -- held its wrapper.
  local made = setmetatable({}, { __mode = "kv" })

  function ns.Guard(fn)
    if not passesArgs or type(fn) ~= "function" then return fn end
    local guarded = made[fn]
    if not guarded then
      guarded = function(...) return Settle(xpcall(fn, Caught, ...)) end
      made[fn] = guarded
    end
    return guarded
  end
end

-- The event bus pcalls its handlers and logs what they threw, and event
-- handlers are where a mail addon does most of its work. This is what the
-- bus's logger is pointed at, so its errors are noted with the rest; it
-- prints them to chat as it always has, and hands nothing to the game's
-- handler, as before.
--
-- Everything it is given is recorded, not just the lines saying "error": the
-- bus logs nothing routine. Its three messages are a handler that threw, an
-- event it could not register, and an event this client has never heard of,
-- and the last two are worth a bug report the first time they happen.
local function LogLine(text, ...)
  if type(text) == "string" then pcall(RecordError, ShortenPath(text)) end
  ns.Print(text, ...)
end

-------------------------------------------------------------
-- 5b. The performance record
--
-- "The game freezes for a few seconds when I open the mailbox" arrives from a
-- machine nobody here can sit at, about an inbox nobody here has. The next
-- report has to carry numbers, so each mailbox open is measured: its own
-- stages, then -- for a bounded window after it -- what every inbox update
-- cost, and, at both ends of that window, how many slow frames the game's own
-- addon profiler counted. That last pair is what says whether a freeze during
-- the open was Postbox, some other addon, or not addon code at all.
-- /postbox debug prints it (BuildDiagnosticReport, section 6).
--
-- The window leaves out what the player does later in the same visit, and the
-- close: the profiler charged Postbox slow frames that none of the window's
-- steps accounted for. So the visit is recorded too, on the same open: each
-- tab switch, view switch and first build, every call that asks a bag addon
-- to repaint, and the close with its parts -- one timing per action, not per
-- event -- until the close has been timed.
--
-- The rules, because this rides the one path a player has called slow:
--   * Off unless the player turns it on. Recording is a saved choice -- "off"
--     (the default), "on" or "detail" -- made in the bug report's window or
--     with /postbox perf, and read at login: the hitch a report is wanted for
--     is often the first open after a /reload. Off, ns.Perf is not published
--     at all, so every call site reads nil and carries on exactly as it would
--     with this section gone. The report's profiler and data lines are read
--     when a report is made, whatever the setting.
--   * Nothing is measured away from a mailbox. On, a call site reads ns.Perf,
--     finds no open record (Perf.cur for the window, Perf.visit for the
--     visit), and carries on; a measured step costs two debugprofilestop()
--     calls and a few additions.
--   * The window ends by itself: at the mailbox closing, or at the first
--     measured step more than WINDOW seconds after the open. No timer, no
--     OnUpdate.
--   * On, the record is kept lean: one table per open, allocated once, the
--     profiler read at the window's two ends and at the close, and the
--     padlock verdicts counted rather than timed. The dearest parts -- walking
--     the inbox at a window's end, answering the two item-data events every
--     other addon's item loads fire, and timing each verdict -- are "detail".
--     Even then the item events are listened to only while a window is open.
--     A report walks the inbox for itself while a mailbox is open, either way.
--   * Numbers only, and nothing saved but the choice itself: no character,
--     sender or item name is recorded, and a /reload starts the record afresh
--     (as the profiler itself does).
--   * The visit also counts how the client deletes the mails Postbox empties
--     (MailService, "the inbox, followed", calls Perf.Removal): how long from
--     the take that emptied a mail to the inbox update that dropped it, and
--     whether the command channel was held by a command not Postbox's in
--     between -- whether the client's delete is a command of its own. Those
--     two decide how a collect run is paced, and no client source says them.
--     Off, the service reads ns.Perf, finds nil, and does nothing more.
--   * And two things the inbox's reading leans on (MailService, "look",
--     calls Perf.Days and Perf.Window): whether a mail's time left runs down
--     between inbox updates or only changes with one -- the first mail
--     listed, read at an update and again at the next, or at a command of
--     Postbox's with no update since -- whether new mail arriving at an
--     unchanged count moves the list's first and last mail, and whether a
--     mail leaving a full list (the server holding more than it lists) has
--     one more listed at the foot in the same update, the count unchanged,
--     or the count falls. Counts, seconds and days only.
-------------------------------------------------------------

-- Perf.cur is the open being counted, or nil, Perf.visit the open whose
-- visit is being recorded, or nil, Perf.run the collect run being recorded,
-- or nil, and Perf.detail whether recording is on in detail: the fields a
-- call site may read directly, as the cheapest possible "is anything
-- measuring". Published as ns.Perf only while recording is on
-- (ns.SetPerfRecording, below).
--
-- A collect run is recorded whole, whatever the window (Perf.RunBegin and
-- Perf.RunEnd, from Core/CollectTab.lua's BeginRun, FinishRun and StopRun):
-- the window's 30 seconds rarely hold one, and a run is where a player
-- feels the frames go. Its takes, the mails it emptied, the same timed steps
-- as the window's (a step counts into both while both are live), the bag
-- calls, the rows its refreshes left as they were or that followed their
-- mail, and the game's profiler at its two ends: frames over 5, 10, 50 and
-- 100 ms for the game, all addons and Postbox, and which addons gained the
-- most frames over 5 ms. The last three runs are kept; a report made during
-- one shows it so far.
local Perf = {}

do
  local WINDOW = 30         -- seconds after an open that its costs are counted
  local KEEP = 8            -- opens remembered

  -- Enum.AddOnProfilerMetric's values today, for a client that publishes the
  -- profiler without the enum. The enum wins wherever it answers.
  local METRIC = {
    RecentAverageTime = 1, PeakTime = 4,
    CountTimeOver1Ms = 5, CountTimeOver5Ms = 6, CountTimeOver10Ms = 7, CountTimeOver50Ms = 8,
    CountTimeOver100Ms = 9, CountTimeOver500Ms = 10, CountTimeOver1000Ms = 11,
  }
  local SLOW = { "CountTimeOver100Ms", "CountTimeOver500Ms", "CountTimeOver1000Ms" }
  local STAGES = { "build", "draft", "select", "seed", "refresh", "layout" }
  local ITEM_EVENTS = { "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }

  -- The visit's timings (Perf.Done), in the order the report lists them.
  -- ACTS are what the player did. BAGS are the calls that ask a bag addon, or
  -- the client's own bags, to draw again, and their sum is the visit's and
  -- the close's "bags". A verdict is Postbox's own padlock check on one bag
  -- slot: it runs inside those calls and inside the bag addons' own repaints,
  -- so it is counted apart and never stands as the longest step.
  -- "contacts" is a part of a switch to Send, not an action of its own: the
  -- category bar's dimming read from the contact lists, whose first read in
  -- a session (or after a loading screen) builds them -- the guild roster
  -- walked, every name keyed and sorted -- before the tab's first frame.
  local ACTS = { "send", "contacts", "mail", "history", "view", "picker" }
  local BAGS = { "arm", "rearm", "blizz", "baganator", "eui", "eui on show", "slots", "ungrey", "hooks" }
  local IS_BAG = {}
  for i = 1, #BAGS do IS_BAG[BAGS[i]] = true end
  local CLOSE_PARTS = { "memory", "settle", "bags", "draft", "hide" }

  -- A record's numbered slots, which Perf.Open's constructor lays out:
  --     1-15  each timed step of the window: count, total ms and longest ms,
  --           three apiece from KIND_AT[kind];
  --    16-21  each stage's ms, from STAGE_AT[name];
  --    22-48  the profiler's slow-frame counts, nine at a time (the game's
  --           three, all addons' three, Postbox's three): at the open from
  --           SLOW_OPEN, at the window's end from SLOW_END, at the close from
  --           SLOW_CLOSE;
  --    49-96  each visit timing (ACTS, BAGS, then the verdicts'): count, total
  --           ms and longest ms, from ACT_AT[kind];
  --   97-100  the session's first of these, from FIRST_AT[kind]: the Send
  --           tab's first show fills its contact lists, History makes its
  --           rows, the picker its frame;
  --  101-105  each part of the close, from PART_AT[name];
  --  106-112  the named ones below: the bag calls' total ms, the tooltip reads
  --           so far at the open and at the close, the close's clock mark and
  --           its ms, the inbox walk at the window's end, and the memory reads
  --           of reports made during the window.
  -- false is "not yet" (or, for a slow count, "the profiler would not say").
  -- Slots rather than named fields, because a slot costs 16 bytes and a
  -- named field 40, and rather than tables of their own, because this way
  -- an open is one allocation.
  local KIND_AT = { sync = 1, refresh = 4, rows = 7, capture = 10, summary = 13 }
  local STAGE_AT = {}
  for i = 1, #STAGES do STAGE_AT[STAGES[i]] = 15 + i end
  local SLOW_OPEN, SLOW_END, SLOW_CLOSE = 22, 31, 40
  local ACT_AT = {}
  for i = 1, #ACTS do ACT_AT[ACTS[i]] = 46 + 3 * i end
  for i = 1, #BAGS do ACT_AT[BAGS[i]] = 64 + 3 * i end
  ACT_AT.verdict = 94
  local FIRST_AT = { send = 97, contacts = 98, history = 99, picker = 100 }
  local PART_AT = {}
  for i = 1, #CLOSE_PARTS do PART_AT[CLOSE_PARTS[i]] = 100 + i end
  local BAG_MS, SCANS, SCANS_END, CLOSE_AT, CLOSE_MS, END_WALK, REPORT_MS =
    106, 107, 108, 109, 110, 111, 112

  -- A collect run's record (Perf.RunBegin, below), in numbered slots too:
  --     1-15  the timed steps, at KIND_AT as an open's are, so End adds to
  --           both the same way;
  --    16-42  each bag call (BAGS): count, total ms and longest ms, from
  --           RUN.BAG_AT[kind];
  --    43-54  the profiler's counts of frames over 5 / 10 / 50 / 100 ms at
  --           the run's start, four at a time: the game's, all addons',
  --           Postbox's (RUN.OVER);
  --    55-66  the same at its end.
  local RUN = { KEEP = 3, P0 = 43, P1 = 55, SLOTS = 66, BAG_AT = {},
    OVER = { "CountTimeOver5Ms", "CountTimeOver10Ms", "CountTimeOver50Ms", "CountTimeOver100Ms" } }
  for i = 1, #BAGS do RUN.BAG_AT[BAGS[i]] = 13 + 3 * i end

  -- The frame probe ("The frame probe", below): off unless /postbox perf
  -- test armed it this session.
  local PROBE = { on = false, live = false }

  local opens, count = {}, 0
  local firstDone = {}      -- which of FIRST_AT this session has already timed
  local lastInbox = nil     -- the inbox as last read at a mailbox
  -- Without detail, the counts the last visit's updates read, in the one
  -- table this keeps for them.
  local lastCounts = { counts = true, shown = 0, total = 0, at = "?" }
  local watching = false
  local itemFrame = nil     -- detail's item-event listener, made on first use
  local memoryReadMs = 0    -- the costliest memory read a report has made

  -- What is recording now: "off", "on" or "detail". The saved choice
  -- (Core/MailboxUI.lua, UI.GetPerfRecord) is the truth; this follows it at
  -- login and at every change made through the switch below.
  local MODES = { off = true, on = true, detail = true }
  local mode = "off"

  Perf.detail = false

  -- Milliseconds, high resolution: what every duration here is measured in.
  local Clock = type(debugprofilestop) == "function" and debugprofilestop
    or function() return 0 end

  -- Clamped: another addon calling debugprofilestart moves the clock's origin,
  -- and one step measured across that would come out negative.
  local function Since(mark)
    local ms = Clock() - mark
    return ms > 0 and ms or 0
  end

  -- Seconds, and the frame's own clock: the same for everything that runs
  -- within one frame, which is what makes it the frame counter below.
  local function Now()
    return type(GetTime) == "function" and GetTime() or 0
  end

  local function MetricId(name)
    local enum = type(Enum) == "table" and Enum.AddOnProfilerMetric
    local id = type(enum) == "table" and enum[name]
    return type(id) == "number" and id or METRIC[name]
  end

  -- The profiler, or nil and the reason there is none to read.
  local function Profiler()
    local api = C_AddOnProfiler
    if type(api) ~= "table" or type(api.GetApplicationMetric) ~= "function" then
      return nil, "not on this client"
    end
    if type(api.IsEnabled) == "function" then
      local ok, on = pcall(api.IsEnabled)
      if ok and not on then return nil, "profiler off" end
    end
    return api
  end

  local function Metric(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or type(value) ~= "number" then return nil end
    if type(issecretvalue) == "function" and issecretvalue(value) then return nil end
    return value
  end

  -- Frames over 100 / 500 / 1000 ms so far this session, into t[at] onwards:
  -- the whole game's three, all addons' together, Postbox's alone.
  -- -> whether the profiler answered at all.
  local function SlowInto(t, at)
    local api = Profiler()
    if not api then return false end
    for i = 1, #SLOW do
      local id = MetricId(SLOW[i])
      t[at + i - 1] = Metric(api.GetApplicationMetric, id) or false
      t[at + i + 2] = Metric(api.GetOverallMetric, id) or false
      t[at + i + 5] = Metric(api.GetAddOnMetric, ADDON_NAME, id) or false
    end
    return true
  end

  -- The same counts now, in a table of their own (from slot 1): for a report.
  local function SlowCounts()
    local t = {}
    if SlowInto(t, 1) then return t end
    return nil
  end

  local function InboxCount()
    if type(GetInboxNumItems) ~= "function" then return 0, 0 end
    local ok, shown, total = pcall(GetInboxNumItems)
    if not ok then return 0, 0 end
    shown = tonumber(shown) or 0
    return shown, tonumber(total) or shown
  end

  -- The tooltip reads the padlock verdicts have made this session
  -- (Lib/InventoryLock.lua): the costly part of a verdict.
  local function TooltipScans()
    local lock = ns.Core and ns.Core.InventoryLock
    return lock and tonumber(lock.tooltipScans) or 0
  end

  -- What the inbox holds, as counts. One walk, at a window's end with detail
  -- on, or for a report; never per event.
  local function InboxSummary()
    if type(GetInboxHeaderInfo) ~= "function" then return nil end
    local shown, total = InboxCount()
    local s = { shown = shown, total = total, withItems = 0, slots = 0, cold = 0,
                auction = 0, cod = 0, done = 0, unloaded = 0 }
    local Mail = ns.MailService or {}
    local slotsMax = tonumber(Mail.MAX_ATTACHMENTS) or 16
    local cached = type(C_Item) == "table" and C_Item.IsItemDataCachedByID or nil
    local canScan = type(GetInboxItem) == "function" and type(cached) == "function"
    for index = 1, shown do
      local _, _, sender, subject, _, cod, _, itemCount = GetInboxHeaderInfo(index)
      if sender == nil and subject == nil then
        s.unloaded = s.unloaded + 1
      else
        itemCount = tonumber(itemCount) or 0
        if itemCount > 0 then
          s.withItems = s.withItems + 1
          s.slots = s.slots + itemCount
        end
        if (tonumber(cod) or 0) > 0 then s.cod = s.cod + 1 end
        if type(Mail.ClassifyMail) == "function" then
          local ok, kind = pcall(Mail.ClassifyMail, index)
          if ok and kind and kind ~= "other" then s.auction = s.auction + 1 end
        end
        if type(Mail.IsReadPersistent) == "function" then
          local ok, done = pcall(Mail.IsReadPersistent, index)
          if ok and done then s.done = s.done + 1 end
        end
        -- Attachments can sit in any of the slots, so the walk goes until the
        -- header's count of them has been found rather than through all 16.
        if itemCount > 0 and canScan then
          local found = 0
          for slot = 1, slotsMax do
            local _, itemID = GetInboxItem(index, slot)
            if itemID then
              if not cached(itemID) then s.cold = s.cold + 1 end
              found = found + 1
              if found >= itemCount then break end
            end
          end
        end
      end
    end
    return s
  end

  -- Perf.cur and not Perf.Live(): the window's end is noticed by the steps
  -- around this, and one GetTime per item event was most of its cost.
  local function OnItemData()
    local rec = Perf.cur
    if rec then rec.items = rec.items + 1 end
  end

  -- Checked first, and the registration pcalled as well: a client that has
  -- dropped one of these events must not throw from here.
  local function EventKnown(name)
    local utils = C_EventUtils
    if type(utils) ~= "table" or type(utils.IsEventValid) ~= "function" then return false end
    local ok, valid = pcall(utils.IsEventValid, name)
    return ok and valid == true
  end

  -- A frame of its own rather than the event bus. A window ends inside
  -- another event's dispatch (the close, or an inbox update past its time),
  -- where the bus can only mark a handler removed, so both events stayed
  -- registered until each next fired. A frame lets go at once.
  local function WatchItems(on)
    if on == watching then return end
    if on and not itemFrame then
      if type(CreateFrame) ~= "function" then return end
      itemFrame = CreateFrame("Frame")
      itemFrame:SetScript("OnEvent", OnItemData)
    end
    watching = on
    for i = 1, #ITEM_EVENTS do
      local name = ITEM_EVENTS[i]
      if not on then
        pcall(itemFrame.UnregisterEvent, itemFrame, name)
      elseif EventKnown(name) then
        pcall(itemFrame.RegisterEvent, itemFrame, name)
      end
    end
  end

  local function Note(rec, ms, kind)
    if ms > rec.longest then rec.longest, rec.longestKind = ms, kind end
  end

  -- The open being counted, or nil. The window's end is noticed here, by
  -- whatever asks first after it has passed.
  function Perf.Live()
    local rec = Perf.cur
    if not rec then return nil end
    if Now() - rec.openedAt > WINDOW then
      Perf.Settle("timed out")
      return nil
    end
    return rec
  end

  -- The full open path has begun (Core/MailboxUI.lua, OnMailShow). -> a clock
  -- mark for the first Stage.
  --
  -- Every field is named here, false for "not yet", so the record is sized
  -- once and never grows.
  function Perf.Open()
    if Perf.cur then Perf.Settle("reopened") end
    count = count + 1
    local detail = Perf.detail and true or false
    local rec = {
      0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,              -- KIND_AT
      false, false, false, false, false, false,                      -- STAGE_AT
      false, false, false,  false, false, false,  false, false, false, -- SLOW_OPEN
      false, false, false,  false, false, false,  false, false, false, -- SLOW_END
      false, false, false,  false, false, false,  false, false, false, -- SLOW_CLOSE
      0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,    -- ACT_AT: ACTS
      0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,              -- BAGS
      0, 0, 0,  0, 0, 0,  0, 0, 0,  0, 0, 0,
      0, 0, 0,                                                       -- verdict
      false, false, false, false,                                    -- FIRST_AT
      false, false, false, false, false,                             -- PART_AT
      0, 0, false, false, false, false, false,                       -- BAG_MS...REPORT_MS
      no = count,
      at = (type(date) == "function" and date("%H:%M")) or "?",
      openedAt = Now(), t0 = 0, show = false,
      evt = 0, frames = 0, lastFrame = false, firstEvt = false, lastEvt = false,
      openShown = 0, openTotal = 0, firstShown = false, firstTotal = false,
      lastShown = false, lastTotal = false,
      walk = 0, binds = 0, items = 0, asks = 0, cold = 0,
      longest = 0, longestKind = false,
      prof = false, profEnd = false, profClose = false, ended = false, span = 0,
      closing = false, verdicts = 0, detail = detail,
      -- Perf.Removal: emptied mails seen to go, their ms in all and the
      -- longest, how many with the channel held by another command in the
      -- gap, and how many were not seen to go (still listed after the
      -- service stopped waiting, or at the close).
      rmN = 0, rmMs = 0, rmMax = 0, rmBusy = 0, rmStayed = 0,
      -- Perf.Days: a mail's time left read twice, with no inbox update
      -- between (db*) or across one (da*): how many readings, the longest
      -- time apart, and how many found it the same, run down by the time
      -- between, or anything else.
      dbN = 0, dbMax = 0, dbSame = 0, dbDown = 0, dbOther = 0,
      daN = 0, daMax = 0, daSame = 0, daDown = 0, daOther = 0,
      -- Perf.Window: new mail at an unchanged count -- how many times, how
      -- often the first and the last mail listed changed with it, and the
      -- last time's count, server counts before and after and the two
      -- ends' time left before and after.
      wN = 0, wTop = 0, wFoot = 0, wAt = 0, wT0 = 0, wT1 = 0,
      wD1 = false, wD1n = false, wDn = false, wDnn = false,
      -- And mail gone from a full list (the server's count down, more held
      -- than listed): how many times one more was listed at the foot in the
      -- same update, the count unchanged (and how often the last mail listed
      -- changed with it), how many times the count fell instead, and the
      -- last time's counts.
      gSame = 0, gFoot = 0, gFell = 0, gAt = 0, gN = 0, gT0 = 0, gT1 = 0,
    }
    rec.openShown, rec.openTotal = InboxCount()
    rec.prof = SlowInto(rec, SLOW_OPEN)
    rec[SCANS] = TooltipScans()
    opens[(count - 1) % KEEP + 1] = rec
    Perf.cur = rec
    Perf.visit = rec
    if detail then WatchItems(true) end
    -- The frame probe's idle sample of this visit, where it is armed.
    if PROBE.on then PROBE.Idle() end
    rec.t0 = Clock()
    return rec.t0
  end

  -- One stage of the open path, from `since`; `last` closes the open's total.
  -- -> the mark for the next stage.
  function Perf.Stage(name, since, last)
    local rec = Perf.cur
    if not (rec and since) then return nil end
    local at = STAGE_AT[name]
    if at then rec[at] = (rec[at] or 0) + Since(since) end
    -- The total is on the line as it is, so it does not compete for the
    -- longest step; the refresh inside its select stage does, as a refresh.
    if last then rec.show = Since(rec.t0) end
    return Clock()
  end

  -- A measured step: Begin -> mark or nil, End(kind, mark). Measured while
  -- the open's window is counting or a collect run is being recorded
  -- (Perf.run), and counted into whichever of the two is live: the call
  -- sites ask for a mark only when one of them is.
  function Perf.Begin()
    if not (Perf.Live() or Perf.run) then return nil end
    return Clock()
  end

  function Perf.End(kind, mark)
    if not mark then return end
    local rec, run = Perf.cur, Perf.run
    if not (rec or run) then return end
    local ms = Since(mark)
    local at = KIND_AT[kind]
    if PROBE.live then PROBE.fP = PROBE.fP + ms end
    if rec then
      if at then
        rec[at] = rec[at] + 1
        rec[at + 1] = rec[at + 1] + ms
        if ms > rec[at + 2] then rec[at + 2] = ms end
      end
      Note(rec, ms, kind)
    end
    if run and at then
      run[at] = run[at] + 1
      run[at + 1] = run[at + 1] + ms
      if ms > run[at + 2] then run[at + 2] = ms end
    end
  end

  -- The list refresh's walk, up to where it binds rows: a part of the
  -- refresh, so it is added up but never the longest step on its own.
  function Perf.Walk(mark)
    if not mark then return end
    local rec, run = Perf.cur, Perf.run
    if not (rec or run) then return end
    local ms = Since(mark)
    if rec then rec.walk = rec.walk + ms end
    if run then run.walk = run.walk + ms end
  end

  function Perf.Rows(mark, bound)
    if not mark then return end
    local rec, run = Perf.cur, Perf.run
    bound = tonumber(bound) or 0
    if rec then rec.binds = rec.binds + bound end
    if run then run.binds = run.binds + bound end
    Perf.End("rows", mark)
  end

  -- A row asked the client for an item's info by id; `cached` is whether it
  -- had it. An uncached ask is a server request, answered by an item event.
  function Perf.ItemAsk(cached)
    local rec = Perf.Live()
    if not rec then return end
    rec.asks = rec.asks + 1
    if not cached then rec.cold = rec.cold + 1 end
  end

  -- MAIL_INBOX_UPDATE, from the shell's handler. -> a mark for End("sync").
  -- Past the window, a run being recorded still times the handler.
  function Perf.InboxEvent()
    local rec = Perf.Live()
    if not rec then return Perf.run and Clock() or nil end
    rec.evt = rec.evt + 1
    local now = Now()
    if now ~= rec.lastFrame then
      rec.frames = rec.frames + 1
      rec.lastFrame = now
    end
    rec.firstEvt = rec.firstEvt or (now - rec.openedAt)
    rec.lastEvt = now - rec.openedAt
    local shown, total = InboxCount()
    if not rec.firstShown then rec.firstShown, rec.firstTotal = shown, total end
    rec.lastShown, rec.lastTotal = shown, total
    return Clock()
  end

  -----------------------------------------------------------
  -- The visit: Mark -> clock mark or nil, Done(kind, mark)
  -----------------------------------------------------------

  function Perf.Mark()
    if not Perf.visit then return nil end
    return Clock()
  end

  -- One action or one bag call, on the open it belongs to. -> its ms.
  -- A verdict is also counted by its caller, straight onto rec.verdicts,
  -- and comes here only to be timed, with detail on.
  function Perf.Done(kind, mark)
    local rec = Perf.visit
    if not (rec and mark) then return nil end
    local ms = Since(mark)
    local at = ACT_AT[kind]
    if at then
      rec[at] = rec[at] + 1
      rec[at + 1] = rec[at + 1] + ms
      if ms > rec[at + 2] then rec[at + 2] = ms end
    end
    if IS_BAG[kind] then
      rec[BAG_MS] = rec[BAG_MS] + ms
      if rec.closing then
        local part = PART_AT.bags
        rec[part] = (rec[part] or 0) + ms
      end
      -- And on the collect run being recorded, if one is.
      local run = Perf.run
      if run then
        local r = RUN.BAG_AT[kind]
        run[r] = run[r] + 1
        run[r + 1] = run[r + 1] + ms
        if ms > run[r + 2] then run[r + 2] = ms end
      end
    end
    local first = FIRST_AT[kind]
    if first and not firstDone[kind] then
      firstDone[kind] = true
      rec[first] = ms
    end
    if kind ~= "verdict" then Note(rec, ms, kind) end
    return ms
  end

  -- A mail Postbox emptied has left the inbox: `ms` from the take that
  -- emptied it to the inbox update that dropped it, and `busy`, whether the
  -- command channel was seen held in between by a command not Postbox's.
  function Perf.Removal(ms, busy)
    local rec = Perf.visit
    if not rec then return end
    ms = tonumber(ms) or 0
    rec.rmN = rec.rmN + 1
    rec.rmMs = rec.rmMs + ms
    if ms > rec.rmMax then rec.rmMax = ms end
    if busy then rec.rmBusy = rec.rmBusy + 1 end
  end

  -- An emptied mail the service stopped waiting on before it was seen to go.
  function Perf.RemovalStayed()
    local rec = Perf.visit
    if rec then rec.rmStayed = rec.rmStayed + 1 end
  end

  -- A mail's time left read twice (MailService, "look"): it ran down `drift`
  -- seconds over `wall` seconds; `between`, with no inbox update between
  -- the two readings. The same within half a second, or down by the time
  -- between within a second (or a twentieth of it), or neither.
  function Perf.Days(drift, wall, between)
    local rec = Perf.visit
    if not rec then return end
    drift, wall = tonumber(drift) or 0, tonumber(wall) or 0
    local off = drift - wall
    if off < 0 then off = -off end
    local same = drift > -0.5 and drift < 0.5
    local down = not same and off <= math.max(1, wall * 0.05)
    if between then
      rec.dbN = rec.dbN + 1
      if wall > rec.dbMax then rec.dbMax = wall end
      if same then rec.dbSame = rec.dbSame + 1 elseif down then rec.dbDown = rec.dbDown + 1 else rec.dbOther = rec.dbOther + 1 end
    else
      rec.daN = rec.daN + 1
      if wall > rec.daMax then rec.daMax = wall end
      if same then rec.daSame = rec.daSame + 1 elseif down then rec.daDown = rec.daDown + 1 else rec.daOther = rec.daOther + 1 end
    end
  end

  -- New mail at an unchanged count (`n` listed, the server's count from
  -- `t0` to `t1`): whether the first and the last mail listed changed, and
  -- their time left before and after (nil where unread). With `t1` below
  -- `t0`, mail gone from a full list instead: `n0` listed before, `n` now
  -- -- as many, with the last mail listed changed or not (`footMoved`), or
  -- fewer.
  function Perf.Window(n, t0, t1, topMoved, footMoved, d1, d1n, dn, dnn, n0)
    local rec = Perf.visit
    if not rec then return end
    n, t0, t1 = tonumber(n) or 0, tonumber(t0) or 0, tonumber(t1) or 0
    if t1 < t0 then
      n0 = tonumber(n0) or n
      if n >= n0 then
        rec.gSame = rec.gSame + 1
        if footMoved then rec.gFoot = rec.gFoot + 1 end
      else
        rec.gFell = rec.gFell + 1
      end
      rec.gAt, rec.gN, rec.gT0, rec.gT1 = n0, n, t0, t1
      return
    end
    rec.wN = rec.wN + 1
    if topMoved then rec.wTop = rec.wTop + 1 end
    if footMoved then rec.wFoot = rec.wFoot + 1 end
    rec.wAt, rec.wT0, rec.wT1 = n, t0, t1
    rec.wD1, rec.wD1n, rec.wDn, rec.wDnn = tonumber(d1) or false, tonumber(d1n) or false,
      tonumber(dn) or false, tonumber(dnn) or false
  end

  -- The close, from the first of the handlers that answer it (Mail Memory's
  -- save runs before the shell's close) to the end of the shell's. Both close
  -- signals arrive for one close; the second finds nothing to time.
  function Perf.CloseBegin()
    local rec = Perf.visit
    if not rec or rec.closing then return end
    rec.closing = true
    if PROBE.live and (PROBE.phase == "wait" or PROBE.phase == "base") then PROBE.Halt() end
    rec[CLOSE_AT] = Clock()
    -- Read before the window's own end, in the same frame: the close's frame
    -- is counted by the next read, which is the next open's.
    rec.profClose = SlowInto(rec, SLOW_CLOSE)
  end

  function Perf.ClosePart(name, mark)
    local rec = Perf.visit
    if not (rec and rec.closing and mark) then return end
    local at = PART_AT[name]
    if at then rec[at] = (rec[at] or 0) + Since(mark) end
  end

  function Perf.CloseEnd()
    local rec = Perf.visit
    if not (rec and rec.closing) then return end
    rec[CLOSE_MS] = Since(rec[CLOSE_AT])
    rec.closing = false
    rec[SCANS_END] = TooltipScans()
    Perf.visit = nil
    -- A run the close stopped is over with it, whether or not the run has
    -- heard yet (Core/CollectTab.lua, StopRun).
    if Perf.run then Perf.RunEnd("closed") end
  end

  -- The window is over: the mailbox closed, time ran out, or another open
  -- began. Safe to call with nothing open.
  function Perf.Settle(reason)
    local rec = Perf.cur
    if not rec then return end
    Perf.cur = nil
    WatchItems(false)
    rec.ended = reason
    rec.span = Now() - rec.openedAt
    rec.profEnd = SlowInto(rec, SLOW_END)
    -- An open that saw no update has nothing to add. Without detail, the
    -- box is what the last update read.
    local seen = rec.lastShown or 0
    if not Perf.detail then
      if not rec.firstShown then return end
      lastCounts.shown, lastCounts.total, lastCounts.at = seen, rec.lastTotal or seen, rec.at
      lastInbox = lastCounts
      return
    end
    -- With detail, the box is walked. A closing mailbox may already read
    -- empty; that says nothing about the box this open saw, so the counts
    -- its last update read stand in for it. The walk is Postbox's own work,
    -- and at a close it is part of the close.
    local walkAt = Clock()
    local ok, summary = pcall(InboxSummary)
    rec[END_WALK] = Since(walkAt)
    if rec.closing then rec[PART_AT.settle] = rec[END_WALK] end
    if not ok then summary = nil end
    if summary and (summary.shown > 0 or (rec.firstShown and seen == 0)) then
      lastInbox = summary
    elseif seen > 0 then
      lastInbox = { shown = seen, total = rec.lastTotal or seen, partial = true }
    else
      return
    end
    lastInbox.at = rec.at
  end

  -- Detail on or off, now: the switch below's live half. An open still
  -- counting starts or stops its item events now, and the verdicts their
  -- timing; its inbox is walked, or not, by whatever detail says when it
  -- ends.
  function Perf.SetDetail(on)
    on = on and true or false
    Perf.detail = on
    local rec = Perf.Live()
    if not rec then return end
    if on then rec.detail = true end
    WatchItems(on)
  end

  -- The switch, published whatever it says: the bug report's control and
  -- /postbox perf both turn it. `m` is saved, then made live; nil makes the
  -- saved choice live, which is what login does and what follows a reset.
  -- -> the mode now live.
  --
  -- Off ends the open being counted, and its visit with it, and takes the
  -- record down: from then on every call site reads nil. On starts at the
  -- next open, whose stages the record has to see from the beginning.
  function ns.SetPerfRecording(m)
    local UI = ns.MailboxUI
    if m == nil then
      m = UI and type(UI.GetPerfRecord) == "function" and UI.GetPerfRecord() or mode
    elseif not MODES[m] then
      return mode
    else
      if UI and type(UI.SetPerfRecord) == "function" then UI.SetPerfRecord(m) end
      -- Turned on after a mailbox has been open this session (the window is
      -- built at the first open): the session's firsts may have happened
      -- unrecorded, so no later timing is marked as one.
      if mode == "off" and m ~= "off" and UI and UI._frame then
        for kind in pairs(FIRST_AT) do firstDone[kind] = true end
      end
    end
    if not MODES[m] then m = "off" end
    mode = m
    if m == "off" then
      if Perf.cur then Perf.Settle("recording off") end
      if Perf.run then Perf.RunEnd("recording off") end
      PROBE.Arm(false)
      Perf.visit = nil
      Perf.detail = false
      ns.Perf = nil
    else
      Perf.SetDetail(m == "detail")
      ns.Perf = Perf
    end
    return mode
  end

  function ns.GetPerfRecording()
    return mode
  end

  -----------------------------------------------------------
  -- The report's block
  -----------------------------------------------------------

  local floor, format, concat = math.floor, string.format, table.concat

  local function Ms(value)
    value = tonumber(value) or 0
    if value < 0.05 then return "0" end
    if value < 10 then return (format("%.1f", value):gsub("%.0$", "")) end
    return format("%d", floor(value + 0.5))
  end

  -- Three counts' differences, "3/1/0": b[bi..bi+2] less a[ai..ai+2].
  local function Triple(a, ai, b, bi)
    local out = {}
    for i = 0, #SLOW - 1 do
      local x, y = a[ai + i], b[bi + i]
      out[i + 1] = (x and y) and format("%d", floor(y - x + 0.5)) or "?"
    end
    return concat(out, "/")
  end

  local function SlowDelta(rec)
    local stop, at, read = rec, SLOW_END, rec.profEnd
    if not rec.ended then
      stop, at = SlowCounts(), 1
      read = stop ~= nil
    end
    if not (rec.prof and read) then return "slow n/a" end
    return format("slow %s, %s, %s", Triple(rec, SLOW_OPEN, stop, at),
      Triple(rec, SLOW_OPEN + 3, stop, at + 3), Triple(rec, SLOW_OPEN + 6, stop, at + 6))
  end

  local function Timed(rec, kind, withMax)
    local at = KIND_AT[kind]
    local n = rec[at]
    if n == 0 then return nil end
    local text = format("%s %dx %sms", kind, n, Ms(rec[at + 1]))
    if withMax then text = text .. " max " .. Ms(rec[at + 2]) end
    return text
  end

  local function OpenLine(rec)
    local parts = {}
    local function put(text) if text then parts[#parts + 1] = text end end

    local span = rec.ended and rec.span or (Now() - rec.openedAt)
    put(format("#%d %s %s %ds", rec.no, rec.at, rec.ended or "still open", floor(span + 0.5)))
    -- The first update's reading and the last one's: the box as it arrived
    -- and as it settled. (At the open itself it reads empty while a request
    -- for it is out, or the game's last list when none went out.)
    if rec.firstShown then
      put(format("inbox %d/%d->%d/%d", rec.firstShown, rec.firstTotal, rec.lastShown, rec.lastTotal))
    else
      put(format("inbox %d/%d", rec.openShown or 0, rec.openTotal or 0))
    end

    if rec.show then
      local stages = {}
      for i = 1, #STAGES do
        local ms = rec[STAGE_AT[STAGES[i]]]
        if ms then stages[#stages + 1] = STAGES[i] .. " " .. Ms(ms) end
      end
      put(format("show %sms (%s)", Ms(rec.show), concat(stages, ", ")))
    else
      put("show unfinished")
    end

    local events = format("evt %d in %d frames", rec.evt, rec.frames)
    if rec.firstEvt then
      events = events .. format(" %.1f-%.1fs", rec.firstEvt, rec.lastEvt)
    end
    put(events .. ", sync " .. Ms(rec[KIND_AT.sync + 1]) .. "ms")

    local refresh = Timed(rec, "refresh", true)
    put(refresh and (refresh .. ", walk " .. Ms(rec.walk)) or "refresh 0")
    local rows = Timed(rec, "rows")
    put(rows and (rows .. ", " .. rec.binds .. " binds"))
    put(Timed(rec, "capture"))
    -- The shell's once-per-frame pass: stuck prune, status line, tab caption.
    put(Timed(rec, "summary"))
    -- Item events are counted only with detail on.
    if rec.detail then
      if rec.items + rec.asks > 0 then
        put(format("item events %d, asked %d (%d cold)", rec.items, rec.asks, rec.cold))
      end
    elseif rec.asks > 0 then
      put(format("items asked %d (%d cold)", rec.asks, rec.cold))
    end
    put(SlowDelta(rec))
    if rec[REPORT_MS] then
      put(format("a report's memory read %sms in the window", Ms(rec[REPORT_MS])))
    end
    if rec.longestKind then
      put(format("longest step %sms %s", Ms(rec.longest), rec.longestKind))
    end
    return "  " .. concat(parts, " | ")
  end

  -- "send 45ms", or "send 3x 60ms max 45"; "(first)" when the session's
  -- first of it fell in this visit.
  local function Act(rec, kind)
    local at = ACT_AT[kind]
    local n = rec[at]
    if n == 0 then return nil end
    local text
    if n == 1 then
      text = format("%s %sms", kind, Ms(rec[at + 1]))
    else
      text = format("%s %dx %sms max %s", kind, n, Ms(rec[at + 1]), Ms(rec[at + 2]))
    end
    local first = FIRST_AT[kind]
    first = first and rec[first]
    if first then
      text = text .. (n == 1 and " (first)" or format(" (first %s)", Ms(first)))
    end
    return text
  end

  -- Postbox's own three slow counts, from a[ai] to b[bi] (each the start of
  -- nine); nil when either end was not read.
  local function OwnSlow(a, ai, b, bi)
    if not (a and b) then return nil end
    return Triple(a, ai + 6, b, bi + 6)
  end

  -- Up to three lines under an open's own: what the player did in the visit,
  -- what the bags were asked to do, and the close. `nextRec` is the open
  -- after this one, whose first profiler read ends this one's time away.
  local function VisitLines(rec, nextRec)
    local out = {}
    local parts = {}
    for i = 1, #ACTS do parts[#parts + 1] = Act(rec, ACTS[i]) end
    -- At a close the inbox read is one of the close's parts, below.
    if rec[END_WALK] and rec.ended == "timed out" then
      parts[#parts + 1] = format("inbox read at the window's end %sms", Ms(rec[END_WALK]))
    end
    if #parts > 0 then out[#out + 1] = "    actions: " .. concat(parts, ", ") end

    parts = {}
    for i = 1, #BAGS do parts[#parts + 1] = Act(rec, BAGS[i]) end
    -- Every verdict is counted; with detail on it is timed as well.
    local v = ACT_AT.verdict
    local timed = rec[v]
    local verdicts = math.max(rec.verdicts, timed)
    local scans = (rec[SCANS_END] or TooltipScans()) - (rec[SCANS] or 0)
    if verdicts > 0 or scans > 0 then
      local counted
      if timed == 0 then
        counted = format("verdicts %d", verdicts)
      elseif timed == verdicts then
        counted = format("verdicts %d in %sms", verdicts, Ms(rec[v + 1]))
      else
        counted = format("verdicts %d (%d timed, %sms)", verdicts, timed, Ms(rec[v + 1]))
      end
      parts[#parts + 1] = format("%s, %d tooltip reads", counted, scans)
    end
    if #parts > 0 then
      out[#out + 1] = format("    bags %sms: %s", Ms(rec[BAG_MS]), concat(parts, ", "))
    end

    -- How the client deleted the mails Postbox emptied (Perf.Removal).
    if (rec.rmN or 0) + (rec.rmStayed or 0) > 0 then
      local text
      if rec.rmN > 0 then
        text = format("    removals: %d emptied mail(s) left the inbox %sms after the take that emptied them (avg), longest %sms; command channel held by another command meanwhile for %d of %d",
          rec.rmN, Ms(rec.rmMs / rec.rmN), Ms(rec.rmMax), rec.rmBusy, rec.rmN)
      else
        text = "    removals: none seen to go"
      end
      if rec.rmStayed > 0 then text = text .. format("; %d not seen to go", rec.rmStayed) end
      out[#out + 1] = text
    end
    -- What the client does with a mail's time left (Perf.Days) and with a
    -- full list when new mail comes (Perf.Window).
    if (rec.dbN or 0) + (rec.daN or 0) > 0 then
      out[#out + 1] = format("    daysLeft: with no update between, %d reading(s) up to %ss apart: same %d, ran down %d, other %d; across an update, %d up to %ss apart: same %d, ran down %d, other %d",
        rec.dbN, Ms(rec.dbMax), rec.dbSame, rec.dbDown, rec.dbOther,
        rec.daN, Ms(rec.daMax), rec.daSame, rec.daDown, rec.daOther)
    end
    if (rec.wN or 0) > 0 then
      local function Days(d) return d and format("%.5f", d) or "?" end
      out[#out + 1] = format("    new mail at an unchanged count: %d time(s), the first mail listed changed in %d, the last in %d; the last time %d listed, %d->%d on the server, first %s->%s days, last %s->%s days",
        rec.wN, rec.wTop, rec.wFoot, rec.wAt, rec.wT0, rec.wT1,
        Days(rec.wD1), Days(rec.wD1n), Days(rec.wDn), Days(rec.wDnn))
    end
    -- And what a full list does when mail leaves it (Perf.Window): one more
    -- at the foot in the same update, or the count falling.
    if (rec.gSame or 0) + (rec.gFell or 0) > 0 then
      out[#out + 1] = format("    mail gone from a full list: %d time(s) the count stayed, one more listed at the foot in the same update (the last mail listed changed in %d); %d time(s) the count fell; the last time %d->%d listed, %d->%d on the server",
        rec.gSame, rec.gFoot, rec.gFell, rec.gAt, rec.gN, rec.gT0, rec.gT1)
    end

    parts = {}
    if rec[CLOSE_MS] then
      local each = {}
      for i = 1, #CLOSE_PARTS do
        local ms = rec[PART_AT[CLOSE_PARTS[i]]]
        if ms then each[#each + 1] = CLOSE_PARTS[i] .. " " .. Ms(ms) end
      end
      parts[#parts + 1] = format("close %sms (%s)", Ms(rec[CLOSE_MS]), concat(each, ", "))
    end
    -- Postbox's slow frames that the window did not see: after it ended and
    -- before the close, and from the close to the next open (or to now).
    local live = Perf.visit == rec
    if rec.ended and rec.ended ~= "closed" and rec.ended ~= "reopened" then
      local stop, stopAt = nil, 1
      if rec.profClose then
        stop, stopAt = rec, SLOW_CLOSE
      elseif live then
        stop = SlowCounts()
      end
      local after = OwnSlow(rec.profEnd and rec, SLOW_END, stop, stopAt)
      if after then parts[#parts + 1] = "Postbox slow after the window " .. after end
    end
    if rec.profClose then
      local stop, stopAt
      if nextRec and nextRec.prof then
        stop, stopAt = nextRec, SLOW_OPEN
      else
        stop, stopAt = SlowCounts(), 1
      end
      local away = OwnSlow(rec, SLOW_CLOSE, stop, stopAt)
      if away then
        parts[#parts + 1] = (nextRec and "Postbox slow from the close to the next open "
          or "Postbox slow since the close ") .. away
      end
    end
    if #parts > 0 then out[#out + 1] = "    " .. concat(parts, " | ") end
    return out
  end

  local function InboxLine()
    local summary, when
    local UI = ns.MailboxUI
    if UI and type(UI.IsMailboxOpen) == "function" and UI.IsMailboxOpen() then
      local ok, live = pcall(InboxSummary)
      if ok and live then summary, when = live, "now" end
    end
    if not summary and lastInbox then
      summary, when = lastInbox, "at the " .. tostring(lastInbox.at) .. " visit"
    end
    -- With recording off a visit leaves nothing behind, so all that can be
    -- said is that no mailbox is open now.
    if not summary then
      return mode == "off" and "  Inbox: no mailbox open" or "  Inbox: no mailbox this session"
    end
    if summary.counts then
      return format("  Inbox %s: %d/%d (detail off)", when, summary.shown, summary.total)
    end
    if summary.partial then
      return format("  Inbox %s: %d/%d (the rest was unreadable at close)",
        when, summary.shown, summary.total)
    end
    return format("  Inbox %s: %d/%d | with items %d, slots %d, uncached %d | AH %d | C.O.D. %d | read+empty %d%s",
      when, summary.shown, summary.total, summary.withItems, summary.slots,
      summary.cold, summary.auction, summary.cod, summary.done,
      summary.unloaded > 0 and (" | headers missing " .. summary.unloaded) or "")
  end

  local function ProfilerLines(add)
    local api, why = Profiler()
    if not api then
      add("  Profiler: " .. why)
      return
    end
    local now = SlowCounts() or {}
    local function three(at)
      local out = {}
      for i = 0, #SLOW - 1 do
        local v = now[at + i]
        out[i + 1] = v and format("%d", floor(v + 0.5)) or "?"
      end
      return concat(out, "/")
    end
    local peak = Metric(api.GetAddOnMetric, ADDON_NAME, MetricId("PeakTime"))
    add(format("  Profiler this session, frames over 100/500/1000ms: game %s, addons %s, Postbox %s | Postbox peak %sms, recent avg %.2fms",
      three(1), three(4), three(7), Ms(peak),
      Metric(api.GetAddOnMetric, ADDON_NAME, MetricId("RecentAverageTime")) or 0))

    if type(api.GetTopKAddOnsForMetric) == "function" then
      local ok, top = pcall(api.GetTopKAddOnsForMetric, MetricId("PeakTime"), 5)
      if ok and type(top) == "table" and #top > 0 then
        local names = {}
        for i = 1, #top do
          local entry = top[i]
          if type(entry) == "table" and type(entry.addOnName) == "string" then
            names[#names + 1] = entry.addOnName .. " " .. Ms(entry.metricValue)
          end
        end
        if #names > 0 then add("  Peak ms: " .. concat(names, ", ")) end
      end
    end
    return peak
  end

  local function DataLine()
    local parts = {}
    local get = ns.Store and ns.Store.Get
    if type(get) == "function" then
      local alts, chars = get("alts"), 0
      if type(alts) == "table" then
        for _, names in pairs(alts) do
          if type(names) == "table" then chars = chars + #names end
        end
      end
      parts[#parts + 1] = chars .. " characters"

      local memory, boxes, mails = get("mailMemory"), 0, 0
      if type(memory) == "table" then
        for _, byName in pairs(memory) do
          if type(byName) == "table" then
            for _, snap in pairs(byName) do
              if type(snap) == "table" then
                boxes = boxes + 1
                if type(snap.mails) == "table" then mails = mails + #snap.mails end
              end
            end
          end
        end
      end
      parts[#parts + 1] = format("memory %d boxes, %d mails", boxes, mails)

      local history, entries, most, bytes = get("mailHistory"), 0, 0, 0
      if type(history) == "table" then
        for _, byName in pairs(history) do
          if type(byName) == "table" then
            for _, list in pairs(byName) do
              if type(list) == "table" then
                entries = entries + #list
                if #list > most then most = #list end
                for i = 1, #list do
                  local entry = list[i]
                  if type(entry) == "table" and type(entry.b) == "string" then bytes = bytes + #entry.b end
                end
              end
            end
          end
        end
      end
      parts[#parts + 1] = format("history %d (most %d), letters %d KB", entries, most, floor(bytes / 1024 + 0.5))

      local sent, sentN = get("mailSent"), 0
      if type(sent) == "table" then
        for _, byName in pairs(sent) do
          if type(byName) == "table" then
            for _, list in pairs(byName) do
              if type(list) == "table" then sentN = sentN + #list end
            end
          end
        end
      end
      parts[#parts + 1] = format("sent %d", sentN)
    end

    -- The first value only: GetNumGuildMembers and BNGetNumFriends both
    -- return several, and it is the total that is wanted.
    local function counted(label, fn)
      if type(fn) ~= "function" then return end
      local ok, n = pcall(fn)
      n = ok and tonumber(n) or nil
      parts[#parts + 1] = label .. " " .. (n and format("%d", n) or "?")
    end
    counted("stuck", ns.MailService and ns.MailService.StuckEntries)
    if type(IsInGuild) == "function" and IsInGuild() then counted("guild", GetNumGuildMembers) end
    counted("friends", type(C_FriendList) == "table" and C_FriendList.GetNumFriends)
    counted("bnet", BNGetNumFriends)

    -- Asked for here and only here: the update walks every addon's heap, and
    -- the game's profiler may charge that walk to Postbox, which asked for it.
    -- So it is timed, and the report reads the profiler before it.
    local readMs = nil
    if type(UpdateAddOnMemoryUsage) == "function" and type(GetAddOnMemoryUsage) == "function" then
      local mark = Clock()
      local updated = pcall(UpdateAddOnMemoryUsage)
      local spent = Since(mark)
      local ok, kb = pcall(GetAddOnMemoryUsage, ADDON_NAME)
      if updated then readMs = spent end
      if updated and ok and tonumber(kb) then
        parts[#parts + 1] = format("Postbox %d KB (read in %sms)", floor(kb + 0.5), Ms(spent))
      end
    end
    return "  Data: " .. concat(parts, " | "), readMs
  end

  -----------------------------------------------------------
  -- The collect run's record
  -----------------------------------------------------------

  -- The runs kept (RUN.KEEP, a ring, each table made once and filled again),
  -- how many this session, and three tables used again by every run: each
  -- loaded addon's frames over the run's threshold at the live run's start,
  -- by addon index (`n` of them), the top five's deltas and indices, and the
  -- profiler as it is now, for a run still going.
  RUN.list, RUN.count = {}, 0
  RUN.addOns = { n = 0 }
  RUN.topV, RUN.topI = { 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0 }
  RUN.now = {}

  -- Frames over 5 / 10 / 50 / 100 ms so far this session into t[at]
  -- onwards: the game's four, all addons' four, Postbox's four; false where
  -- the client will not say. -> whether the profiler answered at all.
  function RUN.Prof(t, at)
    local api = Profiler()
    if not api then return false end
    local over = RUN.OVER
    for j = 1, #over do
      local id = MetricId(over[j])
      t[at + j - 1] = id and Metric(api.GetApplicationMetric, id) or false
      t[at + j + 3] = id and Metric(api.GetOverallMetric, id) or false
      t[at + j + 7] = id and Metric(api.GetAddOnMetric, ADDON_NAME, id) or false
    end
    return true
  end

  -- The client's addon list (C_AddOns, as the report's neighbours read
  -- it): -> how many, and the info call; 0 where it has none.
  function RUN.AddOnList()
    local C = type(C_AddOns) == "table" and C_AddOns or nil
    local num = C and C.GetNumAddOns
    local info = C and C.GetAddOnInfo
    if type(num) ~= "function" or type(info) ~= "function" then return 0 end
    local ok, n = pcall(num)
    return ok and tonumber(n) or 0, info
  end

  -- Each loaded addon's frames over `id` now, into RUN.addOns by index.
  function RUN.Snap(api, id)
    local t = RUN.addOns
    local n, info = RUN.AddOnList()
    local C = type(C_AddOns) == "table" and C_AddOns or nil
    local loaded = C and C.IsAddOnLoaded
    if type(loaded) ~= "function" then n = 0 end
    for i = 1, n do
      local v = false
      local ok, on = pcall(loaded, i)
      if ok and on then
        local got, name = pcall(info, i)
        if got and type(name) == "string" then v = Metric(api.GetAddOnMetric, name, id) or false end
      end
      t[i] = v
    end
    t.n = n
  end

  -- The five addons that gained the most frames over the run's threshold
  -- since its start, "Baganator 48, Postbox 12"; "none" where none did, nil
  -- where it could not be read.
  function RUN.Top(rec)
    local api = Profiler()
    if not (api and rec.topId) then return nil end
    local n, info = RUN.AddOnList()
    local t, topV, topI = RUN.addOns, RUN.topV, RUN.topI
    for k = 1, 5 do topV[k], topI[k] = 0, 0 end
    if t.n < n then n = t.n end
    for i = 1, n do
      local was = t[i]
      if was then
        local got, name = pcall(info, i)
        local now = got and type(name) == "string" and Metric(api.GetAddOnMetric, name, rec.topId)
        local d = now and (now - was) or 0
        if d > topV[5] then
          local k = 5
          while k > 1 and d > topV[k - 1] do
            topV[k], topI[k] = topV[k - 1], topI[k - 1]
            k = k - 1
          end
          topV[k], topI[k] = d, i
        end
      end
    end
    local parts = {}
    for k = 1, 5 do
      if topI[k] > 0 then
        local got, name = pcall(info, topI[k])
        parts[#parts + 1] = format("%s %d", got and tostring(name) or "?", floor(topV[k] + 0.5))
      end
    end
    if #parts == 0 then return "none" end
    return concat(parts, ", ")
  end

  -- A collect run has begun (Core/CollectTab.lua, BeginRun): its record,
  -- the inbox and the profiler as it starts.
  function Perf.RunBegin()
    if Perf.run then Perf.RunEnd("replaced") end
    RUN.count = RUN.count + 1
    local slot = (RUN.count - 1) % RUN.KEEP + 1
    local rec = RUN.list[slot]
    if not rec then
      rec = {}
      RUN.list[slot] = rec
    end
    for i = 1, RUN.P0 - 1 do rec[i] = 0 end
    for i = RUN.P0, RUN.SLOTS do rec[i] = false end
    rec.no = RUN.count
    rec.at = (type(date) == "function" and date("%H:%M")) or "?"
    rec.startAt, rec.firstTake, rec.endAt, rec.ended = Now(), false, false, false
    rec.takes, rec.emptied, rec.walk, rec.binds, rec.skipped, rec.followed = 0, 0, 0, 0, 0, 0
    rec.shown0, rec.total0 = InboxCount()
    rec.shown1, rec.total1 = rec.shown0, rec.total0
    rec.top, rec.topId, rec.topMs = false, false, false
    rec.prof0 = RUN.Prof(rec, RUN.P0)
    rec.prof1 = false
    -- Which addons take the frames: over 5 ms where the client counts it
    -- for an addon, else over 10.
    local api = Profiler()
    if api and type(api.GetAddOnMetric) == "function" then
      local id, ms = MetricId("CountTimeOver5Ms"), 5
      if not Metric(api.GetAddOnMetric, ADDON_NAME, id) then
        id, ms = MetricId("CountTimeOver10Ms"), 10
      end
      if Metric(api.GetAddOnMetric, ADDON_NAME, id) then
        RUN.Snap(api, id)
        rec.topId, rec.topMs = id, ms
      end
    end
    Perf.run = rec
    if PROBE.on then PROBE.RunBegin() end
  end

  -- One take of the run landed: items or gold (Core/CollectTab.lua, Run.Took).
  function Perf.RunTake()
    local rec = Perf.run
    if not rec then return end
    rec.takes = rec.takes + 1
    if not rec.firstTake then rec.firstTake = Now() end
    if PROBE.live then PROBE.Take() end
  end

  -- The run emptied a mail.
  function Perf.RunEmptied()
    local rec = Perf.run
    if rec then rec.emptied = rec.emptied + 1 end
  end

  -- The run is over: `reason` is its own stop ("done", "keep", "bags",
  -- "timeout", "closed"), `emptied` the run's own count where it has one.
  -- Safe with no run recording.
  function Perf.RunEnd(reason, emptied)
    local rec = Perf.run
    if not rec then return end
    -- The probe's run ends first: nothing it held back stays held.
    if PROBE.on then PROBE.RunEnd() end
    Perf.run = nil
    rec.endAt = Now()
    rec.ended = reason or "done"
    if tonumber(emptied) then rec.emptied = tonumber(emptied) end
    rec.shown1, rec.total1 = InboxCount()
    rec.prof1 = RUN.Prof(rec, RUN.P1)
    local ok, top = pcall(RUN.Top, rec)
    rec.top = ok and top or false
  end

  -- Four counts' differences, "12/3/0/0": b[bi..bi+3] less a[ai..ai+3].
  function RUN.Four(a, ai, b, bi)
    local out = {}
    for i = 0, 3 do
      local x, y = a[ai + i], b[bi + i]
      out[i + 1] = (x and y) and format("%d", floor(y - x + 0.5)) or "?"
    end
    return concat(out, "/")
  end

  -- A run's two lines, into `out`: what it did and what Postbox's steps
  -- cost, then the profiler's frames. A run still going is read as it
  -- stands now.
  function RUN.Lines(rec, out)
    local live = Perf.run == rec
    local stop = live and Now() or rec.endAt
    local parts = {}
    local head = format("run #%d %s %d takes", rec.no, rec.at, rec.takes)
    if rec.firstTake then head = head .. format(" in %.1fs", stop - rec.firstTake) end
    head = head .. format(" (%.1fs from the start), %d mails emptied, %s", stop - rec.startAt, rec.emptied,
      live and "still going" or ("ended " .. tostring(rec.ended)))
    parts[1] = head
    local shown1, total1 = rec.shown1, rec.total1
    if live then shown1, total1 = InboxCount() end
    parts[#parts + 1] = format("inbox %d/%d->%d/%d", rec.shown0, rec.total0, shown1, total1)
    local refresh = Timed(rec, "refresh", true)
    parts[#parts + 1] = refresh and (refresh .. ", walk " .. Ms(rec.walk)) or "refresh 0"
    local rows = Timed(rec, "rows", true)
    if rows then
      parts[#parts + 1] = format("%s, %d rows, %d left as they were, %d followed", rows, rec.binds,
        rec.skipped, rec.followed)
    end
    parts[#parts + 1] = Timed(rec, "capture", true)
    parts[#parts + 1] = Timed(rec, "sync", true)
    parts[#parts + 1] = Timed(rec, "summary", true)
    local n, ms, most, each = 0, 0, 0, {}
    for i = 1, #BAGS do
      local at = RUN.BAG_AT[BAGS[i]]
      if rec[at] > 0 then
        n, ms = n + rec[at], ms + rec[at + 1]
        if rec[at + 2] > most then most = rec[at + 2] end
        each[#each + 1] = format("%s %dx %sms", BAGS[i], rec[at], Ms(rec[at + 1]))
      end
    end
    if n > 0 then
      parts[#parts + 1] = format("bags %dx %sms max %s (%s)", n, Ms(ms), Ms(most), concat(each, ", "))
    end
    out[#out + 1] = "  " .. concat(parts, " | ")

    local stopAt, read = rec, rec.prof1
    local at = RUN.P1
    if live then
      stopAt, at = RUN.now, 1
      read = RUN.Prof(RUN.now, 1)
    end
    local frames
    if rec.prof0 and read then
      frames = format("frames over 5/10/50/100ms in the run: game %s, addons %s, Postbox %s",
        RUN.Four(rec, RUN.P0, stopAt, at), RUN.Four(rec, RUN.P0 + 4, stopAt, at + 4),
        RUN.Four(rec, RUN.P0 + 8, stopAt, at + 8))
    else
      local _, why = Profiler()
      frames = "frames in the run: profiler " .. (why or "n/a")
    end
    local top = rec.top
    if live then
      local ok, now = pcall(RUN.Top, rec)
      top = ok and now or false
    end
    frames = frames .. format(" | most over %sms: %s", rec.topMs and tostring(rec.topMs) or "5", top or "?")
    out[#out + 1] = "    " .. frames
  end

  -----------------------------------------------------------
  -- The frame probe
  --
  -- What the run's record above cannot say: how long each frame of a run
  -- took against the same mailbox standing idle, in which frames the time
  -- went, whose Lua it was, and what Postbox's own drawing during a run
  -- costs. Armed for the session by /postbox perf test (never saved, off
  -- after a /reload); unarmed, nothing below runs and no call site reads
  -- more than one field.
  --
  --   * Idle: at each mailbox open it waits PROBE.SKIP seconds (the open's
  --     own work), then samples every frame for PROBE.LEN seconds and stops.
  --   * A run: every frame from its start to PROBE.TAIL seconds past its
  --     end. Each frame's length is this probe's own clock from one
  --     OnUpdate to the next, so what ran in that span is what the span
  --     cost: a span is counted under an inbox update, a bag update or a
  --     timed step of Postbox's if one fell in it, under "after" if the
  --     span before held an update, and under "quiet" otherwise.
  --   * The game's profiler, each frame: the last tick's time for the whole
  --     game, all addons, Postbox and each loaded addon (LastTime), summed.
  --     That gives milliseconds by addon over the run, which the profiler's
  --     own counts of slow frames cannot.
  --   * The modes: a run under /postbox perf test changes mode every
  --     PROBE.EACH takes and goes round them, across as many runs as it
  --     takes: as it is; the list not drawn again until the mode ends; the
  --     Progress line not drawn; the minimap icon, the status words and the
  --     tab's dot left as they are; all three. Only what is drawn waits:
  --     every take, question and record goes as in any run (Mail Memory's
  --     look included), and whatever a mode held back is drawn the moment
  --     the mode or the run ends. /postbox perf test plain measures without
  --     the modes.
  --   * The rows: why a run's pass bound a row in full rather than leaving
  --     it or letting it follow its mail (Core/CollectTab.lua, CT.SkipWhy).
  --
  -- Its OnUpdate is set only for those spans. A frame of it is a few sums
  -- and one profiler read per loaded addon into tables made at arming:
  -- nothing is allocated, and its own time is measured and reported (it is
  -- Postbox's in the profiler's eyes).
  -----------------------------------------------------------

  PROBE.SKIP, PROBE.LEN, PROBE.TAIL, PROBE.EACH = 1.5, 2, 1, 4
  -- A span's slots: frames, ms, the longest, how many over 16.7 and 33.3
  -- ms, the profiler's ms for the game, all addons and Postbox, the probe's
  -- own ms, and for a mode its takes and seconds.
  PROBE.MODES = {
    { name = "as it is" },
    { name = "list not redrawn", still = true },
    { name = "no Progress line", noline = true },
    { name = "icon and words wait", quiet = true },
    { name = "all three", still = true, noline = true, quiet = true },
  }
  PROBE.CLASSES = { "inbox update", "bag update", "Postbox step", "after an update", "quiet" }
  -- The skip's inputs by slot (CollectTab, RV.SkipWorld), for the rows' line.
  PROBE.WORLD = { "settings", "theme", "skin", "fonts", "grounds", "skin gen", "row look", "inks", "inks gen",
    "inks mode", "metrics", "inset", "gap", "tight gap", "row height", "compact", "height", "list width",
    "mark room", "sender column", "marks", "expiry marks", "coins", "scale", "measure gen", "layout", "column widths" }

  function PROBE.Seg(t)
    t = t or {}
    for i = 1, 11 do t[i] = 0 end
    return t
  end

  -- Every tally to nothing: at arming.
  function PROBE.Clear()
    local P = PROBE
    P.base, P.tail = P.Seg(P.base), P.Seg(P.tail)
    P.modes = P.modes or {}
    for k = 1, #P.MODES do P.modes[k] = P.Seg(P.modes[k]) end
    P.cls = P.cls or {}
    for i = 1, 3 * #P.CLASSES do P.cls[i] = 0 end
    P.why = P.why or {}
    for key in pairs(P.why) do P.why[key] = nil end
    P.paceN, P.paceP = P.paceN or {}, P.paceP or {}
    for key in pairs(P.paceN) do P.paceN[key], P.paceP[key] = nil, nil end
    P.mode, P.inMode, P.modeAt, P.runs, P.visits = 1, 0, 0, 0, 0
    P.fU, P.fB, P.fP, P.wasEvent = 0, 0, 0, false
    P.err = nil
    -- The profiler's reads, proved once here so a frame need not: the three
    -- calls, the metric, and each loaded addon that answers a number.
    P.get, P.nNames = nil, 0
    P.names, P.idle, P.busy = P.names or {}, P.idle or {}, P.busy or {}
    local api = Profiler()
    local id = MetricId("LastTime") or 3
    if api and Metric(api.GetApplicationMetric, id) and Metric(api.GetOverallMetric, id)
        and Metric(api.GetAddOnMetric, ADDON_NAME, id) then
      P.get, P.app, P.all, P.id = api.GetAddOnMetric, api.GetApplicationMetric, api.GetOverallMetric, id
      local n, info = RUN.AddOnList()
      local C = type(C_AddOns) == "table" and C_AddOns or nil
      local loaded = C and C.IsAddOnLoaded
      local k = 0
      for i = 1, (type(loaded) == "function") and n or 0 do
        local ok, on = pcall(loaded, i)
        local got, name = pcall(info, i)
        if ok and on and got and type(name) == "string" and name ~= ADDON_NAME
            and Metric(api.GetAddOnMetric, name, id) then
          k = k + 1
          P.names[k], P.idle[k], P.busy[k] = name, 0, 0
        end
      end
      P.nNames = k
    end
  end

  -- What a run's takes wait on (Core/MailService.lua): `kind` once more, and
  -- for a command's wait the polls it took to be answered.
  function Perf.Pace(kind, polls)
    local P = PROBE
    if P.phase ~= "run" then return end
    local n = P.paceN
    n[kind] = (n[kind] or 0) + 1
    if polls then P.paceP[kind] = (P.paceP[kind] or 0) + polls end
  end

  function PROBE.OnEvent(_, event)
    if event == "MAIL_INBOX_UPDATE" then PROBE.fU = PROBE.fU + 1 else PROBE.fB = PROBE.fB + 1 end
  end

  -- One frame. Protected by its caller: anything the client refuses here
  -- ends the probe with the reason kept, rather than raising every frame.
  function PROBE.Tick()
    local P = PROBE
    local now = Clock()
    local dt = now - P.last
    P.last = now
    local ph, t = P.phase, Now()
    local hadU, hadB, hadP = P.fU > 0, P.fB > 0, P.fP
    P.fU, P.fB, P.fP = 0, 0, 0
    if ph == "wait" then
      if t - P.t0 >= P.SKIP then P.phase, P.t0 = "base", t end
      return
    end
    -- Another addon moved the clock's origin, or the game stood still (a
    -- loading screen): not a frame of this span.
    if dt <= 0 or dt > 5000 then return end
    local seg = (ph == "run" and P.modes[P.mode]) or (ph == "base" and P.base) or P.tail
    seg[1], seg[2] = seg[1] + 1, seg[2] + dt
    if dt > seg[3] then seg[3] = dt end
    if dt > 16.7 then
      seg[4] = seg[4] + 1
      if dt > 33.3 then seg[5] = seg[5] + 1 end
    end
    local get = P.get
    if get then
      local id = P.id
      seg[6], seg[7], seg[8] = seg[6] + P.app(id), seg[7] + P.all(id), seg[8] + get(ADDON_NAME, id)
      local sums = (ph == "run" and P.busy) or (ph == "base" and P.idle) or nil
      if sums then
        local names = P.names
        for i = 1, P.nNames do sums[i] = sums[i] + get(names[i], id) end
      end
    end
    if ph == "run" then
      local c = P.cls
      local event = hadU or hadB
      if hadU then c[1], c[2] = c[1] + 1, c[2] + dt end
      if hadB then c[4], c[5] = c[4] + 1, c[5] + dt end
      if hadP > 0 then c[7], c[8], c[9] = c[7] + 1, c[8] + dt, c[9] + hadP end
      if not event then
        if P.wasEvent then
          c[10], c[11] = c[10] + 1, c[11] + dt
        elseif hadP <= 0 then
          c[13], c[14] = c[13] + 1, c[14] + dt
        end
      end
      P.wasEvent = event
    elseif (ph == "base" and t - P.t0 >= P.LEN) or (ph == "tail" and t - P.t0 >= P.TAIL) then
      P.Halt()
    end
    seg[9] = seg[9] + (Clock() - now)
  end

  function PROBE.OnUpdate()
    local ok, err = pcall(PROBE.Tick)
    if not ok then
      PROBE.err = tostring(err)
      PROBE.Halt()
    end
  end

  -- Sampling from now, in `phase`.
  function PROBE.Start(phase)
    local P = PROBE
    if type(CreateFrame) ~= "function" then return end
    if not P.frame then
      P.frame = CreateFrame("Frame")
      P.frame:SetScript("OnEvent", P.OnEvent)
    end
    P.phase, P.t0, P.last = phase, Now(), Clock()
    P.fU, P.fB, P.fP, P.wasEvent = 0, 0, 0, false
    if P.live then return end
    P.live = true
    local f = P.frame
    f:RegisterEvent("MAIL_INBOX_UPDATE")
    f:RegisterEvent("BAG_UPDATE")
    f:RegisterEvent("BAG_UPDATE_DELAYED")
    f:SetScript("OnUpdate", P.OnUpdate)
  end

  function PROBE.Halt()
    local P = PROBE
    if not P.live then return end
    P.live, P.phase = false, nil
    P.frame:SetScript("OnUpdate", nil)
    P.frame:UnregisterAllEvents()
  end

  -- A mailbox opened (Perf.Open): its idle sample, unless a run is going.
  function PROBE.Idle()
    local P = PROBE
    if P.phase == "run" then return end
    P.visits = P.visits + 1
    P.Start("wait")
  end

  -- What a mode holds back, into the one table the call sites read
  -- (Perf.lean), and what the mode before held and this one does not, drawn
  -- now. `k` nil: no mode, everything drawn.
  function PROBE.Mode(k)
    local P = PROBE
    local L = P.lean
    if not L then
      L = { still = false, noline = false, quiet = false, list = false, icon = false, pass = false }
      P.lean = L
    end
    local m = k and P.MODES[k] or nil
    L.still, L.noline, L.quiet = (m and m.still) or false, (m and m.noline) or false, (m and m.quiet) or false
    if L.list and not L.still then
      local panel = L.list
      L.list = false
      local CT = ns.CollectTab
      if CT and type(CT.RequestRefresh) == "function" then CT.RequestRefresh(panel) end
    end
    if not L.quiet then
      if L.icon then
        L.icon = false
        local Icon = ns.MinimapButton
        if Icon and type(Icon.MemoryChanged) == "function" then Icon.MemoryChanged() end
      end
      if L.pass then
        L.pass = false
        local UI = ns.MailboxUI
        if UI and type(UI.LeanPass) == "function" then UI.LeanPass() end
      end
    end
  end

  -- The mode's seconds so far, counted and begun again.
  function PROBE.Clocked()
    local P = PROBE
    local t = Now()
    local seg = P.modes[P.mode]
    seg[11] = seg[11] + (t - P.modeAt)
    P.modeAt = t
  end

  function PROBE.RunBegin()
    local P = PROBE
    P.runs = P.runs + 1
    P.Start("run")
    P.modeAt = Now()
    if not P.cycle then P.mode = 1 end
    if P.cycle then
      P.Mode(P.mode)
      Perf.lean = P.lean
    end
    local CT = ns.CollectTab
    if CT and type(CT.SkipWhy) == "function" then CT.SkipWhy(P.why) end
  end

  -- A take landed (Perf.RunTake): counted on the mode, and the next mode
  -- once this one has had its takes.
  function PROBE.Take()
    local P = PROBE
    if P.phase ~= "run" then return end
    local seg = P.modes[P.mode]
    seg[10] = seg[10] + 1
    if not P.cycle then return end
    P.inMode = P.inMode + 1
    if P.inMode < P.EACH then return end
    P.Clocked()
    P.inMode = 0
    P.mode = P.mode % #P.MODES + 1
    P.Mode(P.mode)
  end

  function PROBE.RunEnd()
    local P = PROBE
    if P.phase ~= "run" then return end
    P.Clocked()
    Perf.lean = nil
    if P.lean then P.Mode(nil) end
    local CT = ns.CollectTab
    if CT and type(CT.SkipWhy) == "function" then CT.SkipWhy(nil) end
    P.Start("tail")
  end

  -- /postbox perf test [plain | off]: armed with the modes, without them,
  -- or off. -> what it now is: "test", "plain" or "off".
  function PROBE.Arm(how)
    local P = PROBE
    if not how or how == "off" then
      if P.phase == "run" then P.RunEnd() end
      P.Halt()
      P.on = false
      return "off"
    end
    if Perf.run then return P.on and (P.cycle and "test" or "plain") or "off" end
    P.Halt()
    P.Clear()
    P.on, P.cycle = true, how ~= "plain"
    return P.cycle and "test" or "plain"
  end
  ns.PerfProbe = PROBE.Arm

  -- "262 frames, 11.8 ms each (over 16.7 ms: 31, over 33 ms: 3, longest 62)"
  function PROBE.Said(seg)
    return format("%d frames, %s ms each (over 16.7 ms: %d, over 33 ms: %d, longest %s)", seg[1],
      Ms(seg[2] / seg[1]), seg[4], seg[5], Ms(seg[3]))
  end

  -- "game 11.6, addons 3.1, Postbox 0.9"
  function PROBE.Billed(seg)
    return format("game %s, addons %s, Postbox %s", Ms(seg[6] / seg[1]), Ms(seg[7] / seg[1]), Ms(seg[8] / seg[1]))
  end

  -- The probe's lines for the report, into `add`.
  function PROBE.Lines(add)
    local P = PROBE
    if not (P.on or (P.base and (P.base[1] > 0 or P.runs > 0))) then return end
    add(format("  Frame probe (%s; %d visit(s), %d run(s) since it was armed):",
      P.on and (P.cycle and "armed, with the modes" or "armed, plain") or "off now", P.visits or 0, P.runs or 0))
    if P.err then add("    stopped by an error: " .. P.err) end
    local base = P.base
    local idle = nil
    if base[1] > 0 then
      idle = base[2] / base[1]
      local line = "    idle at the open mailbox: " .. P.Said(base)
      if P.get then line = line .. " | the profiler, ms a frame: " .. P.Billed(base) end
      add(line)
    else
      add("    idle at the open mailbox: not sampled (a run began within " .. Ms(P.SKIP) .. "s of the open, or no open since it was armed)")
    end
    -- The run's frames, every mode together.
    local all = P.Seg(P.sum)
    P.sum = all
    for k = 1, #P.MODES do
      local seg = P.modes[k]
      for i = 1, 11 do
        if i == 3 then
          if seg[3] > all[3] then all[3] = seg[3] end
        else
          all[i] = all[i] + seg[i]
        end
      end
    end
    if all[1] == 0 then
      add("    runs: none sampled yet")
      return
    end
    local line = format("    in the runs: %d takes in %.1fs, %s", all[10], all[11], P.Said(all))
    if idle then line = line .. format(" = %s ms a frame over idle, %d ms in all", Ms(all[2] / all[1] - idle),
      floor(all[2] - idle * all[1] + 0.5)) end
    add(line)
    if P.get then
      local said = "    the profiler in the runs, ms a frame: " .. P.Billed(all)
      said = said .. format(" | in all: game %d ms, addons %d, Postbox %d, the probe's own reads %s",
        floor(all[6] + 0.5), floor(all[7] + 0.5), floor(all[8] + 0.5), Ms(all[9]))
      add(said)
      -- Whether the game's figure is the whole frame: its sum beside the
      -- clock's.
      add(format("    (the game's figure is %d%% of the clock's frame time: near 100, it is the whole frame, the wait for the next one included)",
        floor(100 * all[6] / all[2] + 0.5)))
    end
    -- Where the frames' time went, by what fell in them.
    local c, parts = P.cls, {}
    for i = 1, #P.CLASSES do
      local n, ms = c[3 * i - 2], c[3 * i - 1]
      if n > 0 then
        local said = format("%s %dx %s ms", P.CLASSES[i], n, Ms(ms / n))
        if i == 3 then said = said .. format(" (its steps %s)", Ms(c[9] / n)) end
        parts[#parts + 1] = said
      end
    end
    if #parts > 0 then add("    frames by what fell in them (a frame can be in several): " .. concat(parts, ", ")) end
    local tail = P.tail
    if tail[1] > 0 then add("    the second after each run: " .. P.Said(tail)) end
    -- Each addon's ms over the runs, less what it took idle frame for
    -- frame: the eight with the most.
    if P.get and P.nNames > 0 then
      local order = {}
      local per = (base[1] > 0) and (all[1] / base[1]) or 0
      for i = 1, P.nNames do order[i] = i end
      local busy, was = P.busy, P.idle
      table.sort(order, function(a, b) return busy[a] - was[a] * per > busy[b] - was[b] * per end)
      local top = {}
      for k = 1, math.min(8, #order) do
        local i = order[k]
        if busy[i] >= 0.5 then
          top[#top + 1] = format("%s %d (idle %s)", P.names[i], floor(busy[i] + 0.5), Ms(was[i] * per))
        end
      end
      if #top > 0 then
        add(format("    addons' ms in the runs (beside what the same frames cost them idle), Postbox %d (idle %s): %s",
          floor(all[8] + 0.5), Ms(base[1] > 0 and base[8] * per or 0), concat(top, ", ")))
      end
    end
    -- The modes.
    if P.cycle or P.modes[2][1] > 0 then
      for k = 1, #P.MODES do
        local seg = P.modes[k]
        if seg[1] > 0 then
          local said = format("    mode %d, %s: %d takes in %.1fs, %s", k, P.MODES[k].name, seg[10], seg[11], P.Said(seg))
          if P.get then said = said .. " | " .. P.Billed(seg) end
          add(said)
        end
      end
    end
    -- The pace: what the takes waited on.
    local pn, pp = P.paceN, P.paceP
    if next(pn) ~= nil then
      local function polled(kind, said)
        local k = pn[kind] or 0
        if k == 0 then return said .. " 0" end
        return format("%s %dx, answered after %s polls of 0.05s", said, k, Ms((pp[kind] or 0) / k))
      end
      add(format("    pace: %s a take | %s | %s | another command held the channel %dx (%s polls) | a frame given to the client's delete %dx | the 0.2s grace %dx | the header waited for %dx | the bags waited for %dx | a row's tooltip built again %dx",
        all[10] > 0 and format("%.2fs", all[11] / all[10]) or "?", polled("fetch", "the read"), polled("take", "the take"),
        pn.idle or 0, Ms((pp.idle or 0) / math.max(1, pn.idle or 0)), pn.yield or 0, pn.grace or 0, pn.settle or 0,
        pn.bags or 0, pn.tip or 0))
    end
    -- The rows: why a pass bound in full.
    local why = P.why
    if next(why) ~= nil then
      local function n(key) return why[key] or 0 end
      local world = {}
      for i = 1, #P.WORLD do
        if why[i] then world[#world + 1] = format("%s x%d", P.WORLD[i], why[i]) end
      end
      local asked = {}
      for key, v in pairs(why) do
        if type(key) == "string" and key:sub(1, 1) == "@" then asked[#asked + 1] = format("%s x%d", key:sub(2), v) end
      end
      add(format("    rows bound in full: %d with a stale mark, %d their mail's header changed, %d its contents | passes with no skip %d | follow not tried: the row below stale %d, elsewhere %d, the pointer on it %d, another mail's %d",
        n("stale"), n("head"), n("read"), n("noskip"), n("fnext"), n("fpos"), n("fptr"), n("fother")))
      add(format("    the skip's mark moved: asked %d%s, a pass made directly %d, a refresh made directly %d, rebind %d, the list's inputs %d%s",
        n("ask"), #asked > 0 and (" (" .. concat(asked, ", ") .. ")") or "", n("pass"), n("direct"), n("rebind"),
        n("world"), #world > 0 and (" (" .. concat(world, ", ") .. ")") or ""))
    end
  end

  local HEADING = {
    off = "Performance (recording off):",
    on = "Performance (recording on):",
    detail = "Performance (recording on, detailed):",
  }

  -- The block, as lines. Each part is guarded on its own, so one that breaks
  -- costs its line and not the others.
  function Perf.ReportLines()
    local lines = { HEADING[mode] or HEADING.off }
    local function add(text) lines[#lines + 1] = text end
    local ok, text = pcall(InboxLine)
    if ok then add(text) end
    local _, peak = pcall(ProfilerLines, add)

    -- Built before the Data line and added after it: an open still counting
    -- reads the profiler for its line, and every profiler read has to come
    -- before the memory read.
    local openLines, visits = {}, false
    for n = math.max(1, count - KEEP + 1), count do
      local rec = opens[(n - 1) % KEEP + 1]
      local built, line = pcall(OpenLine, rec)
      openLines[#openLines + 1] = built and line or ("  #" .. n .. " unreadable")
      local nextRec = n < count and opens[n % KEEP + 1] or nil
      local got, more = pcall(VisitLines, rec, nextRec)
      if got and type(more) == "table" then
        for i = 1, #more do
          openLines[#openLines + 1] = more[i]
          visits = true
        end
      end
    end

    -- The collect runs, built here too: a run still going reads the
    -- profiler for its lines. Added under the opens.
    local runLines = {}
    for n = math.max(1, RUN.count - RUN.KEEP + 1), RUN.count do
      local built = pcall(RUN.Lines, RUN.list[(n - 1) % RUN.KEEP + 1], runLines)
      if not built then runLines[#runLines + 1] = "  run #" .. n .. " unreadable" end
    end
    local function addRuns()
      if #runLines == 0 then
        -- The frame probe's idle sample alone, where no run was recorded.
        pcall(PROBE.Lines, add)
        return
      end
      add(format("  Last %d runs (Postbox's steps through the whole run, whatever the window; frames from the game's profiler, the run's end less its start):",
        math.min(RUN.count, RUN.KEEP)))
      for i = 1, #runLines do add(runLines[i]) end
      local ok, err = pcall(PROBE.Lines, add)
      if not ok then add("  Frame probe: unreadable (" .. tostring(err) .. ")") end
    end

    local readMs
    ok, text, readMs = pcall(DataLine)
    if ok then add(text) end
    -- An earlier report's memory read may be what the profiler saw as
    -- Postbox's slowest moment, and this says so when the two agree.
    if type(peak) == "number" and memoryReadMs > 0
       and math.abs(peak - memoryReadMs) <= memoryReadMs * 0.1 then
      add(format("  Note: Postbox's peak is within 10%% of an earlier report's memory read (%sms), so the peak may be that report.",
        Ms(memoryReadMs)))
    end
    if type(readMs) == "number" then
      if readMs > memoryReadMs then memoryReadMs = readMs end
      -- An open still counting reads the profiler again when it ends.
      local live = Perf.cur
      if live then live[REPORT_MS] = (live[REPORT_MS] or 0) + readMs end
    end

    -- Off, the visits are not recorded, and the report says so and how to
    -- change it: the reader in the window is the one who can. Opens recorded
    -- before it was turned off still follow.
    if mode == "off" then
      if count == 0 then
        add("  Visits: not recorded, because performance recording is off. To record them, set it to On in this window (or type /postbox perf on), then visit the mailbox again.")
        addRuns()
        return lines
      end
      add("  Visits: performance recording is off now, so only the opens below, recorded before it was turned off, are here. Set it to On in this window (or type /postbox perf on) to record more.")
    elseif count == 0 then
      add("  Opens: none this session")
      addRuns()
      return lines
    end
    add(format("  Last %d opens (slow = frames over 100/500/1000ms in the window: game, addons, Postbox):",
      math.min(count, KEEP)))
    for i = 1, #openLines do add(openLines[i]) end
    if visits then
      add("  (Indented: the whole visit, not only the window. The bag calls run inside the switches and the close; the verdicts inside the bag calls and the bag addons' own repaints.)")
    end
    addRuns()
    return lines
  end
end

-------------------------------------------------------------
-- 6. /postbox
--
-- A small diagnostic surface, not a settings interface -- the options live in
-- the cog. "skin" answers the one question a screenshot cannot: which host-UI
-- skin was detected and which code path is actually driving the window. A
-- silent no-skin (wrong EllesmereUI version, host skinning switched off, ElvUI
-- fallback) is otherwise indistinguishable from a broken theme.
-------------------------------------------------------------

-- Which primitives were on offer, not merely whether an API exists. The surface
-- is additive-only, so the version number IS the feature list. It appears only
-- once a facade has actually been handed over, which is a separate event from
-- EllesmereUI exporting the entry point -- hence the third answer.
local function ApiSummary(report)
  if not report.hasAPI then return "no (using compat backend)" end
  if report.apiVersion then return "v" .. tostring(report.apiVersion) end
  return "yes, no handshake"
end

-- Reached when EllesmereUI has nothing to say about itself, which leaves two
-- possibilities and one phrasing rule. The rule: state it as a fact about
-- EllesmereUI, never about timing. Detection is deferred to ADDON_LOADED /
-- PLAYER_LOGIN (see Core/Skin_EllesmereUI.lua), so "not loaded when we looked"
-- would be misleading -- the host global was absent every time we looked, load
-- order included.
local function ReportSkinWithoutEllesmere()
  -- Only ElvUI's own skin: with ElvUI loaded, the Postbox or Blizzard style
  -- holds the slot as well.
  if _G.ElvUI and ns.Skin and ns.Skin == ns.ElvUISkin then
    ns.Print("Skin: ElvUI.")
    return
  end
  ns.Print("Skin: none. EllesmereUI is not loaded.")
end

local function ReportSkin()
  local Skin = ns.SkinEllesmere
  if not (Skin and Skin.Diagnose) then
    return ReportSkinWithoutEllesmere()
  end

  local report = Skin.Diagnose()

  ns.Print(string.format(
    "EllesmereUI %s | RegisterSkin API: %s | backend: %s | active: %s",
    report.euiVersion, ApiSummary(report), report.backend,
    report.active and "yes" or "NO"))

  -- Why the official callback never arrived, in the cases where it did not:
  -- three causes with three different fixes, and only one of them is a bug.
  if report.silenceText then
    ns.Print("No skin callback: " .. report.silenceText .. ".")
  end

  -- Turning EllesmereUI's third-party skinning off is reload-bound at their
  -- end, so this reads false while the window stays skinned. Saying so beats
  -- letting it look like a setting that does nothing.
  if report.hostEnabled == false and report.active then
    ns.Print("EllesmereUI skinning for Postbox is now off; the current look stays until /reload.")
  end

  -- bgOpacity is the window's ABSOLUTE alpha, not an offset from the host's.
  -- It was once printed with a leading "+", which read as "10% more opaque
  -- than EllesmereUI" -- the opposite of the truth at the low end.
  ns.Print(string.format(
    "Window style: %s | border: %s (size %d) | bg opacity: %d%%",
    report.style, tostring(report.borderStyle), report.borderSize,
    (report.bgOpacity or 0) * 100))

  ns.Print(string.format(
    "Shell art: %s | window built: %s",
    report.shellArt, report.windowBuilt and "yes" or "not yet — open a mailbox"))
end

-- The commands, in the player's language: the ones a player uses first,
-- then the two that exist for a bug report. The words typed stay English.
local HELP_LINES = {
  "HELP_HEAD", "HELP_OPTIONS", "HELP_MAIL", "HELP_RECIPIENTS", "HELP_MINIMAP", "HELP_WHATSNEW",
  "HELP_DEBUG", "HELP_TROUBLE", "HELP_SKIN", "HELP_PERF",
}

local function ReportHelp()
  for i = 1, #HELP_LINES do ns.Print(ns.L[HELP_LINES[i]]) end
end

-------------------------------------------------------------
-- The diagnostic snapshot behind the bug-report window (and nothing else:
-- assembled on demand; the one thing gathered ahead of it is section 5b's
-- timing of mailbox opens, while the player has that recording on).
-- Deliberately English -- it exists to be pasted into a GitHub issue and
-- read by the maintainer.
--
-- What goes in is decided by one test: could this line be the difference
-- between reproducing the report and closing it as "cannot reproduce". Every
-- setting qualifies, because half of the bugs anyone files are a setting
-- doing exactly what it says; so does the client's own version of what
-- Postbox is showing, so does anything else installed that touches mail or
-- bags, and so do the errors themselves.
--
-- What stays out: the player's character name, and their addon list in full.
-- This text goes into a public issue tracker, and neither of those changes
-- what can be fixed. The realm does -- connected-realm addressing is a whole
-- class of mail bug -- so the realm is named and the character is not.
-------------------------------------------------------------

-- Every module's diagnostic is defensive in the same way and for the same
-- reason: a bug report must not be the second thing to break. A module that
-- has not loaded, or whose own Diagnose errors, drops its line and the rest
-- of the report survives.
local function Ask(module, method)
  if type(module) ~= "table" or type(module[method]) ~= "function" then return nil end
  local ok, value = pcall(module[method])
  if ok and type(value) == "string" then return value end
  return nil
end

-- Addons that share Postbox's ground: anything that replaces the mailbox,
-- the bags or the container buttons, and anything that reskins other addons'
-- windows. This is not a blocklist -- Postbox is built to coexist with all
-- of them -- it is the first question worth asking about a report nobody can
-- reproduce on a clean install.
local NEIGHBOURS = {
  "ElvUI", "EllesmereUI", "EllesmereUIBlizzardSkin", "TukUI", "NDui",
  "Bagnon", "AdiBags", "ArkInventory", "BetterBags", "Baganator",
  "Combuctor", "Inventorian", "cargBags_Nivaya", "OneBag3", "Sorted",
  "Postal", "BulkMail", "MailOpener", "Mailbox", "OpeningPandorasBox",
  "TradeSkillMaster", "Auctionator", "AuctionHouseSearch", "TSM_Mailing",
  "Masque", "Skinner", "AddOnSkins", "SharedMedia", "BugSack", "BugGrabber",
  -- Auction addons that read or hook what Postbox reads at the auction
  -- house (or whose names the words below miss).
  "Journalator", "Syndicator", "PointBlankSniper", "Collectionator", "CraftSim",
  "OribosExchange", "Disenchantry", "Mastercraft", "Swatter",
}

-- Plus anything whose NAME says what it does: the list above can only ever
-- know the addons that existed when it was written, and a mail addon nobody
-- here has heard of is exactly the one worth knowing about.
local NEIGHBOUR_WORDS = { "mail", "bag", "inventory", "postal", "auction" }

local function LooksRelevant(name)
  local lower = name:lower()
  for i = 1, #NEIGHBOUR_WORDS do
    if lower:find(NEIGHBOUR_WORDS[i], 1, true) then return true end
  end
  return false
end

local function NeighbourAddons()
  local loaded = C_AddOns and C_AddOns.IsAddOnLoaded
  local count = C_AddOns and C_AddOns.GetNumAddOns
  local info = C_AddOns and C_AddOns.GetAddOnInfo
  if type(loaded) ~= "function" then return nil end

  local found, seen = {}, {}
  local function note(name, version)
    if seen[name] then return end
    seen[name] = true
    found[#found + 1] = version and version ~= "" and (name .. " " .. version) or name
  end

  -- The known list first, so a report's most useful names are at the front
  -- however many "MyBagSorter" entries the sweep below turns up.
  for i = 1, #NEIGHBOURS do
    local name = NEIGHBOURS[i]
    local ok, isLoaded = pcall(loaded, name)
    if ok and isLoaded then
      -- The version matters for these and not for the swept ones: a report
      -- against EllesmereUI or ElvUI is nearly always a report against one
      -- particular release of it.
      local gotVersion, version = pcall(C_AddOns.GetAddOnMetadata, name, "Version")
      note(name, (gotVersion and type(version) == "string") and version or nil)
    end
  end

  -- The name sweep. Skipped entirely on a client without the enumeration
  -- API rather than guessed at.
  if type(count) == "function" and type(info) == "function" then
    local ok, total = pcall(count)
    if ok and type(total) == "number" then
      for i = 1, total do
        local gotInfo, name = pcall(info, i)
        if gotInfo and type(name) == "string" and name ~= ns.ADDON_NAME
          and LooksRelevant(name) then
          local gotLoaded, isLoaded = pcall(loaded, i)
          if gotLoaded and isLoaded then note(name) end
        end
      end
    end
  end

  if #found == 0 then return nil end
  return table.concat(found, ", ")
end

-- The client and the shapes of names, for World of Warcraft: Forever. One
-- session on Forever has to say which client it was, which rules it ran
-- under and what every source of a name hands back there: "First Surname"
-- or "First" and a surname apart, a hyphen or a space, a realm or none.
-- The report goes into a public tracker, so a name is never written: only
-- its shape, every capital an A and every small letter an a (Postbox's own
-- case tables tell the case of an accented or Cyrillic letter; a letter
-- they cannot tell is an x), with spaces, hyphens, apostrophes and the
-- length kept, so "Abla Stone" reads "Aaaa Aaaaa". Realms are named, as
-- the report's Realm line names this one. Every call is guarded, a secret value
-- reads as one, and none of it runs until the report is asked for.
local NameProbe = {}
do
  local Strings = ns.Core.Strings
  local SHOW = 3

  -- One value as the report writes it: a name's shape, quoted.
  function NameProbe.Shape(value)
    if type(issecretvalue) == "function" and issecretvalue(value) then return "<secret>" end
    if type(value) ~= "string" then return tostring(value) end
    local out = {}
    local i, n = 1, #value
    while i <= n do
      local b = value:byte(i)
      local size = (b >= 240 and 4) or (b >= 224 and 3) or (b >= 192 and 2) or 1
      local c = value:sub(i, i + size - 1)
      if b >= 65 and b <= 90 then
        c = "A"
      elseif b >= 97 and b <= 122 then
        c = "a"
      elseif size > 1 then
        if Strings.Lower(c) ~= c then
          c = "A"
        elseif Strings.Upper(c) ~= c then
          c = "a"
        else
          c = "x"
        end
      end
      out[#out + 1] = c
      i = i + size
    end
    return '"' .. table.concat(out) .. '"'
  end

  -- A raw value (a realm, a number), quoted when it is text.
  function NameProbe.Raw(value)
    if type(issecretvalue) == "function" and issecretvalue(value) then return "<secret>" end
    if type(value) == "string" then return '"' .. value .. '"' end
    return tostring(value)
  end

  local function Pack(...) return select("#", ...), { ... } end

  -- Every value `fn(...)` returns, shaped: "none" for no value, "n/a" where
  -- the client has no such call, "error" where it threw.
  function NameProbe.Returns(fn, ...)
    if type(fn) ~= "function" then return "n/a" end
    local n, t = Pack(pcall(fn, ...))
    if not t[1] then return "error" end
    if n < 2 then return "none" end
    local out = {}
    for k = 2, n do out[#out + 1] = NameProbe.Shape(t[k]) end
    return table.concat(out, " ")
  end

  -- The value at the guarded call's `at`th return, or nil.
  local function Call(at, fn, ...)
    if type(fn) ~= "function" then return nil end
    local n, t = Pack(pcall(fn, ...))
    if not t[1] or at + 1 > n then return nil end
    return t[at + 1]
  end

  -- "a shape, a shape" for up to SHOW names, or `none`.
  local function List(names, none)
    if #names == 0 then return none end
    return table.concat(names, ", ")
  end

  local function YesNo(value)
    if value == nil then return "n/a" end
    if type(issecretvalue) == "function" and issecretvalue(value) then return "<secret>" end
    return value and "yes" or "no"
  end

  -- The client: its project, the Forever flag, unique names, the input style.
  function NameProbe.Client()
    local _, build, _, interface = GetBuildInfo()
    local style = "n/a"
    local styles = C_InputInterfaceStyle
    if type(styles) == "table" then
      local current = Call(1, styles.GetCurrentStyle)
      local types = Enum and Enum.InputDeviceInterfaceType
      if current ~= nil and types and current == types.Gamepad then
        style = "gamepad"
      elseif current ~= nil and types and current == types.Mkb then
        style = "mouse and keyboard"
      else
        style = tostring(current)
      end
    end
    local unique = nil
    if type(RegionalUniqueNamesEnabled) == "function" then
      unique = Call(1, RegionalUniqueNamesEnabled)
    end
    return string.format("Client: project %s (WOW_PROJECT_CAMELOT %s) | interface %s, build %s | Forever %s | unique names %s | input %s",
      tostring(WOW_PROJECT_ID), tostring(WOW_PROJECT_CAMELOT), tostring(interface), tostring(build),
      ns.IsForever and "yes" or "no", YesNo(unique), style)
  end

  -- The rules in force: the rulesets and the mail rules, where the client
  -- has them.
  local RULES = {
    { "PvPRuleset", "PvP" }, { "RPRuleset", "RP" }, { "HardcoreRuleset", "hardcore" },
    { "SelfFoundAllowed", "self-found" }, { "VanillaAccountMailInstant", "alt mail instant" },
    { "MailGameRule", "mail rule" },
  }
  function NameProbe.Rules()
    local rules = Enum and Enum.GameRule
    local active = C_GameRules and C_GameRules.IsGameRuleActive
    if type(rules) ~= "table" or type(active) ~= "function" then return "Rules: n/a" end
    local out = {}
    for k = 1, #RULES do
      local id = rules[RULES[k][1]]
      if id ~= nil then out[#out + 1] = RULES[k][2] .. " " .. YesNo(Call(1, active, id)) end
    end
    return "Rules: " .. List(out, "none known")
  end

  function NameProbe.Realms()
    return string.format("Realm names: GetRealmName %s | GetNormalizedRealmName %s",
      NameProbe.Raw(Call(1, GetRealmName)), NameProbe.Raw(Call(1, GetNormalizedRealmName)))
  end

  -- Who the client says the player is, every way it can be asked.
  function NameProbe.Me()
    return string.format("Player: UnitName %s | UnitFullName %s | GetUnitName true %s, false %s",
      NameProbe.Returns(UnitName, "player"), NameProbe.Returns(UnitFullName, "player"),
      NameProbe.Returns(GetUnitName, "player", true), NameProbe.Returns(GetUnitName, "player", false))
  end

  -- What Postbox makes of it (Core/Helpers.lua): whether names come in two
  -- parts, the player's name as a shape, and the key it files characters
  -- under (a realm on retail, a ruleset on Forever), as given.
  function NameProbe.Postbox()
    local H = ns.Helpers
    if type(H) ~= "table" then return "Postbox: n/a" end
    local two = type(H.TwoPartNames) == "function" and YesNo(Call(1, H.TwoPartNames)) or "n/a"
    local realm, normalized = "n/a", "n/a"
    if type(H.PlayerRealm) == "function" then
      realm = NameProbe.Raw(Call(1, H.PlayerRealm))
      normalized = NameProbe.Raw(Call(1, H.PlayerRealm, true))
    end
    return string.format("Postbox: two-part names %s | PlayerName %s | PlayerRealm %s, normalized %s",
      two, NameProbe.Returns(H.PlayerName), realm, normalized)
  end

  -- The first senders in the inbox, while a mailbox is open.
  function NameProbe.Inbox()
    local UI = ns.MailboxUI
    local open = UI and type(UI.IsMailboxOpen) == "function" and UI.IsMailboxOpen()
    if not open then return "Inbox senders: no mailbox open" end
    local shown = tonumber((Call(1, GetInboxNumItems))) or 0
    local out = {}
    for i = 1, math.min(SHOW, shown) do
      out[#out + 1] = NameProbe.Shape(Call(3, GetInboxHeaderInfo, i))
    end
    return "Inbox senders: " .. List(out, "none")
  end

  -- Who the inbox's mail is from, as "All mail takes" tells it
  -- (MailService's Mail.SenderKind), while a mailbox is open: how many of
  -- each kind, and for the first few that are not the auction house's or
  -- the player's own characters', what the client says of each. No names:
  -- what the mail holds (g gold, i items, c a C.O.D.; - nothing), what
  -- becomes of it when it expires, whether it can be answered, whether it
  -- is a game master's or was sent back, and whether it names a sender.
  function NameProbe.Senders()
    local UI, M = ns.MailboxUI, ns.MailService
    local open = UI and type(UI.IsMailboxOpen) == "function" and UI.IsMailboxOpen()
    if not open then return "Sender kinds: no mailbox open" end
    if not (M and type(M.SenderKind) == "function") then return "Sender kinds: n/a" end
    local shown = tonumber((Call(1, GetInboxNumItems))) or 0
    local count, out = { ah = 0, game = 0, own = 0, players = 0 }, {}
    for i = 1, shown do
      local kind = Call(1, M.SenderKind, i)
      if count[kind] then count[kind] = count[kind] + 1 end
      if (kind == "game" or kind == "players") and #out < 2 * SHOW then
        -- ok, then the header: sender 4, money 6, C.O.D. 7, items 9, sent
        -- back 11, can reply 13, game master 14.
        local _, h = Pack(pcall(GetInboxHeaderInfo, i))
        if h[1] then
          local holds = ((tonumber(h[6]) or 0) > 0 and "g" or "") .. ((tonumber(h[9]) or 0) > 0 and "i" or "")
            .. ((tonumber(h[7]) or 0) > 0 and "c" or "")
          out[#out + 1] = string.format("%s (holds %s; expires %s; reply %s; GM %s; sent back %s; sender %s)", kind,
            holds ~= "" and holds or "-", tostring((Call(1, M.ExpiryFate, i))), YesNo(h[13]), YesNo(h[14]),
            YesNo(h[11]), h[4] ~= nil and "yes" or "none")
        end
      end
    end
    return string.format("Sender kinds: ah %d, game %d, own %d, players %d | %s", count.ah, count.game,
      count.own, count.players, List(out, "none to tell"))
  end

  function NameProbe.Friends()
    local FL = C_FriendList
    if type(FL) ~= "table" then return "Friends: n/a" end
    local total = tonumber((Call(1, FL.GetNumFriends))) or 0
    local out = {}
    for i = 1, math.min(SHOW, total) do
      local info = Call(1, FL.GetFriendInfoByIndex, i)
      out[#out + 1] = NameProbe.Shape(type(info) == "table" and info.name or nil)
    end
    return "Friends: " .. List(out, "none")
  end

  function NameProbe.Guild()
    local total = tonumber((Call(1, GetNumGuildMembers))) or 0
    local out = {}
    for i = 1, math.min(SHOW, total) do
      out[#out + 1] = NameProbe.Shape(Call(1, GetGuildRosterInfo, i))
    end
    return "Guild: " .. List(out, "none")
  end

  -- The client's own completion of the player's first two letters: the
  -- account's characters first, then anyone it knows.
  function NameProbe.AutoComplete()
    local fn = C_AutoComplete and C_AutoComplete.GetAutoCompleteResults
    if type(fn) ~= "function" then return "Autocomplete: n/a" end
    local first = Call(1, UnitName, "player")
    if type(first) ~= "string" or (type(issecretvalue) == "function" and issecretvalue(first)) then
      return "Autocomplete: no name to start from"
    end
    local cut = Strings.CharBoundary(first, 2)
    local prefix = cut and first:sub(1, cut - 1) or first
    local flags = Enum and Enum.AutoCompleteEntryFlag
    local own = (flags and flags.AccountCharacter) or 0x80
    local from, results = "own", Call(1, fn, prefix, 1, #prefix, true, own, 0)
    if type(results) ~= "table" or #results == 0 then
      from, results = "any", Call(1, fn, prefix, 1, #prefix, true, 0xFFFFFFFF, 0)
    end
    local entry = type(results) == "table" and results[1] or nil
    local name = type(entry) == "table" and entry.name or entry
    if name == nil then return string.format("Autocomplete %s: none", NameProbe.Shape(prefix)) end
    return string.format("Autocomplete %s (%s): %s", NameProbe.Shape(prefix), from, NameProbe.Shape(name))
  end

  -- Battle.net friends in a WoW game: the character's shape, its realm as
  -- given, the realm's id and the game's project.
  function NameProbe.BattleNet()
    local BN = C_BattleNet
    if type(BNGetNumFriends) ~= "function" or type(BN) ~= "table"
      or type(BN.GetFriendNumGameAccounts) ~= "function" or type(BN.GetFriendGameAccountInfo) ~= "function" then
      return "Battle.net: n/a"
    end
    local wow = BNET_CLIENT_WOW or "WoW"
    local total = tonumber((Call(1, BNGetNumFriends))) or 0
    local out = {}
    for i = 1, total do
      local accounts = tonumber((Call(1, BN.GetFriendNumGameAccounts, i))) or 0
      for j = 1, accounts do
        local game = Call(1, BN.GetFriendGameAccountInfo, i, j)
        if type(game) == "table" and game.clientProgram == wow and #out < SHOW then
          out[#out + 1] = string.format("%s realm %s id %s project %s", NameProbe.Shape(game.characterName),
            NameProbe.Raw(game.realmName), NameProbe.Raw(game.realmID), NameProbe.Raw(game.wowProjectID))
        end
      end
      if #out >= SHOW then break end
    end
    return "Battle.net: " .. List(out, "none in WoW")
  end

  local PARTS = { "Client", "Rules", "Realms", "Me", "Postbox", "Inbox", "Senders", "Friends", "Guild", "AutoComplete",
    "BattleNet" }

  -- Each line, or the part's name and "error" where one fails: the report
  -- goes on either way.
  function NameProbe.Lines(add)
    for k = 1, #PARTS do
      local ok, line = pcall(NameProbe[PARTS[k]])
      add((ok and type(line) == "string") and line or (PARTS[k] .. ": error"))
    end
  end
end

-- The report's last part: the errors Postbox noted itself (section 5), then
-- those BugSack's grabber holds from this session whose message or stack
-- names Postbox's folder, less the ones already listed. The grabber is read
-- only here, when a report is built, through its own two readers; nothing
-- of it is written or kept.
local ErrorLines
do
  -- Ten of the grabber's at most, after Postbox's own twenty.
  local GRABBER_LIMIT = 10
  local MESSAGE_CHARS = 400

  -- A string that can be searched, or nil: the grabber stores what the game
  -- gave it, and a secret cannot be searched.
  local function Plain(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    if type(v) ~= "string" then return nil end
    return v
  end

  local function Ours(text)
    return text ~= nil and text:find("[Aa]dd[Oo]ns[\\/]Postbox[\\/]") ~= nil
  end

  local function AddEntry(add, when, count, text)
    text = text:gsub("[\r\n]+", " ")
    if #text > MESSAGE_CHARS then text = text:sub(1, MESSAGE_CHARS) .. "..." end
    add(string.format("  [%s]%s %s", when, count > 1 and (" x" .. count) or "", text))
  end

  -- A stack's first `keep` lines, under its error. Where none of them is
  -- Postbox's, the first line that is follows them: another addon's error
  -- raised inside a call of Postbox's then says where Postbox was.
  local function AddStack(add, stack, keep)
    local n, oursShown = 0, false
    for line in stack:gmatch("[^\r\n]+") do
      line = line:gsub("^%s+", "")
      if line ~= "" then
        if n < keep then
          n = n + 1
          if Ours(line) then oursShown = true end
          add("      " .. ShortenPath(line))
        elseif oursShown then
          return
        elseif Ours(line) then
          add("      ... " .. ShortenPath(line))
          return
        end
      end
    end
  end

  local function GrabberLines(add)
    local grabber = _G.BugGrabber
    if type(grabber) ~= "table" then return end
    local GetDB, GetSessionId = grabber.GetDB, grabber.GetSessionId
    if type(GetDB) ~= "function" then return end
    local db = GetDB(grabber)
    if type(db) ~= "table" then return end
    local session = type(GetSessionId) == "function" and GetSessionId(grabber) or nil
    if type(session) ~= "number" then session = nil end

    local picked, found = {}, 0
    for i = 1, #db do
      local e = db[i]
      if type(e) == "table" and (session == nil or e.session == session) then
        local message, stack = Plain(e.message), Plain(e.stack)
        if message and (Ours(message) or Ours(stack)) and not errorIndex[ShortenPath(message)] then
          found = found + 1
          if #picked < GRABBER_LIMIT then picked[#picked + 1] = e end
        end
      end
    end
    if found == 0 then return end

    add(string.format("BugSack, this session, naming Postbox: %d", found))
    for i = 1, #picked do
      local e = picked[i]
      local when = (type(e.time) == "number" and type(date) == "function") and date("%H:%M:%S", e.time) or "?"
      AddEntry(add, when, type(e.counter) == "number" and e.counter or 1, ShortenPath(e.message))
      local stack = Plain(e.stack)
      if stack then AddStack(add, stack, STACK_LINES) end
    end
    if found > #picked then add(string.format("  and %d more", found - #picked)) end
  end

  function ErrorLines(add)
    if #errorLog > 0 then
      add(string.format("Errors Postbox caught this session: %d", errorsSeen))
      for i = 1, #errorLog do
        local entry = errorLog[i]
        AddEntry(add, entry.when, entry.count, entry.text)
        if entry.stack then AddStack(add, entry.stack, STACK_LINES) end
      end
    end
    -- Its own pcall: a grabber shaped otherwise than expected costs this
    -- part, never the lines above it.
    pcall(GrabberLines, add)
  end
end

local function BuildDiagnosticReport()
  local lines = {}
  local function add(text) lines[#lines + 1] = text end

  add(string.format("Postbox %s (%s)", tostring(ns.VERSION), tostring((GetLocale()))))

  -- The client's interface number and the one the TOC was built against.
  -- When those two disagree the addon is running out of date, and half of
  -- what an out-of-date addon does wrong is unfixable and already fixed --
  -- so it is worth establishing on line two rather than three exchanges in.
  local gameVersion, gameBuild, _, clientToc = GetBuildInfo()
  -- GetAddOnInterfaceVersion, not GetAddOnMetadata("Interface"): the metadata
  -- reader answers only for the fields it lists, and Interface is not one of
  -- them, so every report ever filed said "built for ?". With several
  -- interface numbers in the TOC this answers the one the client picked.
  local ourToc
  if C_AddOns and type(C_AddOns.GetAddOnInterfaceVersion) == "function" then
    local ok, value = pcall(C_AddOns.GetAddOnInterfaceVersion, ADDON_NAME)
    if ok then ourToc = value end
  end
  local scale = (UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 0
  add(string.format("WoW %s (%s) | interface %s, built for %s | UI scale %.2f",
    tostring(gameVersion), tostring(gameBuild),
    tostring(clientToc), tostring(ourToc or "?"), scale))

  -- The realm, the faction and the size of the connected group, with no
  -- character name: "sends to the wrong character" and "cannot find my alt"
  -- are both connected-realm bugs, and the group is what decides them.
  local realm = GetRealmName()
  local faction = UnitFactionGroup("player")
  local connected = ""
  if type(GetAutoCompleteRealms) == "function" then
    local ok, realms = pcall(GetAutoCompleteRealms)
    if ok and type(realms) == "table" then
      connected = string.format(" | connected realms %d", #realms)
    end
  end
  add(string.format("Realm: %s (%s)%s",
    tostring(realm), tostring(faction or "?"), connected))

  -- The client and the names' shapes (NameProbe), on either client.
  NameProbe.Lines(add)

  local UI = ns.MailboxUI
  local options = Ask(UI, "DiagnoseOptions")
  if options then add("Settings: " .. options) end
  local windowState = Ask(UI, "Diagnose")
  if windowState then add("Window: " .. windowState) end
  local sendState = Ask(ns.SendTab, "Diagnose")
  if sendState then add("Send: " .. sendState) end
  local listState = Ask(ns.CollectTab, "Diagnose")
  if listState then add("List: " .. listState) end

  local Skin = ns.SkinEllesmere
  if Skin and type(Skin.Diagnose) == "function" then
    local ok, report = pcall(Skin.Diagnose)
    if ok and type(report) == "table" then
      add(string.format("EllesmereUI %s | backend %s | active %s%s",
        tostring(report.euiVersion), tostring(report.backend),
        report.active and "yes" or "no",
        report.silenceText and (" | " .. tostring(report.silenceText)) or ""))
    end
  end
  add(string.format("Style: %s | ElvUI loaded: %s",
    tostring(ns.SkinAppliedBy or "own"),
    (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("ElvUI")) and "yes" or "no"))

  -- The border and transparency values, from whichever skin is publishing
  -- them. These used to appear only on an EllesmereUI install, because the
  -- only place they were read was inside EllesmereUI's own Diagnose -- so
  -- every report from a Postbox Modern user, which is precisely where these
  -- three settings now live, was silent about all three.
  local paint = ns.Skin
  if paint and type(paint.GetBorderStyle) == "function" then
    local ok, border, size, opacity = pcall(function()
      return paint.GetBorderStyle(), paint.GetBorderSize(), paint.GetBgOpacity()
    end)
    if ok then
      add(string.format("Border: %s (size %s) | bg opacity %d%%",
        tostring(border), tostring(size),
        math.floor((tonumber(opacity) or 0) * 100 + 0.5)))
    end
  end

  local Icon = ns.MinimapButton
  if Icon and type(Icon.GetEnabled) == "function" then
    add(string.format("Minimap icon: %s | host-styled %s | %s | glow %s shadow %s",
      Icon.GetEnabled() and "on" or "off",
      (Icon.IsHostStyled and Icon.IsHostStyled()) and "yes" or "no",
      tostring(Icon.GetIcon and Icon.GetIcon() or "?"),
      (Icon.GetGlow and Icon.GetGlow()) and "on" or "off",
      (Icon.GetShadow and Icon.GetShadow()) and "on" or "off"))
    if type(Icon.Diagnose) == "function" then
      local ok, state = pcall(Icon.Diagnose)
      if ok and type(state) == "string" then
        add("Minimap state: " .. state)
      end
    end
  end

  local Memory = ns.MailMemory
  if Memory and type(Memory.Diagnose) == "function" then
    local ok, state = pcall(Memory.Diagnose)
    if ok and type(state) == "string" then
      add("Mail memory: " .. state)
    end
    -- The auction house's list of this character's auctions, as read.
    if Memory.Owned and type(Memory.Owned.Report) == "function" then
      local gotOwned, owned = pcall(Memory.Owned.Report)
      if gotOwned and type(owned) == "string" then add("Mail memory " .. owned) end
    end
    -- Under it, this character's last ten mailbox visits, two lines each.
    if type(Memory.VisitReportLines) == "function" then
      local gotVisits, visitLines = pcall(Memory.VisitReportLines)
      if gotVisits and type(visitLines) == "table" then
        for i = 1, #visitLines do add(visitLines[i]) end
      end
    end
    -- The last pending-mail events under it, newest first, and whether each
    -- played the sound.
    if type(Memory.PendingReportLines) == "function" then
      local gotLines, pendingLines = pcall(Memory.PendingReportLines)
      if gotLines and type(pendingLines) == "table" then
        for i = 1, #pendingLines do add(pendingLines[i]) end
      end
    end
  end

  local Collect = ns.CollectTab
  local record = Collect and type(Collect.GetLastRunRecord) == "function"
    and Collect.GetLastRunRecord()
  if record then
    add(string.format("Last bad run: collected %s, refused %s, left %s%s%s",
      tostring(record.collected or 0), tostring(record.refused or 0),
      tostring(record.left or 0),
      record.stopReason and (" (" .. tostring(record.stopReason) .. ")") or "",
      record.reason and (" | game said: " .. tostring(record.reason)) or ""))
  end

  -- How much there is, never who. A recipient list that has grown to four
  -- figures is a performance report; an empty one where the player expected
  -- their alts is a census report. Neither needs a single name.
  local Manager = ns.RecipientManager
  local counts = {}
  if Manager and type(Manager.Count) == "function" then
    local ok, count = pcall(Manager.Count)
    if ok then counts[#counts + 1] = "recipients " .. tostring(count) end
  end
  local altsByRealm = ns.Store and ns.Store.Get and ns.Store.Get("alts")
  if type(altsByRealm) == "table" then
    local realms, characters = 0, 0
    for _, names in pairs(altsByRealm) do
      realms = realms + 1
      if type(names) == "table" then characters = characters + #names end
    end
    counts[#counts + 1] = string.format("own characters %d on %d realms", characters, realms)
  end
  if #counts > 0 then add("Address book: " .. table.concat(counts, " | ")) end

  -- pcall'd like every other contributor: this one walks the whole addon
  -- list through four APIs, and a report that dies on the way to its last
  -- three lines is worse than one without them.
  local gotNeighbours, neighbours = pcall(NeighbourAddons)
  if gotNeighbours and neighbours then add("Also loaded: " .. neighbours) end

  -- What the last few mailbox opens cost, and what the game's own profiler
  -- counted around them (section 5b). Numbers only, like the line above.
  if type(Perf.ReportLines) == "function" then
    local gotPerf, perfLines = pcall(Perf.ReportLines)
    if gotPerf and type(perfLines) == "table" then
      for i = 1, #perfLines do add(perfLines[i]) end
    end
  end

  -- The options' search: its last picks and where each one led, by the
  -- settings' own names (OptionsPanel, Find.ReportLines).
  local Options = ns.OptionsPanel
  if Options and type(Options.FindReportLines) == "function" then
    local gotFind, findLines = pcall(Options.FindReportLines)
    if gotFind and type(findLines) == "table" then
      for i = 1, #findLines do add(findLines[i]) end
    end
  end

  -- Last, and last for a reason: it is the part a maintainer scrolls to, and
  -- anything appended below it would be missed.
  pcall(ErrorLines, add)

  return table.concat(lines, "\n")
end
ns.BuildDiagnosticReport = BuildDiagnosticReport

local function OpenBugReport()
  local Panel = ns.OptionsPanel
  if Panel and type(Panel.ToggleBugReport) == "function" then
    Panel.ToggleBugReport()
  end
end

-- /postbox debug text: the texts of every Postbox window that is shown and
-- of the arrange inspector as the game reports them, to copy (OptionsPanel).
local function TextReport()
  local Panel = ns.OptionsPanel
  if Panel and type(Panel.ShowTextReport) == "function" then Panel.ShowTextReport() end
end

local function ToggleMinimapIcon()
  local Icon = ns.MinimapButton
  if Icon and type(Icon.Toggle) == "function" then
    Icon.Toggle()
  end
end

-- Postbox options, away from a mailbox as well: shown if hidden, raised if
-- already up.
local function OpenOptions()
  local Panel = ns.OptionsPanel
  if Panel and type(Panel.Open) == "function" then Panel.Open() end
end

local function OpenRecipientManager()
  -- The manager window arrives in a later load phase and is optional from this
  -- file's point of view; say so rather than erroring on a nil call.
  local Manager = ns.RecipientManager
  if Manager and type(Manager.Toggle) == "function" then
    Manager.Toggle()
  else
    ns.Print(ns.L["RM_NOT_AVAILABLE"])
  end
end

-- One word each, aliases included, and perf's own words after it. A bare
-- /postbox (or /pb) opens the options; help, and anything unrecognised,
-- prints the commands.
local function OpenMailMemory()
  local Memory = ns.MailMemory
  if Memory and type(Memory.Toggle) == "function" then Memory.Toggle() end
end

-- What's new in this version (Core/WhatsNew.lua), open or closed. With
-- "notice", the update notice beside the mail window, to try it in game
-- without the reset that brings it; not in the help.
local function ToggleWhatsNew()
  local News = ns.WhatsNew
  if News and type(News.Toggle) == "function" then News.Toggle() end
end

local function TryNotice()
  local News = ns.WhatsNew
  if News and type(News.TestNotice) == "function" then News.TestNotice() end
end

-- /postbox perf: section 5b's recording, the same saved choice as the bug
-- report's control. Bare, it steps Off -> On -> Detailed -> Off; with a word,
-- it sets that. Said in chat, because nothing on screen changes.
local PERF_NEXT = { off = "on", on = "detail", detail = "off" }
-- Each mode's name and what it does: the bug report's switch says the same.
local PERF_SAID = {
  off = { "PERF_REC_OFF", "PERF_REC_OFF_DESC" },
  on = { "PERF_REC_ON", "PERF_REC_ON_DESC" },
  detail = { "PERF_REC_DETAIL", "PERF_REC_DETAIL_DESC" },
}

local function SetPerfRecording(m)
  local set, get = ns.SetPerfRecording, ns.GetPerfRecording
  if type(set) ~= "function" or type(get) ~= "function" then return end
  m = set(m or PERF_NEXT[get()] or "on")
  local said = PERF_SAID[m] or PERF_SAID.off
  ns.Print(ns.L("PERF_REC_CHAT", ns.L[said[1]]) .. " " .. ns.L[said[2]])
end

-- /postbox perf test [plain | off]: the frame probe (section 5b, "The frame
-- probe"), armed for this session with recording on. Said in chat, in plain
-- English as the other tries are: nothing on screen changes until a run.
local function PerfProbe(how)
  local arm, set, get = ns.PerfProbe, ns.SetPerfRecording, ns.GetPerfRecording
  if type(arm) ~= "function" or type(set) ~= "function" or type(get) ~= "function" then return end
  if how ~= "off" and get() == "off" then set("on") end
  local now = arm(how)
  if now == "test" then
    ns.Print("Frame probe armed with the modes, until a /reload. Open a mailbox, wait five seconds, then collect at least 40 mails (several runs count as one). The list, the Progress line and the minimap icon each stand still for four takes at a time: that is the test. Then /postbox debug and paste it. /postbox perf test off ends it.")
  elseif now == "plain" then
    ns.Print("Frame probe armed, measuring only, until a /reload. Open a mailbox, wait five seconds, collect, then /postbox debug and paste it. /postbox perf test off ends it.")
  elseif how == "off" then
    ns.Print("Frame probe off.")
  else
    ns.Print("Frame probe: not changed while a run is going.")
  end
end

local COMMANDS = {
  [""]        = OpenOptions,
  options     = OpenOptions,
  config      = OpenOptions,
  help        = ReportHelp,
  mail        = OpenMailMemory,
  memory      = OpenMailMemory,
  skin        = ReportSkin,
  recipients  = OpenRecipientManager,
  rm          = OpenRecipientManager,
  minimap     = ToggleMinimapIcon,
  debug       = OpenBugReport,
  ["debug text"] = TextReport,
  whatsnew    = ToggleWhatsNew,
  ["whatsnew notice"] = TryNotice,
  -- The TradeSkillMaster notice (Core/TSMNotice.lua), to try it without
  -- TSM; writes nothing. Not in the help.
  ["whatsnew tsm"] = function()
    local TN = ns.TSMNotice
    if TN and type(TN.Try) == "function" then TN.Try() end
  end,
  perf        = function() SetPerfRecording(nil) end,
  ["perf off"] = function() SetPerfRecording("off") end,
  ["perf on"] = function() SetPerfRecording("on") end,
  ["perf detail"] = function() SetPerfRecording("detail") end,
  ["perf detailed"] = function() SetPerfRecording("detail") end,
  -- The frame probe (section 5b), for this session only; not in the help.
  ["perf test"] = function() PerfProbe("test") end,
  ["perf test plain"] = function() PerfProbe("plain") end,
  ["perf test off"] = function() PerfProbe("off") end,
}

-- The minimap's addon compartment (Postbox.toc names these). The one way to
-- Mail Memory that is always there: the minimap mail icon exists only while
-- this character has mail, and a character with none still wants to see its
-- alts'. Left-click does what the icon's left-click does; right-click the
-- options.
function Postbox_OnAddonCompartmentClick(_, mouseButton)
  if mouseButton == "RightButton" then
    -- Left of the minimap, as the minimap icon's right-click opens them.
    local panel = ns.OptionsPanel
    if panel and panel.Toggle then panel.Toggle(_G.Minimap, "minimap") end
    return
  end
  local Memory = ns.MailMemory
  if Memory and Memory.Toggle then Memory.Toggle() end
end

-- The house's tooltip (Theme section 5b): the name white, the gestures
-- muted after the blank line.
function Postbox_OnAddonCompartmentEnter(_, button)
  local T = ns.Theme
  if not T then return end
  T.TipBegin(button, "ANCHOR_LEFT")
  T.TipTitle("Postbox")
  -- By the minimap icon's rules: what its click does here and now.
  local MB = ns.MinimapButton
  T.TipHint(MB and MB.CompartmentHint and MB.CompartmentHint() or ns.L["COMPARTMENT_TIP"])
  GameTooltip:Show()
end

function Postbox_OnAddonCompartmentLeave()
  GameTooltip:Hide()
end

SLASH_POSTBOX1 = "/postbox"
SLASH_POSTBOX2 = "/pb"
SlashCmdList["POSTBOX"] = function(input)
  local word = string.lower(string.match(input or "", "^%s*(.-)%s*$"))
  -- One space between words, so "perf  on" is "perf on".
  word = string.gsub(word, "%s+", " ")
  -- "debug badge", with a percent or without: the quality badge's size, to
  -- try by eye (CollectTab, CT.TuneBadge). This session only; not in the help.
  local badge = string.match(word, "^debug badge ?(.*)$")
  if badge then
    local collect = ns.CollectTab
    if collect and type(collect.TuneBadge) == "function" then collect.TuneBadge(badge) end
    return
  end
  -- "debug divider": how the bar over the read mail stands; "debug divider
  -- caps" and "debug divider quiet": its words in small capitals or not, to
  -- compare in game (MailboxUI, UI.TryDivider). This session only; not in
  -- the help.
  local divider = string.match(word, "^debug divider ?(.*)$")
  if divider then
    local UI = ns.MailboxUI
    if UI and type(UI.TryDivider) == "function" then UI.TryDivider(divider) end
    return
  end
  -- "debug card <n>": General's summary filled with n sample characters (0
  -- to 25), to see it scroll and fold on an account with few; 0 shows the
  -- real one again (OptionsPanel, Panel.TryCard). This session only; not in
  -- the help.
  local card = string.match(word, "^debug card ?(.*)$")
  if card then
    local panel = ns.OptionsPanel
    if panel and type(panel.TryCard) == "function" then panel.TryCard(card) end
    return
  end
  local handler = COMMANDS[word]
  if handler then
    handler()
  else
    ReportHelp()
  end
end

-- A page under the game's Settings > AddOns: a line saying where Postbox's
-- options are, and a button that opens them. Registered once, through the
-- Settings API's own calls (they cross into the game's code through its
-- SettingsInbound, which is how an addon is meant to add a page), and only
-- where the client offers them. The page is Postbox's own frame, which the
-- game shows inside its window; the button opens the options window over it
-- and touches nothing of the game's.
local settingsPage = nil
local function RegisterSettingsPage()
  if settingsPage then return end
  local S = Settings
  if type(S) ~= "table" or type(S.RegisterCanvasLayoutCategory) ~= "function"
      or type(S.RegisterAddOnCategory) ~= "function" then return end
  local page = CreateFrame("Frame")
  page:Hide()
  local title = page:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", page, "TOPLEFT", 16, -16)
  title:SetText("Postbox")
  local text = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -12)
  text:SetPoint("RIGHT", page, "RIGHT", -16, 0)
  text:SetJustifyH("LEFT")
  text:SetText(ns.L["SETTINGS_PAGE_TEXT"])
  local button = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
  button:SetText(ns.L["SETTINGS_PAGE_OPEN"])
  local label = button:GetFontString()
  local w = label and label:GetStringWidth() or 0
  button:SetSize(math.max(180, math.ceil(w) + 32), 24)
  button:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -12)
  button:SetScript("OnClick", OpenOptions)
  local ok = pcall(function()
    local category = S.RegisterCanvasLayoutCategory(page, "Postbox")
    S.RegisterAddOnCategory(category)
  end)
  if ok then settingsPage = page end
end

-------------------------------------------------------------
-- 7. Event wiring
-------------------------------------------------------------

-- LogLine, not ns.Print: the bus pcalls its handlers, so an error inside one
-- never reaches the game's error handler, and the bug report sees it only
-- because LogLine notes it (section 5).
ns.Events = ns.Core.Events.NewBus(LogLine)

ns.Events.Register("ADDON_LOADED", function(_, loadedAddon)
  if loadedAddon ~= ADDON_NAME then return end

  -- No saved variables at all: a first install, whose profile starts on the
  -- Blizzard style where no host UI is installed (Core/MailboxUI.lua,
  -- UI.DefaultStyle).
  ns.freshInstall = type(PostboxDB) ~= "table"
  -- Which release saved what the client restored (section 4b), read before
  -- the schema below adds 1.50's roots to it.
  local savedBy = SavedByRelease(PostboxDB)

  -- Explicit rather than relying on RegisterCurrentAlt's own call: the schema
  -- has to exist before MailboxUI reads a setting out of it, and that must not
  -- depend on whether the census found a usable name.
  local profile = EnsureDB()
  RegisterCurrentAlt()

  -- Where an alpha of 1.60 remembered the options, Manage Recipients and
  -- the preview window last moved from each opener: they open beside their
  -- opener every time now, and nothing reads it.
  if type(profile) == "table" and profile.placement ~= nil then profile.placement = nil end

  -- 1.50's "Warn about other characters' mail" (mailWarnings) switched the
  -- chat line at login alone: carried over as that line's own switch, so a
  -- player who turned it off keeps it off and keeps the minimap marker,
  -- which Warn about now speaks for too.
  if type(profile) == "table" and profile.mailWarnings ~= nil then
    if profile.mailWarnings == false and profile.warnAtLogin == nil then profile.warnAtLogin = false end
    profile.mailWarnings = nil
  end

  -- The performance record as the player left it (section 5b), before
  -- anything can open a mailbox: the first open after a /reload is one of
  -- the opens it is for.
  if type(ns.SetPerfRecording) == "function" then ns.SetPerfRecording() end

  local UI = ns.MailboxUI
  if UI and type(UI.Initialize) == "function" then
    UI.Initialize()
  end

  -- The steps that run once (section 4b): after Initialize has carried the
  -- old settings over, before the minimap icon or any skin reads them.
  Upgrade(savedBy)
  -- Each settled once, as Upgrade runs its steps: one that fails is
  -- reported, and the rest of the setup below goes on.
  for _, settle in ipairs({ SettleGridDefault, SettleGroupOrder, SettleGridShown, SettleHiddenRecipients,
      SettleAttachHover, SettleHistoryShape, SettleWarnSwitches, SettleGoldLook, SettleArrange, SettleBarButtons,
      SettleRackShown, SettleRackDefault }) do
    local ok, err = pcall(settle, ns.freshInstall, savedBy)
    if not ok then NoteError(err) end
    if not ok and type(geterrorhandler) == "function" then
      local handler = geterrorhandler()
      if type(handler) == "function" then handler(err) end
    end
  end

  -- Whether What's new for a release with news for everyone is still
  -- unread, which puts a dot on the options cogs and the options' footer
  -- (Core/WhatsNew.lua, section 5): after the steps, as a fresh install is
  -- marked read. One read of the saved variables; once read, nothing shows.
  local News = ns.WhatsNew
  if News and type(News.ArmOnce) == "function" then News.ArmOnce() end

  local MinimapIcon = ns.MinimapButton
  if MinimapIcon and type(MinimapIcon.Initialize) == "function" then
    MinimapIcon.Initialize()
  end

  RegisterSettingsPage()
end)

-- Repeated at login because UnitLevel is not dependably populated as early as
-- ADDON_LOADED, and repeated on ding because a level recorded once is wrong
-- from the next ding onwards.
ns.Events.Register("PLAYER_LOGIN", function()
  RegisterCurrentAlt()
end)

ns.Events.Register("PLAYER_LEVEL_UP", function(_, newLevel)
  RegisterCurrentAlt(tonumber(newLevel))
end)
