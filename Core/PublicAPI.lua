-- Postbox :: a small public hand-off for other addons (PostboxAPI).
--
-- Another addon that helps a player send things to their alts (Mastercraft's
-- "Send materials to an alt" panel is the one asked for) cannot reach the
-- game's Send Mail page under Postbox: Postbox keeps the game's mail frame
-- hidden and never shows its Send Mail page (COMBAT_TAINT.md). So Postbox
-- offers the two things such an addon needs, and nothing else:
--
--   PostboxAPI.GetMailWindow()
--       Postbox's mail window while a mailbox is open and the window shows,
--       else nil: a frame to anchor a panel beside. Read it, anchor to it;
--       never write to it.
--
--   PostboxAPI.PrepareMail(name, subject, stacks)
--       Fills Postbox's Send tab for `name` with the given bag stacks: the
--       Send tab comes up, the To box takes the name, an empty Subject box
--       takes `subject`, and the stacks go into the attachment slots, the
--       rest waiting in the Send tab's queue, exactly as an Alt+right-click
--       sweep puts them there. The player still presses Send: this never
--       sends, never writes gold or C.O.D., never touches the game's own
--       mail frame or bag code.
--       Returns true, taken, skipped, attached -- or false and a reason
--       (below), and for "other" whom the mail is for.
--
-- Written down for other addons' authors in docs/PostboxAPI.md.
--
-- It costs nothing until called: one global table of three fields, made at
-- load. No frame, no event, no timer, no hook, no saved value. It reaches
-- into no other addon's frames: the caller hands over plain values, and
-- every one of them is checked here (types, counts, a name) before anything
-- is touched. Everything else goes through the Send tab's own paths
-- (ST.HandOffDraft, ST.SetRecipient, ST.HandOffStacks: Core/SendTab.lua).

local _, ns = ...

local API = { version = 1 }

-- The most stacks one call may hand over: ten mails' worth of slots. A
-- longer list is refused whole, not cut short.
API.MAX_STACKS = 120

-- The reasons PrepareMail answers false with, for the caller to word:
--   "combat"     the player is in combat: nothing is attached then (a pickup
--                from addon code in combat can block the action bars)
--   "closed"     no mailbox open, or Postbox's window is not up there
--   "busy"       a send, a queue pass or a collect run is under way, or
--                something is on the cursor
--   "name"       the name is not a plain character name
--   "subject"    the subject is not a short plain string
--   "stacks"     the stacks are not a list of 1 to MAX_STACKS bag stacks
--   "other"      the draft already holds items for someone else; a third
--                return is that someone, as the To box spells it
--   "money"      the draft has gold or a C.O.D. price written in
--   "nothing"    no stack was still in the bags as described, or none can
--                be mailed (the To box is filled all the same)

-- s -> s trimmed, if it is a string of `least` to `most` characters with no
-- control character and no escape ("|": links, colors, textures); else nil.
local function Plain(s, least, most)
  if type(s) ~= "string" then return nil end
  s = s:match("^%s*(.-)%s*$")
  if #s < least or #s > most then return nil end
  if s:find("[%c|\\]") then return nil end
  return s
end

-- The player's name for a character, as Recipients keys it (realm
-- included, case folded), so "Brannoc" and "brannoc-Realm" are one.
local function Key(name)
  local R = ns.Recipients
  if type(R) == "table" and type(R.Key) == "function" then
    local ok, key = pcall(R.Key, name)
    if ok and type(key) == "string" then return key end
  end
  return name
end

local function Window()
  local UI = ns.MailboxUI
  if type(UI) ~= "table" or type(UI.IsMailboxOpen) ~= "function" or not UI.IsMailboxOpen() then return nil end
  if UI._state and UI._state.preview then return nil end
  local frame = UI._frame
  if type(frame) ~= "table" or not frame:IsShown() then return nil end
  return frame
end

function API.GetMailWindow()
  return Window()
end

function API.PrepareMail(name, subject, stacks)
  if type(InCombatLockdown) == "function" and InCombatLockdown() then return false, "combat" end
  local frame = Window()
  local UI, ST = ns.MailboxUI, ns.SendTab
  local panel = frame and frame.Tabs and frame.Tabs.send
  if not (panel and type(ST) == "table" and type(ST.HandOffStacks) == "function"
      and type(ST.HandOffDraft) == "function" and type(ST.SetRecipient) == "function") then
    return false, "closed"
  end

  -- What was handed over, before anything is touched. A name: what the
  -- game allows a character name and realm to be, at most; a subject: the
  -- game's 64; stacks: a list of tables, each with a whole bag and slot.
  name = Plain(name, 2, 64)
  if not name then return false, "name" end
  if subject ~= nil then
    subject = Plain(subject, 0, 64)
    if not subject then return false, "subject" end
  end
  if type(stacks) ~= "table" then return false, "stacks" end
  local n = #stacks
  if n < 1 or n > API.MAX_STACKS then return false, "stacks" end
  for i = 1, n do
    local s = stacks[i]
    if type(s) ~= "table" or type(s.bag) ~= "number" or type(s.slot) ~= "number"
        or (s.itemID ~= nil and type(s.itemID) ~= "number")
        or (s.count ~= nil and type(s.count) ~= "number") then
      return false, "stacks"
    end
  end

  -- Nothing while a send or a run is under way, or the cursor holds an item.
  if (type(ST.IsSending) == "function" and ST.IsSending())
      or (ns.CollectTab and type(ns.CollectTab.IsRunning) == "function" and ns.CollectTab.IsRunning())
      or (ns.MailService and type(ns.MailService.IsBusy) == "function" and ns.MailService.IsBusy())
      or (type(CursorHasItem) == "function" and CursorHasItem()) then
    return false, "busy"
  end

  -- The draft: never another character's items, never a mail with gold or
  -- a price on it.
  local to, held, money = ST.HandOffDraft(panel)
  if money then return false, "money" end
  if held > 0 and to ~= "" and Key(to) ~= Key(name) then return false, "other", to end

  if type(UI.SelectTab) == "function" then UI.SelectTab("send") end
  ST.SetRecipient(panel, name)
  local box = panel.SubjectBox
  if subject and subject ~= "" and box and (box:GetText() or "") == "" then
    box:SetText(subject)
    box:SetCursorPosition(0)
  end
  -- taken: into the slots or the queue; attached: of those, in the slots
  -- as this returns (the rest wait in the queue for the same Send).
  local taken, skipped, attached = ST.HandOffStacks(panel, stacks)
  if taken == 0 then return false, "nothing" end
  return true, taken, skipped, attached or 0
end

-- The one global: the hand-off's name in other addons' code. Set once, here;
-- a table of its own, so nothing of Postbox's namespace is reachable from it.
_G.PostboxAPI = API
