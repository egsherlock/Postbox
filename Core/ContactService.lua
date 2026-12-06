local _, ns = ...

-------------------------------------------------------------
-- Recipient sources.
--
-- Answers ONE question: who exists that the player might mail. What the player
-- has decided about those people -- hidden, favourite, note, manually added --
-- belongs to Core/Recipients.lua and is composed on top at query time, never
-- duplicated here.
--
-- The shape is a cache with an invalidation policy, not a per-keystroke
-- aggregator. Collecting the sources means a full guild-roster walk, a friends
-- walk and a Battle.net walk; doing that on every character typed into the To:
-- box is a roster walk per keystroke in a 900-member guild. So each source is
-- gathered into its own pre-sorted array, rebuilt only when an event says THAT
-- source changed, and a query becomes a plain substring scan over the arrays.
--
-- Per-source is the load-bearing word. A friend changing zone must not cost a
-- guild-roster walk, and it used to: every source lived in one snapshot that any
-- presence event discarded whole.
--
-- Two requests here are asynchronous (the guild roster and the friends list).
-- Reading them on the line after asking returns the PREVIOUS answer, and on the
-- first call after login there isn't one -- which is why typing a guildmate's
-- name straight after logging in used to produce nothing. The requests are
-- issued from events instead, and the reads are served from whatever the
-- matching update event last delivered. A server request is never issued from a
-- keystroke.
-------------------------------------------------------------

ns.ContactService = ns.ContactService or {}
local CS = ns.ContactService

-- Resolved at call time, never at file scope, so a TOC reorder degrades into a
-- late error instead of a load-time one. Core/CollectTab.lua reaches across the
-- same way and for the same reason.
local function Helpers() return ns.Helpers end

-------------------------------------------------------------
-- Identity
--
-- ONE canonicalisation point for the whole module. Every collector below hands
-- back exactly what its API gave it -- realm suffix included, because for an
-- off-realm character that suffix IS the address -- and everything downstream
-- goes through these two functions instead of comparing raw strings.
--
--   IdentityKey  who this is:      (name, realm), via Recipients.Key. A bare
--                name resolves against the player's own realm, so "Arsol" from
--                the guild roster and "Arsol-Kazzak" from recent allies are one
--                recipient, while "Arsol-Draenor" stays a different one.
--   Address      how to reach them: via Recipients.Address. Bare on the
--                player's own realm, "Name-Realm" everywhere else.
--
-- Comparing raw normalised strings is what put the same character in the picker
-- twice, once with a realm and once without -- and stripping the realm to make
-- them agree is worse than the duplicate, because the stripped form addresses
-- somebody else.
--
-- Both are nil-tolerant and both degrade to a lowercase/trimmed string if
-- Recipients is somehow unavailable, so nothing here can hard-error on a
-- partially loaded addon.
-------------------------------------------------------------

local function IdentityKey(name)
  local R = ns.Recipients
  if type(R) == "table" and type(R.Key) == "function" then
    return (R.Key(name))
  end
  return Helpers().Lower(name)
end

local function Address(name)
  local R = ns.Recipients
  if type(R) == "table" and type(R.Address) == "function" then
    local value = R.Address(name)
    if value ~= "" then return value end
  end
  return Helpers().NormalizeText(name)
end

-- Realm normalisation for the collectors that receive a bare name and a raw
-- realm as two separate fields and have to join them themselves. Delegates to
-- Recipients so there is exactly one definition of the rule in the addon:
-- spaces, hyphens and periods out, apostrophes KEPT ("Twilight's Hammer" ->
-- "Twilight'sHammer"), which is what GetNormalizedRealmName() does and what
-- mail addressing wants. The inline fallback exists only so a partially loaded
-- addon degrades instead of erroring, and is the same expression.
local function NormalizeRealm(realm)
  local R = ns.Recipients
  if type(R) == "table" and type(R.NormalizeRealm) == "function" then
    return R.NormalizeRealm(realm)
  end
  return (tostring(realm or ""):gsub("[%s%-%.]", ""))
end

-- Joins a bare character name to a raw realm field, or returns the name alone
-- when there is no usable realm. A name that already carries a suffix is left
-- alone so we cannot build "Name-Realm-Realm".
--
-- On Forever a name is never joined to a realm: the full name is the whole
-- address, and a realm or ruleset after it is not one.
local function JoinRealm(name, realm)
  if type(name) ~= "string" or name == "" then return nil end
  if name:find("-", 1, true) or Helpers().TwoPartNames() then return name end
  local suffix = NormalizeRealm(realm)
  if suffix == "" then return name end
  return name .. "-" .. suffix
end

-------------------------------------------------------------
-- Collation
--
-- One sort key per name, so that a roster of mixed alphabets lands in a fixed,
-- case-blind order and the compose screen can match what was typed against it
-- without caring how either side was capitalised.
--
-- It lives here, next to the names it describes, rather than in the window that
-- happens to sort them -- for two reasons. It is a property of a NAME, not of a
-- list, so two windows sorting the same roster must not be able to disagree
-- about it. And it is not free: two full passes over the string plus an upper,
-- each allocating. Computed inside a sort comparator, as the contact picker
-- did, a 900-name list is ~9,000 comparisons x 6 allocations -- tens of
-- thousands of transient strings for one click, and again on every favourite
-- toggle, which repopulates in place. Computed once per entry at
-- canonicalisation it is paid once per name per rebuild and then never again.
--
-- The memo is keyed by the string it folds and is a pure function of it, so it
-- is never invalidated for correctness -- it also serves the names that reach
-- no source at all (the player's own stored favourites). It is dropped with the
-- class cache on PLAYER_LEAVING_WORLD only so a session-long list of every name
-- seen does not outlive the character.
--
-- THE FOLD MAPS CHARACTERS, ONE TO ONE. Every letter comes out as exactly one
-- letter -- an accented Latin letter as its base letter, a Cyrillic letter
-- as its capital -- and nothing else in the string moves. Byte lengths are
-- NOT preserved (É is two bytes, E is one) and nothing may assume they are:
-- Core/SendTab.lua's inline completion counts characters on the raw name
-- for that reason. What the one-to-one shape guarantees is the property it
-- does rely on: fold(name) starts with fold(typed) exactly when the first
-- characters of name are, letter for letter, what was typed.
--
-- The fold used to substitute bytes, with byte sets that overlapped, so every
-- Latin-1 accent grouped under A and a Cyrillic letter's continuation byte
-- was eaten by the Latin pass before its own could see it. It was stable, so
-- lists sorted consistently -- into the wrong order.
-------------------------------------------------------------

-- Latin letters carrying a diacritic, filed under the ASCII letter they are
-- meant to sort with. Both cases are listed: Latin-1 has a case fold in the
-- foundation, the Latin Extended letters (Ā, Ć, Ł...) do not, and this table
-- must answer for either spelling.
local ACCENT_GROUPS = {
  { "A", "ÀÁÂÃÄÅàáâãäåĀāĂăĄą" },
  { "C", "ÇçĆćĈĉĊċČč" },
  { "E", "ÈÉÊËèéêëĒēĔĕĖėĘęĚě" },
  { "I", "ÌÍÎÏìíîïĨĩĪīĬĭĮįİı" },
  { "N", "ÑñŃńŅņŇň" },
  { "O", "ÒÓÔÕÖØòóôõöøŌōŎŏŐő" },
  { "U", "ÙÚÛÜùúûüŨũŪūŬŭŮůŰűŲų" },
  { "Y", "ÝŸýÿŶŷ" },
}

-- character -> the letter it folds to, flattened once at load. Every letter
-- above is a two-byte sequence (lead C3, C4 or C5), so the walk is in twos;
-- a slice that is not a lead byte followed by a continuation byte means the
-- source line is malformed, and is skipped rather than allowed to map a
-- fragment onto a letter.
local ACCENT_BASE = {}
for _, group in ipairs(ACCENT_GROUPS) do
  local letter, sources = group[1], group[2]
  local offset = 1
  while offset < #sources do
    local lead, trail = sources:byte(offset, offset + 1)
    if lead >= 0xC0 and lead < 0xE0 and trail and trail >= 0x80 and trail < 0xC0 then
      ACCENT_BASE[sources:sub(offset, offset + 1)] = letter
      offset = offset + 2
    else
      offset = offset + 1
    end
  end
end

local foldCache = {}
local foldCacheCount = 0

-- The memo is fed by every name in every list AND by every prefix the player
-- types on the way to a name ("s", "sh", "sha", ...). Names are bounded by
-- the roster; the prefixes are bounded only by the session. Well above any
-- real roster, and when it is reached the whole memo is dropped rather than
-- pruned -- a rebuild is one pass over names that are about to be folded
-- anyway, and a session that reaches this has typed a very great deal.
local FOLD_CACHE_MAX = 4096

-- Public: the compose screen sorts and filters on this, calling it with the
-- address strings out of the results arrays; the memo is what makes that one
-- table lookup per name rather than a rescan per comparison.
function CS.Fold(text)
  local input = (type(text) == "string") and text or tostring(text or "")
  local cached = foldCache[input]
  if cached then return cached end
  if foldCacheCount >= FOLD_CACHE_MAX then
    foldCache = {}
    foldCacheCount = 0
  end
  foldCacheCount = foldCacheCount + 1

  -- Case first, through the foundation's byte-exact tables (never
  -- string.upper -- see Lib/Util.lua for why), then the diacritics off the
  -- Latin letters. The second pass touches only the three lead bytes the
  -- table can answer for, so a Cyrillic or ASCII name pays for no
  -- substitution at all. A letter the table does not know is left exactly as
  -- it was, which is what a nil lookup means to gsub.
  local folded = Helpers().Upper(input)
  folded = folded:gsub("[\195-\197][\128-\191]", ACCENT_BASE)
  -- Forever writes "Abla-Stone" and "Abla Stone" for one name, so the two
  -- separators fold alike, one character for one: typing either completes.
  if Helpers().TwoPartNames() then folded = folded:gsub("%-", " ") end

  foldCache[input] = folded
  return folded
end

-------------------------------------------------------------
-- Class colours
--
-- Cache: recipient key (see IdentityKey) -> class token ("WARRIOR").
--
-- Keyed on (name, realm), not on the short name: two characters called Arsol on
-- two realms are two people, and a short-name cache hands the second one
-- whichever class happened to be cached first.
-------------------------------------------------------------

local classCache = {}

-- What a name's class is known by moved: a class learned or changed here, the
-- cache dropped, or the census of the player's own characters written
-- (CS.ClassesChanged). CS.ClassOf's answers are kept against it. `censusGen`
-- is the census's part alone, which is all the own-character index reads.
local classGen, censusGen = 1, 1

-- Reverse map: lowercase localized class name -> class token.
--
-- Built from BOTH gendered tables. frFR, deDE, ruRU and esES return the female
-- form for a female character, and a map built only from the male forms never
-- resolves those -- so every female character in those locales silently lost
-- her class colour. Where the two tables agree the second pass writes the same
-- token, so absorbing both is safe.
local localisedClassMap

local function GetLocalizedClassMap()
  if localisedClassMap then return localisedClassMap end

  -- Filled and only then published, so a table that threw half way through
  -- building cannot be handed out as though it were complete.
  local map = {}
  local function Absorb(names)
    if type(names) ~= "table" then return end
    for token, localName in pairs(names) do
      if type(token) == "string" and type(localName) == "string" and localName ~= "" then
        map[string.lower(localName)] = token
      end
    end
  end

  Absorb(LOCALIZED_CLASS_NAMES_MALE)
  Absorb(LOCALIZED_CLASS_NAMES_FEMALE)

  localisedClassMap = map
  return map
end

local function CacheClass(name, classToken)
  if type(name) ~= "string" or name == "" then return end
  if type(classToken) ~= "string" or classToken == "" then return end
  local key = IdentityKey(name)
  -- A rebuild writes back the class every entry already has; only a change
  -- moves the generation.
  if key ~= "" and classCache[key] ~= classToken then
    classCache[key] = classToken
    classGen = classGen + 1
  end
end

-- Resolves a source row's class to a token: the file-name field when the source
-- has one, otherwise the localized display name through the reverse map.
local function ClassTokenOf(classFile, className)
  if type(classFile) == "string" and classFile ~= "" then return classFile end
  if type(className) == "string" and className ~= "" then
    return GetLocalizedClassMap()[string.lower(className)]
  end
  return nil
end

-------------------------------------------------------------
-- Sources
--
-- Each collector appends raw names -- exactly as its API returned them -- to
-- `out`, and caches any class it learns on the way. The guild, friends and
-- Battle.net collectors also take no `out` at all: then they only learn the
-- classes (CS.LearnClasses, for the mail lists' senders). Canonicalisation happens in
-- one place afterwards; a collector that "helpfully" tidied a name would be a
-- second identity rule.
--
-- A defensive ceiling per source keeps a pathological roster from turning the
-- snapshot into an unbounded table. It is far above any real guild.
-------------------------------------------------------------

local MAX_SOURCE_ENTRIES = 2000

-- Guild -----------------------------------------------------

-- Both the roster request and the friends request are throttled by the server;
-- asking more often than this achieves nothing and the interval is generous
-- enough that a mailbox visit per minute never hits it.
local REQUEST_INTERVAL = 10
local guildRequestedAt, friendsRequestedAt = 0, 0

local function Now()
  if type(GetTime) ~= "function" then return 0 end
  local ok, value = pcall(GetTime)
  if ok and type(value) == "number" then return value end
  return 0
end

local function RequestGuildRoster()
  if type(IsInGuild) ~= "function" or not IsInGuild() then return end
  local now = Now()
  if now > 0 and (now - guildRequestedAt) < REQUEST_INTERVAL then return end
  guildRequestedAt = now

  -- The unnamespaced GuildRoster() is deprecated; C_GuildInfo.GuildRoster is
  -- the current call. The old global stays as a fallback for older clients only.
  if type(C_GuildInfo) == "table" and type(C_GuildInfo.GuildRoster) == "function" then
    C_GuildInfo.GuildRoster()
  elseif type(GuildRoster) == "function" then
    GuildRoster()
  end
end

-- GetGuildRosterInfo's name is ALWAYS "Name-Realm", including for same-realm
-- members, and cross-realm guilds have been live since 11.0 -- so the suffix can
-- name a genuinely off-realm character. It is passed through whole: stripping it
-- produces a bare name that duplicates a same-realm entry in the picker and,
-- worse, addresses a different character or none at all.
-- How many rows the last guild walk actually saw, BEFORE the current character
-- is filtered out of them. It answers one question and only one: has the roster
-- request come back yet? An empty guild source is ambiguous on its own -- a
-- roster still in flight and a guild whose only member is you both produce
-- zero entries -- and "is this favourite gone for good" is decided on that
-- distinction. See CS.SourcesReady.
local guildRosterSeen = 0

local function CollectGuild(out)
  guildRosterSeen = 0
  if type(GetNumGuildMembers) ~= "function" or type(GetGuildRosterInfo) ~= "function" then return end
  -- Extra parentheses truncate to one value. GetNumGuildMembers returns total,
  -- online and online-plus-mobile; without them the online count lands in
  -- tonumber's *base* argument, which must be 2-36, and throws for most guilds.
  local total = tonumber((GetNumGuildMembers())) or 0
  if total > MAX_SOURCE_ENTRIES then total = MAX_SOURCE_ENTRIES end
  for i = 1, total do
    local fullName, _, _, _, _, _, _, _, _, _, classFileName = GetGuildRosterInfo(i)
    if type(fullName) == "string" and fullName ~= "" then
      guildRosterSeen = guildRosterSeen + 1
      if out then out[#out + 1] = fullName end
      CacheClass(fullName, classFileName)
    end
  end
end

-- Friends ---------------------------------------------------

local function RequestFriendList()
  if type(C_FriendList) ~= "table" or type(C_FriendList.ShowFriends) ~= "function" then return end
  local now = Now()
  if now > 0 and (now - friendsRequestedAt) < REQUEST_INTERVAL then return end
  friendsRequestedAt = now
  C_FriendList.ShowFriends()
end

-- info.name carries "-Realm" for a cross-realm friend and is bare otherwise,
-- which is exactly the distinction we need; it is passed through untouched.
--
-- There is deliberately no fallback to info.notes. A note is free text ("main is
-- Bob", "AH guy") and offering it as a mail recipient is offering garbage.
-- The character-friend half of the friends source, counted for the same reason
-- guildRosterSeen is (see above). Battle.net is deliberately NOT counted here:
-- a player can have Battle.net friends and no mailable WoW character among
-- them, so an empty Battle.net walk is a legitimate answer rather than a
-- pending one.
local friendListSeen = 0

local function CollectFriends(out)
  friendListSeen = 0
  if type(C_FriendList) ~= "table" then return end
  if type(C_FriendList.GetNumFriends) ~= "function" then return end
  if type(C_FriendList.GetFriendInfoByIndex) ~= "function" then return end

  local total = tonumber((C_FriendList.GetNumFriends())) or 0
  if total > MAX_SOURCE_ENTRIES then total = MAX_SOURCE_ENTRIES end
  for i = 1, total do
    local info = C_FriendList.GetFriendInfoByIndex(i)
    local name = type(info) == "table" and info.name or nil
    if type(name) == "string" and name ~= "" then
      friendListSeen = friendListSeen + 1
      if out then out[#out + 1] = name end
      CacheClass(name, ClassTokenOf(info.classFile, info.className))
    end
  end
end

-- Battle.net ------------------------------------------------

-- BNGetFriendInfo was REMOVED in 8.2.5 and exists nowhere in retail's shipped
-- Lua, so gating the collector on it -- as this once did -- meant Battle.net
-- friends were never collected on any modern client, even though the C_BattleNet
-- call nested inside the guard would have worked perfectly. The gate is the
-- modern pair and nothing else.
--
-- What is filtered out, and what deliberately is not:
--
--   FILTERED  a game account that is not WoW, or not this WoW, or not in this
--             region, or with no realm (no character in a world). None of
--             those can receive a letter under any conditions. "This WoW" is
--             Blizzard's own test (FriendsFrame): the friend's wowProjectID
--             against WOW_PROJECT_ID, which is 1 on retail and 18
--             (WOW_PROJECT_CAMELOT) on World of Warcraft: Forever, so a
--             retail friend is never offered on Forever, nor a Forever friend
--             on retail. The realm test is CanCooperateWithGameAccount's
--             (realmID > 0); a friend without one has no realm to address.
--   NOT       realm and faction. Mail crosses both for the player's own
--             characters, cross-faction mail to a Battle.net friend on a
--             connected realm is widely reported to work, and the connected
--             group cannot be determined without an API this addon has already
--             decided not to build addresses on. Offering a name that might
--             bounce is a smaller error than hiding one that would have worked;
--             the address carries its realm suffix either way, so the game gives
--             the player its own reason if it refuses.
local function IsMailableGameAccount(game)
  if type(game) ~= "table" then return false end

  if type(game.clientProgram) == "string" and type(BNET_CLIENT_WOW) == "string"
     and game.clientProgram ~= BNET_CLIENT_WOW then
    return false
  end
  if game.wowProjectID ~= nil and type(WOW_PROJECT_ID) == "number"
     and game.wowProjectID ~= WOW_PROJECT_ID then
    return false
  end
  if game.isInCurrentRegion == false then return false end
  if game.realmID ~= nil and (tonumber(game.realmID) or 0) <= 0 then return false end
  return true
end

local function CollectBattleNet(out)
  if type(BNGetNumFriends) ~= "function" then return end
  if type(C_BattleNet) ~= "table" or type(C_BattleNet.GetFriendAccountInfo) ~= "function" then return end

  local numGameAccounts = C_BattleNet.GetFriendNumGameAccounts
  local gameAccountInfo = C_BattleNet.GetFriendGameAccountInfo

  local function push(game)
    if not IsMailableGameAccount(game) then return end
    -- gameAccountInfo.characterName is ALWAYS bare -- the realm lives in its own
    -- field, and realmName is the DISPLAY realm ("Wyrmrest Accord"), so joining
    -- it raw produces "Name-Wyrmrest Accord": a space, and not a valid mail
    -- address. It goes through the shared realm normaliser like every other
    -- realm in the addon.
    local name = JoinRealm(game.characterName, game.realmName)
    if type(name) ~= "string" or name == "" then return end
    if out then out[#out + 1] = name end
    CacheClass(name, ClassTokenOf(game.classFile, game.className))
  end

  local total = tonumber((BNGetNumFriends())) or 0
  for i = 1, total do
    local enumerated = false
    -- The primary gameAccountInfo is only ONE of a friend's characters. A friend
    -- logged in on a character you cannot mail, who also has one you can, would
    -- be missed entirely by reading the primary alone.
    if type(numGameAccounts) == "function" and type(gameAccountInfo) == "function" then
      local count = tonumber((numGameAccounts(i))) or 0
      for j = 1, count do
        push(gameAccountInfo(i, j))
        enumerated = true
      end
    end
    if not enumerated then
      local accountInfo = C_BattleNet.GetFriendAccountInfo(i)
      if type(accountInfo) == "table" then push(accountInfo.gameAccountInfo) end
    end
  end
end

-- Recent allies ---------------------------------------------

-- One RecentAllyData row -> a mailable name, or nil.
--
-- The character fields are NESTED under entry.characterData ({ name, fullName,
-- realmName }, per Blizzard's own generated documentation). Reading them from
-- the top level -- as this collector once did -- matched nothing whatsoever, so
-- the recent-allies bucket was silently empty rather than merely incomplete.
--
-- fullName is the pre-joined "Name-Realm" and is what we want. name plus
-- realmName is the fallback for a row that omits it, and the top-level reads are
-- kept last because C_RecentAllies is young enough that its shape is worth
-- tolerating rather than asserting.
local function RecentAllyName(entry)
  if type(entry) ~= "table" then return nil end
  local data = type(entry.characterData) == "table" and entry.characterData or entry

  local full = data.fullName or data.fullCharacterName
    or entry.fullCharacterName or entry.fullName
  if type(full) == "string" and full ~= "" then return full end

  local short = data.name or data.characterName or entry.characterName or entry.name
  if type(short) ~= "string" or short == "" then return nil end
  return JoinRealm(short, data.realmName or entry.realmName)
end

-- When each person was last grouped with, for the Send tab's All view, which
-- lists the most recent first (CS.GroupedWhen). C_RecentAllies hands its
-- rows back presorted by pin, online state, most recent interaction and then
-- name (Blizzard_RecentAlliesTemplates), so the order alone does not say it:
-- each row's newest interaction time does. `raw` is by the name as collected,
-- `at` by address once RebuildSource has resolved it; both kept and reused.
CS.GROUPED_WHEN = { raw = {}, at = {} }

-- One RecentAllyData row -> its newest interaction's time, or nil.
function CS.GROUPED_WHEN.Newest(entry)
  local data = type(entry) == "table" and entry.interactionData
  local list = type(data) == "table" and data.interactions
  if type(list) ~= "table" then return nil end
  local newest = nil
  for i = 1, #list do
    local t = type(list[i]) == "table" and list[i].timestamp or nil
    if type(t) == "number" and not (issecretvalue and issecretvalue(t))
       and (not newest or t > newest) then
      newest = t
    end
  end
  return newest
end

local function CollectRecentAllies(out)
  local when = CS.GROUPED_WHEN.raw
  for name in pairs(when) do when[name] = nil end
  local Query = type(C_RecentAllies) == "table" and C_RecentAllies.GetRecentAllies
  if type(Query) ~= "function" then return end

  -- C_RecentAllies is flagged RequiresRecentAllies, so it can fail as a
  -- precondition rather than returning an empty list; the pcall is load-bearing
  -- and is not standing in for argument validation.
  local ok, allies = pcall(Query)
  if not ok or type(allies) ~= "table" then return end

  for i = 1, #allies do
    local name = RecentAllyName(allies[i])
    if type(name) == "string" and name ~= "" then
      out[#out + 1] = name
      when[name] = CS.GROUPED_WHEN.Newest(allies[i])
    end
  end
end

-- A recently grouped person's address -> when they were last grouped with
-- (the newest interaction's time), or nil where the client gave none.
function CS.GroupedWhen(address)
  return CS.GROUPED_WHEN.at[address]
end

-- Blizzard autocomplete -------------------------------------
--
-- C_AutoComplete.GetAutoCompleteResults is the current API. The unnamespaced
-- GetAutoCompleteResults was deprecated in 12.0.5 and now survives only inside
-- Blizzard_DeprecatedAutoComplete, which begins
--
--     if not GetCVarBool("loadDeprecationFallbacks") then return; end
--
-- and defines the AUTOCOMPLETE_FLAG_* / AUTO_COMPLETE_* globals after that line.
-- A player who turns that CVar off therefore has nil for all of them, and these
-- collectors -- the account-alt one in particular -- silently produced nothing at
-- all. The namespaced call is tried first and the global is only a fallback for
-- clients that predate it; the two take identical arguments, because the
-- deprecated one is a direct wrapper over the other.
--
-- Returns array of { name, priority, bnetID } tables. entry.name is the client's
-- own mail-addressing form and already carries a realm suffix wherever one is
-- needed, so it is passed through verbatim; Address normalises the realm half
-- afterwards, which covers the documented cases where the client hands back a
-- realm that still has a space in it.
--
-- The flag values are bit positions in a mask the server understands, not
-- indices, so hardcoding them is safe -- but Enum.AutoCompleteEntryFlag is the
-- source of truth when it exists, and the literal is only the fallback for a
-- client old enough to lack the enum.

local function EntryFlag(field, fallback)
  local enum = type(Enum) == "table" and Enum.AutoCompleteEntryFlag or nil
  local value = type(enum) == "table" and enum[field] or nil
  if type(value) == "number" then return value end
  return fallback
end

-- A mask, not an enum member: Blizzard does not define it on the enum.
-- Every ask names one kind (an include mask of a single flag, as Blizzard's
-- own lists ask for Online or InGuild alone, AutoComplete.lua), never all
-- of them: a name only reaches the To: box from a kind a switch names.
local AUTOCOMPLETE_FLAG_NONE = 0x00000000
local AUTOCOMPLETE_FLAG_ACCOUNT_CHARACTER = EntryFlag("AccountCharacter", 0x00000080)
local AUTOCOMPLETE_FLAG_INTERACTED_WITH = EntryFlag("InteractedWith", 0x00000010)
local AUTOCOMPLETE_FLAG_IN_AOI = EntryFlag("InAOI", 0x00000040)

-- Returns the raw result array, or nil when neither API is present. A missing
-- legacy global is a quiet "no suggestions", never an error.
local function AutoCompleteResults(query, numResults, cursorPosition, includeFlags)
  if type(query) ~= "string" then return nil end
  if type(numResults) ~= "number" or type(cursorPosition) ~= "number" then return nil end

  local fn = type(C_AutoComplete) == "table" and C_AutoComplete.GetAutoCompleteResults or nil
  if type(fn) ~= "function" then fn = GetAutoCompleteResults end
  if type(fn) ~= "function" then return nil end

  -- pcall as a deliberate compatibility shim, not as argument validation: the
  -- arguments are checked above, but this call has changed namespace once
  -- already and a future signature change must not take the To: box with it.
  local ok, results = pcall(fn, query, numResults, cursorPosition, true, includeFlags, AUTOCOMPLETE_FLAG_NONE)
  if not ok or type(results) ~= "table" then return nil end
  return results
end

-- A result row is documented as a table carrying `name`, but the deprecated
-- global wrapper has been seen handing back bare strings, so both shapes are
-- read and anything else is skipped rather than trusted.
local function AutoCompleteName(entry)
  if type(entry) == "table" then return entry.name end
  if type(entry) == "string" then return entry end
  return nil
end

local function PushAutoCompleteNames(out, results)
  if type(results) ~= "table" then return end
  for i = 1, #results do
    local name = AutoCompleteName(results[i])
    if type(name) == "string" and name ~= "" then out[#out + 1] = name end
  end
end

-- The player's own characters across every realm the account has them on. This
-- is the only source for a cross-realm warband alt, so the realm suffix is more
-- load-bearing here than anywhere else -- a stripped suffix turns every off-realm
-- alt into a bare name that addresses the player's own realm instead.
--
-- Enumerating the whole cache means asking with no search text, which is not a
-- documented idiom in either direction. "" is tried first and a single space is
-- the fallback, so a client that treats one of them as "match nothing" still
-- yields the list rather than silently emptying the Alts section.
local function CollectAccountAlts(out)
  local results = AutoCompleteResults("", 200, 0, AUTOCOMPLETE_FLAG_ACCOUNT_CHARACTER)
  if not results or #results == 0 then
    results = AutoCompleteResults(" ", 200, 1, AUTOCOMPLETE_FLAG_ACCOUNT_CHARACTER)
  end
  PushAutoCompleteNames(out, results)
end

-- Names the client itself would complete for what the player has typed. Used
-- only for a non-empty query -- which is the documented use of this API -- and
-- only as the last resort for names no specific source claimed. Two kinds,
-- each its own switch and its own ask: the players the game says you
-- interacted with (whispers; `whispered`, Offer players you whispered), then
-- those in your area right now (`near`, Offer players near you). Its other
-- kinds (Online, RecentPlayer) are never asked for: nothing says what they
-- hold, so no switch could name them.
local function CollectQueryAutoComplete(text, out, whispered, near)
  if type(text) ~= "string" or text == "" then return end
  if whispered then
    PushAutoCompleteNames(out, AutoCompleteResults(text, 50, #text, AUTOCOMPLETE_FLAG_INTERACTED_WITH))
  end
  if near then
    PushAutoCompleteNames(out, AutoCompleteResults(text, 20, #text, AUTOCOMPLETE_FLAG_IN_AOI))
  end
end

-- Saved alts ------------------------------------------------

-- Characters the player has logged into with Postbox installed. PostboxDB.alts
-- is keyed by the RAW GetRealmName(), spaces and all, and holds bare names, so
-- the two halves are rejoined through the shared normaliser rather than emitting
-- a bare name and leaving the reader to assume a realm.
local function CollectSavedAlts(out)
  if type(PostboxDB) ~= "table" or type(PostboxDB.alts) ~= "table" then return end
  -- On Forever, the ruleset's: mail cannot reach the others.
  local realm = Helpers().PlayerRealm()
  if type(realm) ~= "string" or realm == "" then return end

  local alts = PostboxDB.alts[realm]
  if type(alts) ~= "table" then return end

  local altClasses = type(PostboxDB.altClasses) == "table" and PostboxDB.altClasses[realm] or nil
  for _, name in ipairs(alts) do
    if type(name) == "string" and name ~= "" then
      local full = JoinRealm(name, realm) or name
      out[#out + 1] = full
      -- altClasses is indexed by the stored (bare) name; the cache is keyed by
      -- identity, so the two are looked up separately.
      if altClasses then CacheClass(full, altClasses[name]) end
    end
  end
end

-------------------------------------------------------------
-- The sources
--
-- FIVE INDEPENDENT MEMBERSHIPS, not five slices of one list.
--
-- This used to be one snapshot with cross-bucket first-wins dedup, scanned
-- recent -> friends -> guild -> recent-allies -> alts. The consequence was that
-- the browsable categories did not mean what their labels said: a guildmate you
-- had mailed was claimed by `recent` and never appeared under Guild, so the
-- Guild tile listed "the guildmates I have never written to" -- which is
-- precisely the wrong half of your guild.
--
-- A name now belongs to EVERY source that produced it. Someone who is in your
-- guild, on your friends list and in your mail history is in all three lists,
-- and each list is complete on its own terms. Browsing selects by membership;
-- the flat type-ahead does its own dedup across the lists it concatenates, which
-- is where a single answer per person is actually wanted.
--
-- Each source is collected, canonicalised and (where it has no order of its
-- own) sorted independently, so one source can be rebuilt without touching the
-- others -- see the invalidation policy below.
-------------------------------------------------------------

local function SortEntries(list)
  table.sort(list, function(a, b)
    -- Case-insensitive, so "arthas" and "Arthas" do not sort into two groups.
    -- Byte order within a case-folded tie keeps the sort total and stable.
    if a.lower == b.lower then return a.address < b.address end
    return a.lower < b.lower
  end)
end

-- Each entry is saved with its realm (CS.SaveRecipient) and becomes an address
-- in Resolve like every other source's, bare only on its own realm. A bare
-- name an earlier build saved is qualified first (Recipients.QualifyHistory).
local function CollectRecent(out)
  local R = ns.Recipients
  if type(R) == "table" and type(R.QualifyHistory) == "function" then R.QualifyHistory() end
  local db = ns.EnsureDB()
  local history = type(db) == "table" and db.recipientHistory or nil
  if type(history) ~= "table" then return end
  for i = 1, #history do out[#out + 1] = history[i] end
end

local function CollectAlts(out)
  CollectSavedAlts(out)
  CollectAccountAlts(out)
end

-- Battle.net friends are FRIENDS. They used to be filed with the recent allies,
-- under a heading with a faction word in it, two buttons away from a Friends
-- tile that did not contain them.
local function CollectAllFriends(out)
  CollectFriends(out)
  CollectBattleNet(out)
end

-- `ordered` marks a source that arrives in a meaningful order of its own and
-- must NOT be alphabetised. Mail history is the only one: it is most-recent
-- first, that order is the entire reason the Recent category exists, and
-- sorting it was what put the person you wrote to ten minutes ago thirtieth.
local SOURCES = {
  { id = "recent",  collect = CollectRecent,      ordered = true },
  { id = "alts",    collect = CollectAlts },
  { id = "friends", collect = CollectAllFriends },
  { id = "guild",   collect = CollectGuild },
  -- C_RecentAllies: people the player recently grouped with. A source in its
  -- own right, named for what it is rather than for a faction.
  { id = "grouped", collect = CollectRecentAllies, when = CS.GROUPED_WHEN },
}

local sources = {}
for i = 1, #SOURCES do
  sources[SOURCES[i].id] = {
    list = {}, seen = {}, built = false, dirty = true, force = true, at = 0,
  }
end

-- Every key any source holds. One flat set, so "does any live source know this
-- name" stays a single lookup for the callers that ask it per entry.
local unionKeys = {}
local unionDirty = true

-- The player's own identity key. Mail to self is rejected by the server, so the
-- current character is dropped from every source. This is an identity question,
-- not a string one: UnitName is bare and most sources are not, so they only
-- agree once both are keys -- and a same-named character on ANOTHER realm is a
-- perfectly valid recipient that a bare-string comparison would wrongly exclude.
local me = nil

-- An apostrophe realm is the one place a recipient's saved curation state can
-- still be filed under a superseded key -- Postbox used to strip apostrophes out
-- of the realm half, so "Zug-Kel'Thuzad" was stored as "zug-kelthuzad".
-- Recipients re-files such a row the moment anything looks it up by name, and
-- R.Get is that lookup. Done once per rebuild rather than once per collected
-- name per keystroke.
local probeLegacy = false

-- Reduces one collected name to the only two forms anything downstream may see:
-- its identity key, and its address.
local function Resolve(name, h)
  if type(name) ~= "string" then return nil end
  local clean = h.NormalizeText(name)
  if clean == "" then return nil end
  local key = IdentityKey(clean)
  if key == "" or key == me then return nil end
  if probeLegacy then
    local R = ns.Recipients
    if key:find("'", 1, true) and type(R) == "table" then R.Get(key) end
  end
  return key, Address(clean)
end

-------------------------------------------------------------
-- Invalidation policy
--
-- "Dirty" and "rebuilt" are two different things, and conflating them is what
-- made the per-keystroke cache almost always cold.
--
-- BN_FRIEND_INFO_CHANGED fires whenever any Battle.net friend changes zone,
-- status or character, and GUILD_ROSTER_UPDATE ticks constantly in a populated
-- guild. Both used to discard the WHOLE snapshot, so in a city or a raid the
-- next query paid a full guild-roster walk, a friends walk, a Battle.net walk
-- and five sorts -- potentially once per debounced keystroke.
--
-- Now an event dirties only the source it can possibly have changed, the
-- rebuild happens lazily on the next query, and every other source keeps its
-- built, sorted array. A presence tick therefore costs a guild player nothing
-- at all.
--
-- Dirty is also COALESCED: a source that has already been built waits this long
-- before it is re-collected, so a burst of roster updates is one rebuild rather
-- than one per event. A source that has never been built, and any source
-- dirtied by a MEMBERSHIP event (joining a guild, zoning in, sending a mail),
-- rebuilds on the next query with no delay -- so a genuinely new guildmate or
-- friend is never more than this far behind, and usually not behind at all.
-------------------------------------------------------------

local SOURCE_COALESCE = 3

local function MarkDirty(id, force)
  local state = sources[id]
  if not state then return end
  state.dirty = true
  if force then state.force = true end
end

local function MarkAllDirty()
  for i = 1, #SOURCES do
    local state = sources[SOURCES[i].id]
    state.dirty, state.force = true, true
  end
  -- The character can be different on the other side of a loading screen.
  me = nil
end

-- The module's public reset: everything dirty, everything forced. Nothing in
-- the addon calls it in normal play -- the UI's "list still arriving" case
-- goes through CS.RefreshPending, which is targeted and throttled -- but it
-- is the documented big hammer and stays public.
CS.Invalidate = MarkAllDirty

-- One scratch array for every collector, reused across rebuilds.
local rawScratch = {}

local function RebuildSource(def, state, now, h)
  local raw = rawScratch
  for i = #raw, 1, -1 do raw[i] = nil end
  def.collect(raw)

  local seen = state.seen
  for key in pairs(seen) do seen[key] = nil end

  -- Entry tables are reused in place. A steady-state rebuild of a 900-member
  -- guild therefore allocates nothing but the two strings Resolve returns.
  --
  -- `lower` is the match key (substring scans, case-insensitive ordering);
  -- `fold` is the DISPLAY sort key (see Collation, above). Both are computed
  -- here, once per entry, because both used to be computed inside a loop that
  -- ran per comparison or per keystroke.
  -- A source that keeps a time per name (`when`: grouped) keeps it by address.
  local when = def.when
  if when then
    for address in pairs(when.at) do when.at[address] = nil end
  end

  local list, n = state.list, 0
  for i = 1, #raw do
    if n >= MAX_SOURCE_ENTRIES then break end
    local key, address = Resolve(raw[i], h)
    if key and not seen[key] then
      seen[key] = true
      if when then when.at[address] = when.raw[raw[i]] end
      n = n + 1
      local entry = list[n]
      if entry then
        entry.key, entry.address = key, address
        entry.lower = h.Lower(address)
      else
        list[n] = { key = key, address = address, lower = h.Lower(address) }
      end
    end
  end
  for i = #list, n + 1, -1 do list[i] = nil end

  if not def.ordered then SortEntries(list) end

  state.built, state.dirty, state.force, state.at = true, false, false, now
end

local function EnsureSources()
  local h = Helpers()

  if me == nil or me == "" then
    me = IdentityKey(h.PlayerName())
  end

  local R = ns.Recipients
  probeLegacy = (type(R) == "table" and type(R.Get) == "function"
    and type(R.HasState) == "function" and R.HasState()) and true or false

  local now = Now()
  for i = 1, #SOURCES do
    local def = SOURCES[i]
    local state = sources[def.id]
    if state.dirty and (state.force or not state.built
                        or now <= 0 or (now - state.at) >= SOURCE_COALESCE) then
      RebuildSource(def, state, now, h)
      unionDirty = true
    end
  end

  if unionDirty then
    for key in pairs(unionKeys) do unionKeys[key] = nil end
    for i = 1, #SOURCES do
      local list = sources[SOURCES[i].id].list
      for j = 1, #list do unionKeys[list[j].key] = true end
    end
    unionDirty = false
  end
end

-------------------------------------------------------------
-- Readiness
--
-- Whether every source that COULD hold a given name has answered. The curation
-- window uses this to decide when "this favourite is in no current list" may be
-- said out loud, and the answer has to be per-source: it used to be "all five
-- lists are non-empty", which is false forever for anyone with no guild, no
-- friends, or no mail history -- i.e. for most players -- so the one sentence
-- that tells you a favourite no longer exists was effectively dead UI.
--
-- Only the two asynchronous sources can be empty because a request has not come
-- back yet. Alts, mail history and recent allies are read synchronously and an
-- empty one is a fact, not a wait.
--
-- The counts are the RAW rows the walk saw, before the current character is
-- filtered out: a guild whose only member is you produces zero entries and one
-- raw row, and that is a loaded roster, not a pending one.
--
-- Ask per source. The two waits are independent -- a 900-member roster in flight
-- says nothing whatever about the friends list -- so ANDing them meant a player
-- clicking Friends on an empty friends list was told to wait for a list that had
-- already arrived, and was told it until the roster landed. The no-argument form
-- is still the AND, because "may I say this favourite is in no current list"
-- genuinely does need every source to have answered.
-------------------------------------------------------------

-- Whether `key` (a Recipients key) is the character being played: the test
-- every source applies, for the Send tab's favorite count.
function CS.IsMe(key)
  if me == nil or me == "" then me = IdentityKey(Helpers().PlayerName()) end
  return key == me
end

local function GuildReady()
  if type(IsInGuild) == "function" and IsInGuild() and guildRosterSeen == 0 then
    return false
  end
  return true
end

local function FriendsReady()
  if type(C_FriendList) == "table" and type(C_FriendList.GetNumFriends) == "function" then
    local total = tonumber((C_FriendList.GetNumFriends())) or 0
    if total > 0 and friendListSeen == 0 then return false end
  end
  return true
end

function CS.SourcesReady(id)
  EnsureSources()

  if id == "guild" then return GuildReady() end
  if id == "friends" then return FriendsReady() end
  -- Every other source is read synchronously, so it has answered by definition.
  if id ~= nil then return true end

  return GuildReady() and FriendsReady()
end

-------------------------------------------------------------
-- Why a source is empty
--
-- Both recipient windows draw an empty list, and both used to draw the same
-- sentence for every category: "Nothing in this list yet." That is technically
-- true and useless in the two cases players actually meet -- not being in a
-- guild, and clicking Guild inside the roster round trip on a cold login.
--
-- The reason is decided HERE, and returned as a LOCALE KEY, because this module
-- is the only one that knows whether a request is still in flight. Putting the
-- decision in the UI would mean two windows guessing at it separately and
-- disagreeing. Returning a key rather than a sentence keeps every string in
-- Core/Locales.lua, which is the rule this file would otherwise be breaking.
--
-- nil means "no better answer than the generic line" -- an empty guild list on
-- a loaded roster (a guild whose only member is you) and the recently-grouped
-- list are both legitimately just empty.
-------------------------------------------------------------

function CS.EmptyReason(id)
  if id == "guild" then
    if type(IsInGuild) ~= "function" or not IsInGuild() then
      return "CONTACT_EMPTY_GUILD"
    end
    if not CS.SourcesReady("guild") then return "CONTACT_EMPTY_LOADING" end
    return nil
  end

  if id == "friends" then
    if not CS.SourcesReady("friends") then return "CONTACT_EMPTY_LOADING" end
    return "CONTACT_EMPTY_FRIENDS"
  end

  if id == "alts" then return "CONTACT_EMPTY_ALTS" end
  if id == "recent" then return "CONTACT_EMPTY_RECENT" end
  return nil
end

-------------------------------------------------------------
-- Requests
--
-- The requests live on events, never on a keystroke. A guild roster request is
-- a server round trip; issuing one per character typed is what made a large
-- guild feel like a stutter.
-------------------------------------------------------------

local function RequestSources()
  RequestGuildRoster()
  RequestFriendList()
end

-- The UI's hook for the "first answer still in flight" window: an open picker
-- wants to fill in when the roster lands, but forcing every source dirty on
-- each roster tick would be a full five-source rebuild per event -- the exact
-- per-keystroke cost the invalidation policy above exists to prevent. This
-- dirties ONLY the sources that have not answered yet, no more often than the
-- coalescing window, and re-issues the (already throttled) requests -- which is
-- what lets a session whose first request was lost ever leave this state.
local pendingRefreshedAt = 0
function CS.RefreshPending()
  EnsureSources()
  local now = Now()
  if now > 0 and (now - pendingRefreshedAt) < SOURCE_COALESCE then return end
  pendingRefreshedAt = now
  if not GuildReady() then MarkDirty("guild", true) end
  if not FriendsReady() then MarkDirty("friends", true) end
  RequestSources()
end

-- A mailbox visit's one refresh, asked for by the Send tab the first time it
-- is on screen in that visit (Core/SendTab.lua, the panel's OnShow) -- the
-- moment the suggestions are about to be read. It used to run at every
-- MAIL_SHOW, and the server's answers then landed a moment after the mailbox
-- opened, in every guild-aware addon at once, for a visit that may never
-- come near the Send tab. Nothing typed waits on it: the login's answers are
-- already in the client, so the first keystroke is served from those.
function CS.RefreshForVisit()
  local UI = ns.MailboxUI
  if CS._ListenForVisit and UI and UI._state and UI._state.mailboxOpen then CS._ListenForVisit() end
  -- C_RecentAllies publishes no update event, so the moment its contents are
  -- about to be read is where it is refreshed.
  MarkDirty("grouped", true)
  -- Both requests keep their own throttle (REQUEST_INTERVAL).
  RequestSources()
end

do
  local bus = ns.Events
  if type(bus) == "table" and type(bus.Register) == "function" then
    -- Presence, not membership: each of these dirties exactly one source and
    -- waits out the coalescing window. See the invalidation policy above.
    --
    -- They are the chattiest events the game sends a guild player, and
    -- nothing reads the sources away from a mailbox, so they are heard only
    -- during a visit: registered at the open (and when the Send tab asks for
    -- its visit's refresh, should the open have gone unheard), dropped at the
    -- close. Whatever they would have said in between is covered by marking
    -- both sources dirty at the open -- the same coalesced dirty an event
    -- sets, and the time away is always past the coalescing window.
    -- The two lists' answers also tell a mail list's class walk that missed
    -- them (CS.ClassesLanded, below ClassOf).
    local presence = {
      GUILD_ROSTER_UPDATE = function() MarkDirty("guild"); CS.ClassesLanded("guild") end,
      FRIENDLIST_UPDATE = function() MarkDirty("friends"); CS.ClassesLanded("friends") end,
      BN_FRIEND_INFO_CHANGED = function() MarkDirty("friends") end,
      BN_DISCONNECTED = function() MarkDirty("friends") end,
      -- The friends list has just become readable again; do not make the
      -- player wait out a coalescing window for it.
      BN_CONNECTED = function() MarkDirty("friends", true) end,
    }
    -- A frame of their own rather than the bus: the close is itself an
    -- event being dispatched, and the bus defers dropping a registration
    -- until its list is idle, which for these would be their next tick.
    local listener = CreateFrame("Frame")
    listener:SetScript("OnEvent", function(_, event) presence[event]() end)
    local listening = false
    CS._ListenForVisit = function()
      if listening then return end
      listening = true
      MarkDirty("guild")
      MarkDirty("friends")
      for event in pairs(presence) do pcall(listener.RegisterEvent, listener, event) end
    end
    local function StopListening()
      if not listening then return end
      listening = false
      listener:UnregisterAllEvents()
    end
    bus.Register("MAIL_SHOW", CS._ListenForVisit)
    bus.Register("MAIL_CLOSED", StopListening)
    bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
      if ns.Helpers.IsMailInteraction(kind) then StopListening() end
    end)

    -- Membership. Joining or leaving a guild must show at once.
    bus.Register("PLAYER_GUILD_UPDATE", function()
      MarkDirty("guild", true)
      RequestGuildRoster()
    end)

    -- Login: ask early so the caches are warm long before the player opens a
    -- mailbox and starts typing. Every loading screen used to ask again, a
    -- guild roster and a friends list from the server that every addon
    -- listening then processes; a zone-in changes neither. The caches are
    -- still marked stale, and the Send tab asks afresh once per mailbox visit
    -- (CS.RefreshForVisit) -- not the mailbox opening, which is most visits
    -- and the moment least able to absorb every addon's roster pass.
    bus.Register("PLAYER_ENTERING_WORLD", function(_, isInitialLogin, isReloadingUi)
      MarkAllDirty()
      if isInitialLogin or isReloadingUi then RequestSources() end
    end)

    bus.Register("PLAYER_LEAVING_WORLD", function()
      MarkAllDirty()
      if next(classCache) ~= nil then classGen = classGen + 1 end
      classCache = {}
      -- Correctness never needs this -- a fold is a pure function of its input
      -- -- but a character switch is the natural place to stop carrying every
      -- name the last one ever saw.
      foldCache = {}
      foldCacheCount = 0
    end)
  end
end

-------------------------------------------------------------
-- Public API
-------------------------------------------------------------

-- Class token -> the colour the player's UI gives it.
--
-- The one copy in the addon: the address book, the character groups, Mail
-- Memory's names and the mail rows all colour through here. Where the player's
-- UI keeps class colours of its own, those are the ones every other name on
-- their screen wears, so a name here wears them too:
--
--   EllesmereUI  EllesmereUI.GetClassColor(token): the player's own class
--                colours with its Class Color Darken already applied, the call
--                its own name plates, friends list and meters colour names by.
--                A plain {r, g, b}; a class it does not know answers its white
--                sentinel (_COLOR_WHITE), which is no answer.
--   CUSTOM_CLASS_COLORS  the shared table class colour addons publish
--                (!ClassColors and its kind, and ElvUI's own custom class
--                colours, which it publishes here rather than anywhere of its
--                own). token -> {r, g, b, ...}.
--   the client   C_ClassColor first, RAID_CLASS_COLORS for anything it does
--                not know: the two do not agree about which builds have them.
--
-- Each class is asked once and kept (false: no colour for that token, which
-- is also what keeps a stray token from being asked again); the client hands
-- back a new colour object on every call, and a row bind asks once per row.
-- Bounded by the class tokens there are. A kept entry is {r, g, b, wrap, hex}:
-- `wrap` the client's colour object where the client answered (its own
-- WrapTextInColorCode, so a name wrapped in a Blizzard colour reads exactly as
-- it always has), `hex` the "|cffrrggbb" escape where a host did.
--
-- When a host's palette moves, the kept answers are read again, and only if
-- one changed are the names on screen repainted -- once, on the next frame
-- (see the palette watch below).
local classColours = {}
local ClassColour

do
  -- Font strings wearing a class colour, fs -> token: what a palette change
  -- repaints. Weak, so a string nobody holds is never kept alive by it.
  local classTexts = setmetatable({}, { __mode = "k" })
  -- A host's palette signalled a change (or may have changed unseen) and the
  -- kept answers have not been read again since.
  local paletteStale = false
  local revalidateQueued = false
  -- A host answered some class: what the mailbox-open look-again checks.
  local hostAnswered = false
  local watched = false

  local function Index(t, k) return t[k] end

  -- token -> r, g, b from the player's UI, or nil where it keeps no colour of
  -- its own for that class. Never builds anything: both hosts hand back tables
  -- they keep.
  local function HostColour(token)
    local eui = _G.EllesmereUI
    if type(eui) == "table" and type(eui.GetClassColor) == "function" then
      local ok, c = pcall(eui.GetClassColor, token)
      if ok and type(c) == "table" and c ~= eui._COLOR_WHITE then
        local r, g, b = c.r, c.g, c.b
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
      end
    end
    local custom = _G.CUSTOM_CLASS_COLORS
    if type(custom) == "table" then
      local ok, c = pcall(Index, custom, token)
      if ok and type(c) == "table" then
        local r, g, b = c.r, c.g, c.b
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
      end
    end
    return nil
  end

  local function ClientColour(token)
    if C_ClassColor and type(C_ClassColor.GetClassColor) == "function" then
      local ok, value = pcall(C_ClassColor.GetClassColor, token)
      if ok and type(value) == "table" then return value end
    end
    if type(RAID_CLASS_COLORS) == "table" and type(RAID_CLASS_COLORS[token]) == "table" then
      return RAID_CLASS_COLORS[token]
    end
    return nil
  end

  -- entry, token -> nil where nothing has a colour for the class, else whether
  -- the colour moved. Written in place, so a look-again builds nothing unless
  -- a host's colour actually changed (the new escape).
  local function Fill(entry, token)
    local r, g, b = HostColour(token)
    local wrap = false
    if r then
      hostAnswered = true
    else
      local colour = ClientColour(token)
      if not colour then return nil end
      r, g, b = colour.r or 1, colour.g or 1, colour.b or 1
      if type(colour.WrapTextInColorCode) == "function" then wrap = colour end
    end
    -- The colour as the UI gives it, for a ground of its own (ByGround).
    entry.sr, entry.sg, entry.sb = r, g, b
    -- Where the look works its inks out from their grounds (the Postbox style
    -- and the creative styles: Theme.InkFor), a class colour is made to read
    -- on the lists it stands on -- a dark one lifted on a dark list, any on a
    -- paper one darkened -- at 4.5:1, and written as an escape of its own.
    -- Every other look keeps the colour as the game gives it.
    local T = ns.Theme
    if T and type(T.InkFor) == "function" then
      local lr, lg, lb = T.InkFor(r, g, b)
      if lr ~= r or lg ~= g or lb ~= b then r, g, b, wrap = lr, lg, lb, false end
    end
    local moved = entry.r ~= r or entry.g ~= g or entry.b ~= b
    entry.r, entry.g, entry.b, entry.wrap, entry.moved = r, g, b, wrap, moved
    if not wrap and (moved or not entry.hex) then
      -- Clamped: a byte out of range would break the escape, and with it the
      -- rest of the line.
      local floor, max, min = math.floor, math.max, math.min
      entry.hex = string.format("|cff%02x%02x%02x", floor(max(0, min(1, r)) * 255 + 0.5),
        floor(max(0, min(1, g)) * 255 + 0.5), floor(max(0, min(1, b)) * 255 + 0.5))
    end
    return moved
  end

  -- The kept answers read again; the strings wearing a class whose colour
  -- moved repainted, and no others. One pass however many signals arrived
  -- since the last.
  local function Revalidate()
    revalidateQueued = false
    if not paletteStale then return end
    paletteStale = false
    local moved = false
    for token, entry in pairs(classColours) do
      if entry and Fill(entry, token) then moved = true end
    end
    if not moved then return end
    local T = ns.Theme
    if not (T and T.SetTextRGB) then return end
    for fs, token in pairs(classTexts) do
      local entry = classColours[token]
      if entry and entry.moved then
        -- A name on a look's own row ground (RV.PaintSender marks it) in that
        -- ground's ink for the colour, as it was painted.
        local r, g, b = entry.r, entry.g, entry.b
        local rows = fs.__pbRowInk and T._rowInks
        if rows then r, g, b = rows.RGB(r, g, b) end
        T.SetTextRGB(fs, r, g, b)
      end
    end
  end

  -- A host's palette moved. Called from inside the host's own code, so it only
  -- raises a flag and, when a name on screen wears a class colour, asks for
  -- the one look-again on the next frame (a colour picker being dragged
  -- signals every tick). With nothing coloured, the next ask looks again.
  local function PaletteMoved()
    paletteStale = true
    if revalidateQueued or next(classTexts) == nil then return end
    revalidateQueued = true
    local ok = C_Timer and type(C_Timer.After) == "function" and pcall(C_Timer.After, 0, Revalidate)
    if not ok then revalidateQueued = false end
  end
  -- For a host whose palette moves without the shared table's callbacks: the
  -- ElvUI skin calls it from ElvUI's value-colour registry, which runs on every
  -- ElvUI profile switch after its custom class colours are re-read.
  CS.PaletteMoved = PaletteMoved

  -- Hooked once, the first time a colour is asked for, by when every addon
  -- has loaded. EllesmereUI.InvalidateColorCache is the one door its palette
  -- changes go through (a swatch, a reset, Class Color Darken, a profile
  -- switch); a post-hook on its own table, never a Blizzard one. The shared
  -- table's providers call registered functions without a guard, and
  -- PaletteMoved cannot throw.
  local function Watch()
    watched = true
    local eui = _G.EllesmereUI
    if type(eui) == "table" and type(eui.GetClassColor) == "function"
      and type(eui.InvalidateColorCache) == "function" and type(hooksecurefunc) == "function" then
      pcall(hooksecurefunc, eui, "InvalidateColorCache", PaletteMoved)
    end
    local custom = _G.CUSTOM_CLASS_COLORS
    if type(custom) == "table" then
      local ok, register = pcall(Index, custom, "RegisterCallback")
      if ok and type(register) == "function" then pcall(register, custom, PaletteMoved) end
    end
  end

  function ClassColour(token)
    if type(token) ~= "string" or token == "" then return nil end
    if not watched then Watch() end
    if paletteStale then Revalidate() end
    local known = classColours[token]
    if known ~= nil then return known or nil end
    local entry = {}
    if Fill(entry, token) == nil then entry = false end
    classColours[token] = entry
    return entry or nil
  end

  -- fs, token -> the font string is wearing that class's colour now (nil: it
  -- is not). The painter says so when the class it wears changes, never per
  -- bind, and a palette change repaints what is here.
  function CS.WearClass(fs, token)
    if fs then classTexts[fs] = token or nil end
  end

  -- Every mailbox visit looks again where a host answered, for the change no
  -- signal covers: an ElvUI profile switch reaches CS.PaletteMoved only through
  -- the ElvUI skin's value-colour entry, and an EllesmereUI without
  -- InvalidateColorCache has no door to hook. A read and a compare per class
  -- asked; nothing is built and nothing is painted unless a colour moved.
  local bus = ns.Events
  if type(bus) == "table" and type(bus.Register) == "function" then
    bus.Register("MAIL_SHOW", function()
      if not hostAnswered then return end
      paletteStale = true
      Revalidate()
    end)
  end
end

-- token -> r, g, b, or nil where nothing has a colour for it. For a font
-- string's SetTextColor, where the whole string is the name.
function CS.ClassColour(token)
  local entry = ClassColour(token)
  if not entry then return nil end
  return entry.r, entry.g, entry.b
end

-- token -> r, g, b as the player's UI gives the class, before any lift for
-- a list's ground (the same answer the lists start from), or nil. For a
-- mark that stands on the world rather than in a window: the minimap
-- icon's glow and marker.
function CS.UIClassColour(token)
  local entry = ClassColour(token)
  if not (entry and entry.sr) then return nil end
  return entry.sr, entry.sg, entry.sb
end

-- entry, ground -> the escape of the class's colour as text on `ground` (the
-- Theme's grounds: "tooltip", the game's tooltip, which stays dark in Light
-- mode), or false where the lists' own escape is that colour already (every
-- look that does not work its inks out from their grounds). Kept with the
-- entry, one per ground, and made again only when the grounds or the
-- class's colour moved.
local function ByGround(entry, ground)
  local T = ns.Theme
  if not (T and type(T.InkFor) == "function" and entry.sr) then return false end
  local at = entry.at
  if not at then
    at = {}
    entry.at = at
  end
  local rec = at[ground]
  local gen = type(T.GroundGeneration) == "function" and T.GroundGeneration() or 0
  if rec and rec.gen == gen and rec.sr == entry.sr and rec.sg == entry.sg and rec.sb == entry.sb then
    return rec.hex
  end
  if not rec then
    rec = {}
    at[ground] = rec
  end
  rec.gen, rec.sr, rec.sg, rec.sb = gen, entry.sr, entry.sg, entry.sb
  local r, g, b = T.InkFor(entry.sr, entry.sg, entry.sb, ground)
  if r == entry.r and g == entry.g and b == entry.b then
    rec.hex = false
  else
    local floor, max, min = math.floor, math.max, math.min
    rec.hex = string.format("|cff%02x%02x%02x", floor(max(0, min(1, r)) * 255 + 0.5),
      floor(max(0, min(1, g)) * 255 + 0.5), floor(max(0, min(1, b)) * 255 + 0.5))
  end
  return rec.hex
end

-- token, text [, ground] -> the text in that class's colour. The client's
-- colour objects carry their own wrapper; a host's colour wears the escape
-- kept with it. Either way an unknown class returns the text untouched
-- rather than a default colour -- a name drawn in the wrong class colour is
-- a lie, a name drawn plain is merely unhelpful. `ground`: where the name is
-- read, when not on the lists (ByGround) -- "tooltip" in a tooltip.
function CS.WrapClass(token, text, ground)
  local entry = ClassColour(token)
  if not entry then return text end
  if ground then
    local hex = ByGround(entry, ground)
    if hex then return hex .. text .. "|r" end
  end
  if entry.wrap then return entry.wrap:WrapTextInColorCode(text) end
  return entry.hex .. text .. "|r"
end

-- The census of the player's own characters was written: a character logged
-- in, or one was removed from the address book. Postbox.lua and
-- Core/Recipients.lua, the census's writers, call it.
function CS.ClassesChanged()
  censusGen = censusGen + 1
  classGen = classGen + 1
end

-- The census's generation, which moves with every write to it: what a
-- reader building from the census keeps its build against
-- (CharacterGroups' list of the player's characters).
function CS.CensusGen()
  return censusGen
end

-- The player's own characters on every realm, identity key -> class token,
-- from the census (altClasses, keyed by the raw realm and the bare name).
-- Rebuilt only when the census moved.
local ownClasses, ownGen = {}, 0

local function BuildOwnClasses()
  for key in pairs(ownClasses) do ownClasses[key] = nil end
  ownGen = censusGen
  local classes = type(PostboxDB) == "table" and PostboxDB.altClasses or nil
  if type(classes) ~= "table" then return end
  -- Forever: the full name is the key on every ruleset.
  local bare = Helpers().TwoPartNames()
  for realm, byName in pairs(classes) do
    if type(realm) == "string" and realm ~= "" and type(byName) == "table" then
      for name, token in pairs(byName) do
        if type(name) == "string" and name ~= "" and type(token) == "string" and token ~= "" then
          local key = IdentityKey(bare and name or name .. "-" .. realm)
          if key ~= "" then ownClasses[key] = token end
        end
      end
    end
  end
end

-- CS.ClassOf's answers: realm context ("" for the realm being played) ->
-- sender string, exactly as the mail gave it -> class token, or false for
-- none known. A row bind is two lookups and builds no string. Dropped whole
-- when the generation moves, and when it holds more senders than a mailbox
-- session plausibly shows.
local senderMemo, memoGen, memoCount = {}, 0, 0
local SENDER_MEMO_MAX = 1024

-- sender [, realm] -> the class token a mail's sender is known by, or nil.
--
-- `sender` is what the mail says: "Name" for a character on the box's own
-- realm, "Name-Realm" for anyone else. `realm` is the realm the box belongs
-- to, raw or normalised, for a box that is not the one being played (nil: the
-- realm being played). Known means one of the player's own characters (the
-- census, first: it is the player's own record) or a name the contact sources
-- have learned the class of (friends, guild, Battle.net, the alts). Builds no
-- list: a player not known yet has the friends' and guild's classes read
-- once for the visit (CS.LearnClasses, below), and is unknown after that.
-- An NPC's name holds a space before any realm, which no player's can, and is
-- never looked up. On Forever a player's name holds exactly one space ("Abla
-- Stone"), so there only a name with two or more is an NPC's; a one-space NPC
-- ("Auction House") is looked up and simply not found. Nor is a realm joined
-- there: a full name is the same character on every ruleset.
function CS.ClassOf(sender, realm)
  if type(sender) ~= "string" or sender == "" then return nil end
  if memoGen ~= classGen then
    senderMemo, memoCount, memoGen = {}, 0, classGen
  end
  local context = realm or ""
  local byRealm = senderMemo[context]
  if byRealm then
    local known = byRealm[sender]
    if known ~= nil then return known or nil end
  end

  local token = false
  local dash = sender:find("-", 1, true)
  local space = sender:find(" ", 1, true)
  local npc
  if Helpers().TwoPartNames() then
    npc = space ~= nil and sender:find(" ", space + 1, true) ~= nil
  else
    npc = space and (not dash or space < dash)
  end
  if not npc then
    if ownGen ~= censusGen then BuildOwnClasses() end
    local name = sender
    if realm and realm ~= "" and not dash and not Helpers().TwoPartNames() then
      name = sender .. "-" .. realm
    end
    local key = IdentityKey(name)
    if key ~= "" then token = ownClasses[key] or classCache[key] or false end
    -- A player no list has told the class of yet: the friends' and guild's
    -- classes are learned once (CS.LearnClasses, below), and the name asked
    -- again if one was. The memo built before the walk is dropped.
    if not token and key ~= "" and CS.LearnClasses() then
      token = classCache[key] or false
      senderMemo, memoCount, memoGen, byRealm = {}, 0, classGen, nil
    end
  end

  if memoCount >= SENDER_MEMO_MAX then
    senderMemo, memoCount, byRealm = {}, 0, nil
  end
  if not byRealm then
    byRealm = {}
    senderMemo[context] = byRealm
  end
  byRealm[sender] = token
  memoCount = memoCount + 1
  return token or nil
end

-------------------------------------------------------------
-- A mail list's senders learn their classes
--
-- The classes of friends and guildmates are learned while the Send tab's
-- sources are collected, so a visit that only showed the Mail tab drew them
-- in plain text until the Send tab had been shown once. Now the first sender
-- CS.ClassOf cannot place -- a player, not one of the player's own characters
-- -- reads the guild roster, the friends list and Battle.net once, for their
-- classes alone: the login's answers already in the client, nothing asked of
-- the server, no list built (the collectors without an `out`). It happens in
-- the lookup that asked, so that name and every one after it are drawn in
-- their colours in the same pass.
--
-- Once per visit to a mailbox, and once between visits for a window opened
-- away from one. A walk that found the roster or the friends list not yet
-- arrived is owed one more, when that list lands during the visit (the
-- visit's presence events, above): then the Mail tab, if it is on screen, is
-- refreshed once, and only if a class was learned. Everything after is the
-- memo's: a stranger's mail is a lookup and nothing else.
-------------------------------------------------------------
do
  local spent = false
  -- Which list the visit's walk found still in flight, and so owes a walk
  -- when it lands; whether the owed walk has been taken.
  local owedGuild, owedFriends, retried = false, false, false
  -- A walk left a list unread: the senders it could not place are asked again
  -- after the next visit begins rather than kept as unknown.
  local leftPending = false
  -- Whether a mailbox is open, so the two events an opening sends (and the
  -- two a closing sends) start one period, not two.
  local open = false

  -- -> whether a class was learned.
  local function Walk()
    local before = classGen
    CollectFriends(nil)
    CollectBattleNet(nil)
    CollectGuild(nil)
    owedGuild = not GuildReady()
    owedFriends = not FriendsReady()
    leftPending = owedGuild or owedFriends
    return classGen ~= before
  end

  -- -> whether a class was learned. The visit's one walk; after it, false.
  function CS.LearnClasses()
    if spent then return false end
    spent = true
    return Walk()
  end

  -- id ("guild" or "friends"): that list's answer arrived during a visit.
  function CS.ClassesLanded(id)
    if retried then return end
    if not ((id == "guild" and owedGuild) or (id == "friends" and owedFriends)) then return end
    retried = true
    if not Walk() then return end
    leftPending = false
    local UI, CT = ns.MailboxUI, ns.CollectTab
    local frame = UI and UI._frame
    local panel = frame and frame.Tabs and frame.Tabs.collect
    if panel and panel:IsVisible() and CT and type(CT.RequestRefresh) == "function" then
      CT.RequestRefresh(panel)
    end
  end

  local function Begin()
    spent, owedGuild, owedFriends, retried = false, false, false, false
    if leftPending then
      leftPending = false
      memoGen = 0
    end
  end
  local function Opened()
    if open then return end
    open = true
    Begin()
  end
  local function Closed()
    if not open then return end
    open = false
    Begin()
  end

  local bus = ns.Events
  if type(bus) == "table" and type(bus.Register) == "function" then
    bus.Register("MAIL_SHOW", Opened)
    bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind)
      if ns.Helpers.IsMailInteraction(kind) then Opened() end
    end)
    bus.Register("MAIL_CLOSED", Closed)
    bus.Register("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
      if ns.Helpers.IsMailInteraction(kind) then Closed() end
    end)
    -- A loading screen empties the class cache (PLAYER_LEAVING_WORLD).
    bus.Register("PLAYER_ENTERING_WORLD", Begin)
  end
end

-- `name` identifies the character and must be the full name the caller has,
-- realm suffix and all -- the cache is keyed on (name, realm).
--
-- `text` is optional and is what actually gets wrapped. The two differ where a
-- caller wants only the name half coloured (with the realm drawn separately, in
-- grey) but must still identify the right character to colour it as. Passing
-- only the short half instead would resolve against the player's own realm and
-- mis-colour anyone off-realm.
--
-- `ground`, optional: where the name is read, when not on the lists
-- (CS.WrapClass) -- "tooltip" for a tooltip's title.
function CS.GetClassColoredName(name, text, ground)
  local out = (type(text) == "string" and text ~= "") and text or name
  if type(name) ~= "string" or name == "" then return out end

  -- Class tokens are learned while collecting the sources. A caller that draws
  -- names without ever having asked for suggestions -- the recipient manager --
  -- would otherwise get no colours at all. Only the first such call pays for it,
  -- and it deliberately does not force anything: a friend going offline must not
  -- cost a rebuild here.
  if next(classCache) == nil then EnsureSources() end

  local key = IdentityKey(name)
  local classToken = classCache[key]
  if not classToken then
    -- The player's own characters, on every realm. The sources learn the
    -- class of the alts on the realm being played only, so an alt anywhere
    -- else -- a recent recipient, a group's member -- is known by the census
    -- alone, as it is to CS.ClassOf.
    if ownGen ~= censusGen then BuildOwnClasses() end
    classToken = ownClasses[key]
    if not classToken then return out end
  end
  return CS.WrapClass(classToken, out, ground)
end

-- Records a recipient the player has SUCCESSFULLY mailed, most-recent-first.
--
-- History stores the name with its realm ("Arsol-Kazzak", Recipients.Qualify),
-- whatever realm that is, not the raw text typed, and dedupes on identity.
-- Typing "Arsol" one day and "Arsol-Kazzak" the next is one correspondent, and
-- letting both sit in the list is how the same character ends up in the Recent
-- bucket twice -- and how real entries get evicted to stay under the cap. The
-- realm is kept even on the player's own realm because the list is
-- account-wide: it is read on every realm the account plays, and the Recent
-- source draws it bare again on its own (CollectRecent).
--
-- This is the only thing that appends to profile.recipientHistory;
-- ns.Recipients.Delete is the only thing that removes from it. The removal loop
-- here exists solely to de-duplicate this insert.
local HISTORY_MAX = 50

function CS.SaveRecipient(name)
  local R = ns.Recipients
  if type(R) ~= "table" or type(R.Qualify) ~= "function" then return end
  if type(R.QualifyHistory) == "function" then R.QualifyHistory() end
  -- "" only before the client knows the player's realm, where no realm can
  -- be written down; a bare name would be read as somebody else elsewhere.
  local text = R.Qualify(name)
  if text == "" then return end
  local key = IdentityKey(text)

  local db = ns.EnsureDB()
  local list = db.recipientHistory
  for i = #list, 1, -1 do
    if type(list[i]) == "string" and IdentityKey(list[i]) == key then
      table.remove(list, i)
    end
  end
  table.insert(list, 1, text)
  while #list > HISTORY_MAX do table.remove(list) end

  -- Forced, not coalesced: the player has just written to this person and the
  -- top of Recent is where they expect to find them a second later.
  MarkDirty("recent", true)
end

-------------------------------------------------------------
-- Which sources are offered
--
-- The options' Send tab has a switch per source (MailboxUI, offerAlts and its
-- three neighbours). A source switched off is still COLLECTED -- its names
-- keep the client's own autocomplete leftovers (`other`) from offering them
-- under another heading -- but none of them is handed out: not in the To:
-- box's suggestions, not in the picker, not in Manage Recipients, which asks
-- SourceOn for its tiles itself. What the player curated stays his whatever
-- the switches say: a favorite is offered under Favorites, a name added by
-- hand under Added by you once no source still offering it holds it, and no
-- favorite, hidden mark or note is ever touched by a switch.
--
-- People recently grouped with (`grouped`) have a switch of their own, though
-- no tile: they are suggested as you type, the five most recent are under
-- Recently grouped in the Send tab's All view, and they are listed in Manage
-- Recipients under All; "Offer recent recipients" means only the people you
-- mailed.
-------------------------------------------------------------

-- bucket -> whether its names are offered. "alts", "guild", "friends",
-- "recent", "grouped" by their switches, and the two kinds of name the game
-- itself completes for what is typed (both listed under `other`):
-- "whispered" by Offer players you whispered, "near" by Offer players near
-- you; anything else true.
-- Allocation-free: the switches are read through MailboxUI's memo.
function CS.SourceOn(bucket)
  local UI = ns.MailboxUI
  if type(UI) ~= "table" or type(UI.GetOfferSource) ~= "function" then return true end
  return UI.GetOfferSource(bucket) and true or false
end

-- A switch was changed: everything that lists the sources is drawn again --
-- the Send tab's bar loses or gains its tile and an open list closes
-- (SendTab), and Manage Recipients follows.
function CS.SourcesChanged()
  local ST = ns.SendTab
  if type(ST) == "table" and type(ST.SourcesChanged) == "function" then ST.SourcesChanged() end
  local RM = ns.RecipientManager
  if type(RM) == "table" and type(RM.Refresh) == "function" then RM.Refresh() end
end

-- The switches as one build reads them, read once at its start (and by
-- CS.HiddenIn): a table kept for the session, so a keystroke builds none.
local offered = {
  recent = true, alts = true, friends = true, guild = true, grouped = true,
  whispered = true, near = true,
}

local function ReadOffered()
  for id in pairs(offered) do offered[id] = CS.SourceOn(id) end
end

-- key -> whether a source that is offered holds it. A hand-added name is
-- listed under Added by you exactly when this is false.
local function HeldByOffered(key)
  for i = 1, #SOURCES do
    local id = SOURCES[i].id
    if offered[id] and sources[id].seen[key] then return true end
  end
  return false
end

-- The names of one picker section the player hid, for the picker's Hidden
-- foot: `id` a source ("recent", "alts", "friends", "guild") or "manual";
-- each address appended to `out` unless its key is already in `seen` (which
-- it then joins), so one call per section on screen lists each name once.
-- Nothing for a source that is not offered. Walks the stored rows once, and
-- the section's list only when something is hidden; asked when the picker is
-- filled, never on a keystroke.
local hiddenScratch = {}

function CS.HiddenIn(id, out, seen)
  local R = ns.Recipients
  if type(R) ~= "table" or type(R.ForEach) ~= "function" then return out end
  EnsureSources()
  ReadOffered()
  if id ~= "manual" and not offered[id] then return out end

  for key in pairs(hiddenScratch) do hiddenScratch[key] = nil end
  local any = false
  R.ForEach(function(key, row)
    if row.hidden then
      hiddenScratch[key] = row
      any = true
    end
  end)
  if not any then return out end

  if id == "manual" then
    if type(R.Display) ~= "function" then return out end
    for key, row in pairs(hiddenScratch) do
      if row.manual and key ~= me and not seen[key] and not HeldByOffered(key) then
        local address = R.Display(key)
        if address ~= "" then
          seen[key] = true
          out[#out + 1] = address
        end
      end
    end
    return out
  end

  local state = sources[id]
  local list = state and state.list
  if not list then return out end
  for i = 1, #list do
    local e = list[i]
    if hiddenScratch[e.key] and not seen[e.key] then
      seen[e.key] = true
      out[#out + 1] = e.address
    end
  end
  return out
end

-- text  : filter, "" for everything.
-- opts  : { includeHidden = bool } -- defaults to FALSE, i.e. recipients the
--         player has hidden are left out. Hidden means hidden: not in the
--         browsable picker, not in the as-you-type suggestions, and not
--         inline-completed. ONE caller passes true -- the recipient manager,
--         because it is the window you go to in order to FIND what you hid and
--         bring it back, and a curation window that could not see what it was
--         curating would be a trap.
--
--         The compose screen's To: box is free text and always was, so a hidden
--         name typed out in full is still a perfectly good recipient. What
--         hiding buys is that the addon stops OFFERING it.
--         { includeOff = bool } -- defaults to FALSE: a source the options
--         switched off hands out nothing. The recipient manager passes true,
--         to know those names and keep them out of its list (CS.INCLUDE_OFF
--         says this build honours it).
--         { hiddenMatches = bool } -- the Send tab's typing list: the names
--         the player hid that match `text` are handed back too, apart, in
--         `hidden` (each once, in the order the sources give them), so its
--         foot can offer them again. The one pass that leaves them out
--         collects them; nothing more is walked.
--         { ranked = n } -- the Send tab's typing list: the best `n` of every
--         name that matches, once each, in `ranked`, by the rule in Rank
--         (below): Favorites, then the people you mail, then everyone else.
--
-- Returns eight array-valued keys (more with hiddenMatches and ranked). Each one means exactly what it says, and a
-- recipient appears in EVERY key that describes them:
--
--   favorites  the player's own curated list, from stored state
--   recent     people the player has mailed, MOST RECENT FIRST (see below)
--   alts       the player's own characters
--   friends    friends list and Battle.net friends
--   guild      guild roster
--   grouped    people recently grouped with (C_RecentAllies)
--   manual     added by hand in the recipient manager and since un-favourited;
--              no live source knows about them, so nothing else would list them
--   other      whatever the client's own autocomplete offered for a TYPED query
--              that no source above claimed. Always empty for an empty query.
--
-- RECENCY. `recent` is the one list that is not alphabetical, because recency is
-- the only reason that category exists. For an empty query it is exactly
-- profile.recipientHistory's order; for a typed one, prefix matches lead and
-- both groups keep their recency order within themselves. A caller that wants
-- the "last N people I wrote to" takes the first N entries and nothing else --
-- do not re-sort it.
--
-- Every array contains ADDRESSES (Recipients.Address): bare on the player's own
-- realm, "Name-Realm" everywhere else, never the raw string a collector happened
-- to return. Callers may therefore put an entry straight into the To: box, and
-- Recipients.Key on an entry always yields that recipient's key.
CS.INCLUDE_OFF = true

-------------------------------------------------------------
-- The typing list's order (opts.ranked)
--
-- One line: Favorites first; then the people you mail, most mails first and
-- the most recently mailed first on a tie; then everyone else in the lists'
-- own order (Alts, Guild, Friends, Recently grouped, Added by you, the game's
-- leftovers). In each of the three, names that START with what was typed
-- come before names that only contain it.
--
-- "The people you mail": a name in Recent (the last 50 mailed), or one with
-- Sent records (Mail Memory, 2d) on any character, within History's days. Its
-- count is those records; a name in Recent with none left counts 0 and keeps
-- its place in Recent. With History off every count is 0, so the mailed are
-- simply Recent's order, newest first. With Recent switched off nobody is
-- ranked as mailed: the counts are not read.
--
-- Cost: the counts are built from the records once per change of them
-- (MM.sentGen, or the record's root replaced), never per keystroke. A
-- keystroke looks each match up in them and keeps the best `n` in reused
-- arrays, so it builds no table per name.
-------------------------------------------------------------
local Rank = {
  -- lowercase address -> Sent records within History's days, and the newest
  -- one's time; `memo` is s -> lowercase address (false: none), kept.
  count = {}, last = {}, memo = {}, gen = -1, root = false,
  -- The best `n` so far, best first, as parallel arrays.
  addr = {}, low = {}, group = {}, start = {}, n = {}, t = {}, pos = {}, bucket = {}, seq = {},
  size = 0,
}

-- The bucket's place in the lists' own order (SendTab's SUGGEST_ORDER).
Rank.BUCKET = { favorites = 1, recent = 2, alts = 3, guild = 4, friends = 5, grouped = 6, manual = 7, other = 8 }

function Rank.AddressOf(s)
  local a = Address(s)
  if a == "" then return false end
  return Helpers().Lower(a)
end

-- The counts, built again only when the records moved.
function Rank.Counts()
  local MM = ns.MailMemory
  if type(MM) ~= "table" or type(MM.MailedInto) ~= "function" then return nil end
  local root = ns.Store and ns.Store.Get and ns.Store.Get("mailSent") or false
  if Rank.gen ~= MM.sentGen or Rank.root ~= root then
    Rank.gen, Rank.root = MM.sentGen, root
    MM.MailedInto(Rank.count, Rank.last, Rank.AddressOf, Rank.memo)
  end
  return Rank.count, Rank.last
end

-- Whether kept entry `i` ranks before candidate `c` (the args, as below).
function Rank.Before(i, group, start, n, t, pos, bucket, seq)
  local g = Rank.group[i]
  if g ~= group then return g < group end
  local s = Rank.start[i]
  if s ~= start then return s end
  if group == 2 then
    if Rank.n[i] ~= n then return Rank.n[i] > n end
    if Rank.t[i] ~= t then return Rank.t[i] > t end
    if Rank.pos[i] ~= pos then return Rank.pos[i] < pos end
  end
  if Rank.bucket[i] ~= bucket then return Rank.bucket[i] < bucket end
  return Rank.seq[i] < seq
end

-- One match: `low` its lowercase address. Kept when it is among the best
-- `cap`; a name already kept keeps whichever of its two ranks is better.
function Rank.Consider(cap, address, low, group, start, n, t, pos, bucket, seq)
  local size = Rank.size
  -- Worse than the last kept: out, the common case on a long roster. A name
  -- already kept is kept above it, so there is nothing to merge.
  if size >= cap and Rank.Before(size, group, start, n, t, pos, bucket, seq) then return end
  for i = 1, size do
    if Rank.low[i] == low then
      if Rank.Before(i, group, start, n, t, pos, bucket, seq) then return end
      -- Better here: taken out, and placed again below.
      for j = i, size - 1 do
        Rank.addr[j], Rank.low[j], Rank.group[j], Rank.start[j] = Rank.addr[j + 1], Rank.low[j + 1], Rank.group[j + 1], Rank.start[j + 1]
        Rank.n[j], Rank.t[j], Rank.pos[j], Rank.bucket[j], Rank.seq[j] = Rank.n[j + 1], Rank.t[j + 1], Rank.pos[j + 1], Rank.bucket[j + 1], Rank.seq[j + 1]
      end
      size = size - 1
      break
    end
  end
  local at = size + 1
  while at > 1 and not Rank.Before(at - 1, group, start, n, t, pos, bucket, seq) do at = at - 1 end
  if at > cap then Rank.size = size return end
  local last = size < cap and size + 1 or cap
  for j = last, at + 1, -1 do
    Rank.addr[j], Rank.low[j], Rank.group[j], Rank.start[j] = Rank.addr[j - 1], Rank.low[j - 1], Rank.group[j - 1], Rank.start[j - 1]
    Rank.n[j], Rank.t[j], Rank.pos[j], Rank.bucket[j], Rank.seq[j] = Rank.n[j - 1], Rank.t[j - 1], Rank.pos[j - 1], Rank.bucket[j - 1], Rank.seq[j - 1]
  end
  Rank.addr[at], Rank.low[at], Rank.group[at], Rank.start[at] = address, low, group, start
  Rank.n[at], Rank.t[at], Rank.pos[at], Rank.bucket[at], Rank.seq[at] = n, t, pos, bucket, seq
  Rank.size = last
end

function CS.BuildSuggestions(text, opts)
  local h = Helpers()
  local clean = h.NormalizeText(text)
  local query = h.Lower(clean)
  -- Forever: "abla-st" is how the game lets a player write "abla st".
  local twoPart = h.TwoPartNames()
  if twoPart and query:find("-", 1, true) then query = (query:gsub("%-", " ")) end
  local includeHidden = (type(opts) == "table" and opts.includeHidden) and true or false
  local R = ns.Recipients

  local results = {
    favorites = {}, recent = {}, alts = {}, friends = {}, guild = {},
    grouped = {}, manual = {}, other = {},
  }
  -- The hidden matches (opts.hiddenMatches): asked of the pass that leaves
  -- them out, so they cost nothing it does not already do. Made below, once
  -- anything is known to be hidden.
  local hiddenOut, hiddenSeen = nil, nil
  local function NoteHidden(key, address)
    if hiddenSeen[key] then return end
    hiddenSeen[key] = true
    hiddenOut[#hiddenOut + 1] = address
  end

  -- The ranked best (opts.ranked, Rank above): every match is offered to it
  -- as it is found, with its lowercase address, its list (`bucket`), its
  -- place in that list (`seq`; in Recent, its recency) and whether it starts
  -- with what was typed.
  local rankCap = type(opts) == "table" and tonumber(opts.ranked) or nil
  local rCount, rLast = nil, nil
  if rankCap then Rank.size = 0 end
  local function Offer(address, low, bucket, seq, start)
    local group, n, t, pos = 3, 0, 0, math.huge
    if bucket == 1 then
      group = 1
    else
      n = rCount and rCount[low] or 0
      if bucket == 2 then pos = seq end
      if n > 0 or bucket == 2 then
        group = 2
        t = rLast and rLast[low] or 0
      end
    end
    Rank.Consider(rankCap, address, low, group, start and true or false, n, t, pos, bucket, seq)
  end

  EnsureSources()

  -- The single hide gate. The state map is sparse and hiding anything at all is
  -- the exception, so the decision is made once per build: with nothing hidden
  -- the gate is one scan of that map instead of a state lookup per entry, and a
  -- guild roster is hundreds of entries on every keystroke.
  --
  -- With something hidden, a second pass keeps every row's flag by key, so an
  -- entry costs a table lookup instead of an R.IsHidden, which rebuilds the key
  -- from the string every time. The answers are R.IsHidden's: a key with a row
  -- gets that row's flag, and R.IsHidden itself is still asked about the two
  -- kinds of key it may resolve to another row -- one whose pre-apostrophe
  -- spelling has a row (Recipients finds that row and re-files it, as it
  -- always has), and one R.Key would spell differently today (no realm half,
  -- or a period), which no source produces once the realm is known.
  local state = nil
  if not includeHidden and type(R) == "table"
     and type(R.ForEach) == "function" and type(R.IsHidden) == "function" then
    local anyHidden = false
    R.ForEach(function(_, row)
      if row.hidden then
        anyHidden = true
        return true
      end
    end)
    if anyHidden then
      state = {}
      R.ForEach(function(key, row) state[key] = row.hidden == true end)
      if type(opts) == "table" and opts.hiddenMatches then
        hiddenOut, hiddenSeen = {}, {}
        results.hidden = hiddenOut
      end
    end
  end

  local function IsHidden(key)
    if not state then return false end
    -- A Forever key is the full name, and no row is filed under another
    -- spelling of it: the row's own flag is the answer.
    if twoPart then return state[key] == true end
    if key:find(".", 1, true) or not key:find("-", 1, true) then
      return R.IsHidden(key) == true
    end
    local hidden = state[key]
    if hidden ~= nil then return hidden end
    if not key:find("'", 1, true) then return false end
    local short, realm = key:match("^([^%-]+)%-(.+)$")
    if realm and realm:find("'", 1, true)
       and state[short .. "-" .. (realm:gsub("'", ""))] ~= nil then
      return R.IsHidden(key) == true
    end
    return false
  end

  -- Matched against the address AND the key. The key always carries the realm
  -- half, so typing "arsol-kaz" still completes a same-realm character whose
  -- address is the bare "Arsol" -- which is what a player who copied the name out
  -- of Blizzard's own autocomplete will have typed.
  --
  -- Prefix matches lead, then substring matches. That is what a player typing a
  -- name expects and what Blizzard's own autocomplete does; a pure substring
  -- match buries the obvious answer behind whoever happens to sort first.
  --
  -- A match is not offered to the ranking when it cannot enter the kept
  -- slots: a name outside Recent with no mails counted ranks with everyone
  -- else, after the last kept entry once that one is a favorite or someone
  -- you mail (Rank.Consider would turn it away at its first test).
  local function Emit(dest, source, bucket)
    local other = bucket ~= Rank.BUCKET.recent
    if query == "" then
      for i = 1, #source do
        local e = source[i]
        if not IsHidden(e.key) then
          dest[#dest + 1] = e.address
          if rankCap and not (other and Rank.size >= rankCap and Rank.group[rankCap] < 3
              and not (rCount and rCount[e.lower])) then
            Offer(e.address, e.lower, bucket, i, true)
          end
        elseif hiddenOut then
          NoteHidden(e.key, e.address)
        end
      end
      return
    end

    local rest = nil
    for i = 1, #source do
      local e = source[i]
      local hidden = IsHidden(e.key)
      if not hidden or hiddenOut then
        local addressAt = e.lower:find(query, 1, true)
        local keyAt = e.key:find(query, 1, true)
        if hidden then
          if addressAt or keyAt then NoteHidden(e.key, e.address) end
        elseif addressAt == 1 or keyAt == 1 then
          dest[#dest + 1] = e.address
          if rankCap and not (other and Rank.size >= rankCap and Rank.group[rankCap] < 3
              and not (rCount and rCount[e.lower])) then
            Offer(e.address, e.lower, bucket, i, true)
          end
        elseif addressAt or keyAt then
          rest = rest or {}
          rest[#rest + 1] = e.address
          if rankCap and not (other and Rank.size >= rankCap and Rank.group[rankCap] < 3
              and not (rCount and rCount[e.lower])) then
            Offer(e.address, e.lower, bucket, i, false)
          end
        end
      end
    end
    if rest then
      for i = 1, #rest do dest[#dest + 1] = rest[i] end
    end
  end

  -- A source switched off leaves its list empty (see CS.SourceOn), for every
  -- caller but one that asks for it with `includeOff`: Manage Recipients,
  -- which keeps those names out of its own list by them, so a guildmate
  -- whose source is off is never taken there for a name no list offers.
  ReadOffered()
  local all = (type(opts) == "table" and opts.includeOff) and true or false
  -- The counts only while Recent is offered (Rank).
  if rankCap and offered.recent then rCount, rLast = Rank.Counts() end
  local B = Rank.BUCKET
  if all or offered.recent then Emit(results.recent, sources.recent.list, B.recent) end
  if all or offered.alts then Emit(results.alts, sources.alts.list, B.alts) end
  if all or offered.friends then Emit(results.friends, sources.friends.list, B.friends) end
  if all or offered.guild then Emit(results.guild, sources.guild.list, B.guild) end
  if all or offered.grouped then Emit(results.grouped, sources.grouped.list, B.grouped) end

  -- Whatever the client itself would complete, for names no cached source
  -- claimed. Only for a typed query: that is this API's documented use, and it
  -- keeps the browsable picker off an undocumented "enumerate everything" idiom
  -- that would silently blank the whole window if a future client stopped
  -- honouring it.
  --
  -- These land in `other` and nowhere else. They used to be appended to the
  -- recent-allies bucket, which meant a list labelled for people you had
  -- grouped with was partly made of names the client happened to remember.
  --
  -- Offer players you whispered and Offer players near you switch their
  -- kind off as a switch does a source: the game is not asked for it at all
  -- (Manage Recipients' includeOff still asks for both). Whispered first.
  local whispered, near = all or offered.whispered, all or offered.near
  if query ~= "" and (whispered or near) then
    local extraRaw = {}
    CollectQueryAutoComplete(clean, extraRaw, whispered, near)
    local extraSeen = {}
    for i = 1, #extraRaw do
      local name = h.NormalizeText(extraRaw[i])
      if name ~= "" then
        local key = IdentityKey(name)
        if key ~= "" and key ~= me and not unionKeys[key]
           and not extraSeen[key] and not IsHidden(key) then
          extraSeen[key] = true
          results.other[#results.other + 1] = Address(name)
        end
      end
    end
  end

  -- Curation state, read live rather than baked into the snapshot: hiding or
  -- favouriting somebody must take effect on the next redraw, not on the next
  -- roster update.
  --
  -- Favourites come from the stored state and NOT from a rescan of the live
  -- sources: a favourite who leaves the guild, or an alt whose roster has not
  -- loaded yet, must not drop out of the one list the player curated by hand.
  -- They are additive, like alts -- a favourite still appears under its natural
  -- category as well.
  if type(R) == "table" and type(R.ForEach) == "function" and type(R.Display) == "function" then
    local favSeen = {}

    R.ForEach(function(key, row)
      if not (row.fav or row.manual) then return end
      -- The character being played, favorited or added from another of his:
      -- left out here as every source leaves it out (Resolve). Its row is
      -- untouched, and it is offered again on his other characters.
      if key == me then return end
      local address = R.Display(key)
      if address == "" then return end
      local lower = h.Lower(address)
      if query ~= "" and not lower:find(query, 1, true) and not key:find(query, 1, true) then
        return
      end
      if row.fav then
        if not favSeen[key] then
          favSeen[key] = true
          results.favorites[#results.favorites + 1] = address
        end
      elseif not HeldByOffered(key) and not IsHidden(key) then
        -- A manually added recipient the player later un-favourited. No live
        -- source knows about it, so without this it would vanish from the addon
        -- entirely while still holding saved state. It gets its own list rather
        -- than being appended to Recent, which would put somebody the player has
        -- never written to at the bottom of "people you have written to".
        -- A source switched off counts as not knowing it: a name the player
        -- added is his own and stays offered.
        results.manual[#results.manual + 1] = address
      elseif hiddenOut and not HeldByOffered(key) then
        -- Hidden, and so out of the list above: a hidden match all the same.
        NoteHidden(key, address)
      end
    end)

    table.sort(results.favorites, function(a, b)
      local la, lb = h.Lower(a), h.Lower(b)
      if la == lb then return a < b end
      return la < lb
    end)

    table.sort(results.manual, function(a, b)
      local la, lb = h.Lower(a), h.Lower(b)
      if la == lb then return a < b end
      return la < lb
    end)
  end

  if rankCap then
    -- Favorites, Added by you and the game's leftovers, in their lists' A to Z
    -- (the leftovers as the client gave them), offered as the sources' were.
    for k = 1, 3 do
      local list = (k == 1 and results.favorites) or (k == 2 and results.manual) or results.other
      local bucket = (k == 1 and Rank.BUCKET.favorites) or (k == 2 and Rank.BUCKET.manual) or Rank.BUCKET.other
      for i = 1, #list do
        local low = h.Lower(list[i])
        Offer(list[i], low, bucket, i, query == "" or low:find(query, 1, true) == 1)
      end
    end
    local ranked = {}
    for i = 1, Rank.size do ranked[i] = Rank.addr[i] end
    results.ranked = ranked
  end

  return results
end
