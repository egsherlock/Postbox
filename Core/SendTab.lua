local _, ns = ...

-- Postbox :: the compose screen.
--
-- Address a mail (by typing with autocomplete, or by picking from categorised
-- contacts), give it a subject and a body, attach up to twelve items, attach
-- gold or mark it cash-on-delivery, see what the postage costs, and send it.
--
-- Three things in here are load-bearing and are the reason this file is
-- structured the way it is:
--
--   1. SendMail() is ASYNCHRONOUS. The draft is held until the server confirms,
--      because a mistyped recipient is the common failure and clearing on click
--      loses everything the user typed. Section 8.
--   2. The send frame's money state PERSISTS between mails. Both C.O.D. and
--      attached money are therefore set explicitly on every send, with the
--      unused one zeroed. ClearSendMail() is deliberately never called -- it
--      would detach the user's items. Section 3.
--   3. The To: box COMPLETES ITSELF as you type -- inline, from the same ranked
--      list the type-ahead popup is showing, with the auto-added tail selected
--      so the next keystroke replaces it. It completes only on an insertion at
--      the end of the text and it only ever EXTENDS what was typed, never
--      rewrites it. Section 15a, which is also where Tab-to-accept and
--      Tab-to-cycle live.
--
-- Everything drawn here sources its colour, font, metric and surface from
-- Core/Theme.lua. Nothing below introduces one of its own.

ns.SendTab = ns.SendTab or {}
local ST = ns.SendTab

-- Core/Theme.lua and Core/Locales.lua both precede this file in Postbox.toc and
-- neither is optional: without the design system there is nothing to draw with
-- and without the locale table there is nothing to write. Everything else --
-- the mail rules, the contact service, the recipient store, the window shell,
-- the optional host-UI skin -- is resolved at call time so a TOC reorder or a
-- missing skin degrades instead of erroring.
local Theme = ns.Theme
local L     = ns.L
local M     = Theme.Metrics

local function Helpers()  return ns.Helpers end
local function Contacts() return ns.ContactService end

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max

-- Forward declaration. Section 15a owns the inline completion state that lives
-- on the panel; the two places that overwrite the To: box FROM CODE -- a name
-- picked out of a list, and a draft being blanked -- both sit above it and both
-- have to drop that state, or the next keystroke would be measured against text
-- the player never typed.
local ResetInlineCompletion

-- Section 18a, the attachment queue: reached from the slot refresh (5) and
-- the send outcome (8), both of which are defined before it.
local RefreshQueueLabel, TopUpFromQueue, ContinueQueue

-------------------------------------------------------------
-- 1. Geometry, and the invariant that holds the screen together
--
-- The compose screen is a vertical stack of FIXED bands with exactly ONE
-- elastic band -- the message body -- absorbing everything left over:
--
--   margin / recipient caption + field / category bar / subject caption + field
--   / message caption / [[ MESSAGE BODY ]] / attachments / money row /
--   guidance / Send button / margin
--
-- THE INVARIANT, and it lives here and nowhere else:
--
--   Every fixed band is named below and summed by PanelHeightFor(). This
--   screen's minimum height is DERIVED from that sum plus a message body of
--   MESSAGE_MIN_LINES lines -- ST.MinPanelHeight, which Core/MailboxUI.lua
--   takes as one of the two demands the window's resize floor is the taller of
--   (the other is the collect screen's list floor). Because the floor is
--   derived rather than chosen, the window cannot be made short enough for the
--   elastic band to reach zero, so the bands cannot collide.
--
--   ADDING A BAND MEANS ADDING IT TO PanelHeightFor(). That is the entire
--   maintenance rule, and it is the only thing standing between this screen and
--   the defect it was written to kill: a hardcoded 480x400 window floor that had
--   nothing to do with the content, at which the message box was a couple of
--   pixels tall with one row of attachments and INVERTED with two -- its caption
--   landing on top of the attachment band and the field itself gone.
--
-- Every height that depends on TEXT is measured from the client's own fonts
-- rather than guessed in pixels (LineHeight below), so a locale or a host UI
-- with a taller font moves the captions, the message minimum and the window
-- floor together instead of one of the three drifting.
-------------------------------------------------------------

-- The bands' constants below live on one table, K, rather than as twenty
-- locals: this file sits near Lua 5.1's two hundred locals per chunk, and
-- has failed to load once for passing it.
local K = {}

-- Every band gap and band height below is a Theme.Metrics token or a stated
-- exception to one. Nothing here is a bare pixel count that happens to agree
-- with the design system: the panel margin is M.inset (the tab bar above and
-- the collect screen beside it use the same one), the caption-to-field gap is
-- M.labelGap, the field height is M.controlHeight and the bar is M.tileHeight.
--
-- BAND_GAP is the one that is NOT the ladder rung its old name claimed. It was
-- called SECTION_GAP while holding M.gap, which is the SIBLING step, not
-- M.sectionGap (14). It stays M.gap and is renamed to say so: this screen is
-- one continuous form from recipient to Send button rather than a set of
-- separable groups, and the places it is used -- category bar to subject
-- caption, subject field to message caption, message body to attachments
-- caption -- are band boundaries in a stack whose
-- total height is what the window's floor is derived from. Widening them to
-- M.sectionGap would raise that floor by 18px to buy grouping this screen does
-- not have, so the value is deliberate and the name now matches it.
K.BAND_GAP          = M.gap
-- The recipient field and the category bar under it are ONE control as far as
-- the eye is concerned, so the gap between them is the ladder's smallest rung
-- (M.space.hair), the same one that binds a caption to its field.
K.BAR_GAP           = M.space.hair
-- The category bar (section 13) is a row of flat tiles in a dense strip: the
-- lightest control class the theme names, and exactly what M.tileHeight is for.
-- It is declared here with the other bands because the height sum below has to
-- see it, and Theme.CreatePlate("tile") gives every tile the same height from
-- the same token.
K.BAR_H             = M.tileHeight
-- Caption to the field it names is M.labelGap everywhere. Above each caption
-- -- Subject under the category bar, Message under the subject field,
-- Attachments under the message box -- is the same band gap, so the fields
-- stand evenly spaced down the form and the bar does not crowd Subject.
K.SUBJECT_LABEL_GAP = K.BAND_GAP
K.MONEY_INPUT_H     = M.controlHeight -- the money boxes and the C.O.D. box share it
-- The money row is its tallest control plus a hair of air, not a round number:
-- it was 28px around controls of 22, and those 6px were dead space directly
-- above the Send button -- exactly the space the message box was short of.
K.MONEY_ROW_H       = K.MONEY_INPUT_H + M.tightGap  -- 28
-- Deliberately NOT M.buttonHeight (26). Send is this screen's one irreversible
-- action and the only full-width control on it; the theme's button height is
-- for the buttons that sit several to a row, and giving the primary action the
-- same weight as one of those is the hierarchy the ladder exists to express.
-- 28 is M.tabHeight -- "the heaviest control on screen" -- which is what this
-- is, and it is written out rather than borrowed from the tab token because a
-- change to the window tabs must not silently move the compose screen's floor.
K.SEND_BUTTON_H     = 28
K.GUIDANCE_GAP      = M.tightGap      -- 4

-- The guidance band above the Send button (section 7) is reserved permanently
-- rather than grown on demand: re-laying out the body while somebody is typing a
-- recipient is worse than the pixels. Two lines' worth, because the longest note
-- wraps to two at the minimum window width in the wordiest locale and a clipped
-- warning is the one thing worse than a shorter message box. MEASURED at two
-- lines rather than rounded up to 28.
K.GUIDANCE_LINES = 2

-- The message box's hard floor, in lines of its own font. TWO, and two is a
-- GUARANTEE rather than a size anybody will normally see.
--
-- It was five, on the reasoning that the compose screen's demand IS the window's
-- minimum and that minimum ships as the default, so it had to be comfortable
-- rather than merely legal. That reasoning no longer holds: the collect screen
-- publishes a floor of its own now (Core/CollectTab.lua, CT.MinPanelHeight --
-- five compact mail rows or three standard ones), the window's minimum is the
-- TALLER of the two demands, and the two land within a few pixels of each other.
-- Whichever wins, the compose screen at the window's floor has as much height as
-- the collect screen needed, and the body -- this screen's one elastic band --
-- absorbs every pixel of the surplus. In practice the box shows well more than
-- two lines; two is the number below which the bands are not permitted to go.
--
-- Lowering it is what buys the collect screen its rows without the window's
-- minimum climbing to the sum of both screens' comfortable sizes. What it costs
-- is the second reason five was chosen: at exactly two lines the wrap is ~32px,
-- which is what the classic scroll bar's two end buttons alone want, so a bar
-- forced on screen at the absolute floor would be cramped. It takes both the
-- window at its floor AND the elastic growth exhausted (section 16b) for that to
-- happen, and the bar is hidden whenever there is nothing to scroll.
K.MESSAGE_MIN_LINES = 2

-- What the message wrap gives up to its border, top and bottom. The single-line
-- fields use the same inset; the body used to use M.gap, which cost it 4px of
-- text for no visual gain.
K.BODY_PAD = M.tightGap

-- Attachments. Read the client's own limit; twelve is only the fallback.
K.SEND_SLOT_COUNT    = (type(ATTACHMENTS_MAX_SEND) == "number" and ATTACHMENTS_MAX_SEND) or 12
K.SEND_SLOTS_PER_ROW = 6
K.SLOT_SIZE          = M.slotSize            -- 36
K.SLOT_STEP_X        = K.SLOT_SIZE + M.gap     -- 42
-- A second row of slots grows the WINDOW by its height rather than stealing
-- height from the message body, so Core/MailboxUI.lua has to grow the window by
-- exactly this much. It derives the same figure from the same two metrics; the
-- two must never be written as independent literals.
K.ATTACH_ROW_STEP    = K.SLOT_SIZE + M.tightGap  -- 40
-- The queue pane's icons (section 18a): small, in a grid beside the slots,
-- in the space the slots leave; the pane takes no height of its own.
K.QUEUE_STRIP_H      = 22

K.MAX_SUGGESTIONS = 8

-- The rendered height of N lines of a text role, as the CLIENT lays them out --
-- not a pixel count chosen here. Three derived heights read this (the field
-- captions, the guidance band and the message box's floor) and all three would
-- be wrong on a client whose fonts differ.
--
-- Measured with the line breaks actually in place rather than by multiplying one
-- line's height, so whatever leading the renderer puts between lines is included
-- instead of being the reason a two-line warning clips.
--
-- One hidden font string does every measurement; each answer is cached.
local measureString
local measuredHeights = {}

local function TextHeight(role, lines)
  lines = max(1, floor(tonumber(lines) or 1))

  local key = role .. ":" .. lines
  local cached = measuredHeights[key]
  if cached then return cached end

  -- "letter": the Message box's own font where the look gives it one (the
  -- Blizzard look's letter font, Skin.LetterFont), else the body font.
  local font
  if role == "letter" then
    local skin = ns.Skin
    font = skin and type(skin.LetterFont) == "function" and skin.LetterFont() or nil
    if not font then font = Theme.FontObject("bodySmall") end
  else
    font = Theme.FontObject(role)
  end
  local height

  if not measureString and UIParent then
    measureString = UIParent:CreateFontString(nil, "BACKGROUND")
    if measureString then measureString:Hide() end
  end
  if measureString and font then
    measureString:SetFontObject(font)
    measureString:SetWordWrap(false)
    -- An ascender and a descender on every line: the tallest the role can draw.
    measureString:SetText("Ayg" .. string.rep("\nAyg", lines - 1))
    height = measureString:GetStringHeight()
  end

  if type(height) ~= "number" or height < 1 then
    -- The font object's own point size, plus the leading the renderer adds.
    -- Only reached if the measurement above is unavailable.
    local size
    if font and type(font.GetFont) == "function" then
      local _, points = font:GetFont()
      size = tonumber(points)
    end
    height = lines * ((size or 10) + 2)
  end

  height = ceil(height)
  measuredHeights[key] = height
  return height
end

-- Every field caption on this screen is one unwrapped line of the `label` role,
-- and each is given this height explicitly (CreateFieldLabel) so the stack is
-- exactly as tall as the sum below says it is.
local function LabelHeight()    return TextHeight("label", 1) end
local function GuidanceHeight() return TextHeight("secondary", K.GUIDANCE_LINES) end

-- The message wrap at its floor: MESSAGE_MIN_LINES of the box's font plus the
-- padding the wrap's border takes. The box's font is the body font, or the
-- look's own for it (the Blizzard look's letter font): measured in that one,
-- or the floor holds less than its lines.
function ST.MessageRole()
  local skin = ns.Skin
  return (skin and type(skin.LetterFont) == "function") and "letter" or "bodySmall"
end

local function MessageMinHeight()
  return TextHeight(ST.MessageRole(), K.MESSAGE_MIN_LINES) + 2 * K.BODY_PAD
end

-- The "Attachments" caption's band, above the first row of slots. The
-- caption stands at the area's top edge: the space above it is the band gap
-- the message box ends with (K.BAND_GAP), as above every other caption.
local function SlotBandTop()
  return LabelHeight() + M.tightGap
end

-- Rows of slots, with no trailing gap after the last one: the area used to
-- reserve a full ATTACH_ROW_STEP per row and so carried 4px of nothing along its
-- bottom edge.
local function ItemAreaHeight(rows)
  rows = max(1, tonumber(rows) or 1)
  return SlotBandTop() + rows * K.SLOT_SIZE + (rows - 1) * M.tightGap
end

-- Panel top down to the top of the message wrap.
local function TopBands()
  local caption = LabelHeight()
  return M.inset
       + caption + M.labelGap + M.controlHeight          -- recipient
       + K.BAR_GAP + K.BAR_H                                 -- category bar
       + K.SUBJECT_LABEL_GAP + caption + M.labelGap + M.controlHeight  -- subject
       + K.BAND_GAP + caption + M.labelGap                 -- message caption
end

-- The attachment area's bottom edge down to the panel's.
local function BottomBands()
  return M.tightGap + K.MONEY_ROW_H
       + M.tightGap + GuidanceHeight()
       + K.GUIDANCE_GAP + K.SEND_BUTTON_H
       + M.inset
end

-- THE SUM. Every fixed band, plus whatever the message body is given.
local function PanelHeightFor(bodyHeight, rows)
  return TopBands()
       + bodyHeight
       + K.BAND_GAP                    -- message body to attachments
       + ItemAreaHeight(rows)
       + BottomBands()
end

-- The panel height at which the message body is exactly at its floor. Public:
-- Core/MailboxUI.lua adds the window's own chrome to the taller of this and the
-- collect screen's own floor, so the window can never be dragged below what
-- either screen needs.
--
-- `rows` is the attachment rows currently showing, and the shell asks with the
-- live count: a second row of slots raises this by exactly the row it added, so
-- the window that grew to seat it cannot then be dragged back down onto the
-- message box.
function ST.MinPanelHeight(rows)
  return ceil(PanelHeightFor(MessageMinHeight(), rows))
end

-------------------------------------------------------------
-- 2. Small shared helpers
-------------------------------------------------------------

local POPUP_KEY = "POSTBOX_SEND_NOTICE"

-- The client's own dialog: it sits above everything, is keyboard-dismissable
-- and needs no skinning. Chat is the fallback only where the API is absent.
local function PopupNotice(message)
  local text = tostring(message or "")
  if type(StaticPopup_Show) == "function" and type(StaticPopupDialogs) == "table" then
    if not StaticPopupDialogs[POPUP_KEY] then
      StaticPopupDialogs[POPUP_KEY] = {
        text = "%s",
        button1 = L["POPUP_OK"],
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        -- No preferredIndex: STATICPOPUP_NUMDIALOGS no longer exists, and 12.x's
        -- StaticPopup does not read the field -- dialogs come from a shared
        -- pool, first free frame. See Core/CollectTab.lua's note.
      }
    end
    StaticPopup_Show(POPUP_KEY, text)
    return
  end
  if ns.Print then ns.Print(text) end
end

-- A question with the same standing. `onConfirm` runs on the accept button
-- and on nothing else; Escape and the cancel button just close it. Without
-- the client's dialogs there is no way to ask, so the answer is taken as no
-- and the message says why nothing happened. `key`: a dialog of its own, for
-- a question whose accept button reads otherwise than Send's.
local function PopupConfirm(message, acceptLabel, onConfirm, key)
  local text = tostring(message or "")
  if type(StaticPopup_Show) == "function" and type(StaticPopupDialogs) == "table" then
    key = key or "POSTBOX_SEND_CONFIRM"
    if not StaticPopupDialogs[key] then
      StaticPopupDialogs[key] = {
        text = "%s",
        button1 = acceptLabel,
        button2 = L["SEND_RUN_CANCEL"],
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        OnAccept = ns.Guard(function(_, data)
          if type(data) == "table" and type(data.onConfirm) == "function" then data.onConfirm() end
        end),
      }
    end
    StaticPopup_Show(key, text, nil, { onConfirm = onConfirm })
    return
  end
  if ns.Print then ns.Print(text) end
end

-- The live compose panel, or nil before the first mailbox has been opened.
--
-- There is one window and therefore one compose screen, but nothing outside the
-- shell holds a reference to it, so every entry point that is called from
-- elsewhere -- a reply from the mail detail, the recipient manager changing a
-- favourite, the resize grip releasing -- has to find it the same way.
local function ActivePanel()
  local UI = ns.MailboxUI
  local frame = UI and UI._frame
  return frame and frame.Tabs and frame.Tabs.send or nil
end

-- A frame whose size comes only from its anchors reports 0 until the first
-- layout pass, and this screen must be correct on the FIRST paint (nothing may
-- jump into place a frame after the window opens). `inset` is what the frame
-- gives up against its parent on each side, so the fallback is exact rather
-- than approximate.
local function ResolvedWidth(frame, parent, inset)
  local width = frame and type(frame.GetWidth) == "function" and frame:GetWidth() or 0
  if type(width) == "number" and width > 1 then return width end

  width = parent and type(parent.GetWidth) == "function" and parent:GetWidth() or 0
  if type(width) == "number" and width > 1 then return max(0, width - 2 * (inset or 0)) end

  return 0
end

-------------------------------------------------------------
-- 3. What is currently composed, and the money-state discipline
--
-- These readers are used by the guidance line on every keystroke AND by the
-- send itself, so they live in one place: a note that disagreed with what
-- actually goes into the mail would be worse than no note at all.
-------------------------------------------------------------

-- Items sitting in the send frame's attachment slots.
local function SlotHasItem(i)
  if type(HasSendMailItem) == "function" then
    return HasSendMailItem(i) and true or false
  elseif type(GetSendMailItem) == "function" then
    return GetSendMailItem(i) ~= nil
  end
  return false
end

local function AttachmentCount()
  local n = 0
  for i = 1, K.SEND_SLOT_COUNT do
    if SlotHasItem(i) then n = n + 1 end
  end
  return n
end

-- The name of the first attached item, or nil with nothing attached. A mail
-- sent with no subject is titled after it, as the client's own send frame
-- titles one -- "Void-Touched Drums" over "No subject" -- and the subject's ghost
-- text shows that title while the box is empty, so nothing is a surprise.
local function FirstAttachmentName()
  if type(GetSendMailItem) ~= "function" then return nil end
  for i = 1, K.SEND_SLOT_COUNT do
    local name = GetSendMailItem(i)
    if type(name) == "string" and name ~= "" then return name end
  end
  return nil
end

-- The quick-attach watcher (Core/MailboxUI.lua 5b) flips to this tab when the
-- count grows while the collect screen is up. It reads the count from here so
-- the two modules cannot disagree about what an attachment is.
function ST.GetAttachmentCount()
  return AttachmentCount()
end

-- The three money boxes as copper. What that copper MEANS depends on the
-- C.O.D. tick: attached gold when it is off, the price the recipient pays when
-- it is on.
local function ComposedCopper(panel)
  if not panel or not panel.GoldBox then return 0 end
  local gold   = tonumber(panel.GoldBox:GetText()) or 0
  local silver = (panel.SilverBox and tonumber(panel.SilverBox:GetText())) or 0
  local copper = (panel.CopperBox and tonumber(panel.CopperBox:GetText())) or 0
  return gold * 10000 + silver * 100 + copper
end

local function IsCODArmed(panel)
  return (panel and panel.CODCheck and panel.CODCheck:GetChecked()) and true or false
end

-- Whether the game takes C.O.D. mail just now. Forever's client asks
-- C_Mail.IsCODEnabled and grays its own C.O.D. button while the server has
-- it switched off, saying COD_DISABLED ("Cash on Delivery is currently
-- disabled."); a send that tries anyway is answered "Internal mail database
-- error.". Retail has no such switch: there it is always on.
function ST.CODAllowed()
  local api = C_Mail
  if type(api) ~= "table" or type(api.IsCODEnabled) ~= "function" then return true end
  local ok, on = pcall(api.IsCODEnabled)
  return not ok or on ~= false
end

-- Zero the send frame's money/C.O.D. state.
--
-- Blizzard's send frame keeps whatever C.O.D. and attached-money values were
-- last set until something resets them, and Postbox never calls
-- ClearSendMail() -- that would detach the user's items. So a half-composed
-- C.O.D. mail that is abandoned must not be able to leave its value behind for
-- the next one. Attachments are deliberately left alone; only money is cleared.
local function ClearSendMailMoneyState()
  if type(SetSendMailCOD) == "function" then SetSendMailCOD(0) end
  if type(SetSendMailMoney) == "function" then SetSendMailMoney(0) end
end

-- Blank every composed field. Shared by ST.Reset and by the post-send cleanup,
-- which only runs once the send is KNOWN to have succeeded. What a box keeps
-- after a send is its pin's (section 19a, Pin.Fill), put back after this.
local function ClearDraftFields(panel)
  if not panel then return end
  panel.ToBox:SetText("")
  panel.ToBox:SetCursorPosition(0)
  ResetInlineCompletion(panel, "")
  panel.SubjectBox:SetText("")
  panel.SubjectBox:SetCursorPosition(0)
  panel.BodyBox:SetText("")
  panel.BodyBox:SetCursorPosition(0)
  panel.GoldBox:SetText("")
  panel.SilverBox:SetText("")
  panel.CopperBox:SetText("")
  if panel.CODCheck then panel.CODCheck:SetChecked(false) end
  -- The placeholders answer to OnTextChanged, which SetText fires; this is only
  -- belt and braces for a field that was already empty.
  if panel.SubjectPlaceholder then panel.SubjectPlaceholder:Show() end
  if panel.BodyPlaceholder then panel.BodyPlaceholder:Show() end
end

-------------------------------------------------------------
-- 4. Refresh coalescing
--
-- Attaching one item can fire MAIL_SEND_INFO_UPDATE, ITEM_LOCK_CHANGED and
-- BAG_UPDATE within a few frames, and every one of them wants the slots
-- re-synced, the postage re-priced and the bag overlays re-marked. The previous
-- build answered each with its own C_Timer.After(0.05 / 0.1 / 0.15) -- a guess
-- at when the server had finished, one closure per event, and up to three
-- ContainerFrame_UpdateAll passes for one click.
--
-- Instead: mark what is stale and drain it once on the next frame. Events are
-- facts, so the events still drive it; only the *timing* guess is gone.
--
-- A hidden panel is never repainted. Its flags are kept and drained on show.
-------------------------------------------------------------

-- Forward declarations for the passes this coalescer drains that are defined
-- further down, next to the widgets they touch (sections 15b and 16b), plus the
-- one the category bar shares with the picker (section 14).
local ApplyElasticHeight, ContactsChanged, RefreshCategoryEmptiness

local function Drain(panel)
  panel._drainScheduled = false
  local dirty = panel._dirty
  if not dirty then return end

  -- Nothing on a hidden tab is worth repainting, and the bag overlays are
  -- already unmarked. Keep the flags: OnShow drains them.
  if not panel:IsShown() then return end

  if dirty.slots then
    dirty.slots = nil
    ST.RefreshAttachmentSlots(panel)
  end
  if dirty.bags then
    dirty.bags = nil
    ST.UpdateBagOverlays()
  end
  if dirty.cost then
    dirty.cost = nil
    ST.UpdateSendCost(panel)
  end
  if dirty.guidance then
    dirty.guidance = nil
    ST.UpdateSendGuidance(panel)
  end
  if dirty.contacts then
    dirty.contacts = nil
    ContactsChanged(panel)
  end
  -- Last, and deliberately: the window's height has to be asked for AFTER
  -- everything that can change how much room the message box has.
  if dirty.body then
    dirty.body = nil
    ApplyElasticHeight(panel)
  end
end

local function Invalidate(panel, what)
  if not panel then return end
  local dirty = panel._dirty
  if not dirty then dirty = {}; panel._dirty = dirty end
  dirty[what] = true
  -- What a slot's mark is judged from may have moved (ST.JudgeClientBags):
  -- every cause but the send frame's own news (ST._bagsNews), which moves
  -- nothing in a bag that ITEM_LOCK_CHANGED or BAG_UPDATE does not say.
  if what == "bags" and not ST._bagsNews then ST._markGen = ST._markGen + 1 end

  if panel._drainScheduled then return end
  panel._drainScheduled = true
  -- One drain per frame, and one callback per panel for every drain (the
  -- collect list's refresh keeps its own the same way).
  local run = panel._drainRun
  if not run then
    run = function() Drain(panel) end
    panel._drainRun = run
  end
  C_Timer.After(0, run)
end

-- The C.O.D. box follows the game's switch (ST.CODAllowed): grayed, and
-- unticked, while the game has C.O.D. off, as the game's own button is.
-- Asked when the box is made and each time the tab shows; the press asks
-- again (DoSendMail).
function ST.SyncCOD(panel)
  local cod = panel and panel.CODCheck
  if not cod then return end
  local allowed = ST.CODAllowed()
  if not allowed and cod:GetChecked() then
    cod:SetChecked(false)
    Invalidate(panel, "guidance")
  end
  cod:SetEnabled(allowed)
  -- Painted at each show while off, so a skin or a palette that painted
  -- after it is answered; put back once when it comes on again. Where the
  -- game has no switch (Retail) this is one comparison and paints nothing.
  if not allowed or cod.__pbCODOff then ST.PaintCODOff(cod, not allowed) end
end

-- The look of the switched-off box, as the game's own mail window draws
-- its C.O.D. button (Disable() and its label in GRAY_FONT_COLOR): the
-- label in the look's disabled gray, the box's art as it is. Postbox's
-- "can't be mailed" lock (Lib/InventoryLock.lua) stands in the empty box,
-- in the same gray, on a holder of its own over the box so no skin's pass
-- over the box's own textures fades it; it takes no room. Made the first
-- time C.O.D. is off, so Retail never makes it.
function ST.PaintCODOff(cod, off)
  cod.__pbCODOff = off
  local label = cod.text
  if label then
    label:SetAlpha(1)
    if off then ST.CODGray(label) else Theme.SetColor(label, "accent") end
  end
  local lock = cod.__pbLock
  if off and not lock then
    local holder = CreateFrame("Frame", nil, cod)
    holder:SetAllPoints(cod)
    lock = holder:CreateTexture(nil, "OVERLAY")
    local IL = ns.Core and ns.Core.InventoryLock
    lock:SetTexture(IL and IL.LOCK_TEXTURE or "Interface\\PetBattles\\PetBattle-LockIcon")
    local size = IL and IL.LOCK_SIZE or 14
    lock:SetSize(size, size)
    lock:SetPoint("CENTER", cod, "CENTER", 0, 0)
    if type(lock.SetDesaturated) == "function" then lock:SetDesaturated(true) end
    cod.__pbLock = lock
  end
  if not lock then return end
  if off then
    ST.CODGray(lock)
    lock:SetAlpha(1)
  end
  lock:GetParent():SetShown(off)
end

-- A text or texture in the look's disabled gray: the game's own
-- (GameFontDisable, GRAY_FONT_COLOR's 0.5) in the game's look, the
-- palette's textDisabled in a style of Postbox's or a host UI's.
function ST.CODGray(region)
  if Theme.NativeLook and Theme.NativeLook() then
    local r, g, b = 0.5, 0.5, 0.5
    local font = _G.GameFontDisable
    if font and type(font.GetTextColor) == "function" then
      local fr, fg, fb = font:GetTextColor()
      if type(fr) == "number" and type(fg) == "number" and type(fb) == "number" then r, g, b = fr, fg, fb end
    end
    if region:IsObjectType("FontString") then
      Theme.SetTextRGB(region, r, g, b)
    else
      region:SetVertexColor(r, g, b, 1)
    end
  else
    Theme.SetColor(region, "textDisabled")
  end
end

-------------------------------------------------------------
-- 5. Attachment slots
--
-- One item slot: native empty-slot art, the icon, a stack count, a hover
-- highlight and an item tooltip. Nothing opaque is drawn over the art -- the
-- previous build laid down the art, shaded it, and then applied a full-alpha
-- card surface above both, so the art was dead pixels. Both host-UI skins
-- zeroed that texture, which is why it was never seen on a skinned setup.
--
-- Slots are NOT tagged __postboxPanel: an item slot with complete native art is
-- not one of the addon's themed containers. Theme.ApplySlot gives it the card
-- BORDER and nothing else.
-------------------------------------------------------------

-- Two shapes this file draws over and over: a texture held a fixed distance
-- inside its owner on every side, and the crop the client applies to icon art.
-- Blizzard's icon files carry their own border, and every icon in the game is
-- drawn with the outer 8 per cent cut away; a slot that skipped it would sit
-- visibly boxed-in beside the bags.
local function InsetTexture(texture, owner, inset)
  texture:SetPoint("TOPLEFT", owner, "TOPLEFT", inset, -inset)
  texture:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -inset, inset)
end

local function CropIconBorder(texture)
  texture:SetTexCoord(0.08, 0.92, 0.08, 0.92)
end

local function CreateAttachmentSlot(parent, slotIndex)
  local slot = CreateFrame("Button", nil, parent, "BackdropTemplate")
  slot:SetSize(K.SLOT_SIZE, K.SLOT_SIZE)

  local col = (slotIndex - 1) % K.SEND_SLOTS_PER_ROW
  local row = floor((slotIndex - 1) / K.SEND_SLOTS_PER_ROW)
  slot:SetPoint("TOPLEFT", parent, "TOPLEFT",
                M.inset + col * K.SLOT_STEP_X,
                -SlotBandTop() - row * K.ATTACH_ROW_STEP)

  -- Under the item, outwards from the frame edge: the client's own empty-slot
  -- art, then a shade to lift an icon off it, then the skin's own border.
  slot.SlotBg = slot:CreateTexture(nil, "BACKGROUND", nil, -1)
  slot.SlotBg:SetAllPoints()
  slot.SlotBg:SetTexture("Interface\\PaperDoll\\UI-Backpack-EmptySlot")
  CropIconBorder(slot.SlotBg)

  -- The shade is light on purpose: it has to let an item icon read against the
  -- slot art, not curtain the art off. `slotShade` exists in the palette for
  -- this one consumer, and anything opaque there loses the art again.
  slot.Shade = slot:CreateTexture(nil, "BACKGROUND", nil, 0)
  InsetTexture(slot.Shade, slot, 2)
  Theme.FillColor(slot.Shade, "slotShade")

  Theme.ApplySlot(slot)

  -- Hover feedback on its own layer, so the client shows and hides it and this
  -- file owns no mouse script for it.
  local highlight = slot:CreateTexture(nil, "HIGHLIGHT")
  highlight:SetAllPoints()
  highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
  highlight:SetBlendMode("ADD")

  -- The item and its stack size. Both start hidden: an empty slot is the
  -- ordinary state, and RefreshAttachmentSlots is the only thing that reveals
  -- them.
  slot.Icon = slot:CreateTexture(nil, "ARTWORK")
  InsetTexture(slot.Icon, slot, 3)
  CropIconBorder(slot.Icon)
  slot.Icon:Hide()

  slot.Count = Theme.CreateText(slot, "numberSmall")
  slot.Count:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -2, 2)
  slot.Count:SetJustifyH("RIGHT")
  slot.Count:Hide()

  -- Right-click is what detaches, so the button has to accept both; the slot
  -- number rides on the frame because the handlers are shared across the band.
  slot.slotIndex = slotIndex
  slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")

  return slot
end

local function SyncAttachmentSlot(slot, slotIndex)
  if type(GetSendMailItem) ~= "function" then
    slot.Icon:Hide()
    slot.Count:Hide()
    slot.itemLink = nil
    return false
  end

  local name, _, texture, count, quality = GetSendMailItem(slotIndex)
  if not (name and texture) then
    slot.Icon:Hide()
    slot.Count:Hide()
    slot.itemLink = nil
    -- An empty slot wears its plain edge again.
    Theme.SlotQuality(slot, nil, 0)
    return false
  end

  -- The item's quality on the slot, as the game's Send Mail frames it.
  Theme.SlotQuality(slot, quality, 0)
  slot.Icon:SetTexture(texture)
  slot.Icon:SetDesaturated(false)
  slot.Icon:Show()
  slot.itemLink = (type(GetSendMailItemLink) == "function") and GetSendMailItemLink(slotIndex) or nil

  if count and count > 1 then
    slot.Count:SetText(count)
    slot.Count:Show()
  else
    slot.Count:Hide()
  end
  return true
end

-- Re-reads every slot from the send frame and reveals exactly as many boxes as
-- the user needs to see. Never assumes slot n still holds what it held a moment
-- ago: attaching and detaching compacts the others.
function ST.RefreshAttachmentSlots(panel)
  if not panel or not panel.ItemSlots then return end

  -- A slot that has just come free is the queue's to fill (section 18a).
  -- Before the read below, so the slots are drawn as they now stand.
  if TopUpFromQueue then TopUpFromQueue(panel) end
  if RefreshQueueLabel then RefreshQueueLabel(panel) end
  -- The subject an empty box will send under (see FirstAttachmentName), in
  -- the words the send uses (DoSendMail).
  if panel.SubjectPlaceholder then
    panel.SubjectPlaceholder:SetText(FirstAttachmentName() or L["DEFAULT_NO_SUBJECT"])
  end

  local highest, filled = 0, 0
  for i = 1, K.SEND_SLOT_COUNT do
    local slot = panel.ItemSlots[i]
    if slot and SyncAttachmentSlot(slot, i) then
      highest = i
      filled = filled + 1
    end
  end
  -- "Attachments 3/12": how full the mail is, which is also how close the
  -- next right-click is to going to the queue instead.
  if panel.AttachLabel then
    panel.AttachLabel:SetText(string.format("%s %d/%d", L["LABEL_ATTACHMENTS"], filled, K.SEND_SLOT_COUNT))
    -- The kinds key stands at the caption's end, which moves with the count
    -- (section 18b).
    if ST.Kind then ST.Kind.Place(panel) end
  end
  ST.SyncClear(panel)
  -- The form since this visit's last send (19a): an item attached after
  -- it is the next mail begun.
  if panel._sentTo then ST.Pin.NoteSlots(panel, filled) end

  -- One full row by default, then one trailing empty slot as attachments grow,
  -- up to the client's limit: 6 boxes at 0-5 attached, 7 once the row fills,
  -- ... 12 once 11 are attached.
  local visible = min(K.SEND_SLOT_COUNT, max(K.SEND_SLOTS_PER_ROW, highest + 1))
  -- What the attachments ask for, which a press of several mails holds
  -- (ST.HoldBegin).
  panel._attachBoxes = visible
  -- Through a press of several mails the boxes shown at the press stand:
  -- the slots empty and refill in place between mails, so the window keeps
  -- its height until the press ends (and, after its last mail, until the
  -- pointer leaves Send: ST.HoldSettle).
  local held = panel._runBoxes
  -- A net under the button's OnLeave: rows left held for a pointer on Send
  -- go at the first refresh that finds the pointer elsewhere.
  if held and panel._holdLeave then
    local button = panel.FillButton
    if not (button and button:IsMouseOver()) then
      ST.HoldEnd(panel, true)
      held = nil
    end
  end
  if held and held > visible then visible = held end
  for i = 1, K.SEND_SLOT_COUNT do
    local slot = panel.ItemSlots[i]
    if slot then slot:SetShown(i <= visible) end
  end

  local rows = ceil(visible / K.SEND_SLOTS_PER_ROW)
  panel._attachRows = rows
  if panel.ItemArea then
    panel.ItemArea:SetHeight(ItemAreaHeight(rows))
  end
  -- The queue pane's grid depends on the rows beside it.
  if ST.RefreshQueueStrip then ST.RefreshQueueStrip(panel) end

  -- A second row makes the WINDOW taller rather than stealing height from the
  -- message body, and raises the window's FLOOR by the same amount so it cannot
  -- then be dragged back down onto the body. Only while this tab is actually
  -- shown: a background refresh must not resize the window out from under the
  -- collect screen.
  local UI = ns.MailboxUI
  if panel:IsShown() and UI and UI.SetAttachmentRows then
    UI.SetAttachmentRows(rows)
  end

  -- The body is anchored above the area that just changed height.
  ST.ApplyBodyBounds(panel)
  -- The row moved the window's bottom edge down the screen, so how much of the
  -- message fits -- and how much room there is left to grow into -- has to be
  -- re-asked. Coalesced rather than immediate: the layout it measures has not
  -- settled yet.
  Invalidate(panel, "body")

  -- Every path that changes the attachments comes through here, so this is the
  -- one place the guidance line has to be re-asked for them.
  ST.UpdateSendGuidance(panel)
end

-------------------------------------------------------------
-- 6. Postage
-------------------------------------------------------------

-- How many mails one press of Send posts: the one in the slots, plus a
-- mail per twelve queued items (section 18a).
local function MailsInPress(panel)
  local queue = panel and panel._queue
  local waiting = queue and #queue or 0
  if waiting == 0 then return 1 end
  return 1 + math.ceil(waiting / K.SEND_SLOT_COUNT)
end

-- Postage for everything one press posts: the client's price for the mail
-- in the slots, plus the same per-item rate for each queued item. The rate
-- is read off the price rather than assumed: every queued mail carries at
-- least one item, so the base charge for an empty mail never enters into it.
local function RunPostage(panel)
  if type(GetSendMailPrice) ~= "function" then return 0 end
  local cost = GetSendMailPrice() or 0
  local queue = panel and panel._queue
  local waiting = queue and #queue or 0
  if waiting == 0 or cost <= 0 then return cost end
  local perItem = cost / math.max(1, AttachmentCount())
  return cost + perItem * waiting
end

function ST.UpdateSendCost(panel)
  local label = panel and panel.SendCostLabel
  if not label then return end

  if type(GetSendMailPrice) ~= "function" then
    label:SetText("")
    return
  end

  -- The press, not just the mail: with items queued, one press posts
  -- several, and the figure is for all of them -- the same total the
  -- confirmation quotes.
  local cost = RunPostage(panel)
  if cost <= 0 then
    -- Nothing composed yet. Say nothing rather than invent an amount: the
    -- previous build substituted 30 copper, which was a number the user had no
    -- way to check.
    label:SetText("")
    return
  end

  -- Postage is not an error. It used to be wrapped in a red escape, so normal
  -- 30-copper postage read as a failure; the label's own `secondary` role now
  -- carries it.
  -- The coins sized and placed for the label's font (CollectTab's RV.Coins).
  local rules = ns.CollectTab and ns.CollectTab.RowRules
  local coins = rules and rules.Coins and rules.Coins(label) or nil
  label:SetText(L["LABEL_SEND_COST"] .. ns.Core.Formatting.FormatMoneyIcons(cost, nil, nil, coins))
end

-------------------------------------------------------------
-- 7. Send guidance
--
-- One quiet line above the Send button saying what the game is going to do with
-- this mail: when it should turn up and -- for the cases Postbox can call with
-- confidence -- that it may not turn up at all. "Why hasn't my mail arrived"
-- and "why did my cross-realm mail bounce" are the two questions the mail UI
-- has never answered, and both are answerable here, before the send.
--
-- Core/MailRules.lua owns every rule and cites its source for each; this
-- function only paints what that module returns. It NEVER disables the Send
-- button and never refuses anything -- see MailRules' header for why a false
-- refusal is the expensive mistake.
--
-- It reads the composed state through the same helpers DoSendMail uses.
-------------------------------------------------------------

-- Grey for "here is what will happen", amber for "this may not work". Not red:
-- red in this window means an error that has already happened, and nothing here
-- has happened yet.
local GUIDANCE_TOKEN = {
  info = "textSecondary",
  warn = "warning",
}

-- Reused rather than rebuilt on every keystroke.
local guidanceCtx = {}

function ST.UpdateSendGuidance(panel)
  local label = panel and panel.GuidanceLabel
  if not label then return end

  -- The client is asking about a queued item (section 18a). That is the one
  -- thing on this screen waiting on the player, so it is the line, in the
  -- warning tone, until it is answered.
  if ST.QueueAwaitingAnswer and ST.QueueAwaitingAnswer() then
    label:SetText(L("GUIDE_QUEUE_ASK", (ST.QueueAskedItem and ST.QueueAskedItem()) or "?"))
    Theme.SetColor(label, GUIDANCE_TOKEN.warn)
    ST.HideSentLink(panel)
    return
  end

  -- Blizzard is asking the player to confirm a send of Postbox's before it
  -- goes (section 8c): the same, until it is answered.
  if ST.Asking(panel) then
    label:SetText(L["GUIDE_SEND_ASK"])
    Theme.SetColor(label, GUIDANCE_TOKEN.warn)
    ST.HideSentLink(panel)
    return
  end

  -- The server refused the last send to this recipient in words of its own
  -- that the line can carry (World of Warcraft: Forever's mail rules, ST.
  -- OnSendRefusal): they stay, in the warning tone, until the recipient
  -- changes.
  local refusal = ST.refusal
  if refusal then
    if refusal.panel == panel and refusal.to == panel.ToBox:GetText() then
      label:SetText(refusal.text)
      Theme.SetColor(label, GUIDANCE_TOKEN.warn)
      ST.HideSentLink(panel)
      return
    end
    ST.refusal = nil
  end

  -- What the last press sent, while the draft is as it left it (8d).
  if ST.PaintSentLine(panel, label) then return end

  local MR = ns.MailRules
  local assessment
  if type(MR) == "table" and type(MR.Inspect) == "function" then
    guidanceCtx.items = AttachmentCount()
    guidanceCtx.money = ComposedCopper(panel)
    guidanceCtx.cod   = IsCODArmed(panel)
    assessment = MR.Inspect(panel.ToBox:GetText(), guidanceCtx)
  end

  local note = assessment and assessment.guidance
  if not note then
    -- Nothing worth saying (no recipient yet, or a plain letter to somebody on
    -- this realm) leaves the band empty rather than filling it with filler. A
    -- line that is always on screen is a line nobody reads.
    label:SetText("")
    return
  end

  -- note.text is Blizzard's own words for the rule, where the client has
  -- them; note.value is a format argument where the rule quotes a number
  -- (the C.O.D. cap), and ns.L's __call is the formatting form.
  if note.text then
    label:SetText(note.text)
  elseif note.value ~= nil then
    label:SetText(L(note.key, note.value))
  else
    label:SetText(L[note.key])
  end

  Theme.SetColor(label, GUIDANCE_TOKEN[note.severity] or GUIDANCE_TOKEN.info)
end

-------------------------------------------------------------
-- 8. The send lifecycle
--
-- SendMail() is asynchronous: MAIL_SEND_SUCCESS or MAIL_FAILED arrives a moment
-- later. Clearing the composed draft before we know which one came back loses
-- everything the user typed when the send fails -- and a mistyped recipient is
-- the common case -- so the draft is held until success is CONFIRMED.
--
-- Neither event is guaranteed to arrive, so a timeout always restores the UI to
-- a usable state; it just keeps the draft rather than clearing it. Worst case
-- the user sees a still-filled form for a mail that did go out, which they can
-- see in their sent history and clear themselves. The reverse is unrecoverable.
-------------------------------------------------------------

local SEND_TIMEOUT = 10

-- { panel = <frame>, toName = <string>, token = <number> } while in flight.
local pendingSend = nil
local sendToken = 0

-- "Send mail", or "Send 3 mails" when the attachment queue (section 18a)
-- means one press posts more than one.
local function SendButtonCaption(panel)
  local mails = MailsInPress(panel)
  if mails > 1 then return ns.Plural("BTN_SEND_MAILS", mails) end
  return L["BTN_SEND_MAIL"]
end

-- `ahead`: between two mails of a run, the mail about to go is named (as
-- Q.HoldButton names it while a pass fills it), one past the one just sent.
local function SetSendButtonBusy(panel, busy, ahead)
  local button = panel and panel.FillButton
  if not button then return end
  if busy then
    if button.Disable then button:Disable() end
    local run = panel._run
    if run and run.total > 1 then
      button:SetText(L("BTN_SEND_RUN_PENDING", math.min(run.index + (ahead and 1 or 0), run.total), run.total))
    else
      button:SetText(L["BTN_SEND_MAIL_PENDING"])
    end
  else
    if button.Enable then button:Enable() end
    button:SetText(SendButtonCaption(panel))
  end
  ST.FitSendHint(panel)
  ST.SyncClear(panel)
end

-- Drop the in-flight bookkeeping WITHOUT touching the draft. Used by ST.Reset,
-- so a mailbox close/open cycle can never leave the Send button stuck disabled.
local function AbandonPendingSend(panel)
  if pendingSend and (not panel or pendingSend.panel == panel) then
    -- A question Blizzard was asking about it goes with it (8c), and so
    -- does the send: the client drops a mail it is still asking about.
    local wasAsking = pendingSend.asking
    if wasAsking then ST.EndAsk(pendingSend, "closed") end
    -- On Forever any other send still with the server when the box closes,
    -- in its first SEND_TIMEOUT or waited for since (ST.KeepWaiting), may
    -- yet arrive: the draft is put aside and comes back on the next visit,
    -- so say what retail's timeout says before it can be sent twice.
    if ns.IsForever and not wasAsking then PopupNotice(L["MSG_SEND_TIMEOUT"]) end
    pendingSend = nil
  end
  ST.ask.after, ST.ask.later = nil, nil
  if panel then SetSendButtonBusy(panel, false) end
end

-- The window's progress line under the title bar (MailboxUI 3b), for a
-- press of two mails or more (his f89 F05 answer: from two on Send, as
-- the mails and their items going is what wants saying; All mail keeps
-- its three). Begun at the press, stepped as each mail's success arrives
-- (the count the button and the title bar give), ended when the press
-- ends: run out to the end and glowing once every mail has gone, faded
-- where it stands, with nothing said, when it stops short (failed, timed
-- out, not accepted, C.O.D. ticked mid-run, a late answer after a new
-- draft, the queue emptied or unattachable). The mailbox closing drops it
-- with the window's status. It is named "send", so an All mail run going
-- on meanwhile neither moves it nor is moved by it.
ST.LINE_FLOOR = 2
function ST.LineBegin(mails)
  local UI = ns.MailboxUI
  if not (UI and UI.RunLineBegin) then return end
  -- A press begun while the last one's line still runs ends that one.
  UI.RunLineEnd(nil, nil, nil, nil, nil, "send")
  UI.RunLineBegin(mails, ST.LINE_FLOOR, "send")
end
function ST.LineStep(run)
  local UI = ns.MailboxUI
  if run and UI and UI.RunLineStep then UI.RunLineStep(run.index, run.total, "send") end
end
function ST.LineEnd()
  local UI = ns.MailboxUI
  if UI and UI.RunLineEnd then UI.RunLineEnd(nil, nil, nil, nil, nil, "send") end
end

-- The slot rows through a press of several mails (his f93 S01 pick, "Hold
-- until you move off Send"). The boxes shown at the press stand until the
-- press ends (panel._runBoxes, read by RefreshAttachmentSlots), so the
-- window neither drops a row nor grows it back between two mails. They go,
-- with one refresh, wherever the run ends: the last mail's settle, and
-- every way it stops short (each beside its ST.LineEnd). After the last
-- mail, with the pointer still on Send, they stay until it leaves the
-- button (the OnLeave hooked in BuildSendControls), the tab hides or the
-- next press begins, so nothing moves under the pointer. No timer.
function ST.HoldBegin(panel, mails)
  panel._holdLeave = nil
  panel._runBoxes = (mails > 1) and panel._attachBoxes or nil
end
-- Lets the boxes go. `quiet`: the caller refreshes the slots itself.
function ST.HoldEnd(panel, quiet)
  if not (panel and panel._runBoxes) then return end
  panel._runBoxes, panel._holdLeave = nil, nil
  if not quiet then Invalidate(panel, "slots") end
end
-- The last mail's settle (`last`), or a run settled short of it.
function ST.HoldSettle(panel, last)
  if not panel._runBoxes then return end
  local button = panel.FillButton
  if last and panel:IsShown() and button and button:IsMouseOver() then
    panel._holdLeave = true
    return
  end
  ST.HoldEnd(panel)
end

-- The draft after the LAST mail of a press has gone: blanked, apart from
-- the boxes this character has pinned. `last`: the press's own last mail
-- (FinishSend), rather than a run settled short of it (ContinueQueue).
local function SettleDraftAfterSuccess(panel, last)
  panel._run = nil
  ST.LineEnd()
  ST.HoldSettle(panel, last)
  -- The press is over: the button is the player's again (it stayed busy
  -- between the run's mails, FinishSend).
  SetSendButtonBusy(panel, false)
  ClearDraftFields(panel)
  -- A pinned box takes its pinned words again (19a), before the line below
  -- reads the draft as it now stands.
  ST.Pin.Fill(panel)
  -- What the send left in the form, for the next visit's start (19a).
  ST.Pin.NoteSent(panel)
  ClearSendMailMoneyState()
  -- The guidance line says what went, from the draft as it now stands (8d).
  ST.SentSettled(panel)
end

-- outcome: "success" | "failed" | "timeout" | "canceled"
local function FinishSend(outcome)
  local pending = pendingSend
  if not pending then return end
  -- A send Blizzard asked the player about: what the outcome means is the
  -- answer's (section 8c), and nothing ends it while the question stands.
  if pending.asked then
    outcome = ST.AskedOutcome(pending, outcome)
    if not outcome then return end
  end
  -- A send the server is slow to answer is still with it (ST.KeepWaiting).
  if outcome == "timeout" and ST.KeepWaiting(pending) then return end
  pendingSend = nil

  local panel = pending.panel
  -- A mail the server took hands the button back only once the press is
  -- over (SettleDraftAfterSuccess, and every way a run stops short below
  -- and in ContinueQueue): between two of a run's mails it stays busy,
  -- naming the mail about to go, so no click or Ctrl+Enter can start a
  -- second press there (DoSendMail refuses one too).
  if outcome ~= "success" then SetSendButtonBusy(panel, false) end

  if outcome == "success" then
    -- History is written here and nowhere else: a recipient the server refused
    -- is not a recipient the player has mailed.
    Contacts().SaveRecipient(pending.toName)
    -- And into Sent, one entry per mail the server took (8d).
    local recorded = ST.RecordSent(pending)
    -- Mail to one of the player's own characters is mail that character has
    -- waiting, whether or not it is played again this month: counted there
    -- from its Sent entry where one was written.
    if ns.MailMemory and ns.MailMemory.NoteSentTo then ns.MailMemory.NoteSentTo(pending.toName, recorded) end
    -- The window's status line counts it, one per mail the server took, so
    -- each mail of a press counts as its success arrives (MailboxUI,
    -- UI.NoteSent).
    local UI = ns.MailboxUI
    if UI and type(UI.NoteSent) == "function" then UI.NoteSent() end
    -- And the progress line, by the same mail (ST.LineStep).
    ST.LineStep(panel._run)
    -- The server's answer came late, and the player has written another
    -- mail since: that draft is theirs, and stays (ST.KeepWaiting). The
    -- run that mail began ends with it: what its queue still holds stays
    -- in the bags, said once, and never goes into the new mail's slots.
    if pending.late and not ST.SameDraft(pending) then
      local run = panel._run
      panel._run = nil
      ST.LineEnd()
      ST.HoldEnd(panel, true)
      SetSendButtonBusy(panel, false)
      local left = run and #(panel._queue or {}) or 0
      if left > 0 then
        panel._queue = nil
        if RefreshQueueLabel then RefreshQueueLabel(panel) end
        if ns.Print then ns.Print(ns.Plural("MSG_QUEUE_LEFT", left)) end
      end
      Invalidate(panel, "slots")
      Invalidate(panel, "cost")
      Invalidate(panel, "guidance")
      return
    end
    -- Attachments still queued: the next mail goes out from here and the
    -- draft stands until the last one has. ContinueQueue settles it itself.
    if ContinueQueue(panel, pending) then
      -- The gold went with this mail: out of the boxes now, so a run that
      -- stops short and is pressed again never sends it a second time.
      if (pending.gold or 0) > 0 then
        panel.GoldBox:SetText("")
        panel.SilverBox:SetText("")
        panel.CopperBox:SetText("")
      end
      SetSendButtonBusy(panel, true, true)
      return
    end
    SettleDraftAfterSuccess(panel, true)
  elseif outcome == "timeout" then
    panel._run = nil
    ST.LineEnd()
    ST.HoldEnd(panel, true)
    PopupNotice(L["MSG_SEND_TIMEOUT"])
  elseif outcome == "canceled" then
    panel._run = nil
    ST.LineEnd()
    ST.HoldEnd(panel, true)
    -- Nothing went wrong and nothing went: Blizzard's question was not
    -- accepted (8c). One plain line, and nothing to dismiss.
    if ns.Print then ns.Print(L["MSG_SEND_NOT_ACCEPTED"]) end
  else
    local run = panel._run
    panel._run = nil
    ST.LineEnd()
    ST.HoldEnd(panel, true)
    -- The client shows its own red error for the reason; this tells the
    -- player which mail of a run did not go, the reason again where it was
    -- heard (ST.OnSendWords), and that the draft, the queue with it, is
    -- still there.
    if ns.Print then ns.Print(ST.FailedLine(run, pending.words)) end
    -- Its words can follow a moment later (ST.OnSendRefusal).
    ST.failedAt, ST.failedPanel = GetTime(), panel
  end

  Invalidate(panel, "slots")
  Invalidate(panel, "cost")
  Invalidate(panel, "guidance")
end

-- What a compose field actually holds, with the whitespace around it gone.
-- Every read of the draft goes through here, so a box holding nothing but
-- spaces counts as empty in all three checks below rather than in some of them.
local function FieldText(box)
  return Helpers().NormalizeText(box:GetText())
end

-------------------------------------------------------------
-- 8a. A slow server (World of Warcraft: Forever)
--
-- Forever's servers have taken two and three minutes to take a mail. So
-- there, a send that is not answered in SEND_TIMEOUT is not called failed:
-- it is still with the server, and the button still says it is sending.
-- The player is told so once, and that closing the mailbox stops the wait
-- (ST.Reset lets it go); the draft stays either way. The server's answer,
-- whenever it comes, is taken as it always is: MAIL_SEND_SUCCESS settles
-- the draft and the queue goes on, MAIL_FAILED fails. One exception keeps
-- the player's words safe: if they have rewritten the mail in the meantime
-- (another recipient or subject), a late success is counted and the draft
-- on screen stays. A second send waits for the first's answer, as the
-- client itself takes one at a time.
--
-- Event-driven: nothing runs while waiting but the two events the send
-- already listens to. Retail keeps its timeout as it was.
-------------------------------------------------------------

-- pending -> whether it is still waited for: Forever, unanswered in time.
function ST.KeepWaiting(pending)
  if not ns.IsForever then return false end
  if pending.late then return true end
  pending.late = true
  if ns.Print then ns.Print(L["MSG_SEND_WAITING"]) end
  return true
end

-- Whether, on Forever, a take of Postbox's holds the mail channel: the
-- client's MAIL_FAILED with no words is then the take's, not a slow or
-- asked send's (the send outcome's handler, InstallEvents).
function ST.TakeHoldsChannel()
  local M = ns.MailService
  return ns.IsForever and M ~= nil and type(M.IsBusy) == "function" and M.IsBusy() and true or false
end

-- The server's refusal of a send, in words Forever's mail rules add, is
-- the guidance line's until the recipient changes (ST.UpdateSendGuidance):
-- another ruleset, half a name, a self-found character on either end, a
-- Free Trial recipient. Blizzard's own words, as the client said them;
-- taken only while a send of Postbox's is out or has just failed.
function ST.OnSendRefusal(message)
  -- Never compared while the client marks it secret (12.x), as ST.OnSendWords
  -- reads the same message after it.
  if type(issecretvalue) == "function" and issecretvalue(message) then return end
  if not ns.IsForever or type(message) ~= "string" or message == "" then return end
  if message ~= ERR_MAIL_CANT_SEND_SUPERDISTRICT and message ~= ERR_FULL_NAME_REQUIRED
     and message ~= ERR_MAIL_TARGET_IS_TRIAL and message ~= ERR_PLAYER_IS_SELF_FOUND_CANNOT_SEND_MAIL
     and message ~= ERR_MAIL_RECEPIENT_IS_SELF_FOUND_CANNOT_RECEIVE_MAIL then
    return
  end
  local panel = pendingSend and pendingSend.panel
  if not panel and ST.failedAt and GetTime() - ST.failedAt < 2 then panel = ST.failedPanel end
  if not (panel and panel.ToBox) then return end
  ST.refusal = { panel = panel, to = panel.ToBox:GetText(), text = message }
  Invalidate(panel, "guidance")
end

-- pending -> whether the draft on screen is still the mail that was sent:
-- the same recipient and subject.
function ST.SameDraft(pending)
  local panel = pending.panel
  if not (panel and panel.ToBox and panel.SubjectBox) then return false end
  return FieldText(panel.ToBox) == pending.toName and FieldText(panel.SubjectBox) == (pending.subject or "")
end

-------------------------------------------------------------
-- 8e. A refusal the send's own answer does not carry
--
-- The server refuses a send in the client's words (UI_ERROR_MESSAGE) and
-- with MAIL_FAILED. Two shapes of that answer used to leave a send waited
-- for until the mailbox closed: a MAIL_FAILED naming an item, once a slow
-- server's send was being waited for past SEND_TIMEOUT (taken for a take's
-- failure), and the words with no MAIL_FAILED of the send's own. Either
-- now ends the send as refused, at once, on both clients:
--   * a MAIL_FAILED naming an item the waited-for send carries, with no
--     take of Postbox's holding the channel (ST.FailNamesSend);
--   * the client's words for a refused send (ST.REFUSALS: the mail
--     errors only a send's answer gives, none an attach or a take gives
--     on its own) while a send of Postbox's is out, Blizzard is not asking
--     about it, and no take of Postbox's holds the channel (ST.OnSendWords).
-- The words are kept on the send, so the line that says it did not go
-- gives the game's reason with it (ST.FailedLine). Heard while the Send tab
-- is showing, where UI_ERROR_MESSAGE is listened to; otherwise a send ends
-- as it did before. Nothing runs between events.
-------------------------------------------------------------

ST.REFUSALS = {
  "ERR_MAIL_DATABASE_ERROR", "ERR_MAIL_INVALID_ATTACHMENT", "ERR_MAIL_TOO_MANY_ATTACHMENTS",
  "ERR_MAIL_TARGET_NOT_FOUND", "ERR_MAIL_TO_SELF", "ERR_MAIL_REACHED_CAP",
  "ERR_MAIL_RECEPIENT_CANT_RECEIVE_MAIL", "ERR_MAIL_TARGET_CANNOT_RECEIVE_MAIL",
  "ERR_MAIL_CANT_SEND_REALM", "ERR_MAIL_NOT_FRIEND_OR_GUILD", "ERR_MAIL_TARGET_IS_TRIAL",
  "ERR_MAIL_CANT_SEND_SUPERDISTRICT", "ERR_FULL_NAME_REQUIRED",
  "ERR_PLAYER_IS_SELF_FOUND_CANNOT_SEND_MAIL", "ERR_MAIL_RECEPIENT_IS_SELF_FOUND_CANNOT_RECEIVE_MAIL",
}

-- Whether a take of Postbox's holds the mail channel (either client).
function ST.TakeBusy()
  local M = ns.MailService
  return M ~= nil and type(M.IsBusy) == "function" and M.IsBusy() and true or false
end

-- The client's words, while a send of Postbox's is out: a refusal of it
-- ends it as failed.
function ST.OnSendWords(message)
  local pending = pendingSend
  if not pending or pending.asking then return end
  -- Never compared while the client marks it secret (12.x).
  if type(issecretvalue) == "function" and issecretvalue(message) then return end
  if type(message) ~= "string" or message == "" then return end
  local list, known = ST.REFUSALS, false
  for i = 1, #list do
    if _G[list[i]] == message then known = true break end
  end
  if not known or ST.TakeBusy() then return end
  pending.words = message
  FinishSend("failed")
end

-- pending, the item ID a MAIL_FAILED names -> whether it is the refusal of
-- a send waited for past SEND_TIMEOUT: an item that send carries, no take
-- of Postbox's on the channel, and Blizzard not asking about it.
function ST.FailNamesSend(pending, itemID)
  local id = tonumber(itemID)
  if not (id and pending and pending.late) or pending.asking or ST.TakeBusy() then return false end
  local record, Memory = pending.record, ns.MailMemory
  for i = 1, (record and Memory) and Memory.Stacks(record) or 0 do
    if tonumber((string.match(Memory.Stack(record, i) or "", "|Hitem:(%d+)"))) == id then return true end
  end
  return false
end

-- The chat line for a send that did not go: which mail of a run, and the
-- game's reason where it was heard (its closing period dropped, as it
-- stands inside the line).
function ST.FailedLine(run, words)
  local reason = type(words) == "string" and (string.gsub(words, "[%.%s]+$", "")) or nil
  if reason == "" then reason = nil end
  if run and run.total > 1 then
    if reason then return L("MSG_SEND_RUN_REFUSED", run.index, run.total, reason) end
    return L("MSG_SEND_RUN_FAILED", run.index, run.total)
  end
  if reason then return L("MSG_SEND_REFUSED", reason) end
  return L["MSG_SEND_FAILED"]
end

-------------------------------------------------------------
-- 8c. Blizzard asks first: a send to someone it doesn't know
--
-- Before a mail with gold or items goes to someone the game counts as a
-- stranger (not a friend, a guildmate or one of the player's own
-- characters), the client holds it and asks the player:
-- SECURE_TRANSFER_CONFIRM_SEND_MAIL, and Blizzard's own secure dialog
-- (SEND_MONEY_TO_STRANGER or SEND_ITEMS_TO_STRANGER) names the recipient
-- and any gold. Its Accept sends the mail (C_SecureTransfer.SendMail); its
-- Cancel sends nothing. The dialog lives in Blizzard's secure environment:
-- Postbox never answers it, never calls C_SecureTransfer, and cannot see
-- it. The player's own click decides.
--
-- A send of Postbox's that meets the question waits for the answer. No
-- deadline runs while it asks (the send's SEND_TIMEOUT is parked), the
-- guidance line says Blizzard is asking, the button still says sending,
-- the window steps one layer below the dialog (UI.YieldToDialog), and Send
-- and Ctrl+Enter do nothing, as for any send in flight. The answer is read
-- off what it did:
--
--   accepted  the server takes the mail (MAIL_SEND_SUCCESS): settled as any
--             send is, and a run of mails goes on (its next mail may be
--             asked about in turn).
--   refused   MAIL_FAILED with the client's words for why: the server
--             refused a mail the player accepted, as any failed send.
--   not accepted  SECURE_TRANSFER_CANCEL (the client took the question
--             down), or MAIL_FAILED with no words: nothing went, the draft
--             stays, the button comes back, and one plain line says so.
--   closed    the mailbox closed: as a close mid-send always has (ST.Reset).
--
-- The dialog's Cancel calls nothing of the client's (unlike the question
-- about gold from a stranger, whose Cancel calls C_SecureTransfer.Cancel),
-- and Blizzard's own Send button is given back by the dialog's OnHide. So a
-- Cancel can be silent, and the player's click is the sign: each click
-- while the question stands gives the server SEND_TIMEOUT to take the mail,
-- as an Accept is a send like any other, and a click it does not answer is
-- taken as the question gone unaccepted. On retail the send then ends as
-- its timeout does, the draft kept and the player told to check the
-- mailbox before sending it again (an Accept the server is slow to take
-- looks the same), and a success that does come later, before another
-- send, is still taken as this send's when its mail is seen gone, as
-- Forever's late answers are (ST.AskAfter). On Forever,
-- where a send can take minutes, it waits on as a slow send
-- (ST.KeepWaiting). Event-driven: one look per click, the last click's.
--
-- Only a send of Postbox's own counts: a question about another addon's
-- send is not Postbox's. On a client without the event nothing is
-- registered and nothing here runs.
-------------------------------------------------------------

ST.ask = {
  CONFIRM = "SECURE_TRANSFER_CONFIRM_SEND_MAIL",
  -- What the answer is read from, listened to only while the question
  -- stands: the player's clicks, the client taking the question down, and
  -- its words for a refusal.
  WATCH = { "GLOBAL_MOUSE_UP", "SECURE_TRANSFER_CANCEL", "UI_ERROR_MESSAGE" },
  askedAt = 0, lookAt = 0, wordsAt = -1,
  -- A send ended unanswered on retail, and the send token it ended at: a
  -- success before any other send goes is still its (ST.AskAfter), when
  -- its mail is seen to have gone. `held`: the draft's attachments as the
  -- send ended, each { bag, slot, guid } (ST.ask.Hold). `later`: that send
  -- while a success waits one look more (SETTLE seconds) for the bags and
  -- the purse to show it.
  after = nil, afterToken = nil, held = nil, later = nil, SETTLE = 2,
  -- What the questions of this session did, for /postbox debug: the last
  -- NOTES events, kept only once a question has come.
  notes = nil, noteN = 0, NOTES = 16,
}

-- Whether this client knows the event (true where it cannot be asked: the
-- protected register then decides).
function ST.ask.Known(event)
  if C_EventUtils and type(C_EventUtils.IsEventValid) == "function" then
    local ok, valid = pcall(C_EventUtils.IsEventValid, event)
    if ok then return valid and true or false end
  end
  return true
end

function ST.ask.Register(event)
  local A = ST.ask
  if not A.Known(event) then return false end
  return (pcall(A.frame.RegisterEvent, A.frame, event))
end

-- "event@seconds since it asked", * while the client held a mail command.
function ST.ask.Note(what)
  local A = ST.ask
  if not A.notes then A.notes = {} end
  A.noteN = A.noteN + 1
  local held = type(C_Mail) == "table" and type(C_Mail.IsCommandPending) == "function" and C_Mail.IsCommandPending()
  A.notes[(A.noteN - 1) % A.NOTES + 1] = string.format("%s@%.1f%s", tostring(what),
    (GetTime() or 0) - A.askedAt, held and "*" or "")
end

-- Listened for from the panel's build, on a client that has the question,
-- for the session: quiet unless Blizzard asks.
function ST.ListenForAsk()
  local A = ST.ask
  if A.frame or type(CreateFrame) ~= "function" or not A.Known(A.CONFIRM) then return end
  A.frame = CreateFrame("Frame")
  A.frame:SetScript("OnEvent", function(_, event, arg1) ST.OnAskEvent(event, arg1) end)
  A.Register(A.CONFIRM)
end

-- Whether Blizzard is asking about the send `panel` has with the server.
function ST.Asking(panel)
  local pending = pendingSend
  return pending ~= nil and pending.asking == true and pending.panel == panel
end

-- Whether Blizzard is asking about any send of Postbox's (MailboxUI's
-- UI.YieldToDialog keeps the window below the dialog while one is).
function ST.AnyAsking()
  local pending = pendingSend
  return pending ~= nil and pending.asking == true
end

-- The question is up: for the send of Postbox's in flight, or for nothing
-- of Postbox's.
function ST.Asked()
  local A, pending = ST.ask, pendingSend
  if not pending or pending.asking then return end
  pending.asking, pending.asked = true, true
  A.askedAt, A.lookAt, A.wordsAt = GetTime() or 0, 0, -1
  A.Note("ask")
  local watch = A.WATCH
  for k = 1, #watch do A.Register(watch[k]) end
  local UI = ns.MailboxUI
  if UI and type(UI.YieldToDialog) == "function" then UI.YieldToDialog(true) end
  Invalidate(pending.panel, "guidance")
end

-- The question is over for `pending` (`how`, for the notes): the watch
-- stops, the window goes back to its own layer, and the guidance line to
-- what it says of the mail.
function ST.EndAsk(pending, how)
  local A = ST.ask
  pending.asking = false
  A.Note(how)
  local watch, f = A.WATCH, A.frame
  if f then
    for k = 1, #watch do pcall(f.UnregisterEvent, f, watch[k]) end
  end
  -- Back to its own layer, unless another question of Blizzard's still
  -- stands (UI.YieldToDialog decides).
  local UI = ns.MailboxUI
  if UI and type(UI.YieldToDialog) == "function" then UI.YieldToDialog(false) end
  Invalidate(pending.panel, "guidance")
end

-- What `outcome` means for a send Blizzard asked about (FinishSend): the
-- outcome to settle it with, or nil while the question stands.
function ST.AskedOutcome(pending, outcome)
  if not pending.asking then return outcome end
  local A = ST.ask
  -- No deadline runs while Blizzard asks.
  if outcome == "timeout" then return nil end
  if outcome == "failed" then
    local now = GetTime() or 0
    -- Said in the very moment it asked: part of asking.
    if now == A.askedAt then
      A.Note("failed")
      return nil
    end
    -- With the client's words for why, the server refused a mail the player
    -- accepted; without them, the question went unaccepted.
    if now - A.wordsAt > 1 then outcome = "canceled" end
  end
  ST.EndAsk(pending, outcome)
  return outcome
end

-- The last click's look (ST.OnAskEvent): the server has had SEND_TIMEOUT
-- since it to take a mail the click accepted.
function ST.AskLook()
  local A, pending = ST.ask, pendingSend
  if not (pending and pending.asking) or (GetTime() or 0) < A.lookAt - 0.001 then return end
  if ns.IsForever then
    -- A send there can take minutes: it waits on as a slow one, and the
    -- player is told so (ST.KeepWaiting).
    ST.EndAsk(pending, "look")
    FinishSend("timeout")
    return
  end
  A.after, A.afterToken = pending, pending.token
  A.Hold()
  -- An Accept the server is slow to take looks the same as a silent
  -- Cancel: not called "not accepted", but what retail's timeout says,
  -- to check the mailbox before sending it again.
  ST.EndAsk(pending, "look")
  FinishSend("timeout")
end

-- A success with no send in flight: the send that ended unanswered on
-- retail, when no send has gone since, is the one the server took after
-- all, if its mail is seen to have gone: the draft's attachments have left
-- the bags, or its gold the purse (ST.ask.Went). Otherwise the success is
-- another sender's (another addon's), and the kept draft stays as it is.
-- It is settled as Forever's late answers are (ST.KeepWaiting): counted,
-- and the draft on screen kept if the player has rewritten it.
function ST.AskAfter()
  local A = ST.ask
  local pending = A.after
  A.after = nil
  if not pending or pendingSend or A.afterToken ~= sendToken then return end
  if not A.Went(pending) then
    -- The client's word can come before the bags and the purse show the
    -- mail gone: one look more, once.
    A.later = pending
    C_Timer.After(A.SETTLE, ST.AskAfterLook)
    return
  end
  A.Note("late")
  pending.late = true
  pendingSend = pending
end

-- ST.AskAfter's one look more: still no send since, and the mail now seen
-- gone, it is settled; otherwise the success was not Postbox's.
function ST.AskAfterLook()
  local A = ST.ask
  local pending = A.later
  A.later = nil
  if not pending or pendingSend or A.afterToken ~= sendToken then return end
  if not A.Went(pending) then
    A.Note("other")
    return
  end
  A.Note("late")
  pending.late = true
  pendingSend = pending
  FinishSend("success")
end

function ST.OnAskEvent(event, button)
  local A = ST.ask
  if event == A.CONFIRM then return ST.Asked() end
  local pending = pendingSend
  if not (pending and pending.asking) then return end
  if event == "GLOBAL_MOUSE_UP" then
    -- The dialog's buttons answer a left click; the click that sent the
    -- mail, in the moment it asked, is not an answer.
    local now = GetTime() or 0
    if button ~= "LeftButton" or now == A.askedAt then return end
    A.Note("click")
    A.lookAt = now + SEND_TIMEOUT
    C_Timer.After(SEND_TIMEOUT, ST.AskLook)
  elseif event == "UI_ERROR_MESSAGE" then
    A.wordsAt = GetTime() or 0
  elseif event == "SECURE_TRANSFER_CANCEL" then
    A.Note("stcancel")
    -- Taken down as the mailbox closed: as any close mid-send (ST.Reset).
    local UI = ns.MailboxUI
    if UI and type(UI.IsMailboxOpen) == "function" and not UI.IsMailboxOpen() then
      return AbandonPendingSend(pending.panel)
    end
    FinishSend("canceled")
  end
end

-- For /postbox debug: what the questions of this session did, oldest first,
-- or nil when none came.
function ST.ask.Report()
  local A = ST.ask
  if not A.notes then return nil end
  local out, n = {}, math.min(A.noteN, A.NOTES)
  for k = A.noteN - n + 1, A.noteN do out[#out + 1] = A.notes[(k - 1) % A.NOTES + 1] end
  return table.concat(out, " ")
end

-------------------------------------------------------------
-- 8d. What went: Sent, and the line that says so
--
-- Each mail a send of Postbox's posts is written down when the server
-- takes it (FinishSend's success), one entry per mail, into History's Sent
-- (Core/MailMemory.lua, 2d): the recipient as addressed, its realm
-- resolved, the subject, what it carried, its gold or C.O.D., and whether
-- the game takes about an hour to deliver it. What it carried is read from
-- the slots as the send goes, once per mail, never on a keystroke.
--
-- After the last mail of a press, the guidance line says what went --
-- "Sent to Shalara: 2 mails" -- for as long as the draft is as the send
-- left it. It has no age: an age would need a timer running, and the
-- tooltip works it out on hover instead. The whole line is a link to Sent.
-- Anything the line already says for a reason (a question waiting, a
-- refusal) comes first; the player starting another mail -- a recipient
-- typed, an item attached, gold, words -- puts the usual line back.
--
-- Only Postbox's own sends: Blizzard's send frame stays hidden under the
-- window, and another addon's SendMail says nothing of what it sent short
-- of hooking it, which Postbox never does.
-------------------------------------------------------------

-- press: the mails of the last press, each its record, with `to` the name
-- as typed; line: that press while the line says so; base: the draft as
-- the press left it.
ST.sent = { press = nil, line = nil, base = nil, panel = nil }

do
  -- The mail in the slots as the send that posts it reads it: its record,
  -- should the server take it. Items of one link are one entry, their
  -- counts added, as History keeps them.
  function ST.SentSnapshot(toName, subject, gold, cod)
    local items
    if type(GetSendMailItem) == "function" and type(GetSendMailItemLink) == "function" then
      for i = 1, K.SEND_SLOT_COUNT do
        local name, _, _, count = GetSendMailItem(i)
        local link = name and GetSendMailItemLink(i) or nil
        if type(link) == "string" and link ~= "" then
          items = items or {}
          count = tonumber(count) or 1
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
    -- The recipient as addressed, with the realm it resolves to kept
    -- (Recipients.Qualify, "Name-Realm"); on Forever the full name, as the
    -- game spells a hyphenated one (Helpers.MailAddress).
    local H, R = Helpers(), ns.Recipients
    local to
    if H.TwoPartNames() then
      to = H.FullName(H.MailAddress(toName))
    elseif R and type(R.Qualify) == "function" then
      to = R.Qualify(toName)
    end
    if type(to) ~= "string" or to == "" then to = toName end
    -- An hour on the way, by the rule the guidance line says it by.
    local hour
    local MR = ns.MailRules
    if type(MR) == "table" and type(MR.Inspect) == "function" then
      local assessed = MR.Inspect(toName, { items = items and #items or 0,
        money = (cod > 0) and cod or gold, cod = cod > 0 })
      hour = (assessed ~= nil and assessed.delivery == MR.DELIVERY_DELAYED) or nil
    end
    return { s = to, sub = subject, it = items, m = (gold > 0) and gold or nil,
      c = (cod > 0) and cod or nil, h = hour }
  end

  -- The server took the mail `pending` sent: its record kept, and counted
  -- to the press it belongs to. -> the entry as Sent keeps it, or nil when
  -- nothing was kept (History off).
  function ST.RecordSent(pending)
    local entry = pending.record
    if not entry then return nil end
    pending.record = nil
    entry.t = time()
    local MM = ns.MailMemory
    local kept = nil
    if MM and type(MM.SentRecord) == "function" then kept = MM.SentRecord(entry) end
    local press = pending.press
    if press then press[#press + 1] = entry end
    local CT = ns.CollectTab
    if CT and type(CT.SentChanged) == "function" then CT.SentChanged() end
    return kept
  end

  -- The last mail of a press went and the draft was settled: the line says
  -- so from now, while the draft is as the settle left it.
  function ST.SentSettled(panel)
    local S = ST.sent
    local press = S.press
    if not (press and press[1]) then return end
    S.line, S.panel = press, panel
    local base = S.base or {}
    base.to, base.sub = FieldText(panel.ToBox), FieldText(panel.SubjectBox)
    S.base = base
  end

  -- Whether the draft is still what the last send left: the recipient and
  -- subject the pins put back, and nothing else.
  function ST.SentDraftUntouched(panel)
    local S = ST.sent
    local base = S.base
    if not base or S.panel ~= panel then return false end
    if FieldText(panel.ToBox) ~= base.to or FieldText(panel.SubjectBox) ~= base.sub then return false end
    if FieldText(panel.BodyBox) ~= "" then return false end
    if AttachmentCount() > 0 or ComposedCopper(panel) > 0 or IsCODArmed(panel) then return false end
    local queue = panel._queue
    return not (queue and #queue > 0)
  end

  -- The recipient's name as a row shows it, in its class's colour where
  -- Postbox knows it (as the Mail tab's senders are).
  function ST.SentName(to, ground)
    local CT = ns.CollectTab
    local R = CT and CT.RowRules
    local shown = (R and R.DisplaySender and R.DisplaySender(to)) or to
    local CS = ns.ContactService
    local token = (CS and CS.ClassOf) and CS.ClassOf(to) or nil
    if token and CS.WrapClass then return CS.WrapClass(token, shown, ground) end
    return shown
  end

  -- The line, when it stands: true when it painted it.
  function ST.PaintSentLine(panel, label)
    local S = ST.sent
    local line = S.line
    if line and (pendingSend or not ST.SentDraftUntouched(panel)) then
      S.line = nil
      line = nil
    end
    if not line then
      ST.HideSentLink(panel)
      return false
    end
    label:SetText(L("SENT_LINE", ST.SentName(line[1].s, "window"), ns.Plural("SENT_LINE_MAILS", #line)))
    Theme.SetColor(label, GUIDANCE_TOKEN.info)
    -- The whole line is the link, under the words.
    local link = panel.SentLink
    if not link then
      link = CreateFrame("Button", nil, panel)
      link:SetPoint("TOPLEFT", label, "TOPLEFT", 0, 0)
      link:SetPoint("BOTTOMRIGHT", label, "BOTTOMRIGHT", 0, 0)
      link:SetScript("OnEnter", function(self)
        Theme.SetColor(label, "textPrimary")
        ST.SentLineTip(self)
      end)
      link:SetScript("OnLeave", function()
        if ST.sent.line then Theme.SetColor(label, GUIDANCE_TOKEN.info) end
        GameTooltip:Hide()
      end)
      link:SetScript("OnClick", function() ST.OpenSent() end)
      panel.SentLink = link
    end
    link:Show()
    return true
  end

  function ST.HideSentLink(panel)
    local link = panel and panel.SentLink
    if link and link:IsShown() then link:Hide() end
  end

  -- The line's tooltip, worked out on hover: the house tooltip of a Sent
  -- row (the Mail tab's), for every mail of the press, and the way in.
  function ST.SentLineTip(owner)
    local line = ST.sent.line
    local CT = ns.CollectTab
    if not (line and CT and type(CT.SentTip) == "function") then return end
    CT.SentTip(owner, line, nil, ST.SentOn() and L["SENT_TIP_OPEN"] or nil)
  end

  -- Whether Sent is there to open: History not turned off (Never).
  function ST.SentOn()
    local UI = ns.MailboxUI
    return not (UI and type(UI.GetHistoryDays) == "function") or UI.GetHistoryDays() > 0
  end

  -- The Mail tab, History, Sent, this character's: from the line and from
  -- the clock beside Send. The draft stays as it is.
  function ST.OpenSent()
    if not ST.SentOn() then return end
    GameTooltip:Hide()
    local CT = ns.CollectTab
    if CT and type(CT.OpenSent) == "function" then CT.OpenSent() end
  end

  -- The clock as the first cell of Send mail: a square plate the button's
  -- height, the house's small-button plate (Theme.CreatePlate, as the Mail
  -- tab's History and sort are), History's own glyph in grey as the Mail
  -- tab's clock is (chrome stays neutral), joined to the button's left end
  -- (Theme.JoinCell, `first`) as the Manage Recipients key is to the To
  -- field's right: one rim round both, a divider a unit wide between them,
  -- each its own hover, press, tooltip and click. The button spans the
  -- row, so the pair is as wide as the clock, the gap and the button were;
  -- its words stand centred on the face beside the cell (Theme.FitJoinFace).
  -- Built after the button, on it (BuildSendControls).
  ST.SENT_CLOCK = { W = K.SEND_BUTTON_H }

  function ST.BuildSentClock(panel)
    local clock = Theme.CreatePlate(panel, "segment")
    clock:SetWidth(ST.SENT_CLOCK.W)
    Theme.JoinCell(panel.FillButton, clock, true)
    clock:SetText("")
    local glyph = Theme.Glyph and Theme.Glyph(clock, "history-16", 16, "OVERLAY") or nil
    if glyph then
      -- Centred on whole screen pixels wherever the clock stands
      -- (Theme.SeatGlyph; the Blizzard look leans it onto its face).
      if Theme.SeatGlyph then
        Theme.SeatGlyph(glyph, clock)
      else
        glyph:SetPoint("CENTER", clock, "CENTER", 0, 0)
      end
      Theme.SetPlateGlyph(clock, glyph, function(icon)
        Theme.SetGrey(icon, 1)
        icon:SetAlpha(0.85)
      end)
    else
      clock:SetText(L["SENT_VIEW_SENT"])
    end
    -- Hooked: the plate's own hover paint stays (Theme.CreatePlate). No
    -- click hint: the clock's click is what its title promises.
    clock:HookScript("OnEnter", function(self)
      if self.__pbWash then ST.SentClockWash(self, true) end
      Theme.TipBegin(self, "ANCHOR_RIGHT")
      Theme.TipTitle(L["SENT_VIEW_SENT"])
      Theme.TipLine(L["SENT_CLOCK_TIP"])
      GameTooltip:Show()
    end)
    clock:HookScript("OnLeave", function(self)
      if self.__pbWash then ST.SentClockWash(self, false) end
      GameTooltip:Hide()
    end)
    clock:SetScript("OnClick", function() ST.OpenSent() end)
    Theme.SetPlateSelected(clock, false)
    panel.SentClock = clock
    ST.SyncSentClock(panel)
  end

  -- Shown while History is on: with History off (Never) there is no Sent
  -- to open, so the clock is not offered and Send's face is the whole
  -- button. `_sentLead`: the cell's part of the button (less the column
  -- they share), for the Ctrl+Enter hint's room (FitSendHint).
  -- Joined where a style dresses the window (ns.Skin: the Postbox style,
  -- EllesmereUI's, ElvUI's). With none, the game's own button art is no
  -- ring to share: the clock stands apart at the button's left as it always
  -- has, a square key with its own ring, M.gap clear of the button.
  -- `bare`: the style's button draws its whole shape itself, its border off
  -- its own edge (ns.Skin.ButtonRimOnEdge: EllesmereUI 10's own buttons);
  -- the cell then wears no ground (ST.BareSentClock) and the bar is that
  -- one button, in whatever shape the player's EllesmereUI gives buttons.
  function ST.SyncSentClock(panel)
    panel = panel or ActivePanel()
    local clock = panel and panel.SentClock
    local button = panel and panel.FillButton
    if not (clock and button) then return end
    local on = ST.SentOn()
    local skin = ns.Skin
    local joined = skin ~= nil
    local bare = joined and type(skin.ButtonRimOnEdge) == "function" and not skin.ButtonRimOnEdge() or false
    if panel._sentBare ~= bare and (bare or panel._sentBare ~= nil) then ST.BareSentClock(panel, clock, button, bare) end
    if clock:IsShown() ~= on or panel._sentLead == nil or panel._sentJoined ~= joined then
      clock:SetShown(on)
      if panel._sentJoined ~= joined then
        panel._sentJoined = joined
        ST.PlaceSentClock(panel, clock, button, joined)
      end
      local lead = K.SEND_BUTTON_H + M.gap
      button:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", M.inset + ((on and not joined) and lead or 0), M.inset)
      panel._sentLead = on and (joined and (ST.SENT_CLOCK.W - 1) or 0) or 0
      Theme.FitJoinFace(button)
      ST.FitSendHint(panel)
    end
  end

  -- The clock joined to the button's left end (Theme.JoinCell's places)
  -- or standing apart, its own ring shown and the divider put away.
  function ST.PlaceSentClock(panel, clock, button, joined)
    button.__pbLeadOff = not joined
    local line = clock.__pbDivider
    if line then line:SetShown(joined) end
    if clock._edge then clock._edge:SetShown(not joined) end
    clock:ClearAllPoints()
    if joined then
      clock:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
      clock:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
      clock:SetWidth(ST.SENT_CLOCK.W)
    else
      clock:SetSize(K.SEND_BUTTON_H, K.SEND_BUTTON_H)
      clock:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", M.inset, M.inset)
    end
    -- Its glyph where the clock stands now (Theme.SeatGlyph).
    if clock.__pbGlyph and Theme.SeatGlyph then Theme.SeatGlyph(clock.__pbGlyph) end
  end

  -- The clock as a bare cell of a button whose style draws the whole shape
  -- (SyncSentClock's `bare`): its plate's fill, lit top edge and wash at
  -- alpha 0 (its ring is already away for the button's), so the button's
  -- own fill and border are the cell's too, one shape round the bar; the
  -- divider and the glyph stay. Its pointed-at state is a wash on the
  -- button, over the cell less the divider's column, joined to the button's
  -- body (ns.Skin.RoundWith) so its outer corners are the button's: shown
  -- under the clock's pointer only (BuildSentClock's hooks), painted in the
  -- plates' wash. Made the first time, kept; back to the plate when not.
  function ST.BareSentClock(panel, clock, button, bare)
    panel._sentBare = bare
    local a = bare and 0 or 1
    if clock._fill then clock._fill:SetAlpha(a) end
    if clock._bevel then clock._bevel:SetAlpha(a) end
    if clock.__pbHighlight then clock.__pbHighlight:SetAlpha(a) end
    local wash = clock.__pbWash
    if bare and not wash then
      wash = button:CreateTexture(nil, "ARTWORK", nil, -2)
      wash:SetPoint("TOPLEFT", clock, "TOPLEFT", 0, 0)
      wash:SetPoint("BOTTOMRIGHT", clock, "BOTTOMRIGHT", -1, 0)
      wash:Hide()
      clock.__pbWash = wash
      clock:HookScript("OnHide", function(self) ST.SentClockWash(self, false) end)
      local skin = ns.Skin
      if skin and type(skin.RoundWith) == "function" then skin.RoundWith(button, wash) end
    end
    if wash and not bare then wash:Hide() end
  end

  -- The bare cell's wash under the clock's pointer (ST.BareSentClock).
  function ST.SentClockWash(clock, on)
    local wash = clock and clock.__pbWash
    if not wash then return end
    local panel = clock:GetParent()
    on = on and panel and panel._sentBare and clock:IsShown() or false
    if on then Theme.FillColor(wash, "plateHighlight") end
    wash:SetShown(on)
  end
end

-- Whether a press goes without its question (his f93 S02 pick, "Not for
-- your own characters"): items alone, no gold and no C.O.D., to a name
-- Postbox knows as one of the player's own characters (MailRules'
-- knownOwnCharacter: the saved alts and the client's account list, by the
-- exact name), not the character sending, with no warning standing for
-- it: neither a rule's (another realm out of reach, another ruleset, half
-- a name) nor the server's refusal of the last send to it (ST.refusal).
-- Anything else is asked about as before. Asked once per press.
function ST.OwnPress(panel, toName, gold, cod, attachments)
  if gold > 0 or cod then return false end
  local MR = ns.MailRules
  if type(MR) ~= "table" or type(MR.Inspect) ~= "function" then return false end
  local refusal = ST.refusal
  if refusal and refusal.panel == panel and refusal.to == panel.ToBox:GetText() then return false end
  local queue = panel._queue
  local out = MR.Inspect(toName, { items = attachments + (queue and #queue or 0), money = 0, cod = false })
  if not (out and out.knownOwnCharacter) or out.isSelf then return false end
  local note = out.guidance
  return not (note and note.severity == MR.WARN)
end

-- `confirmed` is set only by a confirmation's own accept: the press as its
-- question named it -- how many mails, the gold leaving, the recipient --
-- and whether C.O.D. was checked when it was asked.
local function DoSendMail(panel, confirmed)
  -- One mail with the server at a time. The Send button is disabled while
  -- one is, but Ctrl+Enter reaches here from the draft's fields, and so does
  -- the accept of a question asked before the send went out: neither may
  -- post the draft a second time. Nothing is asked and nothing is said; the
  -- button already reads as sending.
  if pendingSend then return end
  -- Nor between two mails of a run (panel._run, from the press until the
  -- run ends or stops short): the next mail is the run's to send
  -- (ContinueQueue), and the button stays busy meanwhile. Ctrl+Enter, or
  -- the accept of a question asked before, does nothing there.
  if panel._run then return end
  -- Nor while the queue is moving items into the slots (section 18a). The
  -- pass has them until it has finished, waiting on the client's question
  -- or on the moment before it, and a send now would post the slots half
  -- filled and leave the pass, and any run of mails behind it, nowhere to
  -- go. The button reads busy meanwhile (Q.HoldButton), so this is
  -- Ctrl+Enter, or the accept of a question asked before the pass began.
  -- Nothing is sent and nothing is asked; only while the client's question
  -- is on screen is the player told that it is the thing to answer.
  if ST.QueuePassActive and ST.QueuePassActive() then
    if ST.QueueAwaitingAnswer() then ns.Print(L["MSG_QUEUE_ANSWER_FIRST"]) end
    return
  end
  local toName  = FieldText(panel.ToBox)
  local subject = FieldText(panel.SubjectBox)
  local body    = FieldText(panel.BodyBox)

  if toName == "" then PopupNotice(L["ERR_NO_RECIPIENT"]) return end
  if subject == "" then subject = FirstAttachmentName() or L["DEFAULT_NO_SUBJECT"] end

  if type(SendMail) ~= "function" then
    PopupNotice(L["ERR_SENDMAIL_UNAVAILABLE"])
    return
  end

  -- C.O.D. is a price on the mail in the slots, and the queue's items go on
  -- in further mails that carry no price of their own (Q.SendQueued). So a
  -- press with both is not sent: the player lets go of one or the other.
  -- (A C.O.D. ticked once the queue holds items; the queue itself takes
  -- nothing while C.O.D. is ticked, Q.QueueOpen.)
  local queued = panel._queue
  if IsCODArmed(panel) and queued and #queued > 0 then
    PopupNotice(L["ERR_COD_QUEUE"])
    return
  end

  local mails = MailsInPress(panel)
  local totalCopper = ComposedCopper(panel)
  local attachments = AttachmentCount()
  local cod = IsCODArmed(panel)
  -- The gold that leaves with the press. A C.O.D. price is not gold being
  -- sent (the recipient pays it); a run's gold goes with its first mail.
  local gold = cod and 0 or totalCopper

  -- A press that posts more than one mail, or sends gold, is asked about
  -- first, as the game's own send frame asks about gold: how many mails, the
  -- gold and who gets it. The dialog is not modal, so the answer is for the
  -- press as its question named it: read again on accept, a press that has
  -- changed while the question stood -- another count, another amount,
  -- another recipient, C.O.D. checked or unchecked -- is asked about again,
  -- and one that no longer has a question of its own is not sent on an
  -- answer to a different one.
  -- Items alone to one of the player's own characters are not asked about
  -- (ST.OwnPress, his f93 S02 pick).
  local asks = (mails > 1 or gold > 0) and not ST.OwnPress(panel, toName, gold, cod, attachments)
  if confirmed and (confirmed.mails ~= mails or confirmed.gold ~= gold
      or confirmed.to ~= toName or confirmed.cod ~= cod) then
    confirmed = nil
    if not asks then
      if ns.Print then ns.Print(L["MSG_SEND_FAILED"]) end
      return
    end
  end
  if not confirmed and asks then
    local answer = { mails = mails, gold = gold, to = toName, cod = cod }
    local fmt = ns.Core.Formatting.FormatMoneyIcons
    -- The coins for the question's text, the game's dialog font (RV.Coins).
    local rules = ns.CollectTab and ns.CollectTab.RowRules
    local coins = rules and rules.Coins and rules.Coins(_G.GameFontHighlight) or nil
    local message
    if mails > 1 then
      local items = attachments + #(panel._queue or {})
      local postage = fmt(RunPostage(panel), nil, nil, coins)
      if gold > 0 then
        message = L("SEND_RUN_GOLD_CONFIRM", mails, toName, fmt(gold, nil, nil, coins), items, postage)
      else
        message = L("SEND_RUN_CONFIRM", mails, toName, items, postage)
      end
    else
      message = L("SEND_GOLD_CONFIRM", fmt(gold, nil, nil, coins), toName)
    end
    PopupConfirm(message, L["SEND_RUN_ACCEPT"], function() DoSendMail(panel, answer) end)
    return
  end

  -- Both C.O.D. and attached money are set explicitly on EVERY send: to the
  -- value in use, and to 0 for the one that is not. The send frame's money
  -- state otherwise persists between mails, so an unticked C.O.D. box that
  -- never zeroed the value would let a previous mail's C.O.D. (or gold) ride
  -- along on this one. The unused field is zeroed first, which is the order
  -- Blizzard's own send frame uses.
  if cod then
    -- The game has C.O.D. switched off (Forever): the box is grayed now,
    -- and the press says the game's own reason and sends nothing.
    if not ST.CODAllowed() then
      ST.SyncCOD(panel)
      if type(COD_DISABLED) == "string" then PopupNotice(COD_DISABLED) end
      return
    end
    if attachments <= 0 then
      PopupNotice(L["ERR_COD_NO_ATTACHMENT"])
      return
    end
    if totalCopper <= 0 then
      PopupNotice(L["ERR_COD_ZERO_PRICE"])
      return
    end
    -- The game's own cap (MAX_COD_AMOUNT, in gold): its send frame will not
    -- press Send past it, and the server answers a price over it with
    -- "Internal mail database error." The guidance line already says so
    -- (MailRules, rule 5); the press says it again and sends nothing.
    local capGold = (type(MAX_COD_AMOUNT) == "number" and MAX_COD_AMOUNT > 0) and MAX_COD_AMOUNT or 10000
    if totalCopper > capGold * 10000 then
      PopupNotice(string.format(L["SEND_RULE_COD_CAP"], capGold))
      return
    end
    if type(SetSendMailCOD) ~= "function" then
      PopupNotice(L["ERR_COD_API_UNAVAILABLE"])
      return
    end
    if type(SetSendMailMoney) == "function" then SetSendMailMoney(0) end
    SetSendMailCOD(totalCopper)
  else
    if type(SetSendMailCOD) == "function" then SetSendMailCOD(0) end
    if type(SetSendMailMoney) == "function" then SetSendMailMoney(totalCopper) end
  end

  -- Hold the draft until the server confirms. FinishSend clears it on success,
  -- keeps it on failure, and the timeout below guarantees the button comes
  -- back either way. The token is what stops a stale timeout from settling a
  -- later send.
  sendToken = sendToken + 1
  local myToken = sendToken
  -- `gold` and the purse it leaves: what shows the mail gone if the
  -- server's word on it comes late (ST.ask.Went).
  pendingSend = { panel = panel, toName = toName, token = myToken, subject = FieldText(panel.SubjectBox),
    gold = gold, purse = type(GetMoney) == "function" and GetMoney() or nil }
  -- What it carries, for Sent should the server take it, and the press it
  -- begins (8d).
  ST.sent.press = { to = toName }
  pendingSend.press = ST.sent.press
  pendingSend.record = ST.SentSnapshot(toName, subject, gold, cod and totalCopper or 0)
  -- A run of mails counts itself on the button ("Sending 2 of 3...").
  -- Its mails all carry the words it began with (Q.SendQueued), whatever is
  -- typed in the form meanwhile.
  panel._run = (mails > 1) and { index = 1, total = mails,
    subject = FieldText(panel.SubjectBox), body = FieldText(panel.BodyBox) } or nil
  -- Its slot rows stand until it ends (ST.HoldBegin); the last press's,
  -- still held for a pointer on Send, go first.
  if panel._holdLeave then ST.HoldEnd(panel) end
  ST.HoldBegin(panel, mails)
  SetSendButtonBusy(panel, true)
  -- And the window's progress line, from two mails (ST.LineBegin).
  ST.LineBegin(mails)

  -- On Forever a hyphenated full name goes as the game spells it (Helpers.MailAddress).
  SendMail(Helpers().MailAddress(toName), subject, body)

  C_Timer.After(SEND_TIMEOUT, function()
    if pendingSend and pendingSend.token == myToken then
      FinishSend("timeout")
    end
  end)
  -- Success stays quiet: a popup on the normal path is a popup people learn to
  -- dismiss without reading.
end

-------------------------------------------------------------
-- 8b. Ctrl+Enter
--
-- The draft's fields (To:, Subject, the message and the gold, silver and
-- copper boxes) send on the chosen keys while "Ctrl+Enter sends" is on
-- (the options' Send tab page; MailboxUI, ctrlEnterSends, on by default).
-- The keys are the player's pick from ST.CHORDS (Options > Send tab, Keys;
-- UI.GetSendKeys): Ctrl+Enter unless another is chosen. Each is Enter with
-- modifiers, which every field already hands to its OnEnterPressed, so no
-- key is listened for anywhere else. Off, the keys are the field's plain
-- Enter. Every field asks ST.CtrlEnter, the one way in from the keyboard,
-- and a send still goes through DoSendMail's guard: a press while a mail is
-- with the server does nothing.
--
-- While it is on, the Send button says so at its right end, small and in the
-- secondary grey, in the client's own words for the keys (ST.SendKeys).
-- It stands only where the caption leaves room for it, measured
-- at every change of the caption, the button's width or the option: the
-- caption is never crowded, and a long translation or a narrow window drops
-- the hint rather than the caption. Hidden while the button is disabled (a
-- mail with the server), when the keys do nothing.
-------------------------------------------------------------

ST.HINT = { PAD = 8, GAP = 12 }

function ST.CtrlEnterSends()
  local UI = ns.MailboxUI
  if not (UI and type(UI.GetOption) == "function") then return true end
  return UI.GetOption("ctrlEnterSends")
end

-- The modifiers a chord can name: the client's test for each, the client's
-- name for it, and the English word where the client has none.
ST.KEYS = {
  CTRL  = { down = "IsControlKeyDown", text = "CTRL_KEY_TEXT",  word = "Ctrl" },
  SHIFT = { down = "IsShiftKeyDown",   text = "SHIFT_KEY_TEXT", word = "Shift" },
}

-- The keys a player can send with, in the Keys list's order; the first is
-- the default (nothing saved). Each is Enter with the modifiers in `hold`
-- down and those in `free` up. Ctrl+Enter asks only for Ctrl, whatever else
-- is held, as it always has; Shift+Enter is Shift without Ctrl, so it never
-- answers for Ctrl+Shift+Enter. A chord added later is one line here.
-- (Alt+Enter is left out: reported to be the game's own switch between a
-- window and full screen; not confirmed from the client's files.)
ST.CHORDS = {
  { id = "ctrl",      hold = { "CTRL" } },
  { id = "shift",     hold = { "SHIFT" }, free = { "CTRL" } },
  { id = "ctrlshift", hold = { "CTRL", "SHIFT" } },
}
ST.CHORD_BY = {}
for i = 1, #ST.CHORDS do ST.CHORD_BY[ST.CHORDS[i].id] = ST.CHORDS[i] end

-- The chosen chord (UI.GetSendKeys; Ctrl+Enter where nothing is saved).
function ST.Chord()
  local UI = ns.MailboxUI
  local id = UI and type(UI.GetSendKeys) == "function" and UI.GetSendKeys() or nil
  return ST.CHORD_BY[id] or ST.CHORDS[1]
end

function ST.KeyDown(name)
  local test = _G[ST.KEYS[name].down]
  return type(test) == "function" and test() and true or false
end

-- Whether `chord`'s modifiers are held as it names them. Builds nothing.
function ST.ChordHeld(chord)
  local hold, free = chord.hold, chord.free
  for i = 1, #hold do
    if not ST.KeyDown(hold[i]) then return false end
  end
  if free then
    for i = 1, #free do
      if ST.KeyDown(free[i]) then return false end
    end
  end
  return true
end

-- A field's Enter: true when the chosen keys sent (or the send itself
-- refused), so the field's own Enter does not follow.
function ST.CtrlEnter(panel)
  if not (ST.ChordHeld(ST.Chord()) and ST.CtrlEnterSends()) then return false end
  DoSendMail(panel)
  return true
end

-- A modifier's word: the client's name for it (CTRL_KEY_TEXT and the
-- like). An all-capitals Latin name (CTRL, STRG, SHIFT) is written as a key
-- cap's word is, "Ctrl", "Strg", "Shift"; any other is kept as the client
-- has it.
function ST.KeyWord(name)
  local key = ST.KEYS[name]
  local text = _G[key.text]
  if type(text) ~= "string" or text == "" then return key.word end
  if text:find("^%u%u+$") then text = text:sub(1, 1) .. text:sub(2):lower() end
  return text
end

-- "Ctrl+Enter", "Shift+Enter", "Ctrl+Shift+Enter": made once per chord
-- from the client's names for the keys, the modifiers' (ST.KeyWord) and
-- Enter's as the key bindings list it (GetBindingText), and kept on it.
function ST.ChordWords(chord)
  local words = chord.words
  if words then return words end
  local enter = type(GetBindingText) == "function" and GetBindingText("ENTER") or nil
  if type(enter) ~= "string" or enter == "" then enter = "Enter" end
  words = ""
  for i = 1, #chord.hold do words = words .. ST.KeyWord(chord.hold[i]) .. "+" end
  words = words .. enter
  chord.words = words
  return words
end

-- The chosen keys in the client's own words. Each chord keeps its own, so
-- the words follow a new choice, or a reset, at once.
function ST.SendKeys()
  return ST.ChordWords(ST.Chord())
end

-- The hint on the Send button, made with it: a quiet reminder, so a step
-- under the caption. The house's smallest face, as the options' version
-- text has it (the game's tiny font, in its host copy: floored at 10, the
-- Text size and the host's typeface follow it in place, Theme.CheckHostFonts),
-- and a client without that object keeps the role's. The disabled grey only
-- where the look holds every ink to its ground (Theme section 2c: 4.5:1 on
-- the button at any opacity, 5:1 in Light); elsewhere the button may be the
-- game's red art, which that grey is not proved against, so it keeps the
-- secondary grey (set after the font, which carries a colour of its own).
-- Centred on the button's middle, as the caption is: the two
-- lines' boxes share a centre.
function ST.BuildSendHint(button)
  local hint = Theme.CreateText(button, "secondary")
  if not hint then return end
  local tiny = _G.GameFontWhiteTiny
  if tiny then hint:SetFontObject(Theme.HostFont(tiny)) end
  local grounds = Theme._Grounds
  Theme.SetColor(hint, (grounds and grounds.on) and "textDisabled" or "textSecondary")
  hint:SetPoint("RIGHT", button, "RIGHT", -ST.HINT.PAD, 0)
  hint:SetJustifyH("RIGHT")
  hint:SetWordWrap(false)
  hint.keys = ST.SendKeys()
  hint:SetText(hint.keys)
  hint:Hide()
  button.KeyHint = hint
end

-- Shown while the option is on, the button can send, and the room either side
-- of the centred caption holds the hint with a clear gap before it.
function ST.FitSendHint(panel)
  local button = panel and panel.FillButton
  local hint = button and button.KeyHint
  if not hint then return end
  local show = ST.CtrlEnterSends() and button:IsEnabled() and true or false
  -- The chosen keys' words, set where the choice moved (a string compare,
  -- nothing made).
  local keys = ST.SendKeys()
  if hint.keys ~= keys then
    hint.keys = keys
    hint:SetText(keys)
  end
  if show then
    local caption = button:GetFontString()
    local captionW = caption and caption:GetStringWidth() or 0
    -- The caption is centred on the button's face: the button less the
    -- Sent clock's cell where it stands (ST.SyncSentClock). Before the
    -- first layout pass the button's width falls back to the panel's.
    local width = ResolvedWidth(button, panel, M.inset) - (panel._sentLead or 0)
    local room = (width - captionW) / 2
    show = (hint:GetStringWidth() or 0) + ST.HINT.PAD + ST.HINT.GAP <= room
  end
  hint:SetShown(show)
end

-- The option or the keys changed, or a reset put them back.
function ST.RefreshSendHint()
  ST.FitSendHint(ActivePanel())
end

-------------------------------------------------------------
-- 9. Recipient display and insertion
--
-- Two different strings, and conflating them is what made Postbox offer an
-- unmailable name:
--
--   what is DRAWN     the name, class-coloured, with any realm half dimmed
--                     behind it, so a list of a hundred guildmates still reads
--                     as a list of names.
--   what is INSERTED  the full address, always. A bare name in the To: box
--                     means "on my realm", so for an off-realm character the
--                     realm suffix is not decoration -- drop it and the mail
--                     goes to somebody else, or nowhere.
--
-- ns.Recipients.Display owns the second rule and nothing here re-derives it.
-------------------------------------------------------------

-- "Bob-Draenor" -> class-coloured "Bob" plus a grey realm half. The class is
-- looked up by the FULL address (the cache is keyed on name AND realm), so a
-- same-named character from another realm is not handed the wrong colour.
-- Core/RecipientManager.lua draws its rows the same way.
local function DecorateAddress(address)
  local text = tostring(address or "")
  -- A Forever address is the full name, with no realm half to dim.
  local short, realm
  if not ns.Helpers.TwoPartNames() then short, realm = text:match("^([^%-]+)%-(.+)$") end
  if short then
    return Contacts().GetClassColoredName(text, short)
        .. Theme.Colorize("textSecondary", "-" .. realm)
  end
  return Contacts().GetClassColoredName(text)
end

-- The one route into the To: box. Everything -- the picker, the type-ahead, a
-- reply from the detail view -- goes through it, so no caller can insert a raw
-- collected string and lose a realm suffix.
function ST.SetRecipient(panel, name)
  if not panel or not panel.ToBox then return end
  local R = ns.Recipients
  local value = tostring(name or "")
  if type(R) == "table" and type(R.Display) == "function" then
    local resolved = R.Display(value)
    if resolved ~= "" then value = resolved end
  end
  panel.ToBox:SetText(value)
  panel.ToBox:SetCursorPosition(#value)
  -- A picked name is a finished answer, not a half-typed one: whatever the
  -- inline completion was offering is gone, and the box now holds text the
  -- player did not type a character of. Section 15a measures the next keystroke
  -- against THIS, so an edit to the end of a picked name still completes.
  ResetInlineCompletion(panel, value)
end

-- Reply, from the mail detail view. The compose screen owns its own fields, so
-- the detail asks for a reply rather than writing the boxes itself -- which is
-- also what routes the sender's name through the address rule above. Replying
-- to an off-realm sender whose realm suffix had been dropped addressed the mail
-- to whoever holds that name on the player's own realm.
--
-- The body is deliberately left empty: its placeholder already reads as an
-- invitation to type, and prefilling it means a reply that says "Enjoy!"
-- because nobody cleared it.
--
-- A mail already begun is asked about first (ST.Begun): a reply takes its
-- place whole, words, items, queue and gold, so nothing attached for one
-- person is ever left addressed to another. Cancel leaves it as it was. And
-- nothing happens while a send is under way (ST.ReplyWaits): the mails still
-- to go read the form's subject and message, and the send clears the form as
-- it ends.
function ST.PrepareReply(recipient, subject, confirmed)
  local panel = ActivePanel()
  if not panel or ST.ReplyWaits() then return end

  if ST.Begun(panel) then
    if not confirmed then
      local R = ns.Recipients
      local name = type(R) == "table" and type(R.Display) == "function" and R.Display(tostring(recipient or "")) or ""
      if name == "" then name = tostring(recipient or "") end
      PopupConfirm(L("REPLY_REPLACE_CONFIRM", name), L["BTN_REPLY"], function()
        -- The dialog is not modal: a mailbox closed under it has put the
        -- form away, and there is nothing to reply from.
        local UI = ns.MailboxUI
        if UI and type(UI.IsMailboxOpen) == "function" and not UI.IsMailboxOpen() then return end
        ST.PrepareReply(recipient, subject, true)
      end, "POSTBOX_REPLY_CONFIRM")
      return
    end
    ST.TakeAllOut(panel)
    ClearSendMailMoneyState()
    ClearDraftFields(panel)
  end

  ST.SetRecipient(panel, recipient)

  if panel.SubjectBox then
    panel.SubjectBox:SetText(subject or "")
    panel.SubjectBox:SetCursorPosition(0)
    -- As the box holds it (cut to its length), for ST.Begun.
    panel._replySubject = FieldText(panel.SubjectBox)
  end
  if panel.BodyBox then
    panel.BodyBox:SetText("")
    panel.BodyBox:SetCursorPosition(0)
    panel.BodyBox:SetFocus()
  end

  ST.UpdateSendGuidance(panel)
end

-- Whether a reply must wait: a mail is with the server, a run of mails has
-- not ended, or the queue is moving items into the slots. Says so in chat;
-- the letter's Reply asks before it closes the letter.
function ST.ReplyWaits()
  local panel = ActivePanel()
  if not (pendingSend or (panel and panel._run) or ST.QueuePassActive()) then return false end
  if ns.Print then ns.Print(L["MSG_REPLY_WAIT_SEND"]) end
  return true
end

-- Whether the form holds a mail the player has begun: a message, anything
-- attached or queued, gold or a C.O.D. price, or a subject of their own (not
-- the pin's, nor the one the last reply wrote). A name alone is not one.
function ST.Begun(panel)
  local _, held, money = ST.HandOffDraft(panel)
  if held > 0 or money or FieldText(panel.BodyBox) ~= "" then return true end
  local subject = FieldText(panel.SubjectBox)
  if subject == "" or subject == panel._replySubject then return false end
  local Pin = ST.Pin
  return not (Pin.On() and subject == Pin.Saved(Pin.SUBJECT))
end

-- Every item out of the slots, and the queue forgotten: left behind, it
-- would only refill them. Highest slot first: the client compacts the rest
-- as each one empties. The caller has seen that no send or queue pass has
-- the slots.
function ST.TakeAllOut(panel)
  panel._queue = nil
  if type(ClickSendMailItemButton) == "function" then
    for i = K.SEND_SLOT_COUNT, 1, -1 do
      if SlotHasItem(i) then ClickSendMailItemButton(i, true) end
    end
  end
  if RefreshQueueLabel then RefreshQueueLabel(panel) end
  Invalidate(panel, "slots")
  Invalidate(panel, "bags")
  Invalidate(panel, "cost")
end

-- The player's own Clear: the key after the caption, and the caption's
-- right-click. Not while a send or a queue pass is in flight -- the slots
-- then belong to the mail the server is holding.
function ST.ClearByHand(panel)
  if pendingSend or ST.QueuePassActive() or type(ClickSendMailItemButton) ~= "function" then return end
  GameTooltip:Hide()
  ST.TakeAllOut(panel)
end

-- Clear, a small key right after the caption (after the "+", where that
-- shows): the caption's right-click in plain sight. There only while
-- something is attached or queued, and gray while Send is busy. PAD is each
-- side of its word, OVER how much taller than the caption's line it is, half
-- above and half below, so it stands on the caption's own middle.
--
-- It never cuts the caption or widens the window: where a long caption at a
-- large Text size brings it into the queue's column, the queue's count
-- starts after it, and only then.
ST.CLEAR = { GAP = 6, PAD = 6, OVER = 2 }

function ST.BuildClear(panel, area, under)
  local key = Theme.CreatePlate(area, "segment")
  key:SetText(L["BTN_CLEAR_ATTACHMENTS"])
  key:SetFrameLevel((under:GetFrameLevel() or 0) + 1)
  -- Hooked: the plate's own hover paint stays (Theme.CreatePlate).
  key:HookScript("OnEnter", function(self)
    Theme.TipBegin(self, "ANCHOR_RIGHT")
    Theme.TipTitle(L["BTN_CLEAR_ATTACHMENTS"])
    Theme.TipLine(L["CLEAR_ATTACHMENTS_TIP"])
    GameTooltip:Show()
  end)
  key:HookScript("OnLeave", function() GameTooltip:Hide() end)
  key:SetScript("OnClick", ns.Guard(function(self)
    -- Gray: between two mails of a run too, when neither of its guards holds.
    if not self._empty then ST.ClearByHand(panel) end
  end))
  key:Hide()
  panel.ClearKey = key
end

-- Runs with every refresh of the slots, the queue and the Send button;
-- nothing is set while nothing it stands on has moved.
function ST.SyncClear(panel)
  local key, label = panel and panel.ClearKey, panel and panel.AttachLabel
  if not (key and label) then return end
  local queue = panel._queue
  local on = (queue and #queue > 0) or AttachmentCount() > 0
  local shift = 0
  if on then
    local plus, at = panel.KindKey, nil
    if plus and plus:IsShown() and plus.at then
      at = plus.at + ST.Kind.GAP + plus.w
    else
      at = ceil(tonumber(label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth()) or 0)
    end
    at = at + ST.CLEAR.GAP
    local w = ceil(tonumber((key.Text:GetStringWidth())) or 0) + 2 * ST.CLEAR.PAD
    local h = LabelHeight() + ST.CLEAR.OVER
    if key.at ~= at or key.w ~= w or key.h ~= h then
      key.at, key.w, key.h = at, w, h
      key:SetSize(w, h)
      key:ClearAllPoints()
      key:SetPoint("LEFT", label, "LEFT", at, 0)
    end
    shift = max(0, at + w + ST.CLEAR.GAP - K.SEND_SLOTS_PER_ROW * K.SLOT_STEP_X)
    local button = panel.FillButton
    local busy = (pendingSend or (button and button.IsEnabled and not button:IsEnabled())) and true or false
    if key._empty ~= busy then
      -- The house's dim, as an empty tile's caption (Theme.EmptyTile).
      key._empty = busy
      Theme.SetPlateSelected(key, false)
    end
  end
  if key:IsShown() ~= on then
    -- Gone from under the pointer, its tooltip goes with it.
    if not on and key:IsMouseOver() then GameTooltip:Hide() end
    key:SetShown(on)
  end
  local count = panel.QueueLabel
  if count and (count.shift or 0) ~= shift then
    count.shift = shift
    count:SetPoint("TOPLEFT", panel.QueueStrip, "TOPLEFT", shift, 0)
  end
end

-- Two lists this addon owns must never be on screen at once: the type-ahead
-- popup and the contact picker appear under the same field, within a second of
-- each other, and overlapping them makes both unreadable.
local function CloseOtherLists(panel, keep)
  if panel.SuggestFrame and keep ~= panel.SuggestFrame then panel.SuggestFrame:Hide() end
  if panel.ContactPicker and keep ~= panel.ContactPicker then panel.ContactPicker:Hide() end

  local Dropdown = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
  if Dropdown and Dropdown.CloseAll then Dropdown.CloseAll() end
end

-- Every list this screen can open, closed because the window changed size.
--
-- All three are popups anchored to a control that has just moved and sized from
-- a width that has just changed: the picker measures itself against the
-- category bar and the window's own top and bottom edges, the type-ahead spans
-- the recipient field, and the shared select control's list hangs off its
-- toggle. Left open through a drag-resize each one sits at the geometry it was
-- opened at, which reads as a detached panel floating over the window.
--
-- WHAT THIS DELIBERATELY DOES NOT TOUCH: the recipient box. Somebody dragging
-- the window mid-sentence must not lose their focus or their text, so nothing
-- here calls ClearFocus or SetText. The type-ahead's debounce token IS bumped,
-- because otherwise a pass scheduled a moment before the drag reopens the popup
-- 150ms into it -- at which point closing it was pointless. The next keystroke
-- schedules a fresh pass and it comes back, correctly placed.
local function CloseListsForResize(panel)
  -- The message box growing under the cursor is NOT one of those resizes. The
  -- window's top-left has not moved, so nothing the player opened has moved out
  -- from under them, and closing the list they are reading -- or cancelling the
  -- type-ahead pass for the name they are halfway through typing -- is exactly
  -- the interruption the elastic window exists to avoid. Section 16b stamps the
  -- frame it grew on; this is the same frame if we are inside that growth.
  local grewAt = panel._autoGrowAt
  if grewAt and type(GetTime) == "function" and GetTime() == grewAt then return end

  local sf = panel.SuggestFrame
  if sf and sf:IsShown() then
    panel._suggestToken = (panel._suggestToken or 0) + 1
    sf:Hide()
  end

  -- Its OnHide clears the category bar's active tile, so the bar cannot be left
  -- marking a list that is no longer on screen.
  local picker = panel.ContactPicker
  if picker and picker:IsShown() then picker:Hide() end

  local Dropdown = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
  if Dropdown and Dropdown.CloseAll then Dropdown.CloseAll() end
end

-------------------------------------------------------------
-- 10. Sorting for a browsable list
--
-- Names are sorted for the eye, not for the byte: accented letters group with
-- their base letter and Cyrillic sorts as Cyrillic, so a French or Russian
-- roster reads as one alphabet rather than two.
--
-- The fold that does that belongs to Core/ContactService.lua, next to the names
-- it describes, and is PRECOMPUTED there once per entry (`entry.fold`) with a
-- memo behind it for the names that reach no source -- the player's own stored
-- favourites. It used to live here and run INSIDE the comparator: eight gsub
-- passes plus an upper, twice per comparison, which on a 900-member guild is
-- roughly 160,000 transient strings for one click on the Guild tile, and again
-- on every right-click favourite toggle because that repopulates in place.
-------------------------------------------------------------

-- Decorate, sort, undecorate. `sortKeys` is filled once per entry before the
-- sort -- N memo lookups -- so the comparator itself allocates nothing and
-- calls nothing.
local sortScratch, sortKeys = {}, {}

local function SortKeyLess(a, b)
  local af, bf = sortKeys[a], sortKeys[b]
  -- Byte order within a folded tie, so the sort stays total and stable.
  if af == bf then return a < b end
  return af < bf
end

-- Sorts a COPY, and that is load-bearing: the contact service's buckets are its
-- own arrays, reused across queries and handed out by reference, so sorting one
-- in place would reorder the service's cache from a draw call.
--
-- `recent` is deliberately in recency order end to end, which is why the recent
-- section is never passed through here at all -- see PICKER_SECTIONS' `ordered`
-- flag and the populate loop that honours it.
local function SortForDisplay(entries)
  local CS = Contacts()
  -- string.upper is not the same collation, only a safe one: it is reached
  -- solely if the contact service is somehow unavailable, in which case there
  -- is nothing to sort either.
  local fold = (type(CS) == "table" and type(CS.Fold) == "function") and CS.Fold or string.upper

  local copy = sortScratch
  for i = #copy, 1, -1 do copy[i] = nil end
  for key in pairs(sortKeys) do sortKeys[key] = nil end

  for i = 1, #entries do
    local name = entries[i]
    copy[i] = name
    sortKeys[name] = fold(name)
  end

  table.sort(copy, SortKeyLess)
  return copy
end

-------------------------------------------------------------
-- 11. Curation strings
--
-- Every key here stands in all seven locales (Core/Locales.lua), so none
-- needs a fallback of the client's own words.
-------------------------------------------------------------

-- A name's gesture beyond its click, right-click hides, in one grey line of
-- the house's gesture form (its star has a tooltip of its own).
local function RowHintText()
  return L["CONTACT_ROW_TIP"]
end

-------------------------------------------------------------
-- 12. The favourite star
--
-- The art, the atlas probe and the empty-state tint are all Core/Theme.lua's --
-- the recipient manager draws the same star, and the two windows have to agree
-- about what a favourite looks like. The reasoning for the artwork and for why
-- neither state is ever faded lives there, next to the code it explains.
--
-- Aliased rather than called through Theme at each site: this file names the
-- control a favourite icon, and the four call sites below read better for it.
-------------------------------------------------------------

local ApplyFavoriteIcon = Theme.SetStarArt

-- Reads the stored rows directly rather than calling R.Favorites(): the state
-- map is sparse (only recipients with non-default state have a row), and it
-- calls R.Key on no row, which must not run before the realm name is known (see
-- Core/Recipients.lua); the bar is drawn only once the mailbox is. It counts the Favorites list the star opens, so the
-- character being played, which that list leaves out, is not counted; the
-- manager, which lists it, counts every favorite.
local function FavoriteCount()
  local R = ns.Recipients
  if type(R) ~= "table" or type(R.ForEach) ~= "function" then return 0 end
  local CS = Contacts()
  local IsMe = (type(CS) == "table" and type(CS.IsMe) == "function") and CS.IsMe or nil
  local count = 0
  R.ForEach(function(key, row)
    if row.fav and not (IsMe and IsMe(key)) then count = count + 1 end
  end)
  return count
end

-------------------------------------------------------------
-- 13. The recipient category bar
--
-- A strip directly under the recipient field: a favourites star pinned left,
-- and five named categories -- Recent, Alts, Friends, Guild, All -- tiling
-- everything the star leaves. One click opens the list you actually want --
-- there is no "open a picker, then choose a category inside it" step.
--
-- The star is the only member that is not a word, because it is the only one
-- whose meaning a single glyph carries outright and the only one that counts
-- what is behind it. Everything else is a caption, in the same words the
-- recipient manager's filter row uses.
--
-- The bar replaced the picker's own filter tabs, so it has to say which
-- category is OPEN, not merely which one the mouse is over. Hover and active
-- are therefore tracked separately and active wins, otherwise OnLeave would
-- wipe the only indication of what the list below is showing.
--
-- THE PLATES ARE THE THEME'S, not this file's. Every tile and the star are
-- Theme.CreatePlate(bar, "tile"), which is the same control the window tabs and
-- the collect screen's view segments are drawn from.
--
-- This is the fix for the defect the bar was reported for. It used to paint its
-- own plates: `_bg:SetColorTexture(1, 1, 1, fill)` at fill 0.10 / 0.17 / 0.26,
-- i.e. white at a tenth to a quarter of an alpha -- 74% to 90% SEE-THROUGH. On
-- an opaque window that reads as a faint wash; under EllesmereUI, where the
-- window follows the user's own opacity setting, there was nothing behind it
-- and the game world rendered straight through the bar, under captions the
-- player then had to read against moving scenery.
--
-- The factory's ladder is the opposite: it rises in colour AND alpha together,
-- from 0.94 idle to 0.99 selected, so the more prominent state is always the
-- more SUBSTANTIAL one and even an idle tile brings its own ground. It also
-- carries the 1px ring, the lit top bevel, the hover wash and the caption tones
-- this file used to reimplement, and it files every texture it owns in
-- `__pbPlateArt` so a host-UI skin can retire the lot in one call.
--
-- The factory publishes its fill as `_bg` under exactly the name the hand-
-- rolled bar gave it, which is why adopting it here was a deletion rather than
-- a rewrite. Nothing below reaches for that texture; it is named for the
-- benefit of anything that still does.
-------------------------------------------------------------

-- BAR_H lives in section 1 with the other band heights.
-- A width, not a height: the star is square-ish at the tile height and there is
-- no width token, because a width that must seat a 14px glyph plus its padding
-- is not on the spacing ladder.
local BAR_ICON_W    = 24
local BAR_ICON_SIZE = M.iconSize            -- 14
-- Tile to tile inside one dense strip: the ladder's smallest rung, the same one
-- BAR_GAP uses to bind the bar to the field above it.
local BAR_TILE_GAP  = M.space.hair

-- The star is the one button that changes size: with favourites it shows how
-- many, so the two states differ by CONTENT and not merely by the shade of a
-- 14px glyph. BAR_ICON_PAD is the padding each side of the CONTENT -- glyph
-- alone, or glyph plus count -- so the button is never narrower than the empty
-- state and the content always sits centred in whatever width it ends up with.
-- Derived, not written: it is exactly half the leftover at the empty width, so
-- the two cannot drift if either the button or the glyph is ever resized.
local BAR_ICON_PAD  = floor((BAR_ICON_W - BAR_ICON_SIZE) / 2)
local BAR_COUNT_GAP = M.space.hair
-- The cap on that count is Theme.CountCap: the five word tiles share whatever
-- the star leaves them, and the recipient manager's star has the same problem.
-- The width is still measured from the rendered string, so nothing clips
-- whatever the number turns out to be.

-- THE STAR AND ITS COUNT ARE ONE OBJECT, and it is centred as one.
--
-- The count is a number the player has not seen before -- none, "1", "23" --
-- so its width is not knowable in advance and cannot be reserved. The previous
-- layout pinned the glyph a fixed pad from the LEFT edge and grew the button
-- rightwards to seat the number, which centres the pair only for as long as the
-- number measures exactly what the button was widened by. Under a host UI that
-- re-fonts our text after we measured it, it does not, and the star ends up
-- hard against the left edge with the number hanging off the right.
--
-- So both halves come from one measurement, taken at the moment the count is
-- set: the group's width decides the button's width, and the group is then
-- placed at half the leftover. With no count that is the empty state's own
-- padding to the pixel, so nothing moves when there is nothing to count.
--
-- Called from RefreshContactBar, which is the one place the count changes.
local function LayoutFavoriteGroup(star)
  local icon = star and star.Icon
  if not icon then return end

  local count = star.Count
  local countWidth = 0
  if count and count:IsShown() then
    countWidth = ceil(count:GetStringWidth() or 0)
  end

  local group = BAR_ICON_SIZE + ((countWidth > 0) and (BAR_COUNT_GAP + countWidth) or 0)
  -- Never narrower than the glyph's own button: a one-digit count must not
  -- produce a star smaller than the one standing beside it a moment ago.
  local width = max(BAR_ICON_W, group + 2 * BAR_ICON_PAD)
  star:SetWidth(width)

  icon:ClearAllPoints()
  icon:SetPoint("LEFT", star, "LEFT", floor((width - group) / 2), 0)
end

-- Repaints one bar button from its own state. The plate itself is entirely the
-- theme's: `flagged` is the star with favourites behind it (one step up from
-- idle, so selection still wins), `selected` is the category whose list is
-- open, and the caption tones follow from those without being named here.
--
-- What is left is the ONE fact the plate factory cannot know: the category
-- behind this tile is EMPTY. A property of the data, not of the control, so it
-- has to be re-applied after every repaint the factory makes -- including the
-- hover repaints, which is why this is called from the bar's OnEnter and
-- OnLeave as well as from the style pass below.
--
-- The tile stays clickable and keeps its plate: the empty state it opens
-- explains the category better than a dead button would, and a disabled control
-- cannot say WHY it is disabled. Only the caption drops to the disabled tone.
-- This is the recipient manager's rule (TintEmptyCaption there); the two bars
-- sit under the same star, name the same categories, and now agree about which
-- of them have anything behind them.
--
-- The star is exempt in both windows: its empty state is different ARTWORK
-- (a hollow outline instead of a filled star), not a fainter version of the
-- same glyph. It is also the only member of the bar without a caption, which is
-- why this reaches for `Text` alone -- every other tile now wears a word.
local TintEmptyCaption = Theme.DimEmptyTile

local function StyleBarButton(b)
  if not b then return end
  -- Flagged then selected, and the caption tint last of all. Theme.SetTileState
  -- owns that order because the recipient manager's bar depends on it too.
  Theme.SetTileState(b, b._active, b._isStar and b._hasFavorites)
  TintEmptyCaption(b)
end

local FavoriteCountText = Theme.CountBadgeText

-- Tile widths come from the panel width, so no caption here carries a fixed
-- width. When a translated label is still too long for its share, Theme.FitText
-- truncates it and records the full text; the tile's own OnEnter puts that in a
-- tooltip. Truncate-with-a-tooltip is the last step of the theme's fit rule and
-- the only one a tile with an optional label is allowed to take.
local function FitTileLabel(b, width)
  if not b or not b.Text then return end
  Theme.FitText(b.Text, max(width - 2 * M.tightGap, 1), b._label, b)
end

-- Derives every tile's edges from the usable width rather than rounding one
-- shared width n times: the latter loses up to n-1 px and the last tile then
-- stops short of the button on its right.
local function LayoutContactBar(panel)
  local bar = panel and panel.ContactBar
  if not bar then return end

  -- The bar spans the recipient field, which is inset one margin each side of
  -- the panel. Falling back to that is what makes the FIRST paint correct:
  -- an anchored width reads 0 until the first layout pass, and the previous
  -- build's answer was a deferred timer, so six controls visibly jumped into
  -- place a frame after the window opened.
  local width = ResolvedWidth(bar, panel, M.inset)
  if width < 40 then return end

  -- A button the player took off the bar has no tile (ST.Bar.Ticked; its
  -- names are still under All): the tiles left share the width. All always
  -- stands.
  local tiles = panel.ContactTiles
  local count = 0
  for i = 1, #tiles do
    local b = tiles[i]
    local on = ST.Bar.Ticked(b._catId)
    b._onBar = on
    if on then count = count + 1 end
    b:SetShown(on)
  end
  if count == 0 then return end

  -- The star is the one fixed-width member of the bar, and its width tracks its
  -- favourite count, so read it rather than assuming the no-count width.
  -- Everything else -- All included -- is a tile sharing what is left.
  --
  -- One joined bar, the house's ring row (Inbox | Done, History's clock |
  -- Received | Sent): each button over the last column of the one before
  -- (a gap of -1), every button's own ring put away for one ring under the
  -- whole bar, so each line between two shown neighbours is that ring
  -- showing through the one column neither fill covers. The Blizzard look
  -- draws this bar as one strip in the game's art, laid for the hair between
  -- tiles (Skin_Blizzard's bar), and keeps that layout.
  local star = panel.FavoriteButton
  local joined = not Theme.NativeLook()
  local gap = joined and -1 or BAR_TILE_GAP
  local lead = ((star and star:GetWidth()) or BAR_ICON_W) + gap

  local usable = width - lead
  if usable < count then return end

  panel._barColumns = Theme.ColumnEdges(usable, count, gap, panel._barColumns)
  local columns = panel._barColumns

  local slot, last = 0, nil
  for i = 1, #tiles do
    local b = tiles[i]
    if b._onBar then
      slot = slot + 1
      last = b
      local column = columns[slot]
      b:ClearAllPoints()
      b:SetWidth(max(column.width, 1))
      b:SetPoint("TOPLEFT", bar, "TOPLEFT", lead + column.left, 0)
      FitTileLabel(b, column.width)
    end
  end
  -- The ring: made the first time the bar is joined, on the bar under its
  -- buttons, with the list of every cell it can hold (the star first); its
  -- ends the star and the last shown button (All, which always stands). Its
  -- ends round where a style rounds a joined row's (MailMemory.JoinRing).
  local MM, ring = ns.MailMemory, bar.Ring
  if joined and star and MM and MM.JoinRing then
    if not ring then
      ring = bar:CreateTexture(nil, "BACKGROUND", nil, -1)
      ring:Hide()
      bar.Ring = ring
      bar.RingCells = { star }
      for i = 1, #tiles do bar.RingCells[i + 1] = tiles[i] end
    end
    MM.JoinRing(ring, bar.RingCells, true, star, last)
    MM.PaintRing(ring, star)
    return
  end
  if ring and MM and MM.JoinRing then MM.JoinRing(ring, bar.RingCells, false) end
  -- Its ends, where a style rounds a strip's (ns.Skin.RoundStrip).
  if ns.Skin and ns.Skin.RoundStrip then ns.Skin.RoundStrip(bar, star, tiles) end
end

-- Mirrors the picker's state onto the bar: which category is open, and how many
-- favourites there are.
local function RefreshContactBar(panel)
  if not panel or not panel.ContactButtons then return end

  local picker = panel.ContactPicker
  local active = (picker and picker:IsShown()) and (picker.Filter or "all") or nil

  for _, b in ipairs(panel.ContactButtons) do
    b._active = (b._catId == active)
    StyleBarButton(b)
  end

  local star = panel.FavoriteButton
  if star then
    local count = FavoriteCount()
    star._favoriteCount = count
    star._hasFavorites = count > 0
    -- Active regardless of the count: the star opens the list either way, so an
    -- open-but-empty favourites view still has to say that it is the open one.
    star._active = (active == "favorites")
    ApplyFavoriteIcon(star.Icon, star._hasFavorites)

    local text = FavoriteCountText(count)
    if text and star.Count then
      star.Count:SetText(text)
      star.Count:Show()
    elseif star.Count then
      star.Count:Hide()
    end
    -- Both the button's width and the glyph's position, from one measurement of
    -- what is actually on the button.
    LayoutFavoriteGroup(star)
    StyleBarButton(star)
  end

  -- The star's width is the tiles' left edge, so a changed count re-tiles the
  -- rest of the bar.
  LayoutContactBar(panel)
end

-- Public, for the recipient manager: it favourites and unfavourites in a window
-- of its own, which can be open beside the mailbox, and the star on this bar
-- shows a count that would otherwise sit there wrong until the tab was next
-- shown. Nothing else holds a reference to the panel, so it is reached through
-- MailboxUI; a mailbox that has never been opened simply has nothing to update.
function ST.RefreshRecipientBar()
  local panel = ActivePanel()
  if panel then RefreshContactBar(panel) end
  -- After Reset everything, the pin it cleared (19a).
  if panel and ST.Pin.Paint then ST.Pin.Paint(panel, true) end
end

-------------------------------------------------------------
-- 14. The contact picker
--
-- A Postbox-owned scrolling panel rather than a Blizzard context menu. The
-- client's menu frames are Compositor-guarded and their submenu panels can only
-- be reached through an API that taints Blizzard's menu pipeline, so a nested
-- category > name menu rendered with no background we were permitted to draw.
-- Owning the frame means we control its opacity, it is skinned with the rest of
-- the addon, and the whole list is visible at once. See COMBAT_TAINT.md.
-------------------------------------------------------------

local ROW_H       = M.listRowHeight   -- 18
local ROW_INDENT  = 14                -- names indent under a flush-left heading
local HEADER_H    = 17
local HEADER_GAP  = M.gap             -- air above every group but the first
local PICKER_PAD  = 5
local PICKER_GAP  = 2                 -- between the bar and the panel it opens
local PICKER_MIN_W, PICKER_MAX_H, PICKER_MIN_H = 220, 320, 80
-- The picker may not touch the window's own edge.
local PICKER_EDGE_PAD = 6

-- How many of the Recent list the ALL view shows. Recent is a shortcut to the
-- top of the mail history there, not a second copy of it: six names is about
-- who a player is actually corresponding with this session, and it keeps the
-- unfiltered view from opening on a wall of one category. Clicking the Recent
-- tile shows the whole list, uncapped.
local RECENT_PICKER_MAX = 6

-- Section order in the unfiltered view. Hoisted: rebuilding it per populate is
-- seven tables and seven locale lookups for a list that never changes.
--
-- THE ORDER IS THE CATEGORY BAR'S, deliberately: star, Recent, Alts, Friends,
-- Guild. The bar above the picker and the recipient manager's bar already agree
-- with each other; this used to agree with neither, and led with a heading
-- ("Recent alliance") that appeared on no bar at all. The one section with no
-- tile, Recently grouped, stands above Guild, nearer the people you mailed.
--
-- The headings say which list each is: the people you mailed are "Recently
-- mailed" here, beside "Recently grouped", while the tile keeps the short
-- "Recent" (headings show only when the view holds more than one section).
--
--   `ordered`  the source arrives in a meaningful order of its own and must NOT
--              be alphabetised. Mail history is one; Recently grouped arrives
--              most recent first from its own pick.
--   `max`      a cap applied in the ALL view only (see the populate loop).
--   `picked`   the section's names come from ST.Grouped.Pick, not straight
--              from the service's list, and only in the ALL view.
--
-- `grouped` is C_RecentAllies: the people you grouped with. Not a list anybody
-- browses whole, so the ALL view shows the five most recently grouped
-- (ST.Grouped, under Recent's six) and leaves out anyone it already lists
-- under Favorites, Recently mailed, Alts, Friends or Guild; the full list is
-- the type-ahead's and Manage Recipients'. The client's own autocomplete
-- leftovers (`other`) get no section: they are always empty for the empty
-- query this picker asks with.
--
-- `manual` DOES get one: those are recipients added by hand in the manager and
-- since un-favourited, so no live source knows about them and without a section
-- here they are reachable only from the other window.
--
-- Membership across the service's lists is not exclusive, so the All view can
-- show a guildmate you mailed yesterday under both Recently mailed and Guild,
-- and a favorite under Favorites and its own list. That is correct and left
-- alone: Recent is a six-name shortcut, Guild is the roster, and a person
-- legitimately answers to both. The cap is what keeps the repetition to at
-- most six names. Recently grouped alone repeats no one: its five are the
-- people the view does not already offer.
local PICKER_SECTIONS = {
  { key = "favorites", titleKey = "CONTACT_FAVORITES" },
  { key = "recent",    titleKey = "CONTACT_RECENTLY_MAILED", ordered = true, max = RECENT_PICKER_MAX },
  { key = "alts",      titleKey = "CONTACT_ALTS" },
  { key = "friends",   titleKey = "CONTACT_FRIENDS" },
  { key = "grouped",   titleKey = "CONTACT_RECENTLY_GROUPED", ordered = true, picked = true },
  { key = "guild",     titleKey = "CONTACT_GUILD" },
  { key = "manual",    titleKey = "CONTACT_MANUAL" },
}

-- The ALL view's Recently grouped section: at most MAX of the people the
-- service lists as recently grouped (hidden names are already out), the most
-- recently grouped first (CS.GroupedWhen; the list's own A to Z on a tie, and
-- after them anyone the client gave no time),
-- leaving out every name the view lists in another section. The two kept
-- tables are filled in place: a populate builds none. `listed` holds every
-- name of the other sections, a guild's roster included, and only while
-- anyone is recently grouped.
ST.Grouped = { MAX = 5, listed = {}, out = {} }

function ST.Grouped.Pick(results)
  local G = ST.Grouped
  local out, listed = G.out, G.listed
  for i = #out, 1, -1 do out[i] = nil end
  local grouped = results.grouped
  if not grouped or #grouped == 0 then return out end
  for address in pairs(listed) do listed[address] = nil end
  for i = 1, #PICKER_SECTIONS do
    local section = PICKER_SECTIONS[i]
    local list = not section.picked and results[section.key]
    if list then
      local n = #list
      if section.max and section.max < n then n = section.max end
      for j = 1, n do listed[list[j]] = true end
    end
  end
  local CS = Contacts()
  local When = type(CS) == "table" and CS.GroupedWhen or nil
  for _ = 1, G.MAX do
    local best, bestWhen = nil, nil
    for j = 1, #grouped do
      local address = grouped[j]
      if not listed[address] then
        local t = When and When(address) or -1
        if not best or t > bestWhen then best, bestWhen = address, t end
      end
    end
    if not best then break end
    out[#out + 1] = best
    listed[best] = true
  end
  return out
end

-- What the bar and its lists ask the service with: every source, whatever the
-- options suggest as you type. Kept, so a populate builds none.
ST.LIST_OPTS = { includeOff = true }

-- WHICH TILES HAVE NOTHING BEHIND THEM.
--
-- Declared here, with the section table it reads, because the picker and the
-- category bar have to agree: a tile is empty exactly when the list it opens
-- would be. The bar's own repaint (RefreshContactBar) only READS the verdict --
-- it runs on every open, close and favourite toggle and must stay a repaint --
-- so the verdict is recomputed only where a snapshot is being built anyway:
-- the picker's populate, the tab being shown, and the contacts listener in
-- section 15b. `results` is that snapshot where the caller already has one.
--
-- LOADING IS NOT EMPTY. The guild roster and the friends list arrive from the
-- server a moment after login; dimming a guild tile for that moment and
-- undimming it a second later is worse than never dimming it. While the service
-- says its sources are still coming in, nothing is dimmed and the verdict is
-- marked provisional -- which is the flag section 15b comes back for.
--
-- The tile ids ARE the service's source ids, so there is no mapping table.
local function CategoryHasEntries(results, id)
  local list = results[id]
  return (list and #list > 0) and true or false
end

function RefreshCategoryEmptiness(panel, results)
  if not panel or not panel.ContactButtons then return end

  local CS = Contacts()
  if type(CS) ~= "table" or type(CS.BuildSuggestions) ~= "function" then return end

  local ready = true
  if type(CS.SourcesReady) == "function" then
    local ok, answer = pcall(CS.SourcesReady)
    -- A service that cannot answer is treated as ready: the alternative is a
    -- bar that never dims at all.
    ready = (not ok) or (answer and true or false)
  end
  panel._catEmptyProvisional = not ready

  results = results or CS.BuildSuggestions("", ST.LIST_OPTS)

  for i = 1, #panel.ContactButtons do
    local b = panel.ContactButtons[i]
    local id = b._catId
    -- The star answers to its own favourite count (RefreshContactBar) and the
    -- All button is handled below, from every section rather than from one.
    if id and id ~= "all" and id ~= "favorites" then
      b._empty = ready and not CategoryHasEntries(results, id)
    end
  end

  local all = panel.AllButton
  if all then
    -- All is empty only when every section it would show is -- including the
    -- two that have no tile of their own (favourites, and hand-added
    -- recipients), because the unfiltered view still lists them.
    local any = false
    for i = 1, #PICKER_SECTIONS do
      if CategoryHasEntries(results, PICKER_SECTIONS[i].key) then
        any = true
        break
      end
    end
    all._empty = ready and not any
  end
end

-- Forward declaration: a row's click handler repopulates the list it is in.
local PopulateContactPicker

-- Row scripts are installed ONCE, at creation, and read the row's identity from
-- a field re-bound on each acquire. Installing them per populate is a closure
-- per row per refresh, and WoW cannot free either.
-- The house tooltip (Theme's Tooltips): the whole address in its class's
-- colour as the title, inked for the tooltip (dark in Light mode too), then
-- the gestures under a blank line. The type-ahead's rows say the same.
function ST.RecipientTip(owner, address)
  Theme.TipBegin(owner)
  Theme.TipTitle(Contacts().GetClassColoredName(address or "", nil, "tooltip"))
  Theme.TipHint(RowHintText())
  GameTooltip:Show()
end

-------------------------------------------------------------
-- 14a. A name's two curation gestures, in both lists
--
-- One rule for every list of names: right-click hides, and favoriting is the
-- star. A right-click on a name in the picker or the type-ahead hides it,
-- with or without a modifier, once -- the Characters list's gesture, so it
-- means the same in every list of names. The star at the row's end is a
-- control of its own: filled on a favorite, a hollow outline on any other
-- name while the pointer is on the row, so the normal row keeps its look and
-- the click it offers shows where it lands. A click on the star favorites or
-- unfavorites and never picks the row. The picker keeps what it hides under
-- a Hidden foot at its end (14b), where a click brings a name back; Manage
-- Recipients lists every hidden name.
--
-- On a table, not as chunk locals: this file once passed Lua 5.1's 200.
-------------------------------------------------------------

ST.Curate = {}

-- row -> its star drawn from its state: filled for a favorite; the hollow
-- outline while the pointer is on the row (`_hot`), in the unlit star's
-- near-white (in Light, the unlit art's near-black, as Manage Recipients'
-- stars at rest), and in Manage Recipients' light gold while it is on the star
-- itself (`_starHot`), each drawn solid in the art's shape so it reads on
-- the row's hover and Tab washes (Theme.PaintStarOutline, row.StarOutline);
-- nothing otherwise. The row's own fields, so the picker's rows and the
-- type-ahead's share it.
function ST.Curate.PaintStar(row)
  local star = row and row.Star
  if not star then return end
  local outline = row.StarOutline
  if row._fav then
    ApplyFavoriteIcon(star, true)
    star:Show()
  elseif row._hot or row._starHot then
    Theme.PaintStarOutline(star, outline, row._starHot)
    return
  else
    star:Hide()
  end
  if outline then outline:Hide() end
end

-- The star's tooltip, as Manage Recipients' star says it (its strings): what
-- a favorite is, then the click.
function ST.Curate.StarTip(owner, fav)
  Theme.TipBegin(owner, "ANCHOR_RIGHT")
  Theme.TipTitle(L["CONTACT_FAVORITES"])
  Theme.TipLine(fav and L["RM_TIP_FAV_ON"] or L["RM_TIP_FAV_OFF"])
  Theme.TipHint(fav and L["RM_HINT_FAV_ON"] or L["RM_HINT_FAV_OFF"])
  GameTooltip:Show()
end

-- name -> hidden from every list Postbox offers names in (Recipients clears
-- its favorite with it). Once, not a toggle: a name in these lists is never
-- a hidden one.
function ST.Curate.Hide(name)
  local R = ns.Recipients
  if type(R) ~= "table" or type(R.SetHidden) ~= "function" then return end
  R.SetHidden(name, true)
end

-- The sections whose hidden names the foot gathers: the picker's own but
-- Favorites, which holds no hidden name (hiding clears the star) and
-- records none that was one. Recently grouped has no tile, so its hidden
-- names join the foot of All (and of Favorites, which gathers All's).
ST.Curate.HIDDEN_FROM = { "recent", "alts", "friends", "guild", "grouped", "manual" }

-- The typing list's Hidden foot (15c): the one options table its pass asks
-- with, kept, so a keystroke builds none; and how many hidden names it lists
-- under the foot before "See all" hands the rest to Manage Recipients.
ST.Curate.SUGGEST_OPTS = { hiddenMatches = true, ranked = K.MAX_SUGGESTIONS }
ST.Curate.SUGGEST_HIDDEN_MAX = 3

-- picker, filter -> the hidden names of the sections the filter puts on
-- screen, each once, in the picker's two kept tables (unsorted). Favorites
-- gathers every section's, as All does: a hidden name was perhaps a
-- favorite, and nothing says which, so its foot is All's (shown again, a
-- name goes back to its own list, unstarred).
function ST.Curate.HiddenNames(picker, filter)
  local out, seen = picker._hiddenList, picker._hiddenSeen
  for i = #out, 1, -1 do out[i] = nil end
  for key in pairs(seen) do seen[key] = nil end
  local CS = Contacts()
  if type(CS) ~= "table" or type(CS.HiddenIn) ~= "function" then return out end
  local every = filter == "all" or filter == "favorites"
  local from = ST.Curate.HIDDEN_FROM
  for i = 1, #from do
    local id = from[i]
    if every or filter == id then CS.HiddenIn(id, out, seen) end
  end
  return out
end

-- name -> favorited, or unfavorited: the star's click.
function ST.Curate.ToggleFavorite(name)
  local R = ns.Recipients
  if type(R) ~= "table" or type(R.SetFavorite) ~= "function" then return end
  R.SetFavorite(name, not R.IsFavorite(name))
end

local function RowEnter(self)
  Theme.StyleMailRow(self, self._position or 0, true)
  local kind = self._kind
  if kind == "foot" then
    GameTooltip:Hide()
    return
  end
  if kind == "hidden" then
    Theme.TipBegin(self)
    Theme.TipTitle(Contacts().GetClassColoredName(self.address or "", nil, "tooltip"))
    Theme.TipHint(L["GROUPS_HIDDEN_HINT"])
    GameTooltip:Show()
    return
  end
  self._hot = true
  ST.Curate.PaintStar(self)
  ST.RecipientTip(self, self.address)
end

local function RowLeave(self)
  Theme.StyleMailRow(self, self._position or 0, false)
  self._hot = false
  ST.Curate.PaintStar(self)
  GameTooltip:Hide()
end

local function RowClick(self, button)
  local picker = self._picker
  local panel = picker and picker.panel
  local kind = self._kind
  if not panel or not (self.address or kind == "foot") then return end
  local name = self.address

  -- The foot folds and unfolds; a hidden name under it, clicked with
  -- either button, is offered again.
  if kind == "foot" or kind == "hidden" then
    if kind == "foot" then
      picker._showHidden = not picker._showHidden
    else
      local R = ns.Recipients
      if type(R) == "table" and type(R.SetHidden) == "function" then R.SetHidden(name, false) end
    end
    PopulateContactPicker(picker)
    if ST.Curate.Place then ST.Curate.Place(panel, picker) end
    RefreshContactBar(panel)
    if self:IsShown() and self:IsMouseOver() then RowEnter(self) else GameTooltip:Hide() end
    return
  end

  if button == "RightButton" then
    ST.Curate.Hide(name)
    GameTooltip:Hide()
    -- Repopulate in place: the row the player just hid leaves the list for
    -- the foot, which unfolds, so where it went is on screen and so is the
    -- way back -- as the Characters list does it. The picker stays open.
    picker._showHidden = true
    PopulateContactPicker(picker)
    if ST.Curate.Place then ST.Curate.Place(panel, picker) end
    RefreshContactBar(panel)
    return
  end

  ST.SetRecipient(panel, name)
  picker:Hide()
end

-- The picker row's star: its own button over the row's right end, so its
-- click never reaches the row. Entering it keeps the row's hover wash (the
-- row gets an OnLeave as the pointer crosses onto it); a right-click on it is
-- the row's right-click.
function ST.Curate.PickerStarEnter(self)
  local row = self._row
  row._starHot = true
  Theme.StyleMailRow(row, row._position or 0, true)
  ST.Curate.PaintStar(row)
  ST.Curate.StarTip(self, row._fav)
end

function ST.Curate.PickerStarLeave(self)
  local row = self._row
  row._starHot = false
  Theme.StyleMailRow(row, row._position or 0, false)
  ST.Curate.PaintStar(row)
  GameTooltip:Hide()
end

function ST.Curate.PickerStarClick(self, button)
  local row = self._row
  if button == "RightButton" then return RowClick(row, button) end
  local picker = row._picker
  local name = row.address
  if not (picker and picker.panel and name) then return end
  ST.Curate.ToggleFavorite(name)
  -- In place, as a hide is: a new favorite joins the favorites section and
  -- the bar's count follows.
  PopulateContactPicker(picker)
  if ST.Curate.Place then ST.Curate.Place(picker.panel, picker) end
  RefreshContactBar(picker.panel)
  if self:IsVisible() and self:IsMouseOver() then
    ST.Curate.PickerStarEnter(self)
  else
    GameTooltip:Hide()
  end
end

-- ONE WIDGET PER VISIBLE ROW, not per name. `index` is a VIEWPORT slot, so the
-- pool is bounded by how many rows fit on screen (~14 at PICKER_MAX_H) rather
-- than by the size of the list. It used to be indexed by the row's position in
-- the whole list, which meant the first click on the All or Guild tile in a
-- 900-member guild permanently created ~900 Buttons, each with a FontString and
-- a Texture, none of which WoW can ever free.
--
-- Nothing about a row is skinned by a host UI -- neither skin's tree walk acts
-- on an untagged Button, deliberately, so that mail rows and picker rows keep
-- the addon's own striping -- so a recycled row's whole appearance comes from
-- BindPickerRow below, which runs on every bind rather than only at creation.
local function AcquireRow(picker, index)
  local row = picker.Rows[index]
  if row then return row, false end

  row = CreateFrame("Button", nil, picker.Child)
  row:SetHeight(ROW_H)
  row._picker = picker

  row.Text = Theme.CreateText(row, "bodySmall")
  row.Text:SetPoint("LEFT", row, "LEFT", ROW_INDENT, 0)
  row.Text:SetPoint("RIGHT", row, "RIGHT", -16, 0)
  row.Text:SetJustifyH("LEFT")
  row.Text:SetWordWrap(false)

  -- Favourite marker, so membership is legible from any category, and the
  -- control that sets it (14a): a button over the 16 units the text leaves
  -- at the row's end, the glyph where it always stood.
  row.StarButton = CreateFrame("Button", nil, row)
  row.StarButton:SetSize(16, ROW_H)
  row.StarButton:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  row.StarButton._row = row
  row.StarButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row.StarButton:SetScript("OnEnter", ST.Curate.PickerStarEnter)
  row.StarButton:SetScript("OnLeave", ST.Curate.PickerStarLeave)
  row.StarButton:SetScript("OnClick", ST.Curate.PickerStarClick)
  row.Star = row.StarButton:CreateTexture(nil, "OVERLAY")
  row.Star:SetSize(11, 11)
  row.Star:SetPoint("RIGHT", row, "RIGHT", -3, 0)
  ApplyFavoriteIcon(row.Star, true)
  row.Star:Hide()
  -- The unlit star as the pointer finds it, over the art (14a, PaintStar).
  row.StarOutline = Theme.StarOutline(row.StarButton, 11, "OVERLAY")
  if row.StarOutline then row.StarOutline:SetPoint("CENTER", row.Star, "CENTER", 0, 0) end

  -- The Hidden foot's parts (14b): the hairline over the foot, between the
  -- names offered and the ones that are not, and "Show" at a hidden name's
  -- end, the one thing on its row to do.
  row.Rule = row:CreateTexture(nil, "ARTWORK")
  row.Rule:SetHeight(1)
  row.Rule:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.Rule:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
  Theme.FillChrome(row.Rule, 0.12)
  row.Rule:Hide()
  row.ShowText = Theme.CreateText(row, "secondary")
  row.ShowText:SetPoint("RIGHT", row, "RIGHT", -3, 0)
  row.ShowText:SetJustifyH("RIGHT")
  row.ShowText:Hide()

  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row:SetScript("OnEnter", RowEnter)
  row:SetScript("OnLeave", RowLeave)
  row:SetScript("OnClick", ns.Guard(RowClick))
  -- Its tooltip and its star's follow the name the row shows after each
  -- pass (Theme.TipFollow).
  row.__pbTipRow, row.StarButton.__pbTipRow = row, row

  picker.Rows[index] = row
  return row, true
end

-- Group headings. These used to be drawn with the row widget -- same indent,
-- same font, a faint background of their own -- which made them read as
-- clickable rows that happened not to respond. They are their own widget: a
-- plain Frame, so it cannot take a click even in principle; flush left where
-- names are indented; the brand gold where names are white; and a rule running
-- out to the right edge.
--
-- Pooled by viewport slot like the rows, for the same reason -- and because a
-- heading scrolled off the top must be free to become the next one scrolled in
-- at the bottom.
local function AcquireHeader(picker, index)
  local header = picker.Headers[index]
  if header then return header, false end

  header = CreateFrame("Frame", nil, picker.Child)
  header:SetHeight(HEADER_H)
  header:EnableMouse(false)

  header.Text = Theme.CreateText(header, "heading")
  header.Text:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 2, 2)
  header.Text:SetJustifyH("LEFT")
  header.Text:SetWordWrap(false)

  -- Anchored to the label's own right edge: the font string is unconstrained,
  -- so it sizes to the text and the rule always starts just after it, in any
  -- locale.
  header.Rule = header:CreateTexture(nil, "ARTWORK")
  header.Rule:SetHeight(1)
  header.Rule:SetPoint("LEFT", header.Text, "RIGHT", M.gap, 0)
  header.Rule:SetPoint("RIGHT", header, "RIGHT", -2, 0)
  Theme.FillColor(header.Rule, "accentRule")

  picker.Headers[index] = header
  return header, true
end

-- Everything a row shows, applied on every bind.
--
-- Deliberately not split into "set once at creation" and "set per refresh": a
-- recycled row carries the previous name's label, star and stripe until each is
-- overwritten, so anything that is not rewritten here is a stale artefact of
-- whoever occupied the slot last.
local function BindPickerRow(row, item)
  local name = item.address
  local kind = item.kind
  row.address = name
  row._position = item.position
  row._kind = kind

  -- The text's right edge: clear of the star on a name, of "Show" on a
  -- hidden one, the row's end on the foot. Set again only when a recycled row
  -- changes kind.
  if row._layoutKind ~= kind then
    row._layoutKind = kind
    row.Text:ClearAllPoints()
    row.Text:SetPoint("LEFT", row, "LEFT", ROW_INDENT, 0)
    if kind == "hidden" then
      row.Text:SetPoint("RIGHT", row.ShowText, "LEFT", -M.gap, 0)
    elseif kind == "foot" then
      row.Text:SetPoint("RIGHT", row, "RIGHT", -3, 0)
    else
      row.Text:SetPoint("RIGHT", row, "RIGHT", -16, 0)
    end
  end

  if kind then
    -- The foot, "Hidden (N)", brighter while unfolded (its state rises in
    -- colour, not alpha alone); a hidden name in the disabled grey at full
    -- strength, with "Show" at its end. Neither has a star.
    row._fav, row._hot, row._starHot = false, false, false
    row.StarButton:Hide()
    row.Star:Hide()
    row.Rule:SetShown(kind == "foot")
    if kind == "foot" then
      row.Text:SetText(Theme.Colorize(row._picker._showHidden and "textPrimary" or "textSecondary", item.title or ""))
      row.ShowText:Hide()
    else
      row.Text:SetText(Theme.Colorize("textDisabled", name or ""))
      row.ShowText:SetText(L["PICKER_SHOW"])
      row.ShowText:Show()
    end
    if row:IsMouseOver() then
      RowEnter(row)
    else
      Theme.StyleMailRow(row, item.position, false)
    end
    return
  end
  row.Rule:Hide()
  row.ShowText:Hide()
  row.StarButton:Show()

  local R = ns.Recipients
  local stored = (type(R) == "table" and type(R.Get) == "function") and R.Get(name) or nil

  local label = DecorateAddress(name)
  -- The note is a picker-only affordance: the as-you-type rows are a single
  -- tight line and have no room for it.
  if stored and type(stored.note) == "string" and stored.note ~= "" then
    label = label .. "  " .. Theme.Colorize("textDisabled", stored.note)
  end
  row.Text:SetText(label)
  row._fav = stored ~= nil and stored.fav == true
  row._hot = false
  ST.Curate.PaintStar(row)

  -- Painted from the row's DISPLAYED position through the same primitive the
  -- mail list uses, so the two lists stripe alike and the stripe stays put as
  -- the list scrolls under it.
  --
  -- A row rebound while the cursor is over it never gets an OnLeave and never
  -- gets a fresh OnEnter, so it would keep the previous name's highlight AND
  -- the previous name's tooltip. Re-running the enter handler settles both.
  if row:IsMouseOver() then
    RowEnter(row)
  else
    Theme.StyleMailRow(row, item.position, false)
  end
end

-- Materialises only the slice of the display list the viewport can show, and
-- re-binds it on every scroll tick.
--
-- The list is not uniform-height (headings are 17px, names 18, and a heading
-- carries HEADER_GAP of air above it), so the first visible item cannot be
-- derived by division the way the mail list's can. Each item carries its own
-- resolved `y` instead, and those are monotonically increasing, so the first
-- one is found by bisection -- O(log n) per scroll tick rather than O(n).
local function UpdatePickerRows(picker)
  local scroll = picker.Scroll
  -- Nothing to bind before EnsureContactPicker has finished wiring the frame up.
  if not (scroll and picker.Rows and picker._items) then return end

  local items = picker._items
  local count = picker._itemCount or 0

  -- A frame whose size comes only from its anchors reports 0 until the first
  -- layout pass, and the FIRST open must not be the one pass that materialises
  -- the entire list. Derive the viewport from the picker, and failing that from
  -- the picker's own ceiling: an over-estimate costs a few surplus rows, an
  -- unbounded one costs a frame per name.
  local viewport = scroll:GetHeight() or 0
  if viewport <= 1 then viewport = max((picker:GetHeight() or 0) - 2 * PICKER_PAD, 0) end
  if viewport <= 1 then viewport = PICKER_MAX_H end

  local offset = scroll:GetVerticalScroll() or 0

  -- The first item whose BOTTOM edge is still below the top of the viewport.
  local first, lo, hi = count + 1, 1, count
  while lo <= hi do
    local mid = floor((lo + hi) / 2)
    local item = items[mid]
    if item.y + (item.header and HEADER_H or ROW_H) > offset then
      first, hi = mid, mid - 1
    else
      lo = mid + 1
    end
  end

  local rowsUsed, headersUsed, created = 0, 0, false
  local limit = offset + viewport

  for index = first, count do
    local item = items[index]
    if item.y >= limit then break end

    local y = -item.y
    if item.header then
      headersUsed = headersUsed + 1
      local header, isNew = AcquireHeader(picker, headersUsed)
      created = created or isNew
      -- TOPLEFT + TOPRIGHT, never LEFT/RIGHT: two corner points on the same
      -- edge fix the width and the top without also constraining the vertical
      -- centre, which would fight SetHeight.
      header:ClearAllPoints()
      header:SetPoint("TOPLEFT", picker.Child, "TOPLEFT", 0, y)
      header:SetPoint("TOPRIGHT", picker.Child, "TOPRIGHT", 0, y)
      header.Text:SetText(item.title or "")
      header:Show()
    else
      rowsUsed = rowsUsed + 1
      local row, isNew = AcquireRow(picker, rowsUsed)
      created = created or isNew
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", picker.Child, "TOPLEFT", 0, y)
      row:SetPoint("TOPRIGHT", picker.Child, "TOPRIGHT", 0, y)
      -- Shown before it is bound, so BindPickerRow's IsMouseOver test is asked
      -- of a row that is actually on screen.
      row:Show()
      BindPickerRow(row, item)
    end
  end

  -- Surplus widgets are hidden, never destroyed or re-parented, and their
  -- identity is dropped with them so a click on a hidden row cannot address
  -- whoever used to be in that slot.
  for i = rowsUsed + 1, #picker.Rows do
    local row = picker.Rows[i]
    row.address, row._kind = nil, nil
    row:Hide()
  end
  for i = headersUsed + 1, #picker.Headers do
    picker.Headers[i]:Hide()
  end

  -- Widgets built on this pass have never been through the skin. Neither skin
  -- currently acts on an untagged Button or a bare Frame, so this is insurance
  -- rather than a requirement -- but it is what the other two lists do, and a
  -- row that first appears three scroll ticks in must not be the one the skins
  -- never saw.
  if created and ns.Skin and ns.Skin.Refresh then
    pcall(ns.Skin.Refresh, picker:GetParent())
  end
  -- A row's tooltip follows the name the row shows now.
  Theme.TipFollow(picker.Child)
end

local function EnsureContactPicker(panel)
  if panel.ContactPicker then return panel.ContactPicker end

  local f = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  f:SetSize(PICKER_MIN_W, PICKER_MAX_H)
  -- Over the form whatever the window's strata has been since (issue 6).
  Theme.HoldPopupLayer(f)
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)

  -- The one card surface. Its own near-black fill was close, but its neutral
  -- grey border was the only grey border in the addon and it sat next to the
  -- type-ahead popup, which was warm. ApplyCard also sets __postboxPanel, so
  -- the tag can no longer be set here without the surface or the other way
  -- round -- which is exactly how the two skins came to disagree about which
  -- frames they skinned.
  Theme.ApplyCard(f)
  f:Hide()

  f.panel = panel
  -- Which category the list is narrowed to; the bar sets it before opening us.
  f.Filter = "all"

  local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", f, "TOPLEFT", PICKER_PAD, -PICKER_PAD)
  -- One gutter width for every scroll frame in the addon, wide enough that the
  -- classic bar clears the container's border art.
  scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -M.scrollGutter, PICKER_PAD)
  scroll.scrollBarHideable = 1
  Theme.SlimScrollBar(scroll, f, PICKER_PAD)

  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(PICKER_MIN_W - M.scrollGutter - PICKER_PAD, 10)
  scroll:SetScrollChild(child)

  -- Two pools, deliberately: a heading is never a recycled row, so it can never
  -- inherit a row's click handler or lose its own styling to one. Both are
  -- indexed by VIEWPORT SLOT -- see AcquireRow -- and `_items` is the flat
  -- display list they are bound from.
  --
  -- Filled in BEFORE the scroll hooks below: those call UpdatePickerRows, which
  -- reads every one of them.
  f.Scroll, f.Child, f.Rows, f.Headers = scroll, child, {}, {}
  f._items, f._itemCount = {}, 0
  -- The Hidden foot's names, gathered per populate into these two, kept.
  f._hiddenList, f._hiddenSeen = {}, {}

  -- HookScript, not SetScript: UIPanelScrollFrameTemplate installs its own
  -- handlers on both of these and replacing them desynchronises the scroll bar
  -- from the frame it scrolls. (OnSizeChanged was a SetScript here, which is
  -- how the picker's bar could disagree with its own content.)
  scroll:HookScript("OnSizeChanged", function(_, w)
    if w and w > 10 then child:SetWidth(w) end
    UpdatePickerRows(f)
  end)
  scroll:HookScript("OnVerticalScroll", function() UpdatePickerRows(f) end)

  -- What the picker says when the category it was opened on holds nothing.
  -- Favourites is the one everybody meets empty on day one: the star opens the
  -- list rather than refusing to, and this is where "you have none yet" gets
  -- explained along with how to leave that state.
  f.Empty = Theme.CreateText(child, "secondary")
  f.Empty:SetPoint("TOPLEFT", child, "TOPLEFT", ROW_INDENT - M.gap, -M.inset)
  f.Empty:SetPoint("TOPRIGHT", child, "TOPRIGHT", -M.gap, -M.inset)
  f.Empty:SetJustifyH("LEFT")
  f.Empty:SetJustifyV("TOP")
  f.Empty:SetWordWrap(true)
  f.Empty:Hide()

  -- Whatever closes the picker (a pick, the toggle, a Hide from elsewhere) also
  -- has to clear the bar's active highlight.
  f:SetScript("OnHide", function()
    -- Only our own row tooltip, never whatever else happens to be showing --
    -- the star button's, when its click is what closed us.
    local owner = GameTooltip.GetOwner and GameTooltip:GetOwner()
    if owner and ((owner.GetParent and owner:GetParent() == child)
                  or (owner._row and owner._row._picker == f)) then
      GameTooltip:Hide()
    end
    -- The Hidden foot is folded again for the next time.
    f._showHidden = false
    RefreshContactBar(panel)
  end)
  -- One Escape closes it before the window (Helpers.RegisterEscPopup).
  ns.Core.UI.Helpers.RegisterEscPopup(f)

  panel.ContactPicker = f
  return f
end

-- Empty-state copy, per category.
--
-- "Nothing in this list yet." is true and useless in the two cases players
-- actually meet: not being in a guild, and clicking Guild inside the roster
-- round trip on a cold login. Only ContactService knows which of those it is --
-- it is the only module that knows whether a request is still outstanding -- so
-- it decides, and returns a LOCALE KEY rather than a sentence so every string
-- stays in Core/Locales.lua. The recipient manager asks the same function, so
-- the two windows cannot explain the same empty list differently.
--
-- The picker's filter ids are already the service's source ids ("guild",
-- "friends", "alts", "recent"), so there is no mapping table. `all` and
-- `favorites` fall through: favourites is the one the user is sent to by a
-- button rather than by choosing a category, so it is the one that has to
-- teach, and it has copy of its own.
local function EmptyPickerText(filter)
  if filter == "favorites" then return L["CONTACT_EMPTY_FAVORITES"] end

  local CS = Contacts()
  if type(CS) == "table" and type(CS.EmptyReason) == "function" then
    local ok, key = pcall(CS.EmptyReason, filter)
    if ok and type(key) == "string" and key ~= "" then return L[key] end
  end
  return L["CONTACT_EMPTY_CATEGORY"]
end

-- Which sections the current filter puts on screen.
--
-- A tile shows exactly its own source now. The Recent tile used to also open
-- the recent-allies bucket, which is how "Recent" came to mean two things at
-- once and how a group with no tile of its own got on screen.
--
-- The wrapper tables are reused across populates rather than rebuilt: six
-- tables per open is not much, but this runs again on every right-click
-- favourite toggle.
local visibleSections = {}

local function CollectSections(results, filter)
  local count = 0
  for i = 1, #PICKER_SECTIONS do
    local section = PICKER_SECTIONS[i]
    local entries
    if section.picked then
      entries = filter == "all" and ST.Grouped.Pick(results) or nil
    else
      entries = (filter == "all" or filter == section.key) and results[section.key] or nil
    end
    if entries and #entries > 0 then
      count = count + 1
      local slot = visibleSections[count]
      if not slot then slot = {}; visibleSections[count] = slot end
      slot.section, slot.entries = section, entries
    end
  end
  for i = #visibleSections, count + 1, -1 do visibleSections[i] = nil end
  return visibleSections
end

-- Builds the flat DISPLAY LIST -- every heading and every name, each with its
-- resolved y -- and hands it to UpdatePickerRows, which materialises only the
-- part of it the viewport can show.
--
-- Splitting the two is what bounds the widget count by the viewport rather than
-- by the roster. It also moves the per-name string work (R.Get, DecorateAddress,
-- Theme.Colorize) out of here and into the bind, so a 900-name list costs 900
-- table entries instead of 900 frames and 2,700 strings.
function PopulateContactPicker(picker)
  local panel = picker.panel
  if not panel then return end

  local filter = picker.Filter or "all"

  -- Hidden recipients stay out of every list this screen draws, this one and
  -- the type-ahead alike. The recipient manager is the window that asks for
  -- them, because it is the one you go to in order to unhide.
  local results = Contacts().BuildSuggestions("", ST.LIST_OPTS)
  -- The snapshot the bar's dimming needs, while it is in hand and free. Every
  -- route that changes what a category holds -- a favourite toggled, a hidden
  -- recipient restored, a roster arriving -- comes back through here.
  RefreshCategoryEmptiness(panel, results)
  local sections = CollectSections(results, filter)

  -- Headings are only drawn when more than one section is on screen. A filtered
  -- view -- or an unfiltered one that happens to hold a single group -- is one
  -- list, and one list does not need a label saying so.
  local withHeadings = #sections > 1

  local items = picker._items
  local count, rowCount, y = 0, 0, 0

  -- Item tables are reused in place across populates, so a favourite toggle on
  -- a large roster reallocates nothing.
  local function PushItem()
    count = count + 1
    local item = items[count]
    if not item then item = {}; items[count] = item end
    item.y = y
    return item
  end

  for i = 1, #sections do
    local section = sections[i].section
    local entries = sections[i].entries

    if withHeadings then
      -- Air above every group but the first, so a heading belongs to the names
      -- below it rather than sitting in the middle of the list.
      if y > 0 then y = y + HEADER_GAP end
      local item = PushItem()
      item.header, item.title = true, L[section.titleKey]
      item.address, item.position, item.kind = nil, nil, nil
      y = y + HEADER_H
    end

    -- The `recent` list arrives most-recent-first and that order is the entire
    -- reason the category exists, so it is NOT passed through SortForDisplay --
    -- which would alphabetise it and put the person you wrote to ten minutes
    -- ago thirtieth. Note the sorted branch returns the shared scratch array
    -- and the unsorted one returns the service's own; neither is written to.
    local ordered = section.ordered and entries or SortForDisplay(entries)

    -- The cap belongs to the ALL view alone. There Recent is a shortcut to the
    -- top of the mail history sitting above the full lists; clicking the Recent
    -- tile is a request for the whole thing.
    local limit = #ordered
    if filter == "all" and section.max and section.max < limit then limit = section.max end

    for j = 1, limit do
      rowCount = rowCount + 1
      local item = PushItem()
      item.header, item.title = nil, nil
      item.address, item.position, item.kind = ordered[j], rowCount, nil
      y = y + ROW_H
    end
  end

  if rowCount == 0 then
    picker.Empty:SetText(EmptyPickerText(filter))
    picker.Empty:Show()
    -- Measured rather than fixed: the German string runs a line longer than the
    -- English one, and a fixed height would cut it off inside a scroll frame
    -- with nothing to scroll to.
    y = max(ceil(picker.Empty:GetStringHeight() or 0) + 2 * M.inset, 48)
  else
    picker.Empty:Hide()
  end

  -- 14b. The Hidden foot: "Hidden (N)" under the list while any name of the
  -- sections on screen is hidden, as the Characters list has it (MailMemory,
  -- LoadPicker). Folded, it is the one row; unfolded, the hidden names follow
  -- it by name, each with Show at its end. Never left out while there are
  -- hidden names, an empty list's included; folded again as the picker closes.
  local hidden = ST.Curate.HiddenNames(picker, filter)
  if #hidden > 0 then
    y = y + HEADER_GAP
    local foot = PushItem()
    foot.header, foot.kind = nil, "foot"
    foot.title = L("PICKER_HIDDEN", #hidden)
    rowCount = rowCount + 1
    foot.address, foot.position = nil, rowCount
    y = y + ROW_H
    if picker._showHidden then
      local ordered = SortForDisplay(hidden)
      for j = 1, #ordered do
        rowCount = rowCount + 1
        local item = PushItem()
        item.header, item.title, item.kind = nil, nil, "hidden"
        item.address, item.position = ordered[j], rowCount
        y = y + ROW_H
      end
    end
  end

  for i = #items, count + 1, -1 do items[i] = nil end
  picker._itemCount = count

  local content = max(y, 10)
  picker.Child:SetHeight(content)
  picker._contentHeight = y + 2 * PICKER_PAD

  -- A favourite toggle can shorten the list under a scroll offset that was
  -- valid a moment ago. The scroll frame keeps that offset, the bind then finds
  -- no items past it, and the viewport goes blank over a list that has content.
  -- Clamp before anything reads the offset.
  local scroll = picker.Scroll
  if scroll then
    local maxScroll = max(0, content - (scroll:GetHeight() or 0))
    if (scroll:GetVerticalScroll() or 0) > maxScroll then scroll:SetVerticalScroll(maxScroll) end
    if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
  end

  UpdatePickerRows(picker)
end

-- Places the picker below the bar, or above it when there is more room there,
-- and clamps its height to the room actually available. It could previously be
-- 320px tall anchored ~70px down a ~330px panel and simply hung off the bottom
-- of the window.
local function PlacePicker(panel, picker)
  local bar = panel.ContactBar
  local desired = min(max(picker._contentHeight or PICKER_MIN_H, PICKER_MIN_H), PICKER_MAX_H)

  -- The picker belongs to the window, so the window's edges are the limit; the
  -- screen is the fallback when the window cannot be measured.
  local frame = ns.MailboxUI and ns.MailboxUI._frame
  local floorY = frame and frame.GetBottom and frame:GetBottom() or nil
  local ceilY  = frame and frame.GetTop and frame:GetTop() or nil
  if type(floorY) ~= "number" then floorY = 0 end
  if type(ceilY) ~= "number" then
    ceilY = (UIParent and UIParent.GetTop and UIParent:GetTop()) or 768
  end

  local anchorBottom = bar.GetBottom and bar:GetBottom() or nil
  local anchorTop    = bar.GetTop and bar:GetTop() or nil

  local above = false
  local room = desired
  if type(anchorBottom) == "number" and type(anchorTop) == "number" then
    local below = anchorBottom - PICKER_GAP - (floorY + PICKER_EDGE_PAD)
    local over  = (ceilY - PICKER_EDGE_PAD) - (anchorTop + PICKER_GAP)
    if below < desired and over > below then
      above, room = true, over
    else
      room = below
    end
  end

  -- A window too short to hold even the minimum gets the minimum: a list 40px
  -- tall is unusable, and at that point a few pixels of overhang is the lesser
  -- fault. Everything above that clamps exactly.
  picker:SetHeight(max(min(desired, room), PICKER_MIN_H))
  picker:SetWidth(max(ResolvedWidth(bar, panel, M.inset), PICKER_MIN_W))

  picker:ClearAllPoints()
  if above then
    picker:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", 0, PICKER_GAP)
  else
    picker:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -PICKER_GAP)
  end
end

-- For the rows' own clicks (14a), which are defined above this: a list that
-- folds its foot open, or gains a favorite, asks for the height it now needs.
ST.Curate.Place = PlacePicker

local function OpenContactMenu(panel, filter)
  local picker = EnsureContactPicker(panel)

  -- Clicking the category you are already showing closes the picker; clicking a
  -- different one switches to it without a second click.
  if picker:IsShown() and (not filter or picker.Filter == filter) then
    picker:Hide()
    return
  end

  if filter then picker.Filter = filter end
  CloseOtherLists(panel, picker)

  -- A list opened from the bar starts at the top: switching from a guild you
  -- were 400px into, to Alts, must not land halfway down a list of four. Only
  -- an IN-PLACE repopulate keeps the offset -- a hide, a star or the foot
  -- calls PopulateContactPicker directly and never comes through here, which is
  -- what keeps the row the player just clicked under their cursor.
  if picker.Scroll then picker.Scroll:SetVerticalScroll(0) end

  PopulateContactPicker(picker)
  PlacePicker(panel, picker)
  picker:Show()
  picker:Raise()
  RefreshContactBar(panel)

  -- The picker's PARENT, not the picker: both skins walk the children of what
  -- they are given, so passing the picker itself would skin its rows and leave
  -- its own card surface unstyled until the window was next re-shown.
  if ns.Skin and ns.Skin.Refresh then ns.Skin.Refresh(picker:GetParent()) end
end

-- The settings were reset (MailboxUI, ApplyResetLive): an open picker closes,
-- since the names it shows may have gone with them, and the bar is laid again
-- with the buttons it now has.
function ST.ResetBar()
  local panel = ActivePanel()
  if not panel then return end
  local picker = panel.ContactPicker
  if picker and picker:IsShown() then picker:Hide() end
  RefreshCategoryEmptiness(panel)
  ST.Bar.Changed()
end

-------------------------------------------------------------
-- 15. The type-ahead popup
--
-- Appears under the recipient field as the player types. Same card surface as
-- the picker: the two can appear within a second of each other under the same
-- field and must look identical.
-------------------------------------------------------------

local SUGGEST_ROW_H  = ROW_H
local SUGGEST_PAD    = 2
-- The player is still typing. Querying every source on every keystroke walked a
-- guild roster of hundreds per character; one pass 150ms after they stop is
-- indistinguishable to them and a fraction of the work.
local SUGGEST_DEBOUNCE = 0.15
-- Long enough that a click on a suggestion lands before the popup goes away.
local SUGGEST_GRACE = 0.15

-- THE ORDER, in one line: Favorites first; then the people you mail, most
-- mails first and the most recently mailed first on a tie; then everyone
-- else in the order below. In each of the three, names that start with what
-- was typed come before names that only contain it. ContactService ranks
-- every match by it before the cut to eight (BuildSuggestions' `ranked`,
-- its Rank section, which says where the counts come from); this list is
-- that rule's last step, the order among everyone else, and the order the
-- lists fall back to without it.
--
-- Favourites lead: they are stored state, so a favourite who has left the guild
-- (and is in no live source any more) is still completable. Then the live
-- sources, most-likely first.
--
--   `recent` before `alts` because a type-ahead should lead with who the player
--   actually writes to.
--   `grouped` -- people recently grouped with -- is here even though it gets no
--   section in the picker: a half-remembered name from last night's dungeon is
--   exactly what a type-ahead is for, which is not the same as a list anybody
--   browses.
--   `manual` and `other` last, in that order: a hand-added recipient is at
--   least something the player entered themselves, whereas `other` is whatever
--   the client's own autocomplete offered that no source claimed -- the least
--   confident answer in the set.
--
-- Membership across these lists is no longer exclusive (the same guildmate can
-- be in `recent`, `guild` AND `friends`), which is what makes each category
-- true to its name. The lowercase dedup below is what collapses the repeats,
-- and this flat list is the one place a single answer per person is wanted.
local SUGGEST_ORDER = {
  "favorites", "recent", "alts", "guild", "friends", "grouped", "manual", "other",
}

-- HIDDEN MEANS HIDDEN. No opts, exactly like the picker above: a recipient the
-- player has hidden is absent from this list, not present-but-dimmed. Hiding
-- used to remove a name from the browsable lists only, on the reasoning that
-- somebody typing the name themselves should still be completed -- which meant
-- the gesture the tooltip advertised appeared to do nothing at all in the one
-- list it was performed in. The field is free text, so a hidden name can still
-- be typed out in full; the recipient manager's Hidden filter is the way back.
-- And the list's own foot (15c): "Hidden (N)" under the matches for the hidden
-- names that match what is typed, a click away from being shown again. They
-- are never among the matches, so Tab and the completion never reach them.

local suggestFlat, suggestSeen = {}, {}

-------------------------------------------------------------
-- 15a. The To: box completes itself, and Tab walks the popup
--
-- Two things happen under the To: box, and they are kept distinct on purpose:
--
--   INLINE COMPLETION. Type "ars", the box reads "Arsol" with "ol" SELECTED,
--   so carrying on typing simply replaces it and the completion never has to
--   be dismissed. It is the popup's first row that can be reached by
--   EXTENDING what was typed; a row that matched by substring is never
--   completed to, because that would rewrite the player's own characters.
--
--   TAB. Every press puts the next popup row into the box, top to bottom in
--   the popup's own order -- substring matches included -- and Shift+Tab
--   walks back up; both wrap. The row being held is the one in the box: the
--   inline completion's row when one is showing, so the first press steps
--   PAST it, to the row below; with nothing completed the first press takes
--   row one. There is no separate "accept" press, because the box holding
--   the name IS acceptance -- Enter, or leaving the field, takes what is
--   there. A row Tab has taken is a whole address, cursor at the end,
--   nothing selected: typing after it appends, Escape puts the typed text
--   back. The popup stays open with a marker on the row being held, so the
--   player can see what is held and what the next press will take.
--
--   Tab used to walk a different list from the one on screen -- the
--   completable rows only -- which is why it appeared to skip: with "sh"
--   typed and Shameo, How-Crushridge, Khrash, Shaanked showing, the second
--   press went to Shaanked. Then, for a while, the first press re-took the
--   completed row -- a capital letter and a realm, nothing the player could
--   use -- so the second name was always two presses away. One list, one
--   rule, now: the press moves.
--
-- Three rules keep the inline half from fighting the player, and every one of
-- them is a rule because breaking it is what makes this pattern hated:
--
--   IT ONLY EVER EXTENDS. The completion is `typed .. remainder` -- the
--   player's own characters, byte for byte, with their own casing, plus the
--   tail of the suggestion.
--
--   IT ONLY FIRES ON AN INSERTION AT THE END. Never on a deletion, never on an
--   edit in the middle, never on a paste. Backspace that re-completed the
--   character just removed would make the field impossible to shorten, and a
--   completion appended while the cursor is in the middle of the text is simply
--   somebody else typing. `AppendedOneChar` plus a cursor-at-the-end test is the
--   whole of that decision.
--
--   IT USES THE POPUP'S OWN RANKING. There is exactly one ordered list of
--   suggestions on this screen (`suggestFlat`), and both halves read it rather
--   than scoring anything themselves, so the popup, the completion and Tab
--   can never disagree about who the best answer is.
--
-- MATCHING is CS.Fold, the same fold the lists sort by. It maps characters one
-- to one -- an accented letter to its base, a Cyrillic letter to its capital
-- -- and does NOT preserve byte length, so the splice counts CHARACTERS on the
-- raw name: fold(name) starting with fold(typed) means the first N characters
-- of name are what was typed, and the remainder starts after those N.
-------------------------------------------------------------

-- Panel state, all of it:
--
--   _acTyped   what the player actually typed (never includes completed text)
--   _acPrev    the box's text as of the last time this code looked at it
--   _acFull    the text this code last wrote into the box, or nil
--   _acName    the popup row _acFull stands for
--   _acList    the popup's rows in its order (suggestFlat itself), or nil
--   _acIndex   where _acName sits in _acList, or nil once it is no longer there
--   _acTaken   Tab has taken a row: a whole address, nothing selected
--   _acArmed   the last edit was an insertion at the end (see NoteRecipientEdit)
--   _acGuard   set around our own SetText, so it cannot read as a player edit

-- Forward: defined after CompletionShowing, called from the offer paths above it.
local PaintTabMarker

-- True when `text` is `base` with exactly ONE more character on the end.
--
-- Characters, not bytes: an accented or Cyrillic letter is two bytes and typing
-- one must still complete. Counting bytes would have made this feature work in
-- enUS and quietly not at all in frFR and ruRU. The same test is what rejects a
-- PASTE -- two characters arriving at once are not a keystroke.
local function AppendedOneChar(base, text)
  local n = #base
  if #text <= n then return false end
  if text:sub(1, n) ~= base then return false end

  local lead = string.byte(text, n + 1)
  -- A continuation byte where a character should start: the text grew, but not
  -- by a whole character.
  if lead >= 128 and lead < 192 then return false end
  for i = n + 2, #text do
    local b = string.byte(text, i)
    -- Anything that is not a continuation byte begins a SECOND character.
    if b < 128 or b >= 192 then return false end
  end
  return true
end

-- The first popup row that can be reached by EXTENDING `typed`, and the text
-- that extension puts in the box. nil when no row extends what was typed.
--
-- nil, too, when what was typed is already a whole name the popup lists: "Bob"
-- with Bob and Bob-Draenor both listed stays "Bob". Asked the way the list
-- itself tells two rows apart: its address (a name on the player's own realm
-- bare, whether or not the realm was typed) in the same lowercase the list
-- dedups by, so suggestSeen, filled by the same pass, answers it.
local function FirstInlineCompletion(typed)
  if typed == "" then return nil end
  local CS = Contacts()
  if type(CS) ~= "table" or type(CS.Fold) ~= "function" then return nil end
  local H = Helpers()

  local R = ns.Recipients
  local address = (type(R) == "table" and type(R.Address) == "function") and R.Address(typed) or ""
  if suggestSeen[H.Lower(address ~= "" and address or typed)] then return nil end
  -- A name hidden from the list, typed in full, is a whole name too: it shows
  -- under the foot, and "Bob" hidden with Bobby listed stays Bob.
  if type(R) == "table" and type(R.IsHidden) == "function" and R.IsHidden(typed) then return nil end

  local folded = CS.Fold(typed)
  local count = H.CharCount(typed)
  for i = 1, #suggestFlat do
    local name = suggestFlat[i]
    if CS.Fold(name):sub(1, #folded) == folded then
      -- STRICTLY longer: a row that IS what was typed cannot be extended, and
      -- "completing" it would select an empty range.
      local at = H.CharBoundary(name, count)
      if at and at <= #name then
        return i, typed .. name:sub(at)
      end
    end
  end
  return nil
end

-- The box holds text this code wrote. Everything that overwrites the box from
-- code goes through here so the next keystroke is measured against it.
function ResetInlineCompletion(panel, text)
  if not panel then return end
  local value = text or ""
  panel._acTyped, panel._acPrev = value, value
  panel._acFull, panel._acName = nil, nil
  panel._acList, panel._acIndex = nil, nil
  panel._acTaken, panel._acArmed = nil, nil
end

-- Nothing to complete to. The text on screen is left exactly as it is -- this
-- says the OFFER has lapsed, not that the box is wrong.
local function ClearCompletionOffer(panel)
  panel._acList, panel._acIndex, panel._acName = nil, nil, nil
  panel._acTaken, panel._acArmed = nil, nil
  PaintTabMarker(panel)
end

-- Is the text this code last wrote still what is on screen?
local function CompletionShowing(panel)
  local full = panel._acFull
  return full ~= nil and panel.ToBox:GetText() == full
end

-- Put `full` -- the typed text plus the tail of row `index` -- in the box with
-- everything past the typed prefix selected.
--
-- The guard is what stops this reading as a player edit. OnTextChanged is told
-- `userInput = false` for a programmatic SetText and the handler already leans
-- on that, so this is the second lock on the same door -- and the one that holds
-- if a host UI ever calls the handler itself.
local function ShowInline(panel, index, full)
  local box = panel.ToBox
  local typedLen = #(panel._acTyped or "")

  panel._acGuard = true
  box:SetText(full)
  -- SetText leaves the cursor at the end, which is where it belongs: the
  -- selection runs from the last character the player typed to it, so the next
  -- keystroke overwrites the completion instead of appending to it.
  box:HighlightText(typedLen, #full)
  panel._acGuard = false

  panel._acFull, panel._acPrev = full, full
  panel._acIndex, panel._acName = index, panel._acList[index]
  panel._acTaken = nil
  PaintTabMarker(panel)
end

-- Put row `index` in the box whole: the same address a click on the row would
-- insert, cursor at the end, nothing selected. `_acTyped` is left alone, so
-- Escape still knows what to put back and the popup still knows what it is
-- answering.
local function TakeRow(panel, index)
  local box = panel.ToBox
  local name = panel._acList[index]
  local value = name
  local R = ns.Recipients
  if type(R) == "table" and type(R.Display) == "function" then
    local resolved = R.Display(name)
    if resolved ~= "" then value = resolved end
  end

  panel._acGuard = true
  box:SetText(value)
  box:HighlightText(0, 0)
  box:SetCursorPosition(#value)
  panel._acGuard = false

  panel._acFull, panel._acPrev = value, value
  panel._acIndex, panel._acName = index, name
  panel._acTaken = true
  PaintTabMarker(panel)
end

-- Paints "this is the row Tab is holding" onto the popup: a live-accent bar
-- and a faint wash on the source row of the text in the box, so the player
-- can see what Tab took and what the next Tab would step to. Repainted from
-- every path that changes what is held AND from the popup fill, so the marker
-- can never describe a row that is gone. The art lives on the row buttons,
-- which are not tagged panels, so a host skin's repaint does not fade it.
PaintTabMarker = function(panel)
  local sf = panel.SuggestFrame
  if not sf or not sf.buttons then return end
  local current = CompletionShowing(panel) and panel._acName or nil
  for i = 1, #sf.buttons do
    local btn = sf.buttons[i]
    local on = current ~= nil and btn.value == current and btn:IsShown()
    if on and not btn.TabMarkBar then
      local wash = btn:CreateTexture(nil, "BACKGROUND")
      wash:SetAllPoints()
      btn.TabMarkWash = wash
      local bar = btn:CreateTexture(nil, "ARTWORK")
      bar:SetWidth(2)
      bar:SetPoint("TOPLEFT", btn, "TOPLEFT", -SUGGEST_PAD + 2, 0)
      bar:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", -SUGGEST_PAD + 2, 0)
      btn.TabMarkBar = bar
    end
    if btn.TabMarkBar then
      if on then
        -- The live accent, resolved at paint time: under a host skin the
        -- user's own colour is the accent.
        local r, g, b = Theme.GetAccent()
        btn.TabMarkWash:SetColorTexture(r, g, b, 0.10)
        r, g, b = Theme.GetAccentTone("mark")
        btn.TabMarkBar:SetColorTexture(r, g, b, 0.9)
      end
      btn.TabMarkWash:SetShown(on)
      btn.TabMarkBar:SetShown(on)
    end
  end
end

-- Binds the offer to the list the popup is showing, and applies the inline
-- completion when the last edit was an insertion at the end. Called at the
-- tail of every suggestion pass, so the popup and the completion are always
-- the same answer.
local function UpdateInlineCompletion(panel)
  local typed = panel._acTyped or ""
  local armed = panel._acArmed
  panel._acArmed = nil

  if #suggestFlat == 0 or typed == "" then
    panel._acList, panel._acIndex, panel._acName, panel._acTaken = nil, nil, nil, nil
    PaintTabMarker(panel)
    return
  end
  panel._acList = suggestFlat

  -- A pass rebuilt the popup UNDER text this code wrote -- a roster tick
  -- refreshing the open popup (ContactsChanged), or the debounce landing
  -- between two Tab presses. The Tab conversation in progress survives:
  -- re-find the held row's place in the new list and keep the taken state.
  -- Wiping it here is what once made the second Tab press a visible no-op.
  -- A held row that is no longer listed leaves the index nil, and the next
  -- Tab starts again from the top.
  if CompletionShowing(panel) then
    panel._acIndex = nil
    local name = panel._acName
    for i = 1, #suggestFlat do
      if suggestFlat[i] == name then panel._acIndex = i break end
    end
    PaintTabMarker(panel)
    return
  end

  panel._acIndex, panel._acName, panel._acTaken = nil, nil, nil

  -- The player deleted, pasted, or edited the middle. The offer stands -- Tab
  -- will take it -- but nothing appears in the box uninvited.
  if not armed then
    PaintTabMarker(panel)
    return
  end
  -- A keystroke landed between the pass being scheduled and it running. The
  -- debounce token normally catches that; this catches the paths that do not go
  -- through the debounce at all.
  if panel.ToBox:GetText() ~= typed then
    PaintTabMarker(panel)
    return
  end

  local index, full = FirstInlineCompletion(typed)
  if index then
    ShowInline(panel, index, full)
  else
    PaintTabMarker(panel)
  end
end

-------------------------------------------------------------
-- 15, continued: filling the popup in
-------------------------------------------------------------

local function RefreshSuggestions(panel)
  local sf = panel.SuggestFrame
  if not sf then return end

  local box = panel.ToBox
  local raw = box:GetText()
  -- THE QUERY IS WHAT THE PLAYER TYPED, not what the box currently reads. With a
  -- completion on screen those differ, and querying the completed text would
  -- collapse the popup to the single name we had just completed to -- taking the
  -- alternatives away at the exact moment the player is looking at them to
  -- decide. Every entry point re-derives it here, so the state stays honest
  -- however the box was last written to.
  local typed = (panel._acFull ~= nil and panel._acFull == raw) and panel._acTyped or raw
  panel._acTyped, panel._acPrev = typed, raw

  local H = Helpers()
  local text = H.NormalizeText(typed)
  if text == "" then
    ClearCompletionOffer(panel)
    sf:Hide()
    return
  end

  -- Hidden means hidden here too (see the note above SUGGEST_ORDER): the hidden
  -- names that match come back apart, for the foot (15c).
  local Curate = ST.Curate
  local results = Contacts().BuildSuggestions(text, Curate.SUGGEST_OPTS)

  -- The eight rows are shared: the foot takes what it needs -- its line,
  -- unfolded up to three names and "See all" past three, at most five -- and
  -- the matches have the rest, three at the least, so the foot never takes
  -- the first match's place.
  local hidden = results.hidden
  local nHidden = hidden and #hidden or 0
  -- Folded until clicked open, or opened by a hide here; a hidden name typed in
  -- full opens it too, unless the foot was folded by hand (false, not nil).
  local wish = panel._suggestFootOpen
  local footOpen = nHidden > 0
    and (wish == true or (wish == nil and Curate.TypedHidden(hidden, text))) or false
  panel._suggestFootShown = footOpen
  local listed = footOpen and math.min(nHidden, Curate.SUGGEST_HIDDEN_MAX) or 0
  local seeAll = footOpen and nHidden > listed
  local footRows = (nHidden > 0) and (1 + listed + (seeAll and 1 or 0)) or 0
  local cap = K.MAX_SUGGESTIONS - footRows

  for i = #suggestFlat, 1, -1 do suggestFlat[i] = nil end
  for key in pairs(suggestSeen) do suggestSeen[key] = nil end

  -- Lowercasing is enough to dedup, but only because every bucket holds a
  -- canonical address built by the same rule -- the buckets that deliberately
  -- repeat a recipient (favourites, alts) hand back the identical string, so
  -- the only thing left to reconcile is casing. The foundation's fold, not
  -- string.lower: see Lib/Util.lua.
  -- The ranked best, when the service gave it (the note above SUGGEST_ORDER),
  -- already one per person and in order; the lists in SUGGEST_ORDER otherwise.
  local lower = H.Lower
  local ranked = results.ranked
  for i = 1, ranked and 1 or #SUGGEST_ORDER do
    local bucket = ranked or results[SUGGEST_ORDER[i]]
    if bucket then
      for j = 1, #bucket do
        local name = bucket[j]
        local key = lower(name)
        if not suggestSeen[key] then
          suggestSeen[key] = true
          suggestFlat[#suggestFlat + 1] = name
        end
        if #suggestFlat >= cap then break end
      end
    end
    if #suggestFlat >= cap then break end
  end

  -- Nothing to offer and nothing hidden that matches. A list of hidden
  -- matches alone stays: a name just hidden, or one typed in full, is seen
  -- there rather than looking unknown.
  if #suggestFlat == 0 and nHidden == 0 then
    ClearCompletionOffer(panel)
    sf:Hide()
    return
  end

  -- Resolved once, not per row: at most eight rows, but this runs on every
  -- debounced keystroke.
  local R = ns.Recipients
  local GetRow = (type(R) == "table" and type(R.Get) == "function") and R.Get or nil

  local matches = #suggestFlat
  for i = 1, K.MAX_SUGGESTIONS do
    local btn = sf.buttons[i]
    local name = suggestFlat[i]
    local j = i - matches
    if not name and j >= 1 and j <= footRows then
      -- The foot's rows, after the matches (15c).
      if j == 1 then
        Curate.BindSuggestKind(btn, "foot", L("PICKER_HIDDEN", nHidden), footOpen)
      elseif j - 1 <= listed then
        Curate.BindSuggestKind(btn, "hidden", hidden[j - 1])
      else
        Curate.BindSuggestKind(btn, "all", L["SUGGEST_SEE_ALL"])
      end
      btn:Show()
    elseif name then
      if btn._kind then Curate.BindSuggestKind(btn, nil) end
      btn.label:SetText(DecorateAddress(name))
      btn.value = name

      -- The star, exactly as the picker's rows carry it: these are the same
      -- names under the same field and the two lists appear within a second of
      -- each other. There is no longer a dim state to go with it -- a hidden
      -- recipient is not in this list at all, so a row that is here is a row
      -- with nothing to say beyond whether it is a favourite.
      local stored = GetRow and GetRow(name) or nil
      btn._fav = stored ~= nil and stored.fav == true
      ST.Curate.PaintStar(btn)

      btn:Show()
    else
      btn.value = nil
      btn:Hide()
    end
  end
  -- The hairline over the foot, between the names offered and the ones that
  -- are not, as the picker draws it; none when the foot is the list's top.
  local rule = sf.FootRule
  if footRows > 0 and matches > 0 then
    rule:ClearAllPoints()
    rule:SetPoint("TOPLEFT", sf.buttons[matches + 1], "TOPLEFT", 0, 0)
    rule:SetPoint("TOPRIGHT", sf.buttons[matches + 1], "TOPRIGHT", 0, 0)
    rule:Show()
  else
    rule:Hide()
  end

  sf:SetHeight(2 * SUGGEST_PAD + (matches + footRows) * SUGGEST_ROW_H)
  -- Two lists this addon owns must never overlap.
  CloseOtherLists(panel, sf)
  sf:Show()
  sf:Raise()

  -- Last, and from the list that is now on screen: the completion IS the popup's
  -- first completable row, so it is decided from the same pass that drew it.
  UpdateInlineCompletion(panel)
end

local function ScheduleSuggestions(panel)
  local token = (panel._suggestToken or 0) + 1
  panel._suggestToken = token
  C_Timer.After(SUGGEST_DEBOUNCE, function()
    -- A later keystroke has already superseded this pass.
    if panel._suggestToken ~= token then return end
    RefreshSuggestions(panel)
  end)
end

-------------------------------------------------------------
-- 15a, continued: what the keyboard does
-------------------------------------------------------------

-- Every genuine edit to the To: box, recorded before the suggestion pass that
-- will act on it. This is the ONE place that decides whether the edit was an
-- insertion at the end -- the pass itself only reads the answer.
local function NoteRecipientEdit(panel, box)
  local text = box:GetText()
  local prev  = panel._acPrev or ""
  local typed = panel._acTyped or ""

  -- Measured against BOTH readings of "before", because both are edits that
  -- extend: typing over a live completion's selection grows what was TYPED
  -- ("ars" -> "arso"), while typing after a taken row grows what is in the
  -- BOX ("Arsol" -> "Arsolb"). One test alone gets the other case wrong.
  local grew = AppendedOneChar(typed, text) or AppendedOneChar(prev, text)

  -- ...and only with the cursor at the very end. "Bo|b" plus a "b" reads as an
  -- append when compared as strings and is nothing of the kind.
  panel._acArmed = grew and box:GetCursorPosition() == #text

  -- Whatever is in the box is now the player's own text, and any completion that
  -- was on screen has just been typed through.
  panel._acTyped, panel._acPrev = text, text
  panel._acFull, panel._acName = nil, nil
  panel._acList, panel._acIndex, panel._acTaken = nil, nil, nil
end

-- Tab, and Shift+Tab for the other direction. See the section header for the
-- rule; this is only its arithmetic.
--
-- Tab with no offer built yet is an explicit "complete it now", so the
-- debounced pass is run on the spot rather than making them wait it out or
-- press twice; the token is bumped so the pass already in flight does not then
-- run again and reset the walk.
local function RecipientTabPressed(panel)
  if not panel._acList then
    panel._suggestToken = (panel._suggestToken or 0) + 1
    RefreshSuggestions(panel)
  end

  local list = panel._acList
  if not list or #list == 0 then return end

  local backwards = IsShiftKeyDown()
  local index
  if CompletionShowing(panel) and panel._acIndex then
    -- The row in the box -- taken by Tab or completed inline -- is the row
    -- being held, and the press steps past it. An inline completion is
    -- already the answer (the box holding the name IS acceptance), so a
    -- press that merely re-took it, with a capital letter and the realm
    -- filled in, was a press that did nothing the player could use: "we"
    -- showed Weep completed, and it took two Tabs to reach Wednesdayx.
    index = panel._acIndex + (backwards and -1 or 1)
    if index < 1 then index = #list elseif index > #list then index = 1 end
  else
    index = backwards and #list or 1
  end
  TakeRow(panel, index)
end

-- Escape, first stage: put back exactly what was typed and close the popup,
-- WITHOUT giving up focus -- the player is cancelling a suggestion, not the
-- field. Returns false when there is nothing of ours to cancel, and the box's
-- own Escape (ClearFocus, from PrepareEditBox) stands.
local function RecipientEscapePressed(panel)
  if not CompletionShowing(panel) then return false end

  local box = panel.ToBox
  local typed = panel._acTyped or ""
  panel._acGuard = true
  box:SetText(typed)
  box:SetCursorPosition(#typed)
  panel._acGuard = false

  panel._acFull, panel._acPrev = nil, typed
  ClearCompletionOffer(panel)

  -- Cancel the debounced pass as well, or the popup reopens 150ms after being
  -- dismissed -- the same reasoning as CloseListsForResize.
  panel._suggestToken = (panel._suggestToken or 0) + 1
  if panel.SuggestFrame then panel.SuggestFrame:Hide() end
  return true
end

-- The type-ahead's rows answer to exactly the gestures the picker's rows do,
-- and say so in exactly the same words.
--
-- They used to be plain left-click buttons with no OnEnter at all: two visually
-- identical lists under the same field, one of which answered a right-click
-- and taught it, the other silently ignoring the gesture it had just taught.
-- Right-click hides a name in every list of names now, and the star at the
-- row's end favorites it (14a).
local function SuggestionEnter(self)
  if self._kind == "hidden" then
    -- As the picker's hidden row says it (RowEnter).
    Theme.TipBegin(self)
    Theme.TipTitle(Contacts().GetClassColoredName(self._hiddenName or "", nil, "tooltip"))
    Theme.TipHint(L["GROUPS_HIDDEN_HINT"])
    GameTooltip:Show()
    return
  end
  if not self.value then return end
  self._hot = true
  ST.Curate.PaintStar(self)
  ST.RecipientTip(self, self.value)
end

local function SuggestionLeave(self)
  self._hot = false
  ST.Curate.PaintStar(self)
  GameTooltip:Hide()
end

local function SuggestionClick(self, button)
  local panel = self._panel
  if panel and self._kind then return ST.Curate.SuggestKindClick(self) end
  local name = self.value
  if not panel or not name then return end

  if button == "RightButton" then
    -- Hides, as in the picker (14a): the name leaves this list for its foot,
    -- which unfolds at once, so where it went is on screen and so is the way
    -- back (15c); it folds again when the list closes.
    ST.Curate.Hide(name)
    GameTooltip:Hide()
    panel._suggestFootOpen = true
    -- Rebuilt in place, like the picker, and the bar's star count follows (a
    -- hidden favourite is a favourite no more). The popup stays open and the
    -- To: box keeps its focus and its text -- nothing here touches the edit
    -- box, which is the whole reason a curation gesture can live in a list that
    -- appears while somebody is typing.
    RefreshSuggestions(panel)
    RefreshContactBar(panel)
    return
  end

  ST.SetRecipient(panel, name)
  -- The pick is not a keystroke: cancel any debounced pass so the popup cannot
  -- reopen itself a moment after it was chosen from.
  panel._suggestToken = (panel._suggestToken or 0) + 1
  panel.SuggestFrame:Hide()
end

-- The type-ahead row's star, as the picker's (14a): its own button, the row's
-- highlight held while the pointer is on it, a right-click on it the row's.
-- The popup is rebuilt in place after a click, the To: box untouched.
function ST.Curate.SuggestStarEnter(self)
  local btn = self._row
  if not btn.value then return end
  btn._starHot = true
  btn:LockHighlight()
  ST.Curate.PaintStar(btn)
  ST.Curate.StarTip(self, btn._fav)
end

function ST.Curate.SuggestStarLeave(self)
  local btn = self._row
  btn._starHot = false
  btn:UnlockHighlight()
  ST.Curate.PaintStar(btn)
  GameTooltip:Hide()
end

function ST.Curate.SuggestStarClick(self, button)
  local btn = self._row
  if button == "RightButton" then return SuggestionClick(btn, button) end
  local panel = btn._panel
  local name = btn.value
  if not (panel and name) then return end
  ST.Curate.ToggleFavorite(name)
  -- Favourites lead this list, so the name may move; the row under the
  -- pointer says what it holds now.
  RefreshSuggestions(panel)
  RefreshContactBar(panel)
  if btn:IsShown() and btn.value and self:IsMouseOver() then
    ST.Curate.SuggestStarEnter(self)
  else
    GameTooltip:Hide()
  end
end

-------------------------------------------------------------
-- 15c. The typing list's Hidden foot
--
-- The picker's foot (14b), under the matches: "Hidden (N)" for the hidden
-- names that match what is typed, folded until it is clicked, or unfolded at
-- once by a right-click hide here, so the slip is seen and undone where it
-- happened. Unfolded, up to three of the names follow, gray with Show at
-- the end; past three, "See all" opens Manage Recipients on its Hidden list.
-- A click on a name shows it again, as the picker's does: unhidden, back
-- among the matches; a star it lost by hiding stays off. It folds as the
-- list closes. Tab and the completion never land on its rows (suggestFlat
-- holds the matches alone).
-------------------------------------------------------------

-- btn, kind -> the row drawn as the foot ("foot", `text` its line, `bright`
-- while unfolded), a hidden name ("hidden", `text` the name), "See all"
-- ("all"), or a match again (nil; the caller fills it).
function ST.Curate.BindSuggestKind(btn, kind, text, bright)
  btn._kind = kind
  if btn._layoutKind ~= kind then
    btn._layoutKind = kind
    local label = btn.label
    label:ClearAllPoints()
    label:SetPoint("LEFT", btn, "LEFT", M.inset - SUGGEST_PAD, 0)
    if kind == "hidden" then
      label:SetPoint("RIGHT", btn.ShowText, "LEFT", -M.gap, 0)
    elseif kind then
      label:SetPoint("RIGHT", btn, "RIGHT", -3, 0)
    else
      label:SetPoint("RIGHT", btn, "RIGHT", -16, 0)
    end
  end
  if not kind then
    btn._hiddenName = nil
    btn.ShowText:Hide()
    btn.StarButton:Show()
    return
  end
  btn.value = nil
  btn._fav, btn._hot, btn._starHot = false, false, false
  btn.StarButton:Hide()
  btn.Star:Hide()
  if kind == "hidden" then
    btn._hiddenName = text
    btn.label:SetText(Theme.Colorize("textDisabled", text or ""))
    btn.ShowText:SetText(L["PICKER_SHOW"])
    btn.ShowText:Show()
  else
    -- The foot brighter while unfolded: its state rises in colour, as the
    -- picker's does.
    btn._hiddenName = nil
    btn.label:SetText(Theme.Colorize(bright and "textPrimary" or "textSecondary", text or ""))
    btn.ShowText:Hide()
  end
end

-- hidden, text -> true when `text` is itself a hidden name, typed in full:
-- the foot then unfolds with that name first, so it is seen as one he hid
-- rather than looking unknown. One R.IsHidden per pass; the walk runs only
-- when it is one.
function ST.Curate.TypedHidden(hidden, text)
  local R = ns.Recipients
  if type(R) ~= "table" or type(R.IsHidden) ~= "function" or not R.IsHidden(text) then return false end
  local H = Helpers()
  local address = type(R.Address) == "function" and R.Address(text) or text
  local want = H.Lower(address ~= "" and address or text)
  for i = 1, #hidden do
    if H.Lower(hidden[i]) == want then
      if i > 1 then hidden[1], hidden[i] = hidden[i], hidden[1] end
      return true
    end
  end
  return false
end

-- A click on one of the foot's rows, with either button.
function ST.Curate.SuggestKindClick(btn)
  local panel = btn._panel
  local kind = btn._kind
  if kind == "all" then
    panel._suggestToken = (panel._suggestToken or 0) + 1
    panel.SuggestFrame:Hide()
    GameTooltip:Hide()
    local RM = ns.RecipientManager
    if RM and type(RM.SetFilter) == "function" and type(RM.Show) == "function" then
      RM.SetFilter("hidden")
      local UI = ns.MailboxUI
      RM.Show(UI and UI._frame, "main")
    else
      ns.Print(L["RM_NOT_AVAILABLE"])
    end
    return
  end
  if kind == "foot" then
    panel._suggestFootOpen = not panel._suggestFootShown
  elseif kind == "hidden" then
    local R = ns.Recipients
    local name = btn._hiddenName
    if name and type(R) == "table" and type(R.SetHidden) == "function" then R.SetHidden(name, false) end
  end
  RefreshSuggestions(panel)
  RefreshContactBar(panel)
  if btn:IsShown() and btn:IsMouseOver() then SuggestionEnter(btn) else GameTooltip:Hide() end
end

-- The type-ahead list closed by an Escape that reached it (the To box not
-- focused; a focused box has its own, RecipientEscapePressed): the
-- debounced pass cancelled with it, so it does not reopen a moment later.
function ST.CloseSuggestions(sf)
  local panel = sf:GetParent()
  if panel then panel._suggestToken = (panel._suggestToken or 0) + 1 end
  sf:Hide()
end

local function CreateSuggestionPopup(panel)
  local sf = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  sf:SetPoint("TOPLEFT", panel.ToWrap, "BOTTOMLEFT", 0, -1)
  sf:SetPoint("RIGHT", panel.ToWrap, "RIGHT", 0, 0)
  sf:SetHeight(10)
  Theme.HoldPopupLayer(sf)
  sf:SetToplevel(true)
  sf:SetClampedToScreen(true)

  -- The one card surface, and the __postboxPanel tag that comes with it. Until
  -- this call carried the tag, ElvUI skinned this popup and EllesmereUI did not.
  Theme.ApplyCard(sf)
  sf:Hide()

  sf.buttons = {}
  for i = 1, K.MAX_SUGGESTIONS do
    local btn = CreateFrame("Button", nil, sf)
    btn:SetHeight(SUGGEST_ROW_H)
    btn:SetPoint("TOPLEFT", sf, "TOPLEFT", SUGGEST_PAD, -SUGGEST_PAD - (i - 1) * SUGGEST_ROW_H)
    btn:SetPoint("RIGHT", sf, "RIGHT", -SUGGEST_PAD, 0)
    btn._panel = panel

    btn.label = Theme.CreateText(btn, "bodySmall")
    -- The name stands in from the row's edge by the room the house's menus
    -- keep before a caption for the chosen row's bar (Lib/UI/Dropdown.lua's
    -- MARK_GUTTER, 8), so the Tab marker (PaintTabMarker, 2 wide at the
    -- row's edge) has air before the first letter; with the rows SUGGEST_PAD
    -- in from the card, that is the To box's own text inset (M.inset), and
    -- the names start under what is typed.
    btn.label:SetPoint("LEFT", btn, "LEFT", M.inset - SUGGEST_PAD, 0)
    -- Room for the star on the right, the same gap the picker's rows leave.
    btn.label:SetPoint("RIGHT", btn, "RIGHT", -16, 0)
    btn.label:SetJustifyH("LEFT")
    btn.label:SetWordWrap(false)

    -- Favourite marker and control, exactly as in the picker (14a): a button
    -- over the 16 units the label leaves, the glyph where it always stood.
    btn.StarButton = CreateFrame("Button", nil, btn)
    btn.StarButton:SetSize(16, SUGGEST_ROW_H)
    btn.StarButton:SetPoint("RIGHT", btn, "RIGHT", 0, 0)
    btn.StarButton._row = btn
    btn.StarButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn.StarButton:SetScript("OnEnter", ST.Curate.SuggestStarEnter)
    btn.StarButton:SetScript("OnLeave", ST.Curate.SuggestStarLeave)
    btn.StarButton:SetScript("OnClick", ST.Curate.SuggestStarClick)
    btn.Star = btn.StarButton:CreateTexture(nil, "OVERLAY")
    btn.Star:SetSize(11, 11)
    btn.Star:SetPoint("RIGHT", btn, "RIGHT", -3, 0)
    ApplyFavoriteIcon(btn.Star, true)
    btn.Star:Hide()
    btn.StarOutline = Theme.StarOutline(btn.StarButton, 11, "OVERLAY")
    if btn.StarOutline then btn.StarOutline:SetPoint("CENTER", btn.Star, "CENTER", 0, 0) end
    -- "Show" at a hidden name's end under the foot (15c), as the picker's.
    btn.ShowText = Theme.CreateText(btn, "secondary")
    btn.ShowText:SetPoint("RIGHT", btn, "RIGHT", -3, 0)
    btn.ShowText:SetJustifyH("RIGHT")
    btn.ShowText:Hide()

    local highlight = btn:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    Theme.FillColor(highlight, "stripeHover")

    -- Right-click has to be REGISTERED before it can be handled; without this
    -- the OnClick above only ever sees a left button, which is what made the
    -- favourite gesture silently dead in this list.
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:SetScript("OnEnter", SuggestionEnter)
    btn:SetScript("OnLeave", SuggestionLeave)
    btn:SetScript("OnClick", ns.Guard(SuggestionClick))
    btn:Hide()
    sf.buttons[i] = btn
  end
  -- The foot's hairline (15c), placed by each fill; and the foot folds as
  -- the list closes, as the picker's does. Owned by the first row, which is
  -- shown whenever the rule is (it stands under a match), and not by the
  -- card: EllesmereUI fades the textures a tagged panel owns itself.
  sf.FootRule = sf.buttons[1]:CreateTexture(nil, "ARTWORK")
  sf.FootRule:SetHeight(1)
  Theme.FillChrome(sf.FootRule, 0.12)
  sf.FootRule:Hide()
  sf:HookScript("OnHide", function() panel._suggestFootOpen, panel._suggestFootShown = nil, nil end)
  -- One Escape closes it before the window (Helpers.RegisterEscPopup).
  ns.Core.UI.Helpers.RegisterEscPopup(sf, ST.CloseSuggestions)

  return sf
end

-------------------------------------------------------------
-- 15b. A list that fills itself in
--
-- The guild roster and the friends list are server round trips. Open the picker
-- inside one -- which is exactly what the first mailbox after a login does --
-- and Guild is empty under an empty state that promises it "fills in on its
-- own". It did not: Core/ContactService.lua exports CS.Invalidate for a
-- listener to hang off and nothing ever did, so the list stayed empty until it
-- was closed and reopened by hand, and the sentence was a lie.
--
-- Now the sources' own events repopulate whatever is on screen IN PLACE: the
-- picker keeps its scroll offset (only opening it from the bar resets that),
-- the type-ahead keeps the query being typed, and the category bar's tiles
-- undim as their sources answer.
--
-- Cheap in the two ways that matter:
--
--   * The events are registered only while this tab is on screen (see
--     VISIBILITY_EVENTS) -- BN_FRIEND_INFO_CHANGED alone fires for every
--     presence tick of every Battle.net friend, all session long.
--   * The handler only marks. The pass runs once per frame at most, through the
--     same coalescer everything else here uses, and returns immediately unless
--     a list is actually open or the bar's dimming was decided before the
--     sources had answered.
-------------------------------------------------------------

function ContactsChanged(panel)
  local picker = panel.ContactPicker
  local pickerOpen = (picker and picker:IsShown()) and true or false
  local suggestOpen = (panel.SuggestFrame and panel.SuggestFrame:IsShown()) and true or false

  if not (pickerOpen or suggestOpen or panel._catEmptyProvisional) then return end

  local CS = Contacts()
  local ready = true
  if type(CS) == "table" and type(CS.SourcesReady) == "function" then
    local ok, answer = pcall(CS.SourcesReady)
    ready = (not ok) or (answer and true or false)
  end

  -- Still inside the round trip. The service coalesces repeat rebuilds of a
  -- source it built moments ago, so the snapshot it would hand back right now is
  -- the same empty one that is already on screen; CS.RefreshPending is its
  -- documented way past that window -- it dirties only the unanswered sources,
  -- throttles itself, and re-issues the requests so the state can resolve. A
  -- full Invalidate here would be a five-source rebuild per roster tick.
  if not ready and type(CS) == "table" and type(CS.RefreshPending) == "function" then
    CS.RefreshPending()
  end

  if pickerOpen then
    -- In place: PopulateContactPicker keeps the scroll offset (and clamps it if
    -- the list got shorter), and re-decides the bar's dimming from the same
    -- snapshot. Re-placed as well, because a list that grew from nothing to
    -- three hundred names wants the height it could not ask for before.
    PopulateContactPicker(picker)
    PlacePicker(panel, picker)
  elseif panel._catEmptyProvisional then
    RefreshCategoryEmptiness(panel)
  end

  if suggestOpen then RefreshSuggestions(panel) end

  RefreshContactBar(panel)
end

-------------------------------------------------------------
-- 16. Inputs
--
-- Every text input on this screen is the SAME thing: a card surface wrapping an
-- edit box, tagged for the host-UI skins by Theme.StyleInput. That includes the
-- three money boxes, which used to be raw InputBoxTemplate -- thin gold
-- brackets sitting ~120px from fields wearing the addon's own treatment, so one
-- screen read as two addons. Both skins unified them; nothing did on a stock UI.
-------------------------------------------------------------

local function PrepareEditBox(box, role)
  local font = Theme.FontObject(role or "bodySmall")
  if font then Theme.SetBoxFont(box, font) end
  Theme.SetColor(box, "textPrimary")
  box:SetAutoFocus(false)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
end

-- THE SCROLL BAR BELONGS TO THE FIELD, not to the scroll frame inside it.
--
-- Left alone, the bar's position is the template's business: it hangs the
-- slider six pixels OUTSIDE the scroll frame's right edge and stands the two
-- end buttons a further ~16px beyond each end of it. Whether that assembly
-- lands inside the field then depends on the template's offsets continuing to
-- add up to the gutter this file reserves -- which is a coincidence to rely on,
-- and the kind that breaks silently on a client update or under a host UI that
-- swaps the bar for a different shape.
--
-- Anchored to the WRAP instead, inside the same gutter the text already gives up
-- (M.scrollGutter = offset + width + clearance) and clear of the field's own
-- padding at both ends, the bar is within the field's border at every window
-- height and in every state -- by construction rather than by arithmetic.
--
-- This is also what EllesmereUI's SkinScroll does to it, to the same frame and
-- within a pixel or two of the same numbers, so the stock and skinned paths now
-- put the bar in the same place instead of only one of them being deliberate.


local function PinScrollBarInside(wrap, scroll, pad)
  -- The addon's own slim bar (Core/Theme.lua 9), inside the field's wrap.
  scroll.scrollBarHideable = 1
  Theme.SlimScrollBar(scroll, wrap, pad)
end

-- A labelled field spanning the panel width. A multi-line field is left with no
-- height of its own: the message body is the screen's one elastic band and
-- ST.ApplyBodyBounds owns its vertical anchors.
local function CreateFieldRow(panel, anchorLabel, multiLine)
  local wrap = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  wrap:SetPoint("TOPLEFT", anchorLabel, "BOTTOMLEFT", 0, -M.labelGap)
  wrap:SetPoint("RIGHT", panel, "RIGHT", -M.inset, 0)
  if not multiLine then wrap:SetHeight(M.controlHeight) end

  local box
  if multiLine then
    local scroll = CreateFrame("ScrollFrame", nil, wrap, "UIPanelScrollFrameTemplate")
    -- The scroll bar's gutter is reserved INSIDE the wrap: the bar belongs to
    -- the field, so it sits within the field's border rather than over it or
    -- outside it. Reserved permanently, and permanently the same width, so
    -- showing the bar never re-flows the text the user is reading.
    scroll:SetPoint("TOPLEFT", wrap, "TOPLEFT", M.inset, -K.BODY_PAD)
    scroll:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -M.scrollGutter, K.BODY_PAD)

    box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    -- The scroll frame is anchor-sized and so reads 0 until the first layout
    -- pass; derive the text width from the wrap (and, failing that, the panel)
    -- rather than letting the first paint wrap at the wrong width.
    local textWidth = scroll:GetWidth() or 0
    if textWidth <= 1 then
      textWidth = max(ResolvedWidth(wrap, panel, M.inset) - M.inset - M.scrollGutter, 1)
    end
    box:SetWidth(textWidth)
    scroll:SetScrollChild(box)

    -- The bar is only on screen when there is something to scroll. The template
    -- reads `scrollBarHideable` for exactly this; the explicit pass below does
    -- not depend on that, because a bar whose two end buttons alone want ~32px
    -- is the thing that visibly bled out of a short field.
    --
    -- And the bar is now a rarity rather than the normal state of a second
    -- line: the window grows with the message (section 16b), so the box only
    -- scrolls once that growth has run out of screen. The bar appearing means
    -- "this is as tall as the window gets", which is worth seeing.
    scroll.scrollBarHideable = true
    local function UpdateScrollBar()
      local range = scroll:GetVerticalScrollRange() or 0
      -- The window growing under the text is a range that just SHRANK, and an
      -- offset left over from before the growth would hold the message scrolled
      -- with blank space beneath it -- the cursor having been followed down a
      -- line that then stopped needing to be scrolled to. The template clamps
      -- through its scroll bar, but only while the bar is a slider it owns;
      -- clamping here does not depend on that.
      if (scroll:GetVerticalScroll() or 0) > range then
        scroll:SetVerticalScroll(max(0, range))
      end
      local bar = scroll.ScrollBar
      if not bar then return end
      bar:SetShown(range > 1)
    end
    PinScrollBarInside(wrap, scroll, K.BODY_PAD)
    scroll:HookScript("OnScrollRangeChanged", UpdateScrollBar)
    UpdateScrollBar()

    -- The body re-flows its text width on resize -- and a re-flow changes how
    -- many LINES the message occupies, so the window's height has to be asked
    -- for again. Only on a genuine width change: a height change is what that
    -- answer produced, and re-asking on it would be a second pass per line.
    scroll:SetScript("OnSizeChanged", function(_, w)
      if w and w > 10 and w ~= box:GetWidth() then
        box:SetWidth(w)
        Invalidate(panel, "body")
      end
      UpdateScrollBar()
    end)

    -- Typing must not run off the bottom of the field. The window growing with
    -- the message (section 16b) is the first answer and covers the normal case;
    -- this is the second, and it is what holds once the window has hit the
    -- bottom of the screen and the box genuinely has to scroll -- and for every
    -- cursor move that is not a text change, where nothing has grown at all.
    -- Deferred by one frame because the edit box has not re-measured itself --
    -- and the scroll range is still the old one -- at the moment the cursor
    -- moves.
    local function FollowCursor()
      box:SetScript("OnUpdate", nil)
      local cursorY, cursorH = box._cursorY, box._cursorHeight
      box._cursorY, box._cursorHeight = nil, nil
      if type(cursorY) ~= "number" then return end

      local view = scroll:GetHeight() or 0
      if view <= 0 then return end

      local top    = -cursorY                      -- from the box's top edge
      local bottom = top + (tonumber(cursorH) or 0)
      local offset = scroll:GetVerticalScroll() or 0
      local target = offset
      if top < offset then
        target = top
      elseif bottom > offset + view then
        target = bottom - view
      end

      target = max(0, min(target, scroll:GetVerticalScrollRange() or 0))
      if target ~= offset then scroll:SetVerticalScroll(target) end
      UpdateScrollBar()
    end

    box:SetScript("OnCursorChanged", function(self, _, cursorY, _, cursorHeight)
      self._cursorY, self._cursorHeight = cursorY, cursorHeight
      self:SetScript("OnUpdate", FollowCursor)
    end)

    wrap._scroll = scroll
  else
    box = CreateFrame("EditBox", nil, wrap)
    box:SetHeight(M.controlHeight)
    box:SetPoint("TOPLEFT", wrap, "TOPLEFT", M.inset, -M.tightGap)
    box:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -M.gap, M.tightGap)
  end

  PrepareEditBox(box)
  -- One card surface, both skin tags, set in one place.
  Theme.StyleInput(wrap, box)
  -- The padding around the box is part of the field as far as the user is
  -- concerned. Without EnableMouse the wrap receives nothing and clicking just
  -- inside the border does nothing at all.
  wrap:EnableMouse(true)
  wrap:SetScript("OnMouseDown", function() box:SetFocus() end)

  return wrap, box
end

-- THE ELASTIC BAND (section 1). The message body absorbs every pixel the fixed
-- bands leave, and never goes below MessageMinHeight().
--
-- Two modes, and the second should be unreachable:
--
--   stretched  the normal state. The wrap is anchored between its caption and
--              the attachment area, so EVERY pixel a taller window adds lands
--              here and nowhere else.
--   floored    only if something has put the panel below ST.MinPanelHeight()
--              regardless -- a host UI with a much taller font, or a saved size
--              from a build whose bands differed. The message keeps its lines
--              and the band beneath is what gets crowded, because a message box
--              collapsed to nothing is precisely the failure the derived floor
--              exists to prevent.
--
-- Called on every panel resize, on every change to the attachment rows, and once
-- at build. Growing the WINDOW (section 16b) does not change which of the two
-- modes applies -- extra height only ever makes the stretched state more true --
-- so the early-out below means an auto-grow step re-anchors nothing.
function ST.ApplyBodyBounds(panel)
  local wrap = panel and panel.BodyWrap
  if not wrap or not panel.ItemArea or not panel.MessageLabel then return end

  local minHeight = MessageMinHeight()
  -- A frame sized only by its anchors reads 0 until the first layout pass. An
  -- unmeasurable panel means the normal state -- which is what the window's
  -- derived floor guarantees anyway.
  local panelHeight = panel:GetHeight() or 0
  local stretched = (panelHeight <= 1)
    or ((panelHeight - PanelHeightFor(0, panel._attachRows)) >= minHeight)

  if stretched == wrap._stretched then return end
  wrap._stretched = stretched

  wrap:ClearAllPoints()
  wrap:SetPoint("TOPLEFT", panel.MessageLabel, "BOTTOMLEFT", 0, -M.labelGap)
  wrap:SetPoint("RIGHT", panel, "RIGHT", -M.inset, 0)
  if stretched then
    -- Zero clears the explicit height so the two anchors decide it.
    wrap:SetHeight(0)
    wrap:SetPoint("BOTTOM", panel.ItemArea, "TOP", 0, K.BAND_GAP)
  else
    wrap:SetHeight(minHeight)
  end
end

-------------------------------------------------------------
-- 16b. The window grows with the message
--
-- Typing past the bottom of the message box used to scroll the text and pop a
-- scroll bar into a field a handful of lines tall. Instead the WINDOW gets
-- taller -- and it is what makes MESSAGE_MIN_LINES a floor nobody meets: one
-- line of window per line of message, as the line appears, and shorter again as
-- lines are deleted. Nothing above or below the message box moves -- the body is
-- the screen's one elastic band (section 1), so every pixel the window gains
-- lands in it and nowhere else.
--
-- Four rules, and all four are about not fighting the user:
--
--   BASE      the height the user chose -- dragged with the grip, or restored
--             from the last session -- is untouched. The extension is an
--             overlay Core/MailboxUI.lua layers on top of it and subtracts
--             again before every save, so the window never reopens taller than
--             it was chosen to be, and it never shrinks BELOW the base however
--             short the message gets.
--   CLAMPED   growth stops at the bottom of the screen. Whatever the message
--             did not get, it scrolls for -- and that is the only state in
--             which the scroll bar appears at all.
--   THE GRIP  WINS. The shell folds the extension into the base the moment the
--             grip is grabbed (nothing moves under the cursor), and the
--             overflow standing when the drag ENDS becomes SLACK: text the
--             user has decided to scroll rather than to see. Without that, a
--             drag that made the window shorter would be undone by an
--             immediate re-inflate, which is precisely the wrestling match an
--             earlier design was rejected for.
--   QUANTISED to whole lines of the body font, so the window steps in the same
--             units the text does rather than by an arbitrary few pixels.
--
-- The slack DECAYS with the text: delete down to less overflow than was
-- accepted and the accepted amount comes down with it, so typing grows the
-- window again from wherever the user left it rather than being permanently
-- capped by one drag.
-------------------------------------------------------------

-- One rendered line of the box's font (ST.MessageRole), INCLUDING whatever
-- leading the renderer puts between two lines: two lines' measured height less
-- one line's. Both halves are cached by TextHeight, so this is two table
-- lookups after the first call. Never a hardcoded pixel count -- the whole
-- point of section 1.
local function BodyLineStep()
  local role = ST.MessageRole()
  local step = TextHeight(role, 2) - TextHeight(role, 1)
  if step < 1 then step = TextHeight(role, 1) end
  return max(1, step)
end

-- True from the instant the resize grip is pressed until it is released. Module
-- scope rather than per-panel because there is exactly one window, and the flag
-- is about the grip rather than about the screen.
local elasticSuspended = false

-- What the extension is contributing to the field's height at this instant,
-- asked of the shell every time rather than remembered here. The shell clamps
-- what it grants -- at the screen's edge, and again whenever an attachment row
-- moves the window -- so a remembered answer would be wrong from the first
-- clamp onwards, and every measurement below is taken relative to it.
local function AppliedExtension()
  local UI = ns.MailboxUI
  if not (UI and UI.GetMessageExtraHeight) then return 0 end
  return tonumber((UI.GetMessageExtraHeight())) or 0
end

-- How much of the message does not fit in the room the user's OWN height gives
-- it, in pixels. nil means "not measurable yet" -- a frame sized only by its
-- anchors reads 0 until the first layout pass, and resizing the window on a
-- guess is worse than not resizing it at all.
local function BodyOverflow(panel)
  local wrap = panel and panel.BodyWrap
  local scroll = wrap and wrap._scroll
  local box = panel and panel.BodyBox
  if not (scroll and box) then return nil end

  -- Floored bounds pin the wrap at a fixed height, so window growth would no
  -- longer reach the field 1:1 and the "base = viewport - applied" identity
  -- below inverts into positive feedback: every step would shrink the apparent
  -- base and ask for another step, until the screen edge. Unreachable with
  -- today's derived floor, but that is exactly the mode's job to survive.
  if wrap._stretched == false then return nil end

  local viewport = scroll:GetHeight() or 0
  if viewport <= 1 then return nil end

  -- A multi-line edit box inside a scroll frame sizes its own height to its
  -- text; that height IS the answer to "how tall is this message".
  local content = box:GetHeight() or 0
  if content <= 0 then return nil end

  -- What the field would have at the user's base height: what it has now, less
  -- whatever the extension is currently contributing. Exact rather than
  -- approximate, because the body absorbs the window's extra height 1:1.
  local base = viewport - AppliedExtension()
  if base <= 0 then return nil end

  return max(0, content - base)
end

function ApplyElasticHeight(panel)
  -- The grip owns the height until it lets go.
  if elasticSuspended then return end
  if not panel or not panel:IsShown() then return end

  local UI = ns.MailboxUI
  if not (UI and UI.SetMessageExtraHeight) then return end

  local overflow = BodyOverflow(panel)
  if not overflow then return end

  if panel._elasticRebaseline then
    -- The grip has just been released. Whatever does not fit at the size the
    -- user settled on is the size they chose to settle for.
    panel._elasticRebaseline = nil
    panel._elasticSlack = overflow
    return
  end

  local slack = panel._elasticSlack or 0
  if overflow < slack then
    slack = overflow
    panel._elasticSlack = slack
  end

  local step = BodyLineStep()
  local wanted = overflow - slack
  wanted = (wanted > 0) and (ceil(wanted / step) * step) or 0

  if wanted == AppliedExtension() then return end

  -- Resizing the window re-enters this panel's own OnSizeChanged, which closes
  -- every list on screen. That handler is for a DRAG, where each list is
  -- anchored to a control that has just moved; a line of growth under somebody's
  -- cursor is not that.
  --
  -- Stamped with the FRAME rather than set-and-cleared around the call: whether
  -- a child's OnSizeChanged is dispatched inside SetHeight or at the end of the
  -- same frame's layout pass is the engine's business, not ours, and GetTime()
  -- is constant across a frame either way.
  panel._autoGrowAt = (type(GetTime) == "function") and GetTime() or nil
  -- Whatever the shell grants -- growth is clamped at the bottom of the screen
  -- and at the resize grip's own ceiling -- is what AppliedExtension reports
  -- from here on, so the next pass measures against reality rather than against
  -- what this one asked for.
  UI.SetMessageExtraHeight(wanted)
end

-- The resize grip, through Core/MailboxUI.lua: pressed, then released.
--
-- On release the baseline is re-read one frame LATER, not now: the text has to
-- re-wrap at the new width before "how much does not fit" means anything, and
-- the coalescer is the thing that already runs a frame after the fact.
function ST.SuspendElastic(suspended, cancelled)
  elasticSuspended = suspended and true or false
  if elasticSuspended then return end

  local panel = ActivePanel()
  if not panel then return end

  -- The grip belongs to the window, not to a tab. A drag made from the Collect
  -- tab has nothing to rebaseline HERE: this panel's OnHide already dropped its
  -- extension, so a rebaseline flag left on the hidden panel would count the
  -- draft's whole overflow as chosen slack the next time it is shown, and the
  -- window would refuse to grow for that draft at all.
  if not panel:IsShown() then return end

  -- A press that never moved changed nothing: the shell restored the adopted
  -- extension, and re-reading the baseline now would convert it into slack.
  if cancelled then return end

  -- The shell folded the extension into the base as the drag began -- so the
  -- field's whole height belongs to the user now, and AppliedExtension already
  -- reads zero. All that is left is to re-read what does not fit at it.
  panel._elasticRebaseline = true
  Invalidate(panel, "body")
end

-- 16c. THE DRAG FLOOR RESPECTS WHAT IS ALREADY TYPED.
--
-- The grip wins over the elastic extension (16b) -- but "wins" meant it could be
-- dragged straight down to the derived floor with a message standing in the box,
-- which put a scroll bar over text the window had been made tall enough to show
-- a moment earlier. The window is allowed to be shorter than its message; it
-- should not be shorter than its message BY ACCIDENT, in one gesture, because
-- the floor was computed for an empty draft.
--
-- So for the duration of one drag the floor rises to keep the standing text on
-- screen -- by at most MESSAGE_DRAG_LINES lines. Past that the box scrolls,
-- which is the state its scroll bar exists for, and the drag reaches the derived
-- floor plus those lines rather than the derived floor itself.
--
-- MESSAGE_DRAG_LINES is INDEPENDENT of MESSAGE_MIN_LINES and is measured from
-- the derived floor, not from the field's own height: the two compose, so a
-- drag protects whatever the floor already guarantees PLUS these lines. Nothing
-- below reads or restates the message minimum, which is why lowering it moved
-- this behaviour by exactly the amount the floor moved and by nothing else.
--
-- Three things make this safe to compose with everything else in this file:
--
--   * It is a FLOOR, never a height. Nothing here grows the window; the most it
--     can do is stop a drag early. Growth is 16b's job and stays quantised and
--     slack-aware.
--   * It is capped at `shrinkRoom` -- how much the drag could take away at all
--     -- so it can never exceed the height the window already has, and a grab
--     made to enlarge a window that is ALREADY shorter than its text cannot
--     jerk it taller on mouse-down.
--   * The overflow standing at the settled height still becomes slack on
--     release (ST.SuspendElastic -> _elasticRebaseline), so a drag that stops at
--     the cap is not undone by an immediate re-inflate. Delete the text and the
--     slack decays with it, exactly as before.
--
-- Answered ONCE, at the instant the grip is pressed: the message cannot change
-- mid-gesture, and a per-frame answer would be a floor moving under the cursor.
-- (A drag that also narrows the window re-wraps the text into more lines than
-- were measured here; that is the one case this deliberately does not chase,
-- because chasing it means the floor fighting the drag.)
local MESSAGE_DRAG_LINES = 4

-- `shrinkRoom` is what the drag is free to take off the window's height before
-- it meets the derived floor. Returns how much of that must be withheld to keep
-- the standing message visible, in whole lines of the body font.
function ST.MessageFloorExtra(shrinkRoom)
  shrinkRoom = tonumber(shrinkRoom) or 0
  if shrinkRoom <= 0 then return 0 end

  local panel = ActivePanel()
  if not (panel and panel:IsShown()) then return 0 end

  local wrap = panel.BodyWrap
  local scroll = wrap and wrap._scroll
  local box = panel.BodyBox
  if not (scroll and box) then return 0 end
  -- Floored bounds: the body no longer absorbs the window's height 1:1, so the
  -- arithmetic below does not describe this panel. Same guard as BodyOverflow.
  if wrap._stretched == false then return 0 end

  local viewport = scroll:GetHeight() or 0
  if viewport <= 1 then return 0 end
  local content = box:GetHeight() or 0
  if content <= 0 then return 0 end

  -- What the field would be left with if the drag went the whole way down.
  local short = content - (viewport - shrinkRoom)
  if short <= 0 then return 0 end

  -- Whole lines, so the floor lands on the same grid the elastic growth steps
  -- on and a drag cannot stop half a line above one.
  local step = BodyLineStep()
  short = ceil(short / step) * step

  return max(0, min(short, MESSAGE_DRAG_LINES * step, shrinkRoom))
end

-- A numeric money box. Fixed width is safe here and only here: the content is
-- digits, not a translated caption.
local function CreateMoneyInput(parent, anchor, width, maxLetters)
  local wrap = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  wrap:SetSize(width, K.MONEY_INPUT_H)
  wrap:SetPoint("LEFT", anchor, "RIGHT", M.tightGap, 0)

  local box = CreateFrame("EditBox", nil, wrap)
  box:SetPoint("TOPLEFT", wrap, "TOPLEFT", M.tightGap, -2)
  box:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -M.tightGap, 2)
  box:SetNumeric(true)
  box:SetMaxLetters(maxLetters)
  box:SetJustifyH("RIGHT")

  PrepareEditBox(box, "value")
  Theme.StyleInput(wrap, box)
  wrap:EnableMouse(true)
  wrap:SetScript("OnMouseDown", function() box:SetFocus() end)

  return wrap, box
end

-- Ghost text for an empty field. Never sent: it is a font string over the box,
-- not the box's contents.
local function AttachPlaceholder(wrap, box, text, multiLine)
  local ph = Theme.CreateText(wrap, "placeholder")
  -- Anchored on the same insets as the box it stands in for, so the ghost text
  -- and the real text sit on the same line rather than a pixel or two apart.
  local topInset    = multiLine and K.BODY_PAD or M.tightGap
  local bottomInset = topInset
  local rightInset  = multiLine and M.scrollGutter or M.inset
  ph:SetPoint("TOPLEFT", wrap, "TOPLEFT", M.inset, -topInset)
  ph:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -rightInset, bottomInset)
  ph:SetJustifyH("LEFT")
  ph:SetJustifyV(multiLine and "TOP" or "MIDDLE")
  ph:SetWordWrap(multiLine and true or false)
  ph:SetText(text)
  box._placeholder = ph
  return ph
end

local function CreateFieldLabel(parent, anchor, relative, offsetX, offsetY, text)
  local fs = Theme.CreateText(parent, "label")
  fs:SetPoint("TOPLEFT", anchor, relative, offsetX, offsetY)
  -- Given the measured height of its own font rather than left to size itself:
  -- every field below a caption is anchored to that caption's bottom edge, so
  -- the height sum in section 1 is only honest if the captions are exactly as
  -- tall as it says they are. One line, never wrapped -- the font string has no
  -- width constraint, which is also what stops a long translation clipping.
  fs:SetHeight(LabelHeight())
  fs:SetText(text)
  -- On the window itself: its ink from it, and a plate under it where the
  -- window cannot carry it (Theme.OnWindow).
  if Theme.OnWindow then Theme.OnWindow(fs, "window") end
  return fs
end

-------------------------------------------------------------
-- 17. Bag overlays
--
-- While the compose screen is active, every bag slot holding something that
-- cannot be mailed is greyed with a padlock, so the player sees at a glance
-- what is attachable.
--
-- The attachability verdict, its GUID memo and its invalidation live in
-- Lib/InventoryLock.lua. What is owned here is the hooking policy: only VISIBLE
-- bag buttons are hooked, each is hooked once for the session, and the marked
-- ones are tracked in a set so unmarking is O(marked) rather than O(all slots).
-- Both tables are weak-keyed so a container frame the client rebuilds is not
-- pinned by us.
--
-- Sections 17 and 18 are one `do` block: their twenty-odd names are needed
-- nowhere else, and the file sits near Lua 5.1's two hundred locals per
-- chunk (it has failed to load once for passing it). The one fact the
-- queue below needs, whether the compose screen is active, it reads through
-- ST.SendTabActive().
-------------------------------------------------------------

do

local InventoryLock = ns.Core.InventoryLock
local sendTabActive = false

function ST.SendTabActive()
  return sendTabActive
end

-- What the bags were last asked to draw, so that one transition asks each
-- bag host once. A tab switch reaches the passes below two or three times in
-- the same frame -- the panel's own OnShow or OnHide, the shell's SelectTab,
-- the close -- and each used to ask every host to draw its bags again, much
-- of it inside Postbox's own call. The frame's clock and the state asked for
-- say whether a host has had this transition already.
--
-- _greyed: whether any slot was marked since the hosts last drew for the Mail
-- tab. Nothing marked is nothing of Postbox's to paint over, so a visit that
-- never shows the Send tab asks no bag host for anything, at the open or at
-- the close.
ST._paintAt, ST._paintFor, ST._greyed = {}, {}, false

function ST.PaintDue(host)
  local now = GetTime()
  if ST._paintAt[host] == now and ST._paintFor[host] == sendTabActive then return false end
  ST._paintAt[host], ST._paintFor[host] = now, sendTabActive
  return true
end

-- A call into a bag host, timed on the visit's record (Postbox.lua, 5b).
function ST.Timed(kind, fn, ...)
  local perf = ns.Perf
  local at = perf and perf.visit and perf.Mark()
  fn(...)
  if at then perf.Done(kind, at) end
end

-- hookedSlots: every game bag button hooked, to true, or once the Send tab
-- has judged it, to ST._markGen as it was then (ST.MarkGen).
local overlaid    = setmetatable({}, { __mode = "k" })
local hookedSlots = setmetatable({}, { __mode = "k" })

-- What a slot's verdict is judged from, as one count: ST._markGen moves at
-- every bag event, lock change, queue change and tab change (Invalidate,
-- the events, the tab's activation), and with InventoryLock.gen, which
-- moves when verdicts are forgotten. A game bag button judged at the count
-- as it stands was judged after the last of those, most often by the
-- game's own repaint through the hook, so the pass over the game's bags
-- (ST.JudgeClientBags) leaves it: the same verdict on the same slot.
ST._markGen, ST._bagsNews, ST._lockGen = 0, false, nil
function ST.MarkGen()
  local lockGen = InventoryLock.gen
  if lockGen ~= ST._lockGen then
    ST._lockGen = lockGen
    ST._markGen = ST._markGen + 1
  end
  return ST._markGen
end

local function ClearOverlay(button)
  if not overlaid[button] then return end
  InventoryLock.UnmarkButton(button)
  InventoryLock.UnmarkQueued(button)
  overlaid[button] = nil
end

local function ClearEveryOverlay()
  for button in pairs(overlaid) do
    InventoryLock.UnmarkButton(button)
    overlaid[button] = nil
  end
end

-- The body of the hook below. It runs on whatever the client considers a
-- reason to repaint a slot, so it has to be cheap and it has to cope with
-- slots outside the backpack chain (bank, reagent bank, warband tabs) turning
-- up: those get no verdict and no padlock.
-- Bag and slot of any button built on the container template. GetBagID
-- asks the button's parent for its bag, and only the client's own container
-- frames answer that; a bag addon parents its buttons to plain frames that
-- carry the bag as their ID -- which is what the client's own click handler
-- reads off such a button too.
local function SlotAddress(button)
  local ok, bag = pcall(button.GetBagID, button)
  if not ok or type(bag) ~= "number" then
    local parent = button:GetParent()
    bag = (parent and type(parent.GetID) == "function") and parent:GetID() or nil
  end
  return bag, button:GetID()
end

local function RefreshSlotOverlay(button)
  if not sendTabActive then
    ClearOverlay(button)
    return
  end

  -- Counted while a visit is recorded (Postbox.lua, 5b): the verdicts are
  -- Postbox's own share of every bag repaint on the Send tab, the hosts' own
  -- included. Timed as well only with /postbox perf on: at hundreds a
  -- switch, two clock reads apiece were most of what the record cost.
  local perf = ns.Perf
  local perfRec = perf and perf.visit
  local perfAt = perfRec and perf.detail and perf.Mark()

  -- Noted for the activation's own sweep (ST.ActivateNativeSendMail).
  local judged = ST._judged
  if judged then judged[button] = true end

  local bag, slot = SlotAddress(button)
  local unmailable = bag and slot
    and slot >= 1
    and bag >= 0 and bag <= (NUM_TOTAL_BAG_FRAMES or 4)
    and InventoryLock.ShouldLockForMail(bag, slot)

  if unmailable then
    InventoryLock.UnmarkQueued(button)
    InventoryLock.MarkButton(button)
    overlaid[button] = true
    ST._greyed = true
  elseif slot and slot >= 1 and (InventoryLock.IsLockedAt(bag, slot) or (ST.IsQueuedAt and ST.IsQueuedAt(bag, slot))) then
    -- Attached, or waiting in the queue: greyed, because as far as the
    -- player is concerned the item is spoken for. The client greys an
    -- attached (locked) item itself, but only when its bags repaint on
    -- their own schedule -- a tab switch left it in colour -- so the grey
    -- is asserted here too, from the lock the client reports.
    InventoryLock.UnmarkButton(button)
    InventoryLock.MarkQueued(button)
    overlaid[button] = true
    ST._greyed = true
  else
    ClearOverlay(button)
  end
  if hookedSlots[button] then hookedSlots[button] = ST.MarkGen() end
  if perfRec then
    perfRec.verdicts = perfRec.verdicts + 1
    if perfAt then perf.Done("verdict", perfAt) end
  end
end

-- Anything claiming to be an item button has to prove it can name its own
-- slot and that it has the repaint entry point we intend to ride; addons that
-- replace the bags wholesale supply frames that pass neither.
local function IsSlotButton(button)
  return type(button) == "table"
     and type(button.GetBagID) == "function"
     and type(button.GetID) == "function"
     and type(button.UpdateItemContextMatching) == "function"
end

-- hooksecurefunc has no counterpart, so a button hooked twice would run the
-- verdict twice for the rest of the session. Hence the set, and hence the
-- flag going down before the hook is installed rather than after.
local function HookSlot(button)
  -- The set first: every pass asks again of every button already hooked.
  if hookedSlots[button] or not IsSlotButton(button) then return end
  hookedSlots[button] = true
  -- A button never judged: the next pass over the bags walks them all.
  ST._markGen = ST._markGen + 1
  hooksecurefunc(button, "UpdateItemContextMatching", RefreshSlotOverlay)
end

local function IsOnScreen(frame)
  return type(frame) == "table" and frame.IsShown and frame:IsShown()
end

-- Every button the frame owns, including the pooled ones parked beyond the
-- current bag size.
local function HookPooledSlots(frame)
  if not IsOnScreen(frame) or type(frame.Items) ~= "table" then return end
  for _, button in ipairs(frame.Items) do HookSlot(button) end
end

-- The client's own container frames are found by name and only read: the
-- combined bag, then ContainerFrame1, 2, ... until the names run out (the
-- client numbers them from 1 with no gaps, so nothing hard-codes a count
-- that ages). Never through the client's own enumerator or its bag
-- functions: those write the client's bag state as they go (the enumerator
-- builds its frame lists on a first call, a frame's Update its refresh and
-- the search box's anchor), and from Postbox's code that state would carry
-- Postbox's name into every later bag the game opens.
function ST.ClientBag(index)
  if index == 0 then return ContainerFrameCombinedBags end
  return _G["ContainerFrame" .. index]
end

-- Every button the shown frames own, the pooled ones beyond the current bag
-- size included, the combined bag's too (its buttons are recycled across
-- bag-size changes we do not get told about).
local function HookVisibleSlots()
  local index = 0
  while true do
    local frame = ST.ClientBag(index)
    if not frame and index > 0 then break end
    HookPooledSlots(frame)
    index = index + 1
  end
end

-- Whether any of the client's own container frames is on screen, asked
-- IsVisible where the client asks IsShown. EllesmereUIBags and Baganator each
-- park every one of them under a hidden frame of their own (EllesmereUIBags'
-- KillBlizzard, run again after every OpenAllBags; Baganator's
-- HideDefaultBackpack), but the mailbox still opens them (MailFrame_Show ->
-- OpenAllBags), so they count as shown; their slots were judged unseen, a
-- padlock verdict on each: 30 ms a pass on a 150-slot bag.
function ST.ClientBagsOnScreen()
  local index = 0
  while true do
    local frame = ST.ClientBag(index)
    if not frame and index > 0 then return false end
    if type(frame) == "table" and type(frame.IsVisible) == "function" and frame:IsVisible() then
      return true
    end
    index = index + 1
  end
end

-- The slots of every shown frame, the ones each frame counts as in range (its
-- size, read, never asked for), judged afresh on the Send tab and cleared off
-- it. Clearing puts back the colour of an item Postbox greyed as spoken for
-- (InventoryLock.UnmarkQueued), and leaves it grey where the client reports
-- it locked: the colour the client's own redraw gives every slot.
--
-- On the Send tab a slot judged since anything it is judged from last moved
-- (hookedSlots holding ST.MarkGen() as it stands) is left as it is: the
-- game's own repaint of a bag runs the hook on every button, and a send's
-- bag update used to be judged twice, once there and once here. A frame
-- walked at the count as it stands (ST._walked) is not walked again: every
-- slot in it was judged at that count then, and a slot judged since, by
-- the hook, at the same count.
ST._walked = setmetatable({}, { __mode = "k" })
function ST.JudgeClientBags()
  local index = 0
  local gen = ST.MarkGen()
  local walked = ST._walked
  while true do
    local frame = ST.ClientBag(index)
    if not frame and index > 0 then break end
    local items = IsOnScreen(frame) and frame.Items
    if sendTabActive and items and walked[frame] == gen then items = nil end
    if type(items) == "table" then
      if sendTabActive then walked[frame] = gen end
      local size = type(frame.size) == "number" and frame.size or #items
      for i = 1, size do
        local button = items[i]
        if not button then break end
        if hookedSlots[button] then
          if sendTabActive then
            if hookedSlots[button] ~= gen then RefreshSlotOverlay(button) end
          else
            ClearOverlay(button)
            InventoryLock.UnmarkQueued(button)
          end
        end
      end
    end
    index = index + 1
  end
end

-- One pass over the client's bags per user action. Postbox marks the slots
-- itself; the client is never asked to redraw them. Closed bags need nothing:
-- a bag opening draws every slot afresh (ContainerFrame_GenerateFrame ->
-- Update), and the hook on each slot follows that draw. Nor while none is on
-- screen: the only bags the player sees then are another addon's, which are
-- asked for their own repaint.
local function RepaintContainers()
  if not ST.ClientBagsOnScreen() or not ST.PaintDue("blizz") then return end
  ST.Timed("blizz", ST.JudgeClientBags)
end

-------------------------------------------------------------
-- 17a. Bags that are not the client's
--
-- EllesmereUI's bags and Baganator build their slots on the client's own
-- container button template, so the verdict and the padlock work on them
-- unchanged. What differs is how the buttons are found and when they
-- repaint: neither runs the per-slot update the hook above rides on, and
-- EllesmereUI hands its pooled buttons to different items from one render
-- to the next. So each host is met at its own repaint -- EllesmereUI's
-- RefreshInventory, Baganator's SetItemDetails -- and every button seen is
-- remembered, so a bag event or the tab activating can repaint them all
-- without asking the host to. The hosts are looked for at every activation
-- rather than once at load, for one that loads on demand.
-------------------------------------------------------------
do
local externalSlots = setmetatable({}, { __mode = "k" })
local hostsHooked = {}
-- EllesmereUI bag window -> the repaint it is owed ("mark" or "clear"; see
-- ST.RepaintExternalBags).
ST._euiOwed = {}

local function Note(button)
  if type(button) ~= "table" or type(button.GetID) ~= "function" then return end
  externalSlots[button] = true
  if sendTabActive then RefreshSlotOverlay(button) else ClearOverlay(button) end
end

-- EllesmereUI: a slot is an ItemButton inside a plain frame whose ID is the
-- bag, and those frames are the bag window's direct children. A repaint
-- that happened for any reason pays off one this side owed (see
-- ST.OnEllesmereShown); a closed window's RefreshInventory draws nothing.
local function WalkEllesmere(frame)
  if frame and ST._euiOwed[frame] and frame:IsVisible() then ST._euiOwed[frame] = nil end
  if not (sendTabActive and frame and frame:IsShown()) then return end
  local holders = { frame:GetChildren() }
  for i = 1, #holders do
    local holder = holders[i]
    if type(holder.GetID) == "function" then
      local kids = { holder:GetChildren() }
      for j = 1, #kids do
        local kid = kids[j]
        if kid.IsObjectType and kid:IsObjectType("ItemButton") then Note(kid) end
      end
    end
  end
end

-- Baganator hands every item button it makes to its skin listeners, with
-- the ones already made in a list; each is a template button whose own
-- SetItemDetails runs the client's per-slot update, so the ordinary hook
-- rides on it from there. (Its mixin table is frozen -- a hook written
-- onto it was refused with "indexed assignment on a frozen table" -- so
-- the listener is the way in, not the mixin.)
--
-- Adopting a button is remembering it and hooking it, nothing more. The
-- session's first activation adopts every button Baganator has made so far
-- (GetAllFrames: every view, the bank's included), and judging each one on
-- the spot made that one call a verdict pass over hundreds of buttons, most
-- of them hidden: 33 ms of the first switch in the report. The sweep that
-- follows every adoption (ST.RefreshExternalSlots) judges the ones on
-- screen, and the hook judges each of the others as it comes on screen.
local function AdoptBaganatorButton(details)
  if type(details) ~= "table" or details.regionType ~= "ItemButton" then return end
  local button = details.region
  if type(button) ~= "table" or type(button.GetID) ~= "function"
     or type(button.IsVisible) ~= "function" then return end
  if IsSlotButton(button) then HookSlot(button) end
  externalSlots[button] = true
end

-- s40 K03. ElvUI: its bag window, ElvUI_ContainerFrame (found by name), keeps
-- its slots at .Bags[bagID][slot], each a button on the client's own
-- container template, and ElvUI runs every slot's UpdateItemContextMatching
-- on each of its slot updates (retail and Forever), so the ordinary hook
-- rides its repaints. Each slot is hooked once and remembered, so the sweep
-- (ST.RefreshExternalSlots) judges the ones on screen. Its tables are only
-- read: Postbox calls no ElvUI code. A walk is table reads, no garbage.
function ST.AdoptElvUIButtons()
  local frame = _G["ElvUI_ContainerFrame"]
  local bags = type(frame) == "table" and frame.Bags or nil
  if type(bags) ~= "table" then return end
  for _, bag in pairs(bags) do
    if type(bag) == "table" then
      for _, button in ipairs(bag) do
        if IsSlotButton(button) then
          HookSlot(button)
          externalSlots[button] = true
        end
      end
    end
  end
end

-- ElvUI repaints a slot only on its own events, and Postbox never asks it
-- to: off the Send tab, the gray Postbox laid on a queued item in its bags
-- is put back here (InventoryLock.UnmarkQueued, which leaves the client's
-- own gray on an attached item). The padlocks went with every overlay.
function ST.UngrayElvUIButtons()
  local frame = _G["ElvUI_ContainerFrame"]
  local bags = type(frame) == "table" and frame.Bags or nil
  if type(bags) ~= "table" then return end
  for _, bag in pairs(bags) do
    if type(bag) == "table" then
      for _, button in ipairs(bag) do
        if type(button) == "table" and button.pbQueuedGrey then InventoryLock.UnmarkQueued(button) end
      end
    end
  end
end

function ST.HookExternalBags()
  if type(hooksecurefunc) ~= "function" then return end
  ST.AdoptElvUIButtons()
  for _, name in ipairs({ "EUI_Bags", "EUI_BagsReagent" }) do
    local frame = _G[name]
    if not hostsHooked[name] and type(frame) == "table" and type(frame.RefreshInventory) == "function" then
      hostsHooked[name] = true
      pcall(hooksecurefunc, frame, "RefreshInventory", WalkEllesmere)
      if type(frame.HookScript) == "function" then
        pcall(frame.HookScript, frame, "OnShow", ST.OnEllesmereShown)
      end
    end
  end
  local api = _G["Baganator"]
  api = type(api) == "table" and api.API or nil
  local skins = type(api) == "table" and api.Skins or nil
  if not hostsHooked.Baganator and type(skins) == "table" and type(skins.RegisterListener) == "function" then
    hostsHooked.Baganator = true
    pcall(skins.RegisterListener, AdoptBaganatorButton)
    if type(skins.GetAllFrames) == "function" then
      local ok, list = pcall(skins.GetAllFrames)
      if ok and type(list) == "table" then
        for i = 1, #list do AdoptBaganatorButton(list[i]) end
      end
    end
  end
end

-- Asks each host to draw its bags again from scratch. On the tab changing
-- hands: the client's own greying of an attached item and its fading of
-- what the mail context refuses are the host's to paint, and a host that
-- paints only on its own events was left showing the previous tab's state.
-- Once per host per transition (ST.PaintDue).
--
-- Closed bags, host by host:
--   * Baganator is asked all the same. With its bags closed the request only
--     marks its views, and the next opening redraws every button from the
--     mark; without one, an opening redraws only the bags whose contents
--     moved, and would bring back the previous tab's state.
--   * EllesmereUI's RefreshInventory draws nothing while its window is
--     closed, and the window's opening repaints only when EllesmereUI's own
--     state moved meanwhile -- so the repaint is owed, and paid when the
--     window next opens (ST.OnEllesmereShown).
function ST.RepaintExternalBags()
  local api = _G["Baganator"]
  api = type(api) == "table" and api.API or nil
  if type(api) == "table" and type(api.RequestItemButtonsRefresh) == "function"
     and ST.PaintDue("baganator") then
    -- No argument. Its one parameter is a LIST of Baganator's refresh reasons,
    -- walked with ipairs, and nil means its own default (item widgets and
    -- searches). A caller's name here made ipairs throw inside the pcall, so
    -- this repaint silently never happened.
    ST.Timed("baganator", pcall, api.RequestItemButtonsRefresh)
  end
  if not sendTabActive then ST.UngrayElvUIButtons() end
  for _, name in ipairs({ "EUI_Bags", "EUI_BagsReagent" }) do
    local frame = _G[name]
    if type(frame) == "table" and type(frame.RefreshInventory) == "function"
       and type(frame.IsVisible) == "function" then
      if not frame:IsVisible() then
        -- Marking needs the Send tab still up when it opens; unmarking is
        -- owed whatever happens meanwhile.
        ST._euiOwed[frame] = sendTabActive and (ST._euiOwed[frame] or "mark") or "clear"
      elseif ST.PaintDue(name) then
        ST.Timed("eui", pcall, frame.RefreshInventory, frame)
      end
    end
  end
end

-- EllesmereUI's bag window opening (an OnShow hook, installed with the
-- RefreshInventory one): the repaint a closed window was owed, unless one has
-- happened since or there is nothing left to mark.
function ST.OnEllesmereShown(frame)
  local owed = type(frame) == "table" and ST._euiOwed[frame]
  if not owed then return end
  ST._euiOwed[frame] = nil
  if owed == "mark" and not sendTabActive then return end
  if type(frame.RefreshInventory) == "function" then
    ST.Timed("eui on show", pcall, frame.RefreshInventory, frame)
  end
end

-- Every external button seen so far that is on screen: judged while the Send
-- tab is up, cleared while it is not. Judged only when VISIBLE, not merely
-- shown: the slots of a closed EllesmereUI window and of Baganator's closed
-- views (the bank's among them) keep their own shown flag, and every pass
-- judged them for nobody. Leaving them costs nothing on screen. EllesmereUI
-- opens its window only through a RefreshInventory, which the walk above
-- rides, and a repaint owed meanwhile is paid at the opening
-- (ST.OnEllesmereShown). A Baganator button coming on screen runs the
-- client's per-slot update from the template's own OnShow, and again from
-- the SetItemDetails of the redraw it was asked for; the hook rides both.
-- `skip`: the buttons already judged in the same pass (see
-- ST.ActivateNativeSendMail).
function ST.RefreshExternalSlots(skip)
  local perf = ns.Perf
  local perfAt = perf and perf.visit and perf.Mark()
  for button in pairs(externalSlots) do
    if sendTabActive then
      if button:IsVisible() and not (skip and skip[button]) then RefreshSlotOverlay(button) end
    elseif button:IsShown() then
      ClearOverlay(button)
    end
  end
  if perfAt then perf.Done("slots", perfAt) end
end
end

function ST.UpdateBagOverlays()
  -- Off the Send tab with nothing marked, every slot a pass would visit is
  -- already clear: the drain a close leaves behind lands here.
  if not sendTabActive and not ST._greyed and not next(overlaid) then return end
  ST.Timed("hooks", HookVisibleSlots)
  ST.Timed("hooks", ST.HookExternalBags)
  RepaintContainers()
  ST.RefreshExternalSlots()
end

-- The overlays off, and the hosts asked to draw their bags without them --
-- unless nothing was marked since they last drew for the Mail tab, when
-- there is nothing to paint over: a visit that never shows the Send tab,
-- and a close after a switch back to Mail, ask no host for anything.
function ST.ClearBagOverlays()
  sendTabActive = false
  ST._markGen = ST._markGen + 1
  if next(overlaid) then ST.Timed("ungrey", ClearEveryOverlay) end
  if not ST._greyed then return end
  RepaintContainers()
  ST.RepaintExternalBags()
  ST._greyed = false
end

-------------------------------------------------------------
-- 18. Native send-mail state
--
-- We deliberately do NOT show/hide the native SendMailFrame / InboxFrame or
-- call PanelTemplates_SetTab. Those are protected frames owned by the secure
-- PlayerInteractionFrameManager; touching them from insecure code TAINTS them
-- permanently (even out of combat), which then makes Blizzard's own
-- mailbox-open path and the Escape interaction-close fail in combat. The native
-- frames stay invisible behind our UI regardless, and SetSendMailShowing -- a
-- plain, non-frame, taint-free API -- is all that right-click-to-attach
-- actually needs. See COMBAT_TAINT.md.
-------------------------------------------------------------

-- Whether Postbox currently wants the client's right-click-to-attach armed.
-- Flipped BEFORE the flag itself moves, because the guard below reads it.
local nativeArmWanted = false

-- The guard. Arming once is not enough: Blizzard's own mailbox-open path
-- runs AFTER our MAIL_SHOW handler and re-runs its inbox-tab logic, which
-- calls SetSendMailShowing(false) -- so the flag we had just armed was quietly
-- dropped, and a bag right-click went back to USING the item (a potion was
-- drunk, a BoE tried to equip). The open-sequence ordering is not ours to
-- win, so instead of racing it: whenever ANY caller drops the flag while
-- Postbox wants it armed, it is re-asserted on the spot. hooksecurefunc, so
-- the secure caller is untouched; the latch keeps our own re-assert from
-- re-entering the hook.
local reasserting = false

-- The flag as the client holds it, as the hook below last saw it set -- by
-- Postbox, by the mail frame's own tab code, by anyone -- and the frame it was
-- set in. Every call runs each bag addon's context repaint (Baganator's hook
-- on it redraws the context fading of every button it shows, whatever the
-- value), and one switch or close used to set the same value two or three
-- times over. ST.SetArm leaves alone a value the client already holds:
-- `false` whenever it was last seen set so, `true` only within the frame it
-- was set in, since the client could drop that one on its own.
ST._armSeen, ST._armSeenAt = nil, nil

if type(hooksecurefunc) == "function" and type(SetSendMailShowing) == "function" then
  hooksecurefunc("SetSendMailShowing", function(shown)
    ST._armSeen, ST._armSeenAt = shown and true or false, GetTime()
    if shown or not nativeArmWanted or reasserting then return end
    reasserting = true
    local perf = ns.Perf
    local perfAt = perf and perf.visit and perf.Mark()
    pcall(SetSendMailShowing, true)
    reasserting = false
    if perfAt then perf.Done("rearm", perfAt) end
  end)
end

function ST.SetArm(shown)
  if type(SetSendMailShowing) ~= "function" then return end
  shown = shown and true or false
  if ST._armSeen == shown and (not shown or ST._armSeenAt == GetTime()) then return end
  ST.Timed("arm", SetSendMailShowing, shown)
end

function ST.ActivateNativeSendMail()
  sendTabActive = true
  nativeArmWanted = true
  -- Every verdict from before is of another tab's time (ST.JudgeClientBags).
  ST._markGen = ST._markGen + 1
  -- One pass per transition: a switch to this tab comes here from the
  -- panel's own OnShow and again from the shell's SelectTab, in one frame.
  local pass = ST.PaintDue("activate")
  -- Every slot the other addons' own repaints judge during the pass --
  -- Baganator's, on the flag set below (it redraws the context of every
  -- button it shows), and EllesmereUI's, whose RefreshInventory the walk in
  -- 17a rides -- is not judged again by the sweep that ends it. All of it
  -- runs in this one call, where nothing a verdict reads can move.
  local judged = pass and {} or nil
  ST._judged = judged
  ST.SetArm(true)
  if pass then
    ST.Timed("hooks", HookVisibleSlots)
    ST.Timed("hooks", ST.HookExternalBags)
    RepaintContainers()
    ST.RepaintExternalBags()
  end
  ST._judged = nil
  if pass then ST.RefreshExternalSlots(judged) end
end

-- The flag alone, without the compose overlays: what the collect tab arms
-- while quick attach is on, so a bag right-click attaches from there too.
-- sendTabActive stays down on purpose -- the padlock overlays belong to the
-- compose screen, and a collect visit's BAG_UPDATE storm should not be paying
-- for mailability verdicts nobody is looking at.
function ST.ArmNativeSendMail()
  nativeArmWanted = true
  ST.SetArm(true)
end

function ST.DeactivateNativeSendMail()
  sendTabActive = false
  ST._markGen = ST._markGen + 1
  -- Down BEFORE the flag moves, or the guard would re-arm our own disarm.
  nativeArmWanted = false
  ST.SetArm(false)
  if next(overlaid) then ST.Timed("ungrey", ClearEveryOverlay) end
  -- Only over something marked (ST.ClearBagOverlays, which is what hands
  -- the other hosts their repaint).
  if ST._greyed then RepaintContainers() end
end

-- The compose panel going away (its OnHide). A switch to the Mail tab with
-- quick attach on leaves the flag up: the switch arms it for the Mail tab as
-- the next thing it does (MailboxUI's ApplyMailTabAttach), and dropping it
-- here first made two calls for no change -- two context redraws in every
-- bag addon that follows the flag, and Baganator lays its view out afresh on
-- each. The overlays go either way; a close, the window hidden by Escape,
-- or a switch with quick attach off still disarms.
function ST.LeaveSendTab()
  ST.ClearBagOverlays()
  local UI = ns.MailboxUI
  local state = type(UI) == "table" and UI._state
  local frame = type(UI) == "table" and UI._frame
  local handedOver = type(state) == "table" and state.activeTab ~= "send"
    and type(UI.IsMailboxOpen) == "function" and UI.IsMailboxOpen()
    and type(frame) == "table" and frame:IsShown()
    and type(UI.GetOption) == "function" and UI.GetOption("attachFromMail")
  if not handedOver then ST.DeactivateNativeSendMail() end
end

end -- sections 17 and 18

-------------------------------------------------------------
-- 18a. The attachment queue
--
-- Twelve slots is the server's limit per mail, not a limit on what a player
-- wants to post. With every slot full, a right-click on a bag item used to be
-- refused by the client and forgotten by Postbox. Now the item is queued: it
-- waits under the slots, counted, and goes out after this mail -- twelve at a
-- time, to the same recipient with the same subject and message -- with one
-- press of Send. Gold and C.O.D. belong to the first mail only; while a
-- C.O.D. price is armed nothing is queued at all, because a price per mail
-- is not something to guess at.
--
-- The client's own right-click is the only way in. C_Container.UseContainerItem
-- is post-hooked (a secure hook; the click itself runs untouched, and this
-- runs after it) and, with the Send tab showing and every slot taken, the
-- item the client refused is queued. Whenever a slot frees -- an attachment
-- removed, a mail sent -- the queue moves in, so the slots and the queue
-- together are one list in the order the items were clicked.
--
-- The queue holds bag positions, each with the item's GUID. A bag can be
-- sorted between two mails, so an item is attached only where the GUID still
-- agrees with the position -- or has been found again elsewhere in the bags.
--
-- Nothing here checks combat. It relies on PickupContainerItem,
-- ClickSendMailItemButton and SendMail being plain C APIs, not protected
-- ones. A mailbox can be open in combat (COMBAT_TAINT.md), so a queue pass,
-- Alt+right-click's sweep and attach by kind can all run then. PostboxAPI's
-- PrepareMail refuses in combat (Core/PublicAPI.lua); these ways in do not.
-------------------------------------------------------------

-- One block, so the twenty-odd helpers below are released at its end: a
-- chunk may hold at most two hundred live locals, and this file reached
-- them -- the Send tab then failed to load at all. Everything the rest of
-- the file needs is handed out through the forward-declared names above
-- (RefreshQueueLabel, TopUpFromQueue, ContinueQueue) and ST.* fields.
do
-- Every name of the section lives on this one table, so the block costs the
-- chunk a single local however many helpers it grows: the names declared
-- above the block are all still live inside it, and the twenty-odd this
-- section used to declare took the main function past Lua 5.1's two hundred
-- (SendTab.lua:4218, "main function has more than 200 local variables", and
-- no Send tab at all). luacheck.js now counts the peak, not the top level.
local Q = {}

-- How many times each way in fired, and what came of it: the queue has
-- failed silently in the field once already, and the report is where the
-- next such report answers itself. ST.Diagnose renders them. `asked` is
-- the times the client's non-refundable dialog stood between the queue and
-- a slot.
Q.stats = { click = 0, use = 0, refused = 0, queued = 0, asked = 0, declined = {} }

function Q.Queue(panel)
  local queue = panel._queue
  if not queue then
    queue = {}
    panel._queue = queue
  end
  return queue
end

function Q.GuidAt(bag, slot)
  if type(ItemLocation) ~= "table" or type(ItemLocation.CreateFromBagAndSlot) ~= "function" then return nil end
  if not (C_Item and type(C_Item.GetItemGUID) == "function") then return nil end
  -- One location, made once and pointed again: this is asked of every bag
  -- slot an overlay pass judges while the queue holds anything
  -- (ST.IsQueuedAt), and a location made per call is a table of the
  -- mixin's methods each time. Lib/InventoryLock.lua keeps one the same way.
  local location = Q.location
  if location and pcall(location.SetBagAndSlot, location, bag, slot) then
    local okGuid, guid = pcall(C_Item.GetItemGUID, location)
    return (okGuid and type(guid) == "string") and guid or nil
  end
  -- A METHOD on ItemLocation, so ItemLocation itself is the first argument.
  -- Called without it, this returned nothing and every item was refused
  -- for "no GUID" -- eleven of eleven, in the report that found it.
  local ok
  ok, location = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
  if not ok or not location then return nil end
  Q.location = (type(location) == "table" and type(location.SetBagAndSlot) == "function") and location or false
  local okGuid, guid = pcall(C_Item.GetItemGUID, location)
  return (okGuid and type(guid) == "string") and guid or nil
end

function Q.ContainerInfo(bag, slot)
  if not (C_Container and type(C_Container.GetContainerItemInfo) == "function") then return nil end
  local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
  return (ok and type(info) == "table") and info or nil
end

Q.LAST_BAG = (type(NUM_TOTAL_EQUIPPED_BAG_SLOTS) == "number" and NUM_TOTAL_EQUIPPED_BAG_SLOTS)
  or (type(NUM_BAG_SLOTS) == "number" and NUM_BAG_SLOTS) or 4

-- The draft's attachments as a send asked about ends unanswered on retail
-- (ST.AskLook): the client keeps an attached item in its bag, locked, until
-- the mail goes, so the locked items are what that mail would take. Once a
-- send, never on a refresh.
function ST.ask.Hold()
  local A = ST.ask
  A.held = nil
  if AttachmentCount() <= 0 or not (C_Container and type(C_Container.GetContainerNumSlots) == "function") then
    return
  end
  local held = {}
  for bag = 0, Q.LAST_BAG do
    local ok, count = pcall(C_Container.GetContainerNumSlots, bag)
    for slot = 1, (ok and tonumber(count)) or 0 do
      local info = Q.ContainerInfo(bag, slot)
      local guid = info and info.isLocked and Q.GuidAt(bag, slot)
      if guid then held[#held + 1] = { bag = bag, slot = slot, guid = guid } end
    end
  end
  A.held = held
end

-- pending -> whether its mail is seen to have gone: an attachment it held
-- has left the bags, or its gold has left the purse.
function ST.ask.Went(pending)
  local gold, purse = tonumber(pending.gold) or 0, pending.purse
  if gold > 0 and purse and type(GetMoney) == "function" and GetMoney() <= purse - gold then return true end
  local held = ST.ask.held
  for i = 1, held and #held or 0 do
    if Q.Locate(held[i]) == nil then return true end
  end
  return false
end

-- Where the entry's item is now: its own position when the GUID there still
-- agrees, otherwise wherever the bags hold that GUID, otherwise nowhere.
function Q.Locate(entry)
  if Q.GuidAt(entry.bag, entry.slot) == entry.guid then return entry.bag, entry.slot end
  if not (C_Container and type(C_Container.GetContainerNumSlots) == "function") then return nil end
  for bag = 0, Q.LAST_BAG do
    local ok, count = pcall(C_Container.GetContainerNumSlots, bag)
    for slot = 1, (ok and tonumber(count)) or 0 do
      if Q.GuidAt(bag, slot) == entry.guid then return bag, slot end
    end
  end
  return nil
end

-- The queue's face: the count beside the attachments label and the Send
-- button's caption. Both read the queue, so both are refreshed from here.
RefreshQueueLabel = function(panel)
  if not panel then return end
  local queue = panel._queue
  local waiting = queue and #queue or 0
  local button = panel.QueueLabel
  if button then
    if waiting > 0 then
      -- In the accent: it is the one thing on the row that changed.
      button.Text:SetText(Theme.Colorize("accent", ns.Plural("COUNT_QUEUED", waiting)))
      button:SetWidth((button.Text:GetStringWidth() or 0) + 4)
      button:Show()
    else
      button:Hide()
    end
  end
  if panel.FillButton and not pendingSend then Q.HoldButton(panel) end
  -- Postage is quoted for the whole press, so it moves with the queue.
  Invalidate(panel, "cost")
  -- The pane shows the queue itself.
  if ST.RefreshQueueStrip then ST.RefreshQueueStrip(panel) end
  -- The bags grey a queued item as they grey an attached one (section 17),
  -- from a set of the queued GUIDs rebuilt here, so a slot answers in one
  -- lookup on every container repaint.
  -- One set, kept and filled in place: this runs at every change of the
  -- queue, each attach of a press's mails included, and at every refresh
  -- of the slots. The old names are marked false, the queue's set true, and
  -- what stays false goes; whether any came or went says whether a slot's
  -- mark can have moved (ST._markGen): a refresh that changed nothing asks
  -- the bags' pass without it.
  local guids = Q.queuedGuids or {}
  local changed = false
  for guid in pairs(guids) do guids[guid] = false end
  for i = 1, waiting do
    local guid = queue[i].guid
    if guid then
      if guids[guid] == nil then changed = true end
      guids[guid] = true
    end
  end
  for guid, held in pairs(guids) do
    if not held then
      guids[guid] = nil
      changed = true
    end
  end
  Q.queuedGuids = guids
  ST._bagsNews = not changed
  Invalidate(panel, "bags")
  ST._bagsNews = false
  -- What the bags can still add moved with the slots or the queue (18b).
  if ST.Kind then ST.Kind.Stale(panel) end
end

-- Is the item in this bag slot waiting in the queue? Asked by the bag
-- overlays for every slot they repaint.
function ST.IsQueuedAt(bag, slot)
  local guids = Q.queuedGuids
  if not guids or next(guids) == nil then return false end
  local guid = Q.GuidAt(bag, slot)
  return guid ~= nil and guids[guid] == true
end

-- Returns true, or false and the reason it declined -- the reasons are
-- counted for the report, which is how "the queue does nothing" became
-- "every route fires and Enqueue says no" in the field.
--
-- A LOCKED item is the one the click just attached. The click hook runs
-- after the client has answered the click, and the twelfth click is the
-- one that both fills the last slot AND leaves the count at twelve -- so
-- without this test the twelfth item was queued as well as attached, and
-- "1 more queued" appeared over a full mail with nothing waiting. An item
-- the client refused is not locked; an item it took is. (This test was
-- taken out once while a different bug -- the GUID lookup -- was making
-- every item look refused; it was never the culprit.)
--
-- `swept`: the item is one of a sweep's (every stack of an item, every stack
-- of a kind: Q.AttachMatching), marked so for the pass that attaches it
-- (Q.Resume).
function Q.Enqueue(panel, bag, slot, swept)
  local info = Q.ContainerInfo(bag, slot)
  if not info then return false, "empty" end
  if info.isLocked then return false, "attached" end
  local guid = Q.GuidAt(bag, slot)
  if not guid then return false, "noguid" end

  local queue = Q.Queue(panel)
  for i = 1, #queue do
    if queue[i].guid == guid then return false, "dup" end
  end

  -- The same verdict the padlock overlays draw from: an item that cannot be
  -- mailed is not queued to fail later.
  local Lock = ns.Core and ns.Core.InventoryLock
  if Lock and type(Lock.ShouldLockForMail) == "function" and Lock.ShouldLockForMail(bag, slot) then
    return false, "unmailable"
  end

  queue[#queue + 1] = {
    bag = bag, slot = slot, guid = guid,
    link = info.hyperlink, count = info.stackCount,
    -- Known now, so the tooltip can say which items the client will ask
    -- about before their turn comes.
    asks = Q.WillAsk(bag, slot),
    swept = swept and true or nil,
  }
  RefreshQueueLabel(panel)
  return true
end

-- The client's own question, and the pass that waits for the answer.
--
-- An item that can still be refunded is not attached on the spot: the
-- client answers ClickSendMailItemButton with MAIL_LOCK_SEND_ITEMS, shows
-- its own "this will make the item non-refundable" dialog, and leaves the
-- slot empty until the dialog is answered (RespondMailLockSendItem, from
-- the dialog's buttons; MAIL_UNLOCK_SEND_ITEMS follows either answer). A
-- right-click on such an item meets the same dialog, so the queue meets it
-- exactly where the player would have -- one per item, on the item's turn.
--
-- The first build read the empty slot as a refusal, put the item back and
-- tried again from the next slot refresh -- which raised the dialog again,
-- and again, with its sound, until the player reloaded. Now a pass that
-- leaves a slot empty stops and asks the events: the lock arrives before
-- the next frame when it is coming at all, so a frame later either the
-- dialog is up and the answer resumes the pass, or the client simply
-- refused and the item goes back to the front as before.
--
-- Exactly one pass runs at a time. `Q.fillState` is that pass while it is
-- waiting; every other way into the slots (a slot refresh, the Send
-- button) stands aside until it has finished.
Q.fillState = nil

-- The Send button's face whenever no mail is with the server: while a pass
-- is waiting, it waits with it, disabled as it is for a mail with the
-- server, so a press cannot post the slots half filled (DoSendMail stands
-- aside too, for Ctrl+Enter). A pass filling a run's next mail reads as that
-- mail being sent ("Sending 2 of 3..."), which it is; a pass topping the
-- slots up keeps the press's own caption, as nothing is being sent. `Q.held`
-- marks a held button, so an ordinary refresh does what it always did and
-- only the release enables it again.
Q.held = false
function Q.HoldButton(panel)
  local button = panel.FillButton
  local hold = Q.fillState ~= nil
  if hold then
    if button.Disable then button:Disable() end
    local run = panel._run
    if run and run.total > 1 then
      button:SetText(L("BTN_SEND_RUN_PENDING", run.index + 1, run.total))
    else
      button:SetText(SendButtonCaption(panel))
    end
  elseif panel._run then
    -- Between two mails of a run, no pass waiting: the run's busy face
    -- stands (FinishSend keeps it until the run ends or stops short).
    Q.held = false
    return SetSendButtonBusy(panel, true, true)
  else
    if Q.held and button.Enable then button:Enable() end
    button:SetText(SendButtonCaption(panel))
  end
  Q.held = hold
  ST.FitSendHint(panel)
  ST.SyncClear(panel)
end

-- Will the client ask before attaching this item? An item still inside its
-- refund window is the case: the attach raises the client's "this will make
-- the item non-refundable" dialog, and nothing is settled until that is
-- answered. It is known BEFORE the click, from the purchase record, so the
-- pass can park on such an item whatever the slot reports in the meantime
-- -- the first builds trusted the slot, and an item the client had taken
-- provisionally read as attached, so the pass ran on into the next one and
-- the dialogs piled up.
function Q.WillAsk(bag, slot)
  local api = C_Container and C_Container.GetContainerItemPurchaseInfo
  if type(api) ~= "function" then return false end
  local ok, a, b, c = pcall(api, bag, slot, false)
  if not ok then return false end
  local refund
  if type(a) == "table" then refund = a.refundSeconds or a.refundSec else refund = c end
  return (tonumber(refund) or 0) > 0
end

-- One line per event of a pass, the last dozen kept for the report: what
-- the client did with each click is exactly what the field reports have
-- been unable to say.
function Q.Trace(text)
  local trace = Q.stats.trace
  if not trace then trace = {}; Q.stats.trace = trace end
  trace[#trace + 1] = string.format("%.1f %s", (type(GetTime) == "function" and GetTime() or 0) % 1000, text)
  if #trace > 12 then table.remove(trace, 1) end
end

-- Picks the item up and clicks it into the slot. Returns "missing" when the
-- item is not in the bags any more, otherwise "done" and whether the client
-- was expected to ask about it.
function Q.AttachOne(entry, slotIndex)
  local bag, slot = Q.Locate(entry)
  if not bag then return "missing" end
  local asks = Q.WillAsk(bag, slot)
  pcall(C_Container.PickupContainerItem, bag, slot)
  pcall(ClickSendMailItemButton, slotIndex)
  Q.Trace(string.format("click slot %d asks=%s slot=%s cursor=%s", slotIndex, tostring(asks),
    tostring(SlotHasItem(slotIndex)),
    tostring(type(CursorHasItem) == "function" and CursorHasItem() or false)))
  return "done", asks
end

-- The pass itself. Runs the queue into the free slots, first to last, until
-- the slots are full, the queue is empty, the client refuses one, or the
-- client asks about one -- and in that last case it returns with the pass
-- parked in `Q.fillState`, to be run on from Resume once the answer is in.

function Q.FinishFill(state)
  if Q.fillState == state then Q.fillState = nil end
  RefreshQueueLabel(state.panel)
  local done = state.done
  state.done = nil
  if done then done(state.attached, state.missing) end
end

-- The player answered, or the client refused after all. `outcome` is
-- "attached" (the slot holds the item), "declined" (the dialog was
-- cancelled: the item is forgotten, not retried, and the pass runs on) or
-- "refused" (no dialog came: the item goes back to the front and the pass
-- stops, as whatever refused this one will refuse the next).
--
-- An item of a sweep that is refused is the exception: one of many stacks
-- the player never clicked one by one, with the rest of the sweep waiting
-- behind it. Kept at the front it was tried first by every later pass, and
-- nothing behind it moved until the player took it out of the queue. It is
-- let go as a declined one is, told in chat, and the pass runs on. Only
-- once between two attaches: a second refusal with nothing attached since
-- is not about the item, and ends the pass as before.
function Q.Resume(state, outcome)
  if Q.fillState ~= state then return end
  local pending = state.pending
  if not pending then return end
  state.pending = nil
  if pending.ticker then pending.ticker:Cancel() end
  Q.Trace("verdict " .. outcome .. " slot " .. pending.slotIndex)
  -- The question is answered: the guidance line goes back to its own business.
  if pending.locked then Invalidate(state.panel, "guidance") end
  local queue = state.panel._queue or {}

  if outcome == "attached" then
    state.attached = state.attached + 1
    state.slotIndex = pending.slotIndex + 1
  elseif outcome == "declined" or (pending.entry.swept and state.refusedAt ~= state.attached) then
    if outcome ~= "declined" then state.refusedAt = state.attached end
    if type(ClearCursor) == "function" then ClearCursor() end
    ns.Print(L("MSG_QUEUE_DECLINED", pending.entry.link or "?"))
  else
    if type(ClearCursor) == "function" then ClearCursor() end
    table.insert(queue, 1, pending.entry)
    Q.FinishFill(state)
    return
  end

  -- The mailbox may have closed while the dialog stood: the queue is gone
  -- with it (ST.Reset), and so is any reason to go on.
  local UI = ns.MailboxUI
  if UI and type(UI.IsMailboxOpen) == "function" and not UI.IsMailboxOpen() then
    Q.FinishFill(state)
    return
  end
  Q.RunFill(state)
end

-- Is the client holding the attach for an answer? Its dialog, where the
-- client can be asked about one; and either way the lock it lays over its
-- own send frame for the duration -- MailFrame shows that frame on
-- MAIL_LOCK_SEND_ITEMS and hides it on the unlock.
function Q.LockUp()
  if type(StaticPopup_Visible) == "function"
     and StaticPopup_Visible("CONFIRM_MAIL_ITEM_UNREFUNDABLE") then
    return true
  end
  local lock = _G["SendMailFrameLockSendMail"]
  return type(lock) == "table" and type(lock.IsShown) == "function" and lock:IsShown() and true or false
end

-- Ten times a second while a pass is parked on `pending` and the answer can
-- only be looked for. True to keep watching. The lock, seen here or
-- announced by its event, means the player has a question on screen and the
-- pass waits as long as that takes; the verdict is read from the slot once
-- the lock has lifted.
--
-- While the question stands, nothing is looked at: the client shows its
-- dialog and its lock on MAIL_LOCK_SEND_ITEMS and takes both down on
-- MAIL_UNLOCK_SEND_ITEMS (Blizzard_MailFrame), so once the lock's event has
-- reached this file the unlock's will too, and that event starts the short
-- watch that reads the verdict (ST.OnSendItemLock). A lock seen here with no
-- event behind it keeps the watch running, as it always did.
function Q.WatchPending(state, pending)
  if Q.fillState ~= state or state.pending ~= pending then return false end
  if Q.LockUp() then
    if not pending.locked then
      Q.Trace("lock seen")
      pending.locked = true
      Invalidate(state.panel, "guidance")
    end
    pending.gone = 0
    return not pending.lockEvent
  end
  if pending.locked then
    -- The lock stood and has lifted. Two looks, so an accepted item that
    -- lands a tick behind the unlock is not read as a refusal.
    pending.gone = pending.gone + 1
    if pending.gone < 2 then return true end
    Q.Resume(state, SlotHasItem(pending.slotIndex) and "attached" or "declined")
    return false
  end
  -- No lock yet. An item expected to be asked about is given a second for
  -- the dialog to open; for any other item an empty slot after two ticks
  -- was a refusal.
  pending.ticks = pending.ticks + 1
  if pending.ticks < (pending.asks and 10 or 2) then return true end
  Q.Resume(state, SlotHasItem(pending.slotIndex) and "attached" or "refused")
  return false
end

-- The watch on a parked pass: a ticker that ends itself when WatchPending
-- says there is nothing more to look for.
function Q.Watch(state, pending)
  local ticker
  ticker = C_Timer.NewTicker(0.1, function()
    if Q.WatchPending(state, pending) then return end
    ticker:Cancel()
    if pending.ticker == ticker then pending.ticker = nil end
  end)
  pending.ticker = ticker
end

function Q.RunFill(state)
  local panel = state.panel
  local queue = panel._queue
  while queue and #queue > 0 do
    while state.slotIndex <= K.SEND_SLOT_COUNT and SlotHasItem(state.slotIndex) do
      state.slotIndex = state.slotIndex + 1
    end
    if state.slotIndex > K.SEND_SLOT_COUNT then break end

    local entry = table.remove(queue, 1)
    local outcome, asks = Q.AttachOne(entry, state.slotIndex)
    if outcome == "missing" then
      state.missing = state.missing + 1
    elseif not asks and SlotHasItem(state.slotIndex) then
      -- The slot is the proof: the item landing in it is what an attach
      -- IS. (Only for an item the client had no question about -- see
      -- WillAsk for why the slot cannot be believed for the other kind.)
      state.attached = state.attached + 1
      state.slotIndex = state.slotIndex + 1
    else
      -- Parked: the client is asking, or is about to, or refused. The
      -- watch reads the lock and the slot and settles it either way.
      local pending = { entry = entry, slotIndex = state.slotIndex, asks = asks, ticks = 0, gone = 0 }
      state.pending = pending
      Q.fillState = state
      if panel.FillButton and not pendingSend then Q.HoldButton(panel) end
      Q.Watch(state, pending)
      return
    end
  end
  Q.FinishFill(state)
end

-- Moves queued items into free slots. `done(attached, missing)` is called
-- when the pass has finished -- on the spot when nothing had to be waited
-- for, later when the client asked about an item -- with how many were
-- attached and how many were dropped because their item could not be found
-- any more. A pass already waiting means nothing runs and `done` is not
-- called: the waiting pass's own completion is the one that counts.
function Q.FillFromQueue(panel, done)
  local queue = panel._queue
  if Q.fillState then return end
  if not queue or #queue == 0
     or not (C_Container and type(C_Container.PickupContainerItem) == "function")
     or type(ClickSendMailItemButton) ~= "function"
     -- The player is mid-drag; their item comes first.
     or (type(CursorHasItem) == "function" and CursorHasItem()) then
    if done then done(0, 0) end
    return
  end
  Q.RunFill({ panel = panel, attached = 0, missing = 0, slotIndex = 1, done = done })
end

-- MAIL_LOCK_SEND_ITEMS / MAIL_UNLOCK_SEND_ITEMS / MAIL_SEND_INFO_UPDATE,
-- from the panel's event handler. Only a waiting pass listens; the
-- client's dialog for a right-clicked item is its own business.
function ST.OnSendItemLock(event)
  local state = Q.fillState
  local pending = state and state.pending
  if not pending then
    -- Not ours: a right-click of the player's own. Noted, so the report
    -- shows the client's lock events do reach this file at all.
    if event ~= "MAIL_SEND_INFO_UPDATE" then Q.Trace(event .. " (no pass parked)") end
    return
  end
  if event == "MAIL_LOCK_SEND_ITEMS" then
    if not pending.locked then Q.stats.asked = (Q.stats.asked or 0) + 1 end
    pending.locked = true
    pending.lockEvent = true
    pending.gone = 0
    Q.Trace("lock event")
    Invalidate(state.panel, "guidance")
    -- The question is on screen for as long as the player takes: the
    -- watch stands down until the unlock says it has been answered.
    if pending.ticker then
      pending.ticker:Cancel()
      pending.ticker = nil
    end
  elseif event == "MAIL_UNLOCK_SEND_ITEMS" then
    -- The answer is in. The watch reads the verdict from the slot two
    -- ticks on, once the client has finished moving the item.
    Q.Trace("unlock event")
    if pending.locked and not pending.ticker then Q.Watch(state, pending) end
  elseif not pending.asks and not pending.locked and SlotHasItem(pending.slotIndex) then
    Q.Resume(state, "attached")
  end
end

-- True while the client's question about a queued item is on screen.
function ST.QueueAwaitingAnswer()
  local pending = Q.fillState and Q.fillState.pending
  return (pending and pending.locked) and true or false
end

-- Whether a pass is moving queued items into the slots right now: the
-- Attachments caption's right-click leaves the slots alone while one is.
function ST.QueuePassActive()
  return Q.fillState ~= nil
end

-- Whether a send is under way: a mail with the server, a pass moving queued
-- items into the slots, or a run of mails between two of its sends (the
-- queue still holding what the next one takes). Options > Reset to defaults
-- waits for it: a send saves its recipient and notes its arrival as it ends.
function ST.IsSending()
  if pendingSend or Q.fillState then return true end
  local panel = ActivePanel()
  return (panel and panel._run and panel._queue and #panel._queue > 0) and true or false
end

-- The item that question is about, as a link, for the guidance line.
function ST.QueueAskedItem()
  local pending = Q.fillState and Q.fillState.pending
  return pending and pending.entry and pending.entry.link or nil
end

-- The mailbox closed under a waiting pass: the dialog goes with it, the
-- queue is already gone (ST.Reset), and the pass must not run on.
function ST.AbandonQueuePass()
  local state = Q.fillState
  Q.fillState = nil
  if not state then return end
  state.done = nil
  local pending = state.pending
  if pending and pending.ticker then pending.ticker:Cancel() end
  state.pending = nil
end

-- What the slot refresh calls: a free slot is the queue's, unless a send is
-- under way. While a mail is with the server, the slots belong to that
-- mail; from the press of a run of mails to its last mail, they belong to
-- the run, which fills each next mail itself (ContinueQueue) and sends what
-- it filled. A refresh between two of the run's mails -- the client saying
-- the slots have emptied, before the server's word or after it, at any
-- moment -- leaves them to the run. (A top-up there once moved the run's
-- last items into the slots first, and the run, finding its queue empty,
-- settled without sending them.)
TopUpFromQueue = function(panel)
  if pendingSend or (panel and panel._run) then return end
  local queue = panel and panel._queue
  if not queue or #queue == 0 then return end
  if AttachmentCount() >= K.SEND_SLOT_COUNT then return end
  Q.FillFromQueue(panel, function(_, missing)
    if missing > 0 then ns.Print(ns.Plural("MSG_QUEUE_MISSING", missing)) end
  end)
end

-- One more mail of the same press: whatever the queue has just put in the
-- slots, to the same recipient with the same subject and message, and no
-- money -- gold and C.O.D. went with the first.
function Q.SendQueued(panel, toName)
  local run     = panel._run
  local typed   = run and run.subject or FieldText(panel.SubjectBox)
  local subject = typed
  local body    = run and run.body or FieldText(panel.BodyBox)
  -- Each mail of a run is titled after its own first item when the box is
  -- empty, as the first one was.
  if subject == "" then subject = FirstAttachmentName() or L["DEFAULT_NO_SUBJECT"] end

  ClearSendMailMoneyState()

  sendToken = sendToken + 1
  local myToken = sendToken
  pendingSend = { panel = panel, toName = toName, token = myToken, subject = typed }
  -- The press's next mail, recorded as the first was (8d).
  pendingSend.press = ST.sent.press
  pendingSend.record = ST.SentSnapshot(toName, subject, 0, 0)
  if panel._run then panel._run.index = panel._run.index + 1 end
  SetSendButtonBusy(panel, true)

  -- On Forever a hyphenated full name goes as the game spells it (Helpers.MailAddress).
  SendMail(Helpers().MailAddress(toName), subject, body)

  C_Timer.After(SEND_TIMEOUT, function()
    if pendingSend and pendingSend.token == myToken then
      FinishSend("timeout")
    end
  end)
end

-- Called from FinishSend on success. True when the queue has taken over the
-- draft: the next mail will go out, and the draft will be settled from here
-- when the last one has. False when there is nothing queued, and the caller
-- settles the draft as it always did.
ContinueQueue = function(panel, pending)
  local queue = panel and panel._queue
  if not queue or #queue == 0 then return false end
  local UI = ns.MailboxUI
  if UI and type(UI.IsMailboxOpen) == "function" and not UI.IsMailboxOpen() then return false end

  local toName = pending.toName
  -- A moment later, not now: the server has confirmed the send, and the
  -- client empties the slots on its own schedule. A fifth of a second is
  -- well clear of it and invisible against the round trip just made.
  C_Timer.After(0.2, function()
    -- Something else took the draft meanwhile: a send the player started, or
    -- the mailbox closing, which empties the queue.
    if pendingSend then return end
    if UI and type(UI.IsMailboxOpen) == "function" and not UI.IsMailboxOpen() then return end

    local function Settle()
      SettleDraftAfterSuccess(panel)
      Invalidate(panel, "slots")
      Invalidate(panel, "cost")
      Invalidate(panel, "guidance")
    end

    -- The player emptied the queue in the meantime: the press is complete.
    -- (Nothing else empties it between two mails: the slot refresh leaves
    -- a run's queue to the run, TopUpFromQueue.)
    if not panel._queue or #panel._queue == 0 then
      Settle()
      return
    end

    -- C.O.D. ticked while the run was under way: the mails still to go would
    -- carry no price. The run ends here, with the queue and the draft as
    -- they stand, for the reason DoSendMail gives for the same press.
    if IsCODArmed(panel) then
      panel._run = nil
      ST.LineEnd()
      ST.HoldEnd(panel)
      SetSendButtonBusy(panel, false)
      PopupNotice(L["ERR_COD_QUEUE"])
      return
    end

    -- A pass already waiting would never call this run's (Q.FillFromQueue):
    -- the run ends here with the queue as it stands, and the button is
    -- handed back rather than left busy. (Nothing starts one between a
    -- run's mails, TopUpFromQueue; this is the net.)
    if Q.fillState then
      panel._run = nil
      ST.LineEnd()
      ST.HoldEnd(panel)
      SetSendButtonBusy(panel, false)
      return
    end

    Q.FillFromQueue(panel, function(attached, missing)
      if missing > 0 then ns.Print(ns.Plural("MSG_QUEUE_MISSING", missing)) end
      if UI and type(UI.IsMailboxOpen) == "function" and not UI.IsMailboxOpen() then return end

      if attached == 0 and AttachmentCount() == 0 then
        -- Nothing could be attached. The queue keeps whatever it still holds
        -- so the player can see what did not go, and the draft settles.
        local left = #(panel._queue or {})
        if left > 0 then ns.Print(ns.Plural("MSG_QUEUE_LEFT", left)) end
        Settle()
        return
      end

      Q.SendQueued(panel, toName)
    end)
  end)
  return true
end

-- The state in which a refused bag click can only mean "the slots are full":
-- the Send tab showing, no send in flight, no C.O.D. armed, every slot
-- taken. Every way in asks this first.
function Q.QueueOpen()
  if not ST.SendTabActive() or pendingSend then return nil end
  local panel = ActivePanel()
  if not panel or not panel:IsShown() then return nil end
  if IsCODArmed(panel) then return nil end
  if AttachmentCount() < K.SEND_SLOT_COUNT then return nil end
  return panel
end

function Q.TryEnqueue(panel, bag, slot, swept)
  if type(bag) ~= "number" or type(slot) ~= "number" then return end
  local ok, reason = Q.Enqueue(panel, bag, slot, swept)
  if ok then
    Q.stats.queued = Q.stats.queued + 1
  else
    Q.stats.declined[reason] = (Q.stats.declined[reason] or 0) + 1
  end
  return ok, reason
end

-- The client says "you cannot attach more than 12 items" in red across the
-- screen for a click that queued the item. True and beside the point. The
-- message is posted from the UI_ERROR_MESSAGE event, which arrives AFTER
-- the click that queued the item has finished -- a clear from the click's
-- own hook ran before there was anything to clear. So the clear is done
-- from the event, once for the handlers that ran before this one, and once
-- a frame later for any that run after.
function Q.ClearAttachRefusal()
  if not (UIErrorsFrame and type(UIErrorsFrame.Clear) == "function") then return end
  pcall(UIErrorsFrame.Clear, UIErrorsFrame)
  C_Timer.After(0, function() pcall(UIErrorsFrame.Clear, UIErrorsFrame) end)
end

-- The way in: the client's own right-click, after the client has answered
-- it. ContainerFrameItemButton_OnClick is the global every container button
-- built on Blizzard's template dispatches to -- the client's own bags, and
-- the bag addons that reuse the template -- and it is looked up by name at
-- call time, so a post-hook on it sees every such click. (The first build
-- hooked C_Container.UseContainerItem instead, which a bag addon that had
-- captured the function into a local at load never called through; that
-- hook stays, for a caller that reaches the function some other way.)
if type(hooksecurefunc) == "function" and type(ContainerFrameItemButton_OnClick) == "function" then
  hooksecurefunc("ContainerFrameItemButton_OnClick", function(button, mouseButton)
    if mouseButton ~= "RightButton" then return end
    local panel = Q.QueueOpen()
    if not panel then return end
    Q.stats.click = Q.stats.click + 1
    local bag, slot
    if type(button.GetBagID) == "function" then
      local ok, id = pcall(button.GetBagID, button)
      if ok then bag = id end
    end
    if type(button.GetID) == "function" then
      local ok, id = pcall(button.GetID, button)
      if ok then slot = id end
    end
    Q.TryEnqueue(panel, bag, slot)
  end)
end

if type(hooksecurefunc) == "function" and type(C_Container) == "table"
   and type(C_Container.UseContainerItem) == "function" then
  hooksecurefunc(C_Container, "UseContainerItem", function(bag, slot)
    local panel = Q.QueueOpen()
    if not panel then return end
    Q.stats.use = Q.stats.use + 1
    Q.TryEnqueue(panel, bag, slot)
  end)
end

-- For the report: which ways in have fired this session, and the queue now.
function ST.Diagnose()
  local panel = ActivePanel()
  local waiting = (panel and panel._queue) and #panel._queue or 0
  local declined = {}
  for reason, count in pairs(Q.stats.declined) do
    declined[#declined + 1] = reason .. " " .. count
  end
  table.sort(declined)
  local trace = Q.stats.trace
  local text = string.format("attach queue: click %d | use %d | alt %d | kind %d | refused %d | queued %d | asked %d | waiting %d | declined %s\n  pass trace: %s",
    Q.stats.click, Q.stats.use, Q.stats.all or 0, Q.stats.kind or 0, Q.stats.refused, Q.stats.queued, Q.stats.asked or 0, waiting,
    (#declined > 0) and table.concat(declined, ", ") or "none",
    (trace and #trace > 0) and table.concat(trace, " ; ") or "none")
  -- What Blizzard's questions before a send did this session, where one
  -- came (8c).
  local asked = ST.ask.Report()
  if asked then text = text .. "\n  send to a stranger: " .. asked end
  return text
end

-- The way in, second route, and the one that holds when the first does not:
-- the client's refusal itself. A bag addon that captured UseContainerItem
-- into a local at load never passes through the hook above, but the
-- "cannot attach more than 12 items" error the client answers with fires
-- for everyone, and the item it refused is the one under the cursor -- the
-- click has only just happened. Read off whichever bag button is there:
-- the container template's GetBagID/GetID pair first, then the field names
-- the other bag addons use, and only for something that is an item button.
-- `strict`: only a button that says which bag it is in (GetBagID or bagID)
-- counts. Alt+right-click asks this of whatever is under the cursor, and an
-- action button or a gear slot has an icon and an ID too -- read through the
-- parent fallback, either became "backpack slot N".
function Q.BagSlotUnderCursor(strict)
  local frames
  if type(GetMouseFoci) == "function" then
    local ok, list = pcall(GetMouseFoci)
    if ok and type(list) == "table" then frames = list end
  elseif type(GetMouseFocus) == "function" then
    local ok, focus = pcall(GetMouseFocus)
    if ok and focus then frames = { focus } end
  end
  if not frames then return nil end

  -- The frame with focus can be a child laid over the button -- a cooldown,
  -- a quality border, an overlay of some bag addon's -- so each focus frame
  -- is walked up a few parents until something that is an item button
  -- turns up. A forbidden frame (the game's own, closed to addons) is left
  -- alone, and so is everything above it; a parent that cannot be read
  -- ends the walk there.
  local candidates = {}
  for i = 1, #frames do
    local f = frames[i]
    local depth = 0
    while type(f) == "table" and depth < 4 do
      if f.IsForbidden and f:IsForbidden() then break end
      candidates[#candidates + 1] = f
      local ok, parent = false, nil
      if type(f.GetParent) == "function" then ok, parent = pcall(f.GetParent, f) end
      f = ok and parent or nil
      depth = depth + 1
    end
  end

  -- Each asked under pcall (Q.SlotOfButton): a restricted frame that will
  -- not answer is passed over, never an error.
  for i = 1, #candidates do
    local ok, bag, slot = pcall(Q.SlotOfButton, candidates[i], strict)
    if ok and bag ~= nil then return bag, slot end
  end
  return nil
end

-- frame, strict -> the bag and slot the item button `f` says it shows, or
-- nil where it is no item button or says none (Q.BagSlotUnderCursor).
function Q.SlotOfButton(f, strict)
  if type(f) ~= "table" or type(f.IsObjectType) ~= "function" then return nil end
  local isItemButton = f:IsObjectType("ItemButton") or f.icon ~= nil or f.Icon ~= nil
  if not isItemButton then return nil end
  local bag, slot
  if type(f.GetBagID) == "function" then
    local ok, id = pcall(f.GetBagID, f)
    if ok and type(id) == "number" then bag = id end
  end
  if bag == nil and type(f.bagID) == "number" then bag = f.bagID end
  if bag == nil and not strict and type(f.GetParent) == "function" then
    local parent = f:GetParent()
    local ok, id = pcall(function() return parent:GetID() end)
    if ok and type(id) == "number" then bag = id end
  end
  if type(f.slotID) == "number" then slot = f.slotID end
  if slot == nil and type(f.GetID) == "function" then
    local ok, id = pcall(f.GetID, f)
    if ok and type(id) == "number" then slot = id end
  end
  -- Strict also asks the button to be SHOWING that bag slot's item:
  -- its icon is the item's own art. Compared only when both sides are
  -- file ids, so a bag addon that draws its icon some other way is
  -- never refused on a mismatch of formats.
  if strict and type(bag) == "number" and type(slot) == "number" then
    local art = f.icon or f.Icon
    local shown = art and type(art.GetTexture) == "function" and art:GetTexture() or nil
    local info = C_Container and C_Container.GetContainerItemInfo
      and C_Container.GetContainerItemInfo(bag, slot) or nil
    if type(shown) == "number" and info and type(info.iconFileID) == "number"
      and shown ~= info.iconFileID then
      bag = nil
    end
  end
  if type(bag) == "number" and type(slot) == "number" and slot > 0 then
    return bag, slot
  end
  return nil
end

-- UI_ERROR_MESSAGE, while this tab is showing. Every guard the hook applies,
-- plus one the hook does not need: the error has to be answered from a
-- state in which the only thing a right-click on a bag item can be refused
-- FOR is the slot count. Every slot full, no send in flight, no C.O.D.
-- armed, and an unlocked item under the cursor -- that is the state, and
-- the item is queued. The message text is deliberately not matched: its
-- global is not published, and a state test is honest in every locale.
function Q.OnAttachRefused()
  local panel = Q.QueueOpen()
  if not panel then return end
  Q.stats.refused = Q.stats.refused + 1
  local bag, slot = Q.BagSlotUnderCursor()
  if not bag then return end
  local ok, reason = Q.TryEnqueue(panel, bag, slot)
  -- Queued now, or already queued by the click's own hook a moment ago:
  -- either way the refusal on screen describes a click that worked.
  if ok or reason == "dup" then Q.ClearAttachRefusal() end
end
ST.OnAttachRefused = Q.OnAttachRefused

-- Alt+right-click on a bag item: every stack of it, from every bag, into
-- this mail and the queue behind it -- the materials run to a crafter or a
-- bank alt, in one click instead of one per stack.
--
-- Alt, not Shift, because Shift+right-click is taken twice over by the
-- client: it opens the split-stack box on any stack and the socketing window
-- on a socketed item. Alt+right-click does nothing on a bag item in the
-- client's own bags or EllesmereUI's, and Baganator answers it by
-- highlighting the item's other stacks -- which is exactly what is about to
-- be attached. A modified click never reaches ContainerFrameItemButton_OnClick,
-- so it is read here from GLOBAL_MOUSE_DOWN (registered only while this tab
-- is showing) and the item found the way the refusal route finds it: from
-- the button under the cursor, whoever built it.
--
-- Every stack goes through Q.Enqueue, so every rule a single right-click
-- meets holds: nothing unmailable, nothing already attached or queued, and
-- the client's own question for a refundable item on that item's turn.
-- Under a C.O.D. nothing is queued (see above), so the free slots are the
-- whole of what this can do.
function Q.AttachAll(panel, bag, slot)
  local info = Q.ContainerInfo(bag, slot)
  local itemID = info and info.itemID
  if not itemID then return end
  -- The clicked stack first, then the rest in bag order.
  local added = Q.AttachMatching(panel, Q.SameItem, itemID, bag, slot)
  if added == 0 then return end
  Q.stats.all = (Q.stats.all or 0) + 1
  -- Into whatever slots are free now; the rest waits in the queue.
  TopUpFromQueue(panel)
  ns.Print(ns.Plural("MSG_ATTACH_ALL", added, info.hyperlink or ""))
end

-- bag, slot, itemID -> whether that bag slot holds that item: the test of
-- Alt+right-click's sweep.
function Q.SameItem(bag, slot, itemID)
  local other = Q.ContainerInfo(bag, slot)
  return other ~= nil and other.itemID == itemID
end

-- The loop every sweep runs: each bag slot `test(bag, slot, arg)` passes is
-- queued in bag order (bag 0 to Q.LAST_BAG, the reagent bag with them, never
-- the bank), after the slot the player clicked where there is one. Each
-- goes through Q.TryEnqueue, marked as a sweep's (Q.Resume). Under a C.O.D.
-- it stops at the free slots. -> how many were queued. The caller moves
-- them into the slots (TopUpFromQueue) and says what was added.
function Q.AttachMatching(panel, test, arg, firstBag, firstSlot)
  local limit = IsCODArmed(panel) and (K.SEND_SLOT_COUNT - AttachmentCount()) or nil
  local added = 0
  if firstBag and not (limit and added >= limit) and Q.TryEnqueue(panel, firstBag, firstSlot, true) then
    added = 1
  end
  for b = 0, Q.LAST_BAG do
    local ok, count = pcall(C_Container.GetContainerNumSlots, b)
    for s = 1, (ok and tonumber(count)) or 0 do
      if limit and added >= limit then return added end
      if (b ~= firstBag or s ~= firstSlot) and test(b, s, arg) and Q.TryEnqueue(panel, b, s, true) then
        added = added + 1
      end
    end
  end
  return added
end

-- s40 A03. Another addon's stacks for this mail (PostboxAPI.PrepareMail,
-- Core/PublicAPI.lua, which has checked the call and the draft): each stack
-- a table { bag =, slot =, itemID = (optional), count = (optional) }. Only a
-- bag Alt+right-click's sweep reads (0 to Q.LAST_BAG, never the bank), a
-- slot that bag has, and an item still there as described (the same item
-- ID, the same count where one is given): anything else is skipped, never
-- guessed at. Each goes through Q.TryEnqueue as a sweep's would, so every
-- rule a right-click meets holds (nothing unmailable, locked or queued
-- twice, the client's own question for a refundable item on its turn), and
-- into the free slots as Alt+right-click's do (TopUpFromQueue); the rest
-- waits in the queue. -> how many were queued, how many skipped, and how
-- many of the queued are in the slots as this returns (s41 K08: the slots
-- this call filled, never more than it queued; a stack the game asks about
-- is not among them until the player answers).
function ST.HandOffStacks(panel, stacks)
  local added, skipped = 0, 0
  local before = AttachmentCount()
  local slotsOf = C_Container and C_Container.GetContainerNumSlots
  for i = 1, #stacks do
    local s = stacks[i]
    local bag, slot = s.bag, s.slot
    local ok = type(bag) == "number" and type(slot) == "number" and bag == math.floor(bag) and slot == math.floor(slot)
      and bag >= 0 and bag <= Q.LAST_BAG and slot >= 1
    if ok and type(slotsOf) == "function" then
      local fine, count = pcall(slotsOf, bag)
      ok = fine and slot <= (tonumber(count) or 0)
    end
    local info = ok and Q.ContainerInfo(bag, slot) or nil
    if info and s.itemID ~= nil and info.itemID ~= s.itemID then info = nil end
    if info and s.count ~= nil and info.stackCount ~= s.count then info = nil end
    if info and Q.TryEnqueue(panel, bag, slot, true) then
      added = added + 1
    else
      skipped = skipped + 1
    end
  end
  if added == 0 then return 0, skipped, 0 end
  TopUpFromQueue(panel)
  return added, skipped, math.max(0, math.min(added, AttachmentCount() - before))
end

-- What PostboxAPI.PrepareMail reads of the draft before it writes to it:
-- the To box's text, how many items are attached or queued, and whether
-- gold or a C.O.D. price is written in. Reads only.
function ST.HandOffDraft(panel)
  local held = AttachmentCount() + (panel._queue and #panel._queue or 0)
  return FieldText(panel.ToBox), held, (IsCODArmed(panel) or ComposedCopper(panel) > 0) and true or false
end

-------------------------------------------------------------
-- 18b. Attach by kind
--
-- A small key at the end of the Attachments caption, a "+" on a lit plate
-- (Kind.Build), opens a menu of the kinds of things in the bags, as the game
-- itself classes them, under four headings:
--   Materials        one line for each subclass of the game's Trade Goods
--                    class that has something to take
--   Consumables      one line each for its Potion, Elixir, Flask and Food &
--                    Drink subclasses, and one for item enhancements: the
--                    Item Enhancement class on retail (enchant scrolls,
--                    armor kits), the Consumable subclass the classic-rules
--                    client files the same armor kits under ("Permanent")
--   Gems and recipes one line for the Gem class, one for the Recipe class
--                    ("Recipes" on the classic-rules client, which has no
--                    gems)
--   Unbound gear     weapons and armor that bind when equipped and are not
--                    bound yet (and, to one of the player's own characters,
--                    those warbound until equipped), one line for each
--                    quality, in the game's
--                    order and named and colored as the game names and
--                    colors that quality (Kind.Gear)
-- Each line carries the game's icon for its kind (Kind.ICONS), the kind's
-- name as the client writes it and how many stacks. A pick attaches every
-- stack of that kind -- the sweep Alt+right-click runs for one item
-- (Q.AttachMatching) -- and what does not fit in the slots waits in the
-- queue as that sweep's does. A heading is
-- picked the same way and attaches every stack of every kind under it.
--
-- Postbox keeps no list of names: the class and subclass are the item's own
-- (C_Item.GetItemInfoInstant: no server query, so it answers for every
-- item), the name is the one the client gives with them, and the lines are
-- whatever the bags report -- so a client that files every material under
-- one subclass gets one true line, and one whose consumables carry none of
-- those kinds lists none. Each item is of one class and one subclass, so
-- it stands on one line only (Kind.Where). The icons are the one list
-- Postbox writes (Kind.ICONS); a kind it does not name wears its first
-- item's own icon. The numbers written here are the classes
-- and subclasses each heading takes, and the subclass the game calls
-- "Other", which is listed last among the materials; the rest of the
-- materials stand A to Z, the consumables and the gems and recipes in the
-- game's own order, so a line keeps its place as the counts change. A
-- heading with nothing under it is not shown, and one that takes a single
-- kind on this client is drawn once, as the heading with that kind's count
-- (only "Recipes" on the classic-rules client; never on retail, whose
-- headings take two kinds or more whatever the bags hold).
--
-- A stack counts only where a pick would really take it: not locked (at a
-- mailbox that is attached), not queued, not bound in any way, not a quest
-- item. Bound is stricter than the padlock's verdict, which lets an
-- account-bound item through for a mail to an alt: no tooltip is read to
-- find out. One exception, on retail: gear warbound until equipped is
-- listed under its quality while the To box holds one of the player's own
-- characters, as MailRules knows them (Kind.Warbound), and to anyone else
-- is left out as before. Each line's tooltip
-- lists the items it would add, and each heading's the items of every line
-- under it, so what a pick holds is seen before the click.
--
-- Nothing runs until the pointer is on the key. Resting on it or clicking
-- it looks through the bags once: an item ID and its class for every filled
-- slot, the slot's own record only for an item the menu lists; a bag the
-- game has not reported changed since is not read again (Kind.Bag). The click
-- reuses the look the pointer just made while nothing has changed since.
-- The lines, their items and the menu's rows are kept and filled again,
-- never made again. With nothing to take the key is dim and says so; a
-- change to the bags, the slots or the queue forgets that, and the next
-- look decides again.
-------------------------------------------------------------
do
  local function Class(name, fallback)
    local E = type(Enum) == "table" and Enum.ItemClass
    return (type(E) == "table" and tonumber(E[name])) or fallback
  end
  ST.Kind = {
    -- The game's class for materials, and its "Other" subclass.
    CLASS = Class("Tradegoods", 7),
    OTHER = 11,
    -- The key, a "+" on a lit plate (Kind.Build): the plate as tall as the
    -- caption's line and WIDER than that, GAP after the caption's last
    -- letter; the "+" BAR thick, its arms half the plate's height, a touch
    -- held back at rest (REST) and solid pointed at or open (LIT).
    WIDER = 2, GAP = 6, BAR = 2,
    REST = 0.8, LIT = 1,
    -- A line's tooltip lists this many items before "and N more".
    TIP_ITEMS = 12,
    -- Units right of a row a kinds tooltip stands in, below which (and with
    -- more on the left) it stands on the row's left instead (Kind.TipShow).
    TIP_ROOM = 320,
    -- The menu's rows for materials, made for this many lines at least and
    -- this many more each time the bags hold more (Kind.Menu).
    ROWS = 8,
    -- A heading's menu id is its place times this; its lines' follow it.
    STEP = 100,
    spare = {},
    -- What each bag gave the last look (Kind.Bag), by bag; the stack a
    -- count is handed, filled from it (Kind.Look); each stack's place in a
    -- bag's list is WIDTH entries.
    bags = {},
    row = {},
    WIDTH = 10,
  }
  local Kind = ST.Kind
  -- The three headings, in the menu's order: what each takes, its rows in
  -- the menu (`cap`), and what a look found under it -- its lines, and the
  -- heading itself counted as a line is (what a pick of it takes: Kind.Add).
  --   class  every subclass of it, a line each (materials)
  --   subs   class `sub` and these subclasses, a line each in this order
  --   whole  these classes, a line each, in this order
  -- A line's key is its subclass, or its class for a whole class; under
  -- Consumables the two never meet (the class it takes whole, 8, is not one
  -- of the subclasses it takes).
  -- Item enhancements: retail's Item Enhancement class (8); the
  -- classic-rules client has none (its class 8 is an empty "Generic") and
  -- files the same armor kits under Consumable subclass 6, "Permanent",
  -- which retail keeps empty. Each client lists the one it fills.
  Kind.GROUPS = {
    { head = "KIND_HEAD_MATERIALS", class = Kind.CLASS, cap = Kind.ROWS },
    { head = "KIND_HEAD_CONSUMABLES", sub = Class("Consumable", 0),
      subs = { [1] = 1, [2] = 2, [3] = 3, [5] = 4, [6] = 5 },
      whole = { [Class("ItemEnhancement", 8)] = 6 }, cap = 5 },
    -- The classic-rules client has no gems (its class 3 is an empty
    -- "Jewelry"; raw gems are materials there): the heading says "Recipes"
    -- and takes the Recipe class alone.
    { head = ns.IsForever and "KIND_HEAD_RECIPES" or "KIND_HEAD_GEMS",
      whole = ns.IsForever and { [Class("Recipe", 9)] = 2 }
        or { [Class("Gem", 3)] = 1, [Class("Recipe", 9)] = 2 }, cap = 2 },
    --   gear   these classes, a line for each quality (Kind.Gear): the
    --          line's key is the quality, its order the game's
    { head = "KIND_HEAD_GEAR", gear = { [Class("Weapon", 2)] = true, [Class("Armor", 4)] = true }, cap = 3 },
  }
  -- The bind type gear is listed by: binds when equipped (Enum.ItemBind,
  -- the same number on both clients).
  Kind.ON_EQUIP = (type(Enum) == "table" and type(Enum.ItemBind) == "table"
    and tonumber(Enum.ItemBind.OnEquip)) or 2
  -- Warbound until equipped (Enum.ItemBind, since 11.0.0): listed only for
  -- a mail to one of the player's own characters (Kind.Warbound). nil on
  -- the classic-rules client, which has none.
  Kind.WARBAND = (not ns.IsForever) and ((type(Enum) == "table" and type(Enum.ItemBind) == "table"
    and tonumber(Enum.ItemBind.ToBnetAccountUntilEquipped)) or 9) or nil
  -- Materials' subclasses the classic-rules client still files a few items
  -- under while naming them "Trade Goods (OBSOLETE)" (0) and "Explosives
  -- (OBSOLETE)" (2): those items stand on the Other line, named as Other
  -- (Kind.At). Retail keeps its own subclasses as they are.
  Kind.FOLD = ns.IsForever and { [0] = Kind.OTHER, [2] = Kind.OTHER } or nil
  -- The icon before each heading (`head`) and each line (by its key), by its
  -- file name under Interface\Icons (or a file ID), from the game's own
  -- art; every one is in both clients' interface files. A line whose key
  -- has none wears the icon of the first item a look finds on it. Swapping
  -- the set is a change to this table alone.
  Kind.ICONS = {
    { head = "INV_Crate_02",
      [1] = "Trade_Engineering",           -- Parts
      [4] = "INV_Misc_Gem_02",             -- Jewelcrafting (retail)
      [5] = "Trade_Tailoring",             -- Cloth
      [6] = "Trade_LeatherWorking",        -- Leather
      [7] = "Trade_Mining",                -- Metal & Stone
      [8] = "INV_Misc_Food_14",            -- Cooking
      [9] = "Trade_Herbalism",             -- Herb
      [10] = "INV_Elemental_Primal_Fire",  -- Elemental
      [11] = "INV_Misc_Bag_10",            -- Other
      [12] = "Trade_Engraving",            -- Enchanting
      [16] = "INV_Inscription_Tradeskill01", -- Inscription (retail)
    },
    { head = "INV_Potion_54",
      [1] = "Trade_Alchemy",               -- Potions
      [2] = "INV_Potion_32",               -- Elixirs
      [3] = "INV_Potion_62",               -- Flasks
      [5] = "INV_Misc_Food_15",            -- Food & Drink
      [6] = "INV_Misc_ArmorKit_17",        -- Permanent (classic-rules)
      [8] = "INV_Misc_ArmorKit_17",        -- Item Enhancement (retail)
    },
    -- "Recipes" on the classic-rules client wears a scroll of its own,
    -- apart from its Recipe line's.
    { head = ns.IsForever and "INV_Scroll_11" or "INV_Misc_Gem_Variety_01",
      [3] = "INV_Misc_Gem_01",             -- Gem
      [9] = "INV_Scroll_03",               -- Recipe
    },
    -- Unbound gear's lines, one for each quality, wear their first item's
    -- own icon.
    { head = "INV_Sword_04" },
  }
  -- The names made paths once, here, so a look builds no string.
  for g = 1, #Kind.ICONS do
    local icons = Kind.ICONS[g]
    for k, file in pairs(icons) do
      if type(file) == "string" and not file:find("\\", 1, true) then icons[k] = "Interface\\Icons\\" .. file end
    end
  end
  for g = 1, #Kind.GROUPS do
    local group = Kind.GROUPS[g]
    group.g, group.lines, group.by, group.items, group.index = g, {}, {}, {}, {}
    group.icon = Kind.ICONS[g] and Kind.ICONS[g].head or nil
    -- `single`: the heading takes exactly one kind on this client, so it is
    -- drawn once, standing for its line (Kind.Caption). Set here, from what
    -- the client can hold, never from what the bags hold today.
    local kinds = 0
    if not group.class then
      for _ in pairs(group.subs or Kind.spare) do kinds = kinds + 1 end
      for _ in pairs(group.whole or Kind.spare) do kinds = kinds + 1 end
    end
    group.single = kinds == 1
  end
  -- Gear's lines are named and colored by quality, as the game names and
  -- colors them (its ITEM_QUALITYn_DESC words, already in the player's
  -- language, and C_Item.GetItemQualityColor): read once, here, so a look
  -- builds no name. A quality the client names nothing has no line.
  -- `colors` is the game's own color as an escape (the chat line's);
  -- `rgb` the same color, which the menu writes through Theme's guard
  -- (Kind.QualityInk).
  do
    local gear = Kind.GROUPS[4]
    gear.names, gear.colors, gear.rgb, gear.inks = {}, {}, {}, {}
    local color = type(C_Item) == "table" and C_Item.GetItemQualityColor
    for q = 0, 8 do
      local name = _G["ITEM_QUALITY" .. q .. "_DESC"]
      if type(name) == "string" and name ~= "" then gear.names[q] = name end
      if type(color) == "function" then
        local ok, r, g, b = pcall(color, q)
        if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then
          gear.colors[q] = string.format("|cff%02x%02x%02x", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
          gear.rgb[q] = { r, g, b }
        end
      end
    end
  end

  -- A quality's color for the menu's lines, made legible on the menu's
  -- ground ("card") by Theme.InkFor, as any other colored word on Postbox's
  -- own looks is; on a look whose guard leaves colors alone, the game's
  -- own. The escape is kept per quality with the ink it was made from and
  -- made again only when that ink moves (a look, an opacity, a mode), so a
  -- look of the bags builds no string and no table.
  function Kind.QualityInk(group, q)
    local c = group.rgb and group.rgb[q]
    if not c then return nil end
    local r, g, b = Theme.InkFor(c[1], c[2], c[3], "card")
    local e = group.inks[q]
    if e and e[1] == r and e[2] == g and e[3] == b then return e.hex end
    if not e then
      e = {}
      group.inks[q] = e
    end
    e[1], e[2], e[3] = r, g, b
    e.hex = string.format("|cff%02x%02x%02x", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
    return e.hex
  end

  -- Whether this client has what a look needs.
  function Kind.Ready()
    return (type(C_Container) == "table" and type(C_Container.GetContainerItemID) == "function"
      and type(C_Container.GetContainerNumSlots) == "function"
      and type(C_Item) == "table" and type(C_Item.GetItemInfoInstant) == "function") and true or false
  end

  -- While a mail is with the server, or a run of mails is between two of its
  -- sends, the slots and the queue are that send's.
  function Kind.Busy(panel)
    return (pendingSend or panel._run) and true or false
  end

  -- bag, slot -> whether the item there is a quest item, or starts a quest.
  function Kind.IsQuest(bag, slot)
    local api = C_Container.GetContainerItemQuestInfo
    if type(api) ~= "function" then return false end
    local ok, quest, id = pcall(api, bag, slot)
    if not ok then return false end
    if type(quest) == "table" then quest, id = quest.isQuestItem, quest.questID end
    return (quest or (tonumber(id) or 0) > 0) and true or false
  end

  -- bag, slot -> the GUID of the item there, as Q.GuidAt gives it, read
  -- through one location kept and pointed again (a look asks it of every
  -- item the menu lists in the bags).
  function Kind.Guid(bag, slot)
    local location = Kind.Point(bag, slot)
    if not location then return Q.GuidAt(bag, slot) end
    local ok, guid = pcall(C_Item.GetItemGUID, location)
    return (ok and type(guid) == "string") and guid or nil
  end

  -- bag, slot -> the one location, pointed at that slot; nil where this
  -- client's locations cannot be pointed again.
  function Kind.Point(bag, slot)
    local location = Kind.location
    if location == nil then
      -- Made once; false where this client's locations cannot be pointed
      -- again, and every GUID is then read as Q.GuidAt reads it.
      location = false
      if type(ItemLocation) == "table" and type(ItemLocation.CreateFromBagAndSlot) == "function"
         and type(C_Item.GetItemGUID) == "function" then
        local ok, made = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
        if ok and type(made) == "table" and type(made.SetBagAndSlot) == "function" then location = made end
      end
      Kind.location = location
    end
    if not location then return nil end
    if not pcall(location.SetBagAndSlot, location, bag, slot) then
      Kind.location = false
      return nil
    end
    return location
  end

  -- v -> v, or nil where the client answered in a secret (never compared,
  -- never a key).
  function Kind.Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
  end

  -- A yes-or-no the client answered through pcall -> whether it said yes,
  -- or answered in a secret (read as yes: the item is left out).
  function Kind.Yes(ok, v)
    if not ok then return false end
    if issecretvalue and issecretvalue(v) then return true end
    return v and true or false
  end

  -- bag, slot, item ID -> the quality of the gear there and its record,
  -- where it binds when equipped and is not bound yet; else nil. Asked only
  -- of weapons and armor (Kind.Where), cheapest question first: bound
  -- (C_Item.IsBound, through the one location: most gear a player carries
  -- is), then the item's bind type (GetItemInfo's 14th answer: nil while
  -- the client has not loaded the item, which is then left out of this
  -- look, as the menu leaves anything it cannot name), then warbound until
  -- equipped (never "binds when equipped", and mailed only to the player's
  -- own characters, which a sweep cannot know; a sweep takes nothing
  -- account-bound). Only gear that passes all three has its slot's record
  -- read, for its quality: an item's own, which its bonuses can raise above
  -- its ID's.
  -- Warbound until equipped is the one exception, on retail: while the To
  -- box holds one of the player's own characters (Kind.Own), that gear is
  -- listed too, with its quality, and the third answer says it is
  -- (Kind.Warbound). Whether the client calls it bound, and which bind type
  -- the item's ID carries, is asked both ways, so it is found either way.
  -- To anyone else every question and its order are as they were.
  function Kind.Gear(bag, slot, id)
    local location = Kind.Point(bag, slot)
    local api = C_Item.IsBound
    local warbound = false
    -- A question the client cannot answer here leaves the item to the
    -- record's own isBound (Kind.At).
    if location and type(api) == "function" and Kind.Yes(pcall(api, location)) then
      if not Kind.Warbound(location) then return nil end
      warbound = true
    else
      api = C_Item.GetItemInfo or _G.GetItemInfo
      if type(api) ~= "function" then return nil end
      local ok, _, _, _, _, _, _, _, _, _, _, _, _, _, bindType = pcall(api, id)
      bindType = ok and Kind.Plain(bindType) or nil
      if bindType == Kind.ON_EQUIP then
        api = C_Item.IsBoundToAccountUntilEquip
        if location and type(api) == "function" and Kind.Yes(pcall(api, location)) then
          if not Kind.Warbound(location, true) then return nil end
          warbound = true
        end
      elseif bindType == nil or bindType ~= Kind.WARBAND or not Kind.Warbound(location) then
        -- Not loaded yet: the bag is read again at the next look (Kind.Slot).
        if bindType == nil then Kind.late = true end
        return nil
      else
        warbound = true
      end
    end
    local info = Q.ContainerInfo(bag, slot)
    local quality = info and tonumber((Kind.Plain(info.quality)))
    if not quality then Kind.late = true end
    if not (quality and Kind.GROUPS[4].names[quality]) then return nil end
    return quality, info, warbound
  end

  -- Gear the To box decides (bound, or of the warbound bind type), through
  -- the one location -> whether it is warbound until equipped and the mail
  -- goes to one of the player's own characters. The cheap answer first: the
  -- name, kept from the last time it was asked (Kind.Own); the client is
  -- asked about the item only for an own character, and not again where it
  -- already said so (`known`). Retail only: the classic-rules client has no
  -- warbound gear, and is never asked.
  function Kind.Warbound(location, known)
    if Kind.WARBAND == nil then return false end
    local own = Kind.Own(Kind.panel)
    Kind.lookOwn = own
    if not own then return false end
    if known then return true end
    local api = C_Item.IsBoundToAccountUntilEquip
    if not (location and type(api) == "function") then return false end
    local ok, v = pcall(api, location)
    -- A secret answer leaves the item out.
    if not ok or (issecretvalue and issecretvalue(v)) then return false end
    return v and true or false
  end

  -- panel -> whether its To box holds one of the player's own characters,
  -- not the one sending (MailRules' knownOwnCharacter, the fact the
  -- question before a press is skipped by: ST.OwnPress). Asked again only
  -- when the name has changed since it was last asked (and on each visit's
  -- first look: the Send tab's show forgets it, as MailRules forgets its
  -- own lists then), so a look of the bags makes no table.
  function Kind.Own(panel)
    local box = panel and panel.ToBox
    local text = box and box:GetText()
    if type(text) ~= "string" or text == "" then return false end
    if text == Kind.ownTo then return Kind.ownIs end
    local MR = ns.MailRules
    local own = false
    if type(MR) == "table" and type(MR.Inspect) == "function" then
      local out = MR.Inspect(text)
      own = (out and out.knownOwnCharacter and not out.isSelf) and true or false
    end
    Kind.ownTo, Kind.ownIs = text, own
    return own
  end

  -- classID, subID -> the heading an item stands under and its line's key
  -- there (the subclass, or the class for a whole class), or nil.
  function Kind.Where(classID, subID)
    if subID == nil then return nil end
    local G = Kind.GROUPS
    if classID == G[1].class then return 1, (Kind.FOLD and Kind.FOLD[subID]) or subID end
    if classID == G[2].sub and G[2].subs[subID] then return 2, subID end
    if G[2].whole[classID] then return 2, classID end
    if G[3].whole[classID] then return 3, classID end
    -- Gear: its line's key is its quality, read only where the rest holds
    -- (Kind.Gear).
    if G[4].gear[classID] then return 4, false end
    return nil
  end

  -- bag, slot [, want] -> whether the slot holds an item a sweep takes (of
  -- the line or the heading `want`, where one is asked for); then also its
  -- record, its heading's place, its line's key, the kind's name as the
  -- item gives it (the subclass's, or the class's for a whole class), its
  -- class and its own icon. The test a pick's sweep runs
  -- (Q.AttachMatching), and the one a look counts by.
  function Kind.At(bag, slot, want)
    local takes, info, g, k, name, classID, icon, warbound, guid = Kind.Slot(bag, slot, want)
    if not takes or Kind.Held(guid) then return false end
    return true, info, g, k, name, classID, icon, warbound
  end

  -- The stack with that GUID is in the queue, or is the one a waiting pass
  -- has taken out of the queue to attach: the client is asking about it,
  -- and it is in neither the queue nor a slot.
  function Kind.Held(guid)
    local queued = Q.queuedGuids
    if queued and queued[guid] then return true end
    local pending = Q.fillState and Q.fillState.pending
    return (pending and pending.entry.guid == guid) and true or false
  end

  -- Kind.At's test of the slot itself, all but the queue's (Kind.Held):
  -- the same answers, and the stack's GUID last. What a look keeps of a bag
  -- (Kind.Bag). `Kind.late` is set where the client could not answer yet
  -- (an item it has not loaded, a slot with no record or no GUID), so the
  -- bag is read again at the next look rather than kept.
  function Kind.Slot(bag, slot, want)
    local okID, id = pcall(C_Container.GetContainerItemID, bag, slot)
    if not okID or not id then return false end
    local ok, _, typeName, subName, _, icon, classID, subID = pcall(C_Item.GetItemInfoInstant, id)
    if not ok then
      Kind.late = true
      return false
    end
    local g, k = Kind.Where(classID, subID)
    if not g then return false end
    local info, warbound
    if k == false then
      -- Gear: its quality, from its record where it is listed at all.
      if want and want.g ~= g then return false end
      k, info, warbound = Kind.Gear(bag, slot, id)
      if not k then return false end
      subName = Kind.GROUPS[g].names[k]
    elseif g == 1 and k ~= subID then
      -- Folded into another kind (Kind.FOLD): named as the line it joins.
      subName = nil
    end
    if want and (want.g ~= g or (want.key ~= nil and want.key ~= k)) then return false end
    info = info or Q.ContainerInfo(bag, slot)
    if not info then
      Kind.late = true
      return false
    end
    -- Warbound gear, for one of the player's own characters, is bound to
    -- the Warband already: the record may say so (Kind.Gear).
    if info.isLocked or (info.isBound and not warbound) then return false end
    if Kind.IsQuest(bag, slot) then return false end
    local guid = Kind.Guid(bag, slot)
    if not guid then
      Kind.late = true
      return false
    end
    local whole = Kind.GROUPS[g].whole
    if whole and whole[classID] then subName = typeName end
    return true, info, g, k, subName, classID, icon, warbound, guid
  end

  -- A line under the heading `group` for its key `k`, from the spare ones:
  -- its tables are kept. `classID`: the item's class, to name the kind by
  -- where the item gave no name; `icon`: the item's own, worn where
  -- Kind.ICONS names none for the kind.
  function Kind.Line(group, k, name, classID, icon)
    local whole = group.whole and group.whole[classID]
    if type(name) ~= "string" or name == "" then
      -- The item gave no name for its kind: the client's own for it. A
      -- kind with no name at all has no line.
      name = nil
      local ok, known
      if whole then
        local api = C_Item.GetItemClassInfo
        if type(api) == "function" then ok, known = pcall(api, classID) end
      else
        local api = C_Item.GetItemSubClassInfo
        if type(api) == "function" then ok, known = pcall(api, classID, k) end
      end
      if ok and type(known) == "string" and known ~= "" then name = known end
      if not name then return nil end
    end
    local spare = Kind.spare
    local line = spare[#spare]
    if line then
      spare[#spare] = nil
    else
      line = { items = {}, index = {} }
    end
    line.g, line.key, line.name, line.text, line.off = group.g, k, name, nil, false
    line.order = (not whole and group.subs and group.subs[k]) or whole or 0
    -- Gear: one line for each quality, in the game's order, its name in the
    -- quality's color; an item is told apart by its link (Kind.Add), so two
    -- of one sword at two item levels are two items.
    line.gear, line.hex = group.gear and true or nil, group.colors and group.colors[k] or nil
    if line.gear then line.order = k end
    local icons = Kind.ICONS[group.g]
    line.icon = (icons and icons[k]) or icon
    Kind.Clear(line)
    group.lines[#group.lines + 1] = line
    group.by[k] = line
    return line
  end

  -- The line (or heading) counts nothing: its item records stay, for the
  -- next count.
  function Kind.Clear(line)
    line.stacks, line.n, line.cut, line.wb = 0, 0, false, 0
    for id in pairs(line.index) do line.index[id] = nil end
  end

  -- One more stack on the line (or heading): the item it is a stack of, its
  -- stacks and how many of it they hold.
  function Kind.Add(line, info)
    line.stacks = line.stacks + 1
    local id = (line.gear and info.hyperlink) or info.itemID or info.hyperlink or "?"
    local item = line.index[id]
    if not item then
      local n = line.n + 1
      line.n = n
      item = line.items[n]
      if not item then
        item = {}
        line.items[n] = item
      end
      item.link, item.stacks, item.count = info.hyperlink, 0, 0
      line.index[id] = item
    end
    item.stacks = item.stacks + 1
    item.count = item.count + (tonumber(info.stackCount) or 1)
  end

  -- Materials: "Other" last, the rest by the client's names.
  function Kind.Before(a, b)
    local oa, ob = a.key == Kind.OTHER, b.key == Kind.OTHER
    if oa ~= ob then return ob end
    if a.name ~= b.name then return a.name < b.name end
    return a.key < b.key
  end

  -- The other headings: the game's own order.
  function Kind.InOrder(a, b)
    return a.order < b.order
  end

  -- The free slots a sweep stops at under a C.O.D.; nil without one.
  function Kind.Limit(panel)
    return IsCODArmed(panel) and max(0, K.SEND_SLOT_COUNT - AttachmentCount()) or nil
  end

  -- One stack found by a look on the line (or heading) `line`: under a
  -- C.O.D. a pick stops at the free slots, and the line counts what it would
  -- take, in the bag order the sweep takes it. `warbound`: warbound gear,
  -- counted apart too (`wb`), for the tooltip's words (Kind.RowTip).
  function Kind.Count(line, info, limit, warbound)
    if limit and line.stacks >= limit then
      line.cut = true
    else
      Kind.Add(line, info)
      if warbound then line.wb = line.wb + 1 end
    end
  end

  -- bag -> its stacks a look counts, as Kind.Slot answers for each, WIDTH
  -- entries apiece in slot order (heading, line key, name, class, icon,
  -- warbound, GUID, link, item ID, stack count; `n` stacks), in one table
  -- kept for the bag and filled again in place. Read from the client again
  -- only where what it holds can have moved since the last read: the game
  -- said the bag changed (Kind.Forget), its size moved, the client could
  -- not answer for a slot yet (Kind.late), or it holds gear the To box
  -- decides and the To box now says otherwise (`own`, what Kind.Warbound
  -- asked of it); else the client is asked its size and nothing per slot.
  function Kind.Bag(panel, bag)
    local c = Kind.bags[bag]
    if not c then
      c = { n = 0 }
      Kind.bags[bag] = c
    end
    local ok, size = pcall(C_Container.GetContainerNumSlots, bag)
    size = (ok and tonumber(size)) or 0
    if c.kept and c.size == size and (c.own == nil or c.own == Kind.Own(panel)) then return c end
    local W, n = Kind.WIDTH, 0
    Kind.late, Kind.lookOwn = false, nil
    for slot = 1, size do
      local takes, info, g, k, name, classID, icon, warbound, guid = Kind.Slot(bag, slot)
      if takes then
        local at = n * W
        n = n + 1
        c[at + 1], c[at + 2], c[at + 3], c[at + 4], c[at + 5] = g, k, name, classID, icon
        c[at + 6], c[at + 7], c[at + 8], c[at + 9], c[at + 10] = warbound, guid, info.hyperlink, info.itemID, info.stackCount
      end
    end
    -- What a larger read left past the end lets go of its strings.
    for i = n * W + 1, c.n * W do c[i] = nil end
    c.n, c.size, c.own, c.kept = n, size, Kind.lookOwn, not Kind.late
    return c
  end

  -- The game's word that a bag changed (BAG_UPDATE names the bag;
  -- ITEM_LOCK_CHANGED the bag and slot locked or unlocked): its stacks are
  -- read again at the next look. nil: every bag (news that names no bag, a
  -- loading screen, the tab shown after it heard nothing while hidden, a
  -- pick's own sweep).
  function Kind.Forget(bag)
    local bags = Kind.bags
    if bag == nil then
      for _, c in pairs(bags) do c.kept = false end
      return
    end
    local c = bags[bag]
    if c then c.kept = false end
  end

  -- One look through the bags: the lines, each with what a pick of it would
  -- add, and each heading with what a pick of it would add. -> how many
  -- lines. `keep`: the lines stand as they are (the menu is open on them)
  -- and are counted again in place; one with nothing left to take keeps its
  -- words and is set aside (`off`), and a heading with nothing left under it
  -- too.
  function Kind.Look(panel, keep)
    local G = Kind.GROUPS
    for g = 1, #G do
      local group = G[g]
      local lines = group.lines
      Kind.Clear(group)
      if keep then
        for i = 1, #lines do Kind.Clear(lines[i]) end
      else
        local spare = Kind.spare
        for i = #lines, 1, -1 do
          spare[#spare + 1] = lines[i]
          lines[i] = nil
        end
        for k in pairs(group.by) do group.by[k] = nil end
      end
    end
    local limit = Kind.Limit(panel)
    Kind.limit, Kind.fresh = limit, not keep
    -- Whose the To box is, asked only if the look meets gear it decides
    -- (Kind.Warbound): what it answered stays with the look (Kind.Fresh).
    Kind.panel, Kind.lookOwn = panel, nil
    if Kind.Ready() and not Kind.Busy(panel) and limit ~= 0 then
      -- Each bag's stacks as Kind.At finds them, kept from the last look
      -- for a bag the game has not reported changed (Kind.Bag), in bag and
      -- slot order; the queue's are left out here (Kind.Held), as At does.
      local own
      local row, W = Kind.row, Kind.WIDTH
      for bag = 0, Q.LAST_BAG do
        local c = Kind.Bag(panel, bag)
        if c.own ~= nil then own = c.own end
        for at = 0, (c.n - 1) * W, W do
          if not Kind.Held(c[at + 7]) then
            local g, k, warbound = c[at + 1], c[at + 2], c[at + 6]
            local group = G[g]
            local line = group.by[k]
            if not line and not keep then line = Kind.Line(group, k, c[at + 3], c[at + 4], c[at + 5]) end
            if line then
              row.hyperlink, row.itemID, row.stackCount = c[at + 8], c[at + 9], c[at + 10]
              Kind.Count(line, row, limit, warbound)
              Kind.Count(group, row, limit, warbound)
            end
          end
        end
      end
      Kind.lookOwn = own
    end
    local n = 0
    for g = 1, #G do
      local group = G[g]
      local lines = group.lines
      -- Gear does not stack: its lines count items.
      local unit = group.gear and "COUNT_ITEMS" or "COUNT_STACKS"
      for i = 1, #lines do
        local line = lines[i]
        line.off = line.stacks == 0
        if not line.off then
          -- A quality's name in its color, legible on the menu (Kind.QualityInk).
          local ink = line.gear and Kind.QualityInk(group, line.key) or line.hex
          line.text = (ink and (ink .. line.name .. "|r") or line.name)
            .. Theme.Colorize("textSecondary", " \194\183 " .. ns.Plural(unit, line.stacks))
        end
      end
      group.off = group.stacks == 0
      -- A heading of one kind stands for its line (Kind.Caption): its words
      -- carry the count a line's do.
      if group.single and not group.off then
        group.text = L[group.head] .. Theme.Colorize("textSecondary", " \194\183 " .. ns.Plural("COUNT_STACKS", group.stacks))
      end
      if not keep then table.sort(lines, g == 1 and Kind.Before or Kind.InOrder) end
      n = n + #lines
    end
    return n
  end

  -- A menu id -> the heading it is in, and the line there (nil for the
  -- heading itself).
  function Kind.Of(id)
    local g = floor(id / Kind.STEP)
    local group = Kind.GROUPS[g]
    if not group then return nil end
    local i = id - g * Kind.STEP
    if i == 0 then return group, nil end
    return group, group.lines[i] or false
  end

  -- The menu's hooks (Dropdown.Menu): a row is a place, the line standing
  -- there now is what it shows; a heading shows while it has lines. A
  -- heading that takes one kind on this client (`single`) is drawn once:
  -- the heading alone, with its line's count, and the line put away -- a
  -- pick of either takes the same stacks, so the menu offers it once.
  function Kind.Caption(item)
    local group, line = Kind.Of(item.id)
    if not group then return nil end
    if line == nil then
      if #group.lines == 0 then return nil end
      return group.single and group.text or L[group.head]
    end
    if group.single then return nil end
    return line and line.text or nil
  end

  -- The icon its row wears (Dropdown.Menu's opts.icon): a heading's, or the
  -- line's standing there now.
  function Kind.Icon(item)
    local group, line = Kind.Of(item.id)
    if not group then return nil end
    if line == nil then return group.icon end
    return line and line.icon or nil
  end

  function Kind.Off(id)
    local group, line = Kind.Of(id)
    if not group then return true end
    if line == nil then return group.off end
    return not line or line.off
  end

  -- A line's tooltip: every item a pick would add, how many of it and in how
  -- many stacks, in the order they would be attached. A heading's: the same
  -- for every line under it, together. Stands beside the row (Kind.TipShow;
  -- `left` as there).
  function Kind.RowTip(row, item, left)
    local group, line = Kind.Of(item.id)
    if line == nil then line = group end
    if not line or line.stacks == 0 then return end
    local muted = Theme.TIP_MUTED
    Theme.TipBegin(row, "ANCHOR_NONE")
    Theme.TipTitle(line == group and L[group.head] or line.name)
    -- Gear: what it is, in the game's own words for its binding (each
    -- binding the line holds: binds when equipped, warbound until equipped);
    -- then each item, alone (no stacks to count).
    local gear = group.gear and true or false
    local wb = gear and line.wb or 0
    if gear and line.stacks > wb then Theme.TipLine(Theme.TipTone("muted", L("KIND_GEAR_TIP", _G.ITEM_BIND_ON_EQUIP or "Binds when equipped"))) end
    if wb > 0 then
      Theme.TipLine(Theme.TipTone("muted", _G.ITEM_ACCOUNTBOUND_UNTIL_EQUIP or _G.ITEM_BIND_TO_ACCOUNT_UNTIL_EQUIP or "Warbound until equipped"))
    end
    local shown = min(line.n, Kind.TIP_ITEMS)
    for i = 1, shown do
      local it = line.items[i]
      local left = it.link or "?"
      if it.count > 1 then left = left .. " x" .. it.count end
      if gear then
        GameTooltip:AddLine(left, 1, 1, 1)
      else
        GameTooltip:AddDoubleLine(left, ns.Plural("COUNT_STACKS", it.stacks), 1, 1, 1, muted, muted, muted)
      end
    end
    if line.n > shown then
      GameTooltip:AddLine(L("MEMORY_WAITING_MORE", line.n - shown), muted, muted, muted)
    end
    -- Warbound gear goes only to the player's own characters: listed for
    -- the one in the To box (Kind.Warbound).
    if wb > 0 then Theme.TipLine(Theme.TipTone("muted", L["KIND_WARBOUND_TIP"])) end
    -- More than the free slots: why the count stops there.
    if line.cut then Theme.TipLine(Theme.TipTone("muted", L["ERR_COD_QUEUE"])) end
    Kind.TipShow(row, left)
  end

  -- owner[, left] -> a kinds tooltip (a menu's row, a square or +N beside
  -- the window) shown with its top level with the owner's top: its top left
  -- on the owner's top right; mirrored, its top right on the owner's top
  -- left, where `left` is true (the line of squares stands on the window's
  -- left, KL.frame.side) or the screen has less than TIP_ROOM right of the
  -- owner and more on its left. Told from Postbox's own frames and the
  -- screen, never from the game's tooltip, which keeps itself on screen.
  -- Placed by hand on an ANCHOR_NONE owner, as Theme.TipRowShow; the next
  -- SetOwner elsewhere anchors it again.
  function Kind.TipShow(owner, left)
    local tip = GameTooltip
    if not left then
      local l, r, edge = owner:GetLeft(), owner:GetRight(), UIParent:GetRight()
      if type(l) == "number" and type(r) == "number" and type(edge) == "number"
        and not (issecretvalue and (issecretvalue(l) or issecretvalue(r) or issecretvalue(edge))) then
        local k = (owner:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
        local room = edge - r * k
        left = room < Kind.TIP_ROOM and l * k > room
      end
    end
    tip:ClearAllPoints()
    if left then
      tip:SetPoint("TOPRIGHT", owner, "TOPLEFT", 0, 0)
    else
      tip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 0, 0)
    end
    tip:Show()
  end

  function Kind.RowLeave()
    GameTooltip:Hide()
  end

  -- A line picked: every stack of its kind; a heading: every stack of every
  -- kind under it; through the sweep's loop and the queue's own rules, into
  -- the free slots and the queue behind them. The lines are then counted
  -- again where they stand.
  function Kind.Pick(id)
    local key = Kind.key
    local panel = key and key.panel
    local group, line = Kind.Of(id)
    if line == nil then line = group end
    if not (panel and line) or line.stacks == 0 or Kind.Busy(panel) then return end
    GameTooltip:Hide()
    -- The sweep asks whose the To box is as it stands now (Kind.Own).
    Kind.panel = panel
    local added = Q.AttachMatching(panel, Kind.At, line)
    if added > 0 then
      Q.stats.kind = (Q.stats.kind or 0) + 1
      TopUpFromQueue(panel)
      -- Gear in items, in its line's color; the rest in stacks.
      local name = line == group and L[group.head] or line.name
      if line.hex then name = line.hex .. name .. "|r" end
      ns.Print(ns.Plural(group.gear and "MSG_ATTACH_GEAR" or "MSG_ATTACH_KIND", added, name))
    end
    -- Counted from the bags as the sweep left them, before the game's news
    -- of what it locked has come.
    Kind.Forget()
    Kind.Look(panel, true)
    if Kind.menu then Kind.menu:Repaint() end
  end

  function Kind.MenuMoved()
    if Kind.key then Kind.Ink(Kind.key) end
  end

  -- The menu: each heading, then a row for each of its lines. Its rows are
  -- places the lines are written into at each open, so one menu serves
  -- every look; it is made again, larger, only when the bags hold more
  -- materials than it has rows for (eight more each time: twice at most,
  -- for all the kinds the game has).
  function Kind.Menu(key)
    local menu = Kind.menu
    local G = Kind.GROUPS
    local grow = false
    for g = 1, #G do
      local group = G[g]
      if #group.lines > group.cap then
        group.cap = #group.lines + (g == 1 and Kind.ROWS or 0)
        grow = true
      end
    end
    if menu and not grow then return menu end
    local D = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
    if not (D and type(D.Menu) == "function") then return nil end
    if menu then menu:Close() end
    local items = {}
    for g = 1, #G do
      local base = g * Kind.STEP
      items[#items + 1] = { id = base, name = "", heading = true, pick = true }
      for i = 1, G[g].cap do items[#items + 1] = { id = base + i, name = "" } end
    end
    Kind.items = items
    Kind.opts = Kind.opts or {
      keepOpen = true,
      caption = Kind.Caption,
      icon = Kind.Icon,
      disabled = Kind.Off,
      onPick = Kind.Pick,
      onEnter = Kind.RowTip,
      onLeave = Kind.RowLeave,
      onOpen = Kind.MenuMoved,
      onClose = Kind.MenuMoved,
    }
    Kind.menu = D.Menu(key, items, Kind.opts)
    return Kind.menu
  end

  function Kind.Open()
    return Kind.menu ~= nil and Kind.menu:IsShown()
  end

  -- The key's state, on the house's own plate states, so every look draws
  -- it as it draws its segments: lit (selected) while there is something to
  -- take, the "+" a touch held back at rest and solid pointed at or open,
  -- with the plate's own lift under the pointer, held while the menu is
  -- open (the client's highlight, where a look has one); with nothing to
  -- take, the plate unlit and the "+" in the look's disabled ink, as an
  -- empty tile's caption (Theme.EmptyTile). The "+" takes its colour from
  -- the plate's paint (Kind.Mirror).
  function Kind.Ink(key)
    local lit = not key.none
    local open = Kind.Open()
    key._empty = not lit
    if lit and open then key:LockHighlight() else key:UnlockHighlight() end
    Theme.SetPlateHover(key, key.hover and true or false)
    Theme.SetPlateSelected(key, lit)
    local a = (lit and not (key.hover or open)) and Kind.REST or Kind.LIT
    local plus = key.Plus
    plus[1]:SetAlpha(a)
    plus[2]:SetAlpha(a)
  end

  -- The plate's caption is empty; every paint of it, in every look and on
  -- every path (Theme's PaintPlate, an accent or palette repaint, the
  -- Blizzard look's own paint), ends in its SetTextColor, which is this on
  -- the key's caption: the client's own, then the "+" painted with it, so
  -- it follows the plate wherever it is repainted from, with nothing else
  -- listening. On a lit plate Postbox paints, the "+" is the accent as a
  -- solid mark wears it (the mark tone, Theme.SetColor's rule for the
  -- accent on a texture): the caption's gold, as the mockup draws it, and
  -- the underline's. Unlit, and wherever a skin owns the plate's look (the
  -- Blizzard look: the game's white on its selected art, its gray on an
  -- empty one), the "+" is the plate's caption in that look and state.
  function Kind.Mirror(fs, r, g, b, a)
    Kind.TextColor(fs, r, g, b, a)
    local plus = fs.__pbPlus
    if not plus then return end
    local key = plus.key
    if key and key.isSelected and not key.__setSelectedOverride then
      r, g, b = Theme.GetAccentTone("mark")
      a = 1
    end
    plus[1]:SetVertexColor(r, g, b, a or 1)
    plus[2]:SetVertexColor(r, g, b, a or 1)
  end

  -- The plate and its "+" sized for the caption's line, `h` tall: the
  -- plate h + WIDER wide; the "+" with arms half of h (an even number of
  -- units, so its bars stand on whole units: 6 on the 12 a caption has at
  -- 100%, 8 on 16), centred across, and down the plate where a lit plate's
  -- underline leaves it a clear unit above it (the line is two units, a
  -- unit up: Theme.CreatePlate), else centred (the Blizzard look's plate,
  -- which has none). Only when the height or the look moved.
  function Kind.Fit(key, h)
    local blizz = key.__pbBlizzSeg and true or false
    if key.fitH == h and key.fitB == blizz then return end
    key.fitH, key.fitB = h, blizz
    local p = max(Kind.BAR + 2, floor(h / 4 + 0.5) * 2)
    local t = Kind.BAR
    -- As wide as the "+" needs to stand in its middle on whole units (a
    -- caption's line can be an odd number of units at another Text size).
    local w = h + Kind.WIDER
    if (w - p) % 2 == 1 then w = w + 1 end
    key.w = w
    key:SetSize(w, h)
    local x, y = floor((w - p) / 2), floor((h - p) / 2)
    if not blizz then y = max(1, min(y, h - 4 - p)) end
    local plus = key.Plus
    plus[1]:ClearAllPoints()
    plus[1]:SetPoint("TOPLEFT", key, "TOPLEFT", x, -(y + (p - t) / 2))
    plus[1]:SetSize(p, t)
    plus[2]:ClearAllPoints()
    plus[2]:SetPoint("TOPLEFT", key, "TOPLEFT", x + (p - t) / 2, -y)
    plus[2]:SetSize(t, p)
  end

  function Kind.Tip(key)
    Theme.TipBegin(key, "ANCHOR_RIGHT")
    Theme.TipTitle(L["KIND_TITLE"])
    if key.none then
      -- Nothing fits under a C.O.D. with every slot taken; else the bags
      -- hold nothing a pick would take.
      Theme.TipLine(Theme.TipTone("muted", L[Kind.limit == 0 and "ERR_COD_QUEUE" or "KIND_TIP_NONE"]))
    else
      Theme.TipLine(L["KIND_TIP"])
    end
    GameTooltip:Show()
  end

  -- The look the pointer or the click asks for: the one just made while
  -- nothing has moved since, else a new one. -> how many lines.
  -- A look that met gear the To box decides is old too once the name there
  -- turns from one of the player's own characters to anyone else, or back
  -- (Kind.Own: asked again only for a name not asked before).
  function Kind.Fresh(panel)
    if Kind.fresh and Kind.limit == Kind.Limit(panel)
       and (Kind.lookOwn == nil or Kind.lookOwn == Kind.Own(panel)) then return Kind.count end
    Kind.count = Kind.Look(panel)
    return Kind.count
  end

  function Kind.Enter(key)
    key.hover = true
    local panel = key.panel
    Kind.Place(panel)
    if Kind.Open() then
      Kind.Ink(key)
      return
    end
    key.none = Kind.Fresh(panel) == 0 and not Kind.Busy(panel)
    Kind.Ink(key)
    Kind.Tip(key)
  end

  function Kind.Leave(key)
    key.hover = nil
    Kind.Ink(key)
    GameTooltip:Hide()
  end

  function Kind.Click(key)
    local panel = key.panel
    GameTooltip:Hide()
    if Kind.Open() then
      Kind.menu:Close()
      return
    end
    if Kind.Busy(panel) then return end
    local n = Kind.Fresh(panel)
    key.none = n == 0
    if n == 0 then
      Kind.Ink(key)
      Kind.Tip(key)
      return
    end
    local menu = Kind.Menu(key, n)
    if menu then menu:Toggle() end
    Kind.Ink(key)
  end

  -- The bags, the slots or the queue moved: the last look is old, and a key
  -- it left dim is live again until the next one. One comparison at rest;
  -- an open menu keeps its lines until it closes.
  function Kind.Stale(panel)
    Kind.fresh = false
    local key = panel and panel.KindKey
    if key and key.none then
      key.none = false
      Kind.Ink(key)
    end
    -- The side rack, while it shows (Core/KindLine.lua): one look on the
    -- next frame, however many changes this frame brings.
    local line = ns.KindLine
    if line and line.active then line.Stale() end
  end

  -- The key at the caption's end. The caption's box is made as wide as its
  -- words and the key together, so the key stands on whatever the caption
  -- stands on (the plate a nearly clear window lays under its text,
  -- Theme.OnWindow) and moves as the count widens it. A caption too long
  -- to leave the key room over the six slots is the one that changes: it
  -- is cut to the room left, and the key stands after it. Nothing is set
  -- while the caption's width has not moved.
  function Kind.Place(panel)
    local key, label = panel.KindKey, panel.AttachLabel
    if not (key and label) then return end
    -- Attach shortcuts Off, or the side rack in its place (Options > Send
    -- tab, Core/KindLine.lua): no key, and the caption as wide as its
    -- words, as it was before the key.
    local line = ns.KindLine
    if line and line.GetMode() ~= "menu" then
      if key.off then return end
      key.off, key.at = true, nil
      key:Hide()
      label:SetWidth(0)
      return
    end
    if key.off then
      key.off = nil
      key:Show()
    end
    -- The key as tall as the caption's line (the height the caption's box
    -- was given, LabelHeight), so it is exactly as far from the slots under
    -- it and the message box over it as the caption is.
    local h = floor((tonumber((label:GetHeight())) or 0) + 0.5)
    if h < 8 then h = LabelHeight() end
    Kind.Fit(key, h)
    local kw = key.w
    local w
    if label.GetUnboundedStringWidth then w = label:GetUnboundedStringWidth() else w = label:GetStringWidth() end
    w = ceil(tonumber(w) or 0)
    local room = K.SEND_SLOTS_PER_ROW * K.SLOT_STEP_X - M.gap - Kind.GAP - kw
    local cut = w > room
    if cut then w = max(0, room) end
    if key.at == w and key.cut == cut and key.atW == kw then return end
    key.at, key.cut, key.atW = w, cut, kw
    label:SetWidth(cut and w or (w + Kind.GAP + kw))
    key:ClearAllPoints()
    key:SetPoint("LEFT", label, "LEFT", w + Kind.GAP, 0)
  end

  -- Built with the attachment area, where this client can tell a material
  -- (Kind.Ready); else the caption is left exactly as it was.
  --
  -- The key is the house's segment plate (Theme.CreatePlate, as the Send
  -- tab's Manage Recipients key and the Mail tab's keys are), lit, with a
  -- "+" on it drawn as two bars of Postbox's own white tile: no new art.
  -- A plate carries no skin tag, so every look dresses it as it dresses
  -- its segments: Postbox paints it under the Postbox style, EllesmereUI and
  -- ElvUI (their accent through Theme), Theme.RepaintPlates sweeps it with
  -- the window, and the Blizzard look lays the game's own small button on
  -- it (its selected art lit, its normal art unlit; Skin_Blizzard's
  -- Parts.Seg). The "+" is painted with the plate in each of them
  -- (Kind.Mirror). Its scripts are its own, and paint the plate's hover
  -- themselves (Kind.Ink).
  function Kind.Build(panel, area, label)
    if not (Kind.Ready() and Theme.CreatePlate) then return end
    local key = Theme.CreatePlate(area, "segment")
    key:SetText("")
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
    if fs then
      Kind.TextColor = Kind.TextColor or fs.SetTextColor
      fs.__pbPlus = plus
      fs.SetTextColor = Kind.Mirror
      -- In the ink the plate's caption wears now.
      local r, g, b, a = fs:GetTextColor()
      Kind.Mirror(fs, r or 1, g or 1, b or 1, a)
    end
    local under = panel.AttachHit or area
    key:SetFrameLevel((under:GetFrameLevel() or 0) + 1)
    key.panel = panel
    key:SetScript("OnClick", Kind.Click)
    key:SetScript("OnEnter", Kind.Enter)
    key:SetScript("OnLeave", Kind.Leave)
    -- Its words from the left of a box now wider than they are, on the one
    -- line they have always had (a box too narrow for them cuts them; it
    -- never breaks them).
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    panel.KindKey = key
    Kind.key = key
    Kind.Place(panel)
    Kind.Ink(key)
  end
end

-- A press anywhere but on the open contact picker, or on a key of the bar
-- that opens it (the tiles and the star, whose own click toggles it or
-- switches it to another list), closes it -- as the house's other popups
-- close, with no catcher frame over anything.
function ST.PickerPressOutside()
  local panel = ActivePanel()
  local picker = panel and panel.ContactPicker
  if not (picker and picker:IsShown()) or picker:IsMouseOver() then return end
  local keys = panel.ContactButtons
  for i = 1, (keys and #keys or 0) do
    if keys[i]:IsVisible() and keys[i]:IsMouseOver() then return end
  end
  local star = panel.FavoriteButton
  if star and star:IsVisible() and star:IsMouseOver() then return end
  picker:Hide()
end

function ST.OnGlobalMouseDown(button)
  ST.PickerPressOutside()
  if button ~= "RightButton" or not IsAltKeyDown() then return end
  if not ST.SendTabActive() or pendingSend then return end
  local panel = ActivePanel()
  if not panel or not panel:IsShown() then return end
  local bag, slot = Q.BagSlotUnderCursor(true)
  -- The player's own bags only: a bank or a guild bank button under the
  -- cursor is not something a mail can take from.
  if not bag or bag < 0 or bag > Q.LAST_BAG then return end
  Q.AttachAll(panel, bag, slot)
end
end

-------------------------------------------------------------
-- 19. Draft reset
--
-- Called by the shell when the mailbox opens and again when it closes.
-------------------------------------------------------------

-- An unsent draft survives walking away from the mailbox.
--
-- The three text fields are kept aside on close and put back on the next
-- open, for the session only: a mis-click on the close button, a mob, a
-- guildmate's summon -- none of them should cost a half-written mail. Only
-- text: the server drops attachments and money the moment the mailbox
-- closes, and pretending otherwise would put back a draft that no longer
-- says what it did. Never across a successful send (the fields are already
-- empty by then) and never across a reload.
local function StashDraft(panel)
  local to, subject, body = FieldText(panel.ToBox), FieldText(panel.SubjectBox), FieldText(panel.BodyBox)
  if to == "" and subject == "" and body == "" then
    panel._draftStash = nil
    return
  end
  -- `sent`: the form is still as this visit's last send left it, with
  -- nothing of the player's in it since (19a, Pin.AsSent). Its name and
  -- subject are what the pins take the place of at the next visit; any
  -- other draft is the player's own and comes back whole.
  panel._draftStash = { to = to, subject = subject, body = body,
    sent = ST.Pin.AsSent(panel, to, subject, body) }
end

local function RestoreDraft(panel)
  local stash = panel._draftStash
  panel._draftStash = nil
  if not stash then return end
  -- The name and subject are put back, with one exception: what the last
  -- send left in a box of a form not touched since (`sent`, StashDraft)
  -- stands aside where this character's visit starts that box with a pin
  -- (19a; ST.Reset fills the pinned words next). A draft the player wrote
  -- keeps the name and subject they gave it, pin or no pin; the message
  -- below comes back as ever.
  local Pin = ST.Pin
  local sent = stash.sent
  if stash.to ~= "" and not (sent and Pin.Starts(Pin.TO)) then ST.SetRecipient(panel, stash.to) end
  if not (sent and Pin.Starts(Pin.SUBJECT)) then panel.SubjectBox:SetText(stash.subject) end
  panel.SubjectBox:SetCursorPosition(0)
  panel.BodyBox:SetText(stash.body)
  panel.BodyBox:SetCursorPosition(0)
end

-- `reason` is "open" or "close" (see Core/MailboxUI.lua's ResetDraft); a
-- caller that says neither gets a plain reset with nothing kept.
function ST.Reset(panel, reason)
  if not panel then return end

  -- Never leave the Send button stuck disabled across a mailbox cycle. The
  -- draft itself is not touched here; ClearDraftFields below does that.
  AbandonPendingSend(panel)
  ClearSendMailMoneyState()
  -- What the last press sent was this visit's news (8d).
  ST.sent.line, ST.sent.press = nil, nil
  if reason == "close" then StashDraft(panel) end
  -- What a send left in the form was that visit's (19a, Pin.NoteSent).
  panel._sentTo, panel._sentSubject, panel._sentBare = nil, nil, nil
  ClearDraftFields(panel)
  if reason == "open" then
    RestoreDraft(panel)
    -- A pinned character's visit starts with its pins (19a) wherever the
    -- draft put back left a box empty (RestoreDraft).
    ST.Pin.Fill(panel)
    -- A new visit: the tab's first appearance in it refreshes the contact
    -- sources once more (the panel's OnShow, CS.RefreshForVisit).
    panel._contactsAsked = nil
  end
  -- The attachment queue does not survive the mailbox: its items are still in
  -- the bags, and a queue that reappeared at the next mailbox would be a
  -- surprise waiting to attach itself.
  panel._queue = nil
  -- Nor does a run of mails the queue was feeding: at the next visit the
  -- slots are the queue's to fill again (TopUpFromQueue). Its line went
  -- with the window's status; ended here too, should it still run.
  panel._run = nil
  ST.LineEnd()
  -- And the rows it held (ST.HoldEnd): the refresh below draws them.
  ST.HoldEnd(panel, true)
  if ST.AbandonQueuePass then ST.AbandonQueuePass() end
  if RefreshQueueLabel then RefreshQueueLabel(panel) end

  if panel.SuggestFrame then panel.SuggestFrame:Hide() end
  if panel.ContactPicker then panel.ContactPicker:Hide() end

  -- A blank draft has nothing that does not fit, so a session cannot inherit
  -- the previous one's accepted overflow. (The extension itself is given back by
  -- the shell, which is the one place that owns the window's height.)
  panel._elasticSlack = 0

  -- Synchronous, not coalesced: a reset is what the first paint of the tab is
  -- built on.
  ST.RefreshAttachmentSlots(panel)
  ST.UpdateSendCost(panel)
  ST.UpdateSendGuidance(panel)
end

-------------------------------------------------------------
-- 19a. The pins
--
-- What the Recipient and Subject boxes hold on this character. A pinned
-- box keeps its words: every mailbox visit opens with them and every send
-- leaves them in the box for the next mail, until the pin is clicked again.
-- A box with no pin starts empty and is cleared after each send, as the
-- rest of the form is. Each box has its own pin; each character its own
-- pins.
-- A mailbox visit opens with the pinned words wherever the box would be
-- empty, or would hold only what the last send left in it while the form
-- is still as that send left it (Pin.AsSent). An unsent draft is the
-- player's own: a form touched since the last send (a name, subject,
-- message or gold typed, C.O.D. ticked, an item attached) comes back whole
-- at the next visit, as it was, and no pin replaces any of it.
-- The name goes in the way a picked name does (ST.SetRecipient: no
-- type-ahead list, no focus), the subject as it was pinned; the message is
-- never a pin's, and a pin never sends or attaches. The name is the
-- player's own word: it fills whether or not it is hidden or deleted as a
-- recipient, and pinning it adds it to no list.
--
-- Saved per character at the root, PostboxDB.recipientPin[realm][name] and
-- PostboxDB.subjectPin[realm][name] (the realm and name as Mail Memory keys
-- a character: Helpers.PlayerRealm and PlayerName, Forever's ruleset and
-- full name): the name as "Name-Realm" (Recipients.Qualify; Forever's full
-- name), the subject as it stood in the box. Reset everything clears both;
-- Reset settings keeps them, as it keeps the recipients.
--
-- The key: a small cell inside the box at its right end (in the Recipient
-- box, standing from the box's own cell, left of the Manage Recipients key,
-- as the search box's every-character toggle stands from the sort cell), a
-- little smaller than Manage Recipients' glyph, with no plate of its own.
-- Its states follow the box as it is typed in (its OnTextChanged; nothing is
-- built per keystroke):
--   dim    nothing typed and no pin: dim, and a click does nothing
--   self   (Recipient) the name of the character being played, not pinned:
--          dim, and its tooltip says a character cannot pin its own name
--   live   words that are not this character's pin: grey; a click pins them
--          (in place of other pinned words, which its tooltip names)
--   lit    the pinned words: in the accent; a click unpins
--   clear  nothing typed, but a pin: grey; a click unpins
-------------------------------------------------------------

ST.Pin = {
  -- The two boxes, each with its saved root, the panel's key for it, its
  -- tooltip's line while there is nothing to pin, and the pinned words'
  -- forms (Pin.Forms). The Recipient box compares names as the Send tab
  -- does (Recipients.Key); the Subject box its words exactly.
  TO = { store = "recipientPin", box = "ToBox", wrap = "ToWrap", key = "PinKey", name = true,
    empty = "PIN_TIP_EMPTY", forms = { saved = nil, shown = nil, short = nil, key = nil } },
  SUBJECT = { store = "subjectPin", box = "SubjectBox", wrap = "SubjectWrap", key = "SubjectPinKey",
    empty = "PIN_TIP_EMPTY_SUBJECT", forms = { saved = nil, shown = nil } },
  -- The character being played, in the forms a pinned name has (Pin.Me):
  -- the name the Recipient pin will not take.
  ME = { saved = nil, shown = nil, short = nil, key = nil },
}
do
  local Pin = ST.Pin
  local byte = string.byte
  -- The key's size (a step under the search box's 14-unit toggle: the pin
  -- is a lighter mark than the box's text, its art fitted to the 12 grid),
  -- its room from the box's own cell's right end (the search box's
  -- SEARCH_TOGGLE_IN) and the typed text's gap before it.
  local SIZE, IN, GAP = 12, 6, 4
  -- Its ink: at rest and hovered as the every-character toggle's at rest,
  -- and dim while there is nothing to pin.
  local REST, HOVER, DIM = 0.45, 0.85, 0.25

  local function Me()
    local H = Helpers()
    if not H then return nil end
    local realm, name = H.PlayerRealm(), H.PlayerName()
    if type(realm) ~= "string" or realm == "" or type(name) ~= "string" or name == "" then return nil end
    return realm, name
  end

  -- This character's pinned words for the box `spec`, as saved, or nil.
  function Pin.Saved(spec)
    local realm, name = Me()
    if not realm then return nil end
    local store = ns.Store
    local root = store and store.Get and store.Get(spec.store)
    local byRealm = type(root) == "table" and root[realm] or nil
    local saved = type(byRealm) == "table" and byRealm[name] or nil
    if type(saved) == "string" and saved ~= "" then return saved end
    return nil
  end

  -- `value` saved as this character's pin for the box `spec`; nil unpins.
  function Pin.Save(spec, value)
    local realm, name = Me()
    local store = ns.Store
    if not (realm and store) then return end
    if value then
      local root = store.EnsurePath and store.EnsurePath(spec.store)
      if type(root) ~= "table" then return end
      local byRealm = root[realm]
      if type(byRealm) ~= "table" then
        byRealm = {}
        root[realm] = byRealm
      end
      byRealm[name] = value
    else
      local root = store.Get and store.Get(spec.store)
      local byRealm = type(root) == "table" and root[realm] or nil
      if type(byRealm) ~= "table" then return end
      byRealm[name] = nil
      if next(byRealm) == nil then root[realm] = nil end
    end
  end

  -- A name's forms into `f`: `saved`, `shown` as the box writes it
  -- (Recipients.Display), `short` its name half, `key` its recipient key.
  local function NameForms(f, saved)
    f.saved, f.shown, f.short, f.key = saved, nil, nil, nil
    if not saved then return end
    local R = ns.Recipients
    local shown = R and R.Display and R.Display(saved) or ""
    f.shown = shown ~= "" and shown or saved
    if R and R.Key then
      local key, short = R.Key(saved)
      f.key, f.short = key, short
    end
  end

  -- saved, forms for the box `spec`; worked out again when the saved words
  -- have changed, or whenever `fresh` asks (a mailbox open: a name's casing
  -- may have been learnt).
  function Pin.Forms(spec, fresh)
    local saved = Pin.Saved(spec)
    local f = spec.forms
    if fresh or saved ~= f.saved then
      if spec.name then
        NameForms(f, saved)
      else
        f.saved, f.shown = saved, saved
      end
    end
    return saved, f
  end

  -- The character being played, in a pinned name's forms; worked out when
  -- they are missing or `fresh` asks (each mailbox open and send, Pin.Fill),
  -- never per keystroke. nil before the client knows the name.
  function Pin.Me(fresh)
    local me = Pin.ME
    if fresh or not me.key or me.key == "" then
      local H = Helpers()
      local name = H and H.PlayerName and H.PlayerName() or nil
      if type(name) ~= "string" or name == "" then
        NameForms(me, nil)
        return nil
      end
      local R = ns.Recipients
      local saved = R and R.Qualify and R.Qualify(name) or ""
      NameForms(me, saved ~= "" and saved or name)
    end
    return me.key and me.key ~= "" and me or nil
  end

  -- The box's text without the spaces round it: its first and last byte.
  local function Bounds(text)
    local i, j = 1, #text
    while i <= j and byte(text, i) <= 32 do i = i + 1 end
    while j >= i and byte(text, j) <= 32 do j = j - 1 end
    return i, j
  end

  -- A letter A to Z in either case one; on Forever a hyphen a space, as
  -- "Abla-Stone" is "Abla Stone". `exact`: every byte as it is.
  local function Fold(c, two, exact)
    if exact then return c end
    if c >= 65 and c <= 90 then return c + 32 end
    if two and c == 45 then return 32 end
    return c
  end

  -- Whether text[i..j] is `want` by Fold. Byte by byte: nothing is built.
  local function Same(text, i, j, want, two, exact)
    if not want or j - i + 1 ~= #want then return false end
    for k = 0, j - i do
      if Fold(byte(text, i + k), two, exact) ~= Fold(byte(want, k + 1), two, exact) then return false end
    end
    return true
  end

  -- Whether the box's text names the name `f` holds, as the Send tab
  -- compares recipients (Recipients.Key). The forms the box writes it in (as
  -- filled, as picked, as typed in any case of A to Z, with or without this
  -- realm) are compared byte by byte, so the check that follows each
  -- keystroke builds nothing. The key itself, which builds strings, is asked
  -- only of text that can still be the name: a letter past A to Z
  -- (Cyrillic, an accent, whose case Fold leaves alone) in a text of the
  -- name's length, or the name with a realm written another way ("Twisting
  -- Nether").
  local function Holds(text, i, j, f)
    local two = Helpers().TwoPartNames()
    if Same(text, i, j, f.shown, two) or Same(text, i, j, f.saved, two) then return true end
    local ask = false
    local n = j - i + 1
    if f.shown and (n == #f.shown or n == #f.saved) then
      for k = i, j do
        if byte(text, k) > 127 then
          ask = true
          break
        end
      end
    end
    if not ask and not two and f.short then
      local h = j
      while h >= i and byte(text, h) ~= 45 do h = h - 1 end
      ask = h > i and h < j and Same(text, i, h - 1, f.short, false)
    end
    if not ask then return false end
    local R = ns.Recipients
    return R and R.Key and f.key and (R.Key(text)) == f.key or false
  end

  function Pin.Ink(key)
    local icon = key.Icon
    if not icon then return end
    if key.state == "lit" and Theme.GetAccentTone then
      icon:SetVertexColor(Theme.GetAccentTone("text"))
      icon:SetAlpha(1)
    else
      icon:SetVertexColor(Theme.InkFor(1, 1, 1))
      local dim = key.state == "dim" or key.state == "self"
      icon:SetAlpha(dim and DIM or (key.hover and HOVER or REST))
    end
  end

  -- One key's state for its box as it stands; its ink when that changed (or
  -- `force`), and its tooltip while the pointer is on it.
  function Pin.PaintKey(key, force)
    if not key or key.off then return end
    local spec = key.spec
    local saved, f = Pin.Forms(spec)
    local text = key.box:GetText() or ""
    local i, j = Bounds(text)
    local state
    if j < i then
      state = saved and "clear" or "dim"
    elseif saved and (spec.name and Holds(text, i, j, f) or (not spec.name and Same(text, i, j, f.saved, false, true))) then
      state = "lit"
    else
      state = "live"
      -- The name of the character being played: the game takes no mail to
      -- yourself, so a pin of it could only fill a name the send refuses.
      if spec.name then
        local me = Pin.Me()
        if me and Holds(text, i, j, me) then state = "self" end
      end
    end
    if force or state ~= key.state then
      key.state = state
      Pin.Ink(key)
    end
    if GameTooltip:IsOwned(key) then Pin.Tip(key) end
  end

  -- Both keys, as their boxes stand.
  function Pin.Paint(panel, force)
    if not panel then return end
    Pin.PaintKey(panel.PinKey, force)
    Pin.PaintKey(panel.SubjectPinKey, force)
  end

  function Pin.Tip(key)
    local state = key.state
    local _, f = Pin.Forms(key.spec)
    Theme.TipBegin(key, "ANCHOR_RIGHT")
    if state == "lit" or state == "clear" then
      Theme.TipTitle(L("PIN_TITLE_SET", f.shown or ""))
      if state == "lit" then Theme.TipLine(L("PIN_BODY_SET", f.shown or "")) end
      -- Whose pin it is, and for how long.
      Theme.TipLine(Theme.TipTone("muted", L["PIN_SCOPE"]))
      Theme.TipHint(L["PIN_HINT_CLEAR"])
    else
      Theme.TipTitle(L["PIN_TITLE"])
      if state == "dim" then
        Theme.TipLine(Theme.TipTone("muted", L[key.spec.empty]))
      elseif state == "self" then
        Theme.TipLine(Theme.TipTone("muted", L["PIN_TIP_SELF"]))
      else
        -- Other words pinned: the click pins these in their place.
        if f.shown then Theme.TipLine(L("PIN_TITLE_SET", f.shown)) end
        Theme.TipHint(L("PIN_HINT_SET", FieldText(key.box)))
      end
    end
    GameTooltip:Show()
  end

  function Pin.Click(key)
    local state = key.state
    local spec = key.spec
    if state == "lit" or state == "clear" then
      Pin.Save(spec, nil)
    elseif state == "live" then
      local text = FieldText(key.box)
      if text == "" then return end
      local saved = text
      if spec.name then
        local R = ns.Recipients
        saved = R and R.Qualify and R.Qualify(text) or ""
        -- A bare name before the client knows the realm: the box's own
        -- answer, this character's realm, is the one a pin here means.
        if saved == "" then saved = text end
      end
      Pin.Save(spec, saved)
    else
      return
    end
    Pin.PaintKey(key, true)
  end

  function Pin.Enter(key)
    key.hover = true
    Pin.Ink(key)
    Pin.Tip(key)
  end

  function Pin.Leave(key)
    key.hover = nil
    Pin.Ink(key)
    GameTooltip:Hide()
  end

  -- Each box left empty on a character with a pin for it takes the pinned
  -- words: the name put in as a picked name is, the subject as it was
  -- pinned. The keys follow either way.
  function Pin.Fill(panel)
    if not (panel and panel.ToBox) then return end
    -- With the pins switched off (Options > Send tab, Recipient and Subject pins) nothing
    -- pinned fills a box; the pins themselves stay saved.
    if not Pin.On() then return end
    Pin.Me(true)
    local saved = Pin.Forms(Pin.TO, true)
    if saved and FieldText(panel.ToBox) == "" then ST.SetRecipient(panel, saved) end
    local box = panel.SubjectBox
    if box then
      saved = Pin.Forms(Pin.SUBJECT, true)
      if saved and FieldText(box) == "" then
        box:SetText(saved)
        box:SetCursorPosition(0)
      end
    end
    Pin.Paint(panel, true)
  end

  -- Whether a mailbox visit on this character starts the box `spec` with
  -- pinned words: the pins offered, and words saved for it (what Pin.Fill
  -- fills it with). The draft put back at the open asks, for what the last
  -- send left in that box to stand aside (RestoreDraft).
  function Pin.Starts(spec)
    return Pin.On() and Pin.Saved(spec) ~= nil
  end

  -- The form as a send has just left it (SettleDraftAfterSuccess, after the
  -- pins have filled it): the name and subject standing, kept on the panel
  -- until the mailbox closes. `_sentBare` waits for the sent mail's items to
  -- be seen gone from the slots (Pin.NoteSlots).
  function Pin.NoteSent(panel)
    panel._sentTo, panel._sentSubject = FieldText(panel.ToBox), FieldText(panel.SubjectBox)
    panel._sentBare = nil
  end

  -- The attachment slots as just drawn, `filled` of them holding an item
  -- (ST.RefreshAttachmentSlots, while a send's leavings are kept): an item
  -- attached once the slots have been seen empty since the send is the
  -- player's next mail begun, and the form is no longer as the send left
  -- it. The sent mail's own items, still in the slots for a moment after
  -- the server's answer, are not that.
  function Pin.NoteSlots(panel, filled)
    if filled == 0 then
      panel._sentBare = true
    elseif panel._sentBare then
      panel._sentTo = nil
    end
  end

  -- Whether the form being put aside as the mailbox closes (to, subject,
  -- body as StashDraft read them) is still exactly what this visit's last
  -- send left: the same name and subject (the pins' words, or nothing), no
  -- message, no gold typed, no C.O.D. ticked, nothing attached or queued.
  -- Read by comparing, at the close, so no keystroke is watched; a form
  -- typed in and then put back exactly as the send left it holds nothing of
  -- the player's either. False with no send this visit. Any doubt answers
  -- false, and the draft comes back whole.
  function Pin.AsSent(panel, to, subject, body)
    local sentTo = panel._sentTo
    if not sentTo or to ~= sentTo or subject ~= panel._sentSubject or body ~= "" then return false end
    local gold, silver, copper = panel.GoldBox, panel.SilverBox, panel.CopperBox
    if (gold and FieldText(gold) ~= "") or (silver and FieldText(silver) ~= "")
       or (copper and FieldText(copper) ~= "") then
      return false
    end
    if IsCODArmed(panel) or AttachmentCount() > 0 then return false end
    local queue = panel._queue
    if queue and #queue > 0 then return false end
    return true
  end

  -- The key for the box `spec`, inside its box at the right end (in the
  -- Recipient box, left of the Manage Recipients key), and the typed text's
  -- right end short of it.
  function Pin.Build(panel, spec)
    local wrap, box = panel[spec.wrap], panel[spec.box]
    if not (wrap and box) then return end
    local manage = spec.name and panel.ManageRecipients or nil
    local key = CreateFrame("Button", nil, wrap)
    key:SetSize(SIZE, SIZE)
    key:SetFrameLevel(wrap:GetFrameLevel() + 5)
    -- The box's own cell ends at the Manage Recipients key's divider, its
    -- first column (Theme.JoinCell), as the search's ends at the sort's.
    local endW = manage and max(0, (manage:GetWidth() or 0) - 1) or 0
    key:SetPoint("RIGHT", wrap, "RIGHT", -IN - endW, 0)
    key.Icon = Theme.Glyph and Theme.Glyph(key, "pin", SIZE, "ARTWORK") or nil
    -- On whole screen pixels wherever the key stands (Theme.SeatGlyph).
    if key.Icon then
      if Theme.SeatGlyph then
        Theme.SeatGlyph(key.Icon, key)
      else
        key.Icon:SetPoint("CENTER", key, "CENTER", 0, 0)
      end
    end
    key.panel, key.spec, key.box = panel, spec, box
    key:SetScript("OnClick", Pin.Click)
    key:SetScript("OnEnter", Pin.Enter)
    key:SetScript("OnLeave", Pin.Leave)
    panel[spec.key] = key
    -- The typed text's right inset (the box ends M.gap in from the wrap,
    -- CreateFieldRow): short of the pin while it is shown; without it, in
    -- the Recipient box IN short of the divider, the room the pin kept from
    -- it, and in the Subject box none, as it has always had.
    key.insetOn = IN + endW + SIZE + GAP - M.gap
    key.insetOff = manage and max(0, IN + endW - M.gap) or 0
    Pin.ApplyKey(key)
  end

  -- Whether the pins are offered (Options > Send tab, Recipient and Subject pins): on
  -- unless switched off. One switch for both.
  function Pin.On()
    local UI = ns.MailboxUI
    if not (UI and type(UI.GetShowRecipientPin) == "function") then return true end
    return UI.GetShowRecipientPin()
  end

  -- A key shown or put away as the option says, its box's text room with
  -- it. Off, the key neither paints nor fills; the saved pins are not
  -- touched.
  function Pin.ApplyKey(key)
    if not key then return end
    local on = Pin.On()
    key.off = not on
    key:SetShown(on)
    key.box:SetTextInsets(0, on and key.insetOn or key.insetOff, 0, 0)
    if on then
      Pin.PaintKey(key, true)
    elseif GameTooltip:IsOwned(key) then
      GameTooltip:Hide()
    end
  end

  function Pin.Apply(panel)
    if not panel then return end
    Pin.ApplyKey(panel.PinKey)
    Pin.ApplyKey(panel.SubjectPinKey)
  end
end

-- The option's switch on the Send tab on screen, at once (the options
-- panel and the resets call it).
function ST.ApplyPinOption()
  local panel = ActivePanel()
  if panel then ST.Pin.Apply(panel) end
end

-------------------------------------------------------------
-- 20. Build
--
-- Top to bottom: recipient label + field, the category bar, subject, the
-- message body (which absorbs the remaining height), the attachment area, the
-- money row, and the Send button pinned to the bottom with its guidance line
-- immediately above it.
--
-- The bottom bands are built before the body so the body's bottom can anchor to
-- them.
-------------------------------------------------------------

local function BuildRecipientField(panel)
  local label = CreateFieldLabel(panel, panel, "TOPLEFT", M.inset, -M.inset, L["LABEL_RECIPIENT"])
  panel.ToWrap, panel.ToBox = CreateFieldRow(panel, label, false)
  -- Longest legitimate recipient is a 12-character name plus a hyphenated
  -- realm; 64 clears every real case while stopping an accidental paste from
  -- composing an address the server can only answer with a generic failure.
  panel.ToBox:SetMaxLetters(64)

  -- A doorway to the recipient manager at the field's right edge: the window
  -- where this field's suggestions are curated, one click from where
  -- recipients are typed instead of a trip through the options panel.
  -- The field's last cell, as the Mail tab's sort is the search's: the
  -- house's segment plate (Theme.CreatePlate, as the Mail tab's History
  -- and sort keys and the Sent clock are) joined to the field's right end
  -- in its ring (Theme.JoinCell: the wrap's height, its own ring put away,
  -- a divider a unit wide on its left), with its own fill, hover and
  -- pressed looks. Manage Recipients' own glyph, its 16-unit cell master at
  -- 16 (ink 11 by 11, the sort mark's air round it), is its caption in the chrome's grey, as History's clock is (chrome
  -- stays neutral; Theme.SetPlateGlyph). A plate carries no skin tag, so
  -- no host skin's button pass (EllesmereUI's, ElvUI's, the Postbox
  -- style's) repaints it: Postbox paints it under every look, as it does
  -- the Sent clock, and Theme.RepaintPlates sweeps it with the window.
  -- Raised over the To box, whose frame runs under it.
  local manage = Theme.CreatePlate(panel.ToWrap, "segment")
  Theme.JoinCell(panel.ToWrap, manage)
  manage:SetWidth(24)
  manage:SetFrameLevel(panel.ToWrap:GetFrameLevel() + 5)
  manage:SetText("")
  local art = Theme.Glyph and Theme.Glyph(manage, "recipients-cell", 16, "OVERLAY") or nil
  if art then
    -- Centred on whole screen pixels wherever the key stands
    -- (Theme.SeatGlyph; the Blizzard look leans it off the field's rim).
    if Theme.SeatGlyph then
      Theme.SeatGlyph(art, manage)
    else
      art:SetPoint("CENTER", manage, "CENTER", 0, 0)
    end
    Theme.SetPlateGlyph(manage, art, function(icon)
      Theme.SetGrey(icon, 1)
      icon:SetAlpha(0.85)
    end)
  else
    art = manage:CreateTexture(nil, "ARTWORK")
    art:SetSize(12, 12)
    art:SetTexture("Interface\\AddOns\\Postbox\\Media\\minimap-bundleclean.tga")
    art:SetPoint("CENTER", manage, "CENTER", 0, 0)
  end
  Theme.SetPlateSelected(manage, false)

  -- Hooked: the plate's own hover paint stays (Theme.CreatePlate).
  manage:HookScript("OnEnter", ST.ManageTip)
  manage:HookScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  manage:SetScript("OnClick", function()
    local RM = ns.RecipientManager
    if RM and type(RM.Toggle) == "function" then
      -- Right of the Postbox window, wherever it stands.
      local UI = ns.MailboxUI
      RM.Toggle(UI and UI._frame, "main")
    else
      -- Same answer the /postbox recipients path gives: a doorway that does
      -- nothing at all reads as broken.
      ns.Print(L["RM_NOT_AVAILABLE"])
    end
  end)
  panel.ManageRecipients = manage

  -- The pin, inside the box left of the key; the typed text stops short of
  -- both instead of running under them (ST.Pin.Build).
  ST.Pin.Build(panel, ST.Pin.TO)
end

-- The Manage Recipients key's tooltip. The click toggles the window, as
-- the cog's toggles the options, and says so in the cog's words.
function ST.ManageTip(self)
  Theme.TipBegin(self, "ANCHOR_RIGHT")
  Theme.TipTitle(L["RM_OPT_BUTTON"])
  Theme.TipLine(ns.Summary(L["RM_OPT_BUTTON_DESC"]))
  local rm = _G.PostboxRecipientManagerFrame
  Theme.TipHint(L[(rm and rm:IsShown()) and "OPTIONS_COG_TOOLTIP_CLOSE" or "OPTIONS_COG_TOOLTIP"])
  GameTooltip:Show()
end

-- The Manage Recipients key lit while its window is open, as the Mail
-- tab's keys are while what they open stands (Theme.SetPlateSelected);
-- the window's show and hide call it (RecipientManager, RM.KeyLit). Its
-- tooltip, still up under a pointer resting on it, is built again, so
-- the click's hint follows the window however it opened or closed.
function ST.PaintManageKey()
  local panel = ActivePanel()
  local key = panel and panel.ManageRecipients
  if not key then return end
  local rm = _G.PostboxRecipientManagerFrame
  Theme.SetPlateSelected(key, (rm and rm:IsShown()) and true or false)
  if GameTooltip and GameTooltip:IsOwned(key) then ST.ManageTip(key) end
end

-- The bar's buttons, apart from the names (Options > Send tab > Buttons on
-- the bar, and a right-click on the bar). Only the button goes from the bar
-- (LayoutContactBar): its names are still under All, and the Offer switches
-- alone decide what is suggested as you type (ContactService.SourceOn).
-- The menu is the house's (Dropdown.Menu, keepOpen ticks), one per panel,
-- made on its first open and hung from the bar itself, which always
-- stands: a tick taken off the tile it opened from leaves it open. Every
-- button is listed: the star and All always stand (faint, ticked). Its ids
-- are the buttons' places in MailboxUI.BAR_BUTTONS, so the options' row asks
-- the same questions (Checked, Off, Pick).
do
  local Bar = {}
  ST.Bar = Bar

  -- id -> the player's tick: true while the button is wanted on the bar
  -- (nil saved = shown); the star and All have none.
  function Bar.Ticked(id)
    local UI = ns.MailboxUI
    if not (UI and UI.GetBarButton) then return true end
    return UI.GetBarButton(id) and true or false
  end

  -- A menu place -> its button, and whether it stands on the bar.
  function Bar.Id(i)
    local UI = ns.MailboxUI
    return UI and UI.BAR_BUTTONS and UI.BAR_BUTTONS[i]
  end

  function Bar.Checked(i)
    return Bar.Ticked(Bar.Id(i))
  end

  -- Faint, its click doing nothing: a button that always stands.
  function Bar.Off(i)
    local UI, id = ns.MailboxUI, Bar.Id(i)
    return not (id and UI and UI.BAR_KEYS and UI.BAR_KEYS[id])
  end

  function Bar.Pick(i)
    local UI, id = ns.MailboxUI, Bar.Id(i)
    if Bar.Off(i) or not (id and UI and UI.SetOption) then return end
    UI.SetOption(UI.BAR_KEYS[id], not UI.GetBarButton(id))
    Bar.Changed()
  end

  -- A tick moved, here or in the options: the bar laid again from the
  -- buttons that stand, an open list of a button that went closed (it no
  -- longer has a button to say it is the open one), an open menu marked
  -- again, and the options' row said again.
  function Bar.Changed()
    local panel = ActivePanel()
    if panel and panel.ContactButtons then
      local picker = panel.ContactPicker
      if picker and picker:IsShown() and picker.Filter and not Bar.Ticked(picker.Filter) then
        picker:Hide()
      end
      RefreshContactBar(panel)
      if panel.BarMenu then panel.BarMenu:Repaint() end
    end
    local OP = ns.OptionsPanel
    if OP and type(OP.PaintBarButtons) == "function" then OP.PaintBarButtons() end
  end

  -- The menu's rows: a heading, then every button by its tile's word.
  function Bar.Items(heading)
    local UI = ns.MailboxUI
    local items = {}
    if heading then items[1] = { heading = true, name = heading } end
    local ids = UI and UI.BAR_BUTTONS or {}
    for i = 1, #ids do items[#items + 1] = { id = i, name = L[UI.BAR_NAMES[ids[i]]] } end
    return items
  end

  -- The right-click on any tile or the star: the menu open or shut.
  function Bar.Toggle(panel)
    local bar = panel and panel.ContactBar
    local D = ns.Core and ns.Core.UI and ns.Core.UI.Dropdown
    if not (bar and D and type(D.Menu) == "function") then return end
    GameTooltip:Hide()
    if not panel.BarMenu then
      panel.BarMenu = D.Menu(bar, Bar.Items(L["BAR_MENU_TITLE"]), {
        keepOpen = true,
        checked = Bar.Checked,
        disabled = Bar.Off,
        onPick = Bar.Pick,
      })
    end
    panel.BarMenu:Toggle()
  end

  function Bar.Close(panel)
    if panel and panel.BarMenu then panel.BarMenu:Close() end
  end

  -- The tiles' and the star's tooltip ends on the right-click's hint.
  function Bar.Hint()
    Theme.TipHint(L["BAR_TIP_HINT"])
  end
end

local function BuildContactBar(panel)
  local bar = CreateFrame("Frame", nil, panel)
  bar:SetHeight(K.BAR_H)
  bar:SetPoint("TOPLEFT", panel.ToWrap, "BOTTOMLEFT", 0, -K.BAR_GAP)
  bar:SetPoint("RIGHT", panel.ToWrap, "RIGHT", 0, 0)
  panel.ContactBar = bar

  -- Every category button, for the state refresh...
  panel.ContactButtons = {}
  -- ...and just the ones sharing the tiled middle band.
  panel.ContactTiles = {}

  -- One line, and it is the whole of the bar's plating: ring, fill, bevel,
  -- hover wash, caption font and every state colour come from the theme's
  -- control plate at its `tile` variant. The height comes with it (M.tileHeight,
  -- which is what BAR_H is), so the bar and its tiles cannot disagree.
  local function CreateBarButton(catId)
    local b = Theme.CreatePlate(bar, "tile")
    b._catId = catId
    return b
  end

  -- The plate already owns a centred, unwrapped, registered font string; this
  -- only fills it in and remembers the untruncated text for FitTileLabel.
  local function AddTileLabel(b, text)
    b._label = text
    b:SetText(text)
  end

  -- The star's glyph. Positioned by LayoutFavoriteGroup, which is why no anchor
  -- is set here: the star and its count are laid out as one centred group and
  -- the group moves whenever the count's width changes.
  local function AddIcon(b)
    b.Icon = b:CreateTexture(nil, "ARTWORK")
    b.Icon:SetSize(BAR_ICON_SIZE, BAR_ICON_SIZE)
    return b.Icon
  end

  -- Every tile's tooltip names it -- `tooltip` where given, the whole word
  -- where its label had to be truncated, else the label -- and ends on the
  -- right-click's hint (ST.Bar). A right-click opens the bar's menu; a
  -- click closes it, and opens the tile's list as it always has.
  --
  -- SetScript, not HookScript, and therefore Theme.SetPlateHover by hand:
  -- replacing the plate's own OnEnter/OnLeave is what would otherwise leave a
  -- tile that never repaints on hover again, silently. That repaint restores
  -- the caption's live tone, so an empty category has to say so again straight
  -- after it -- the same order the manager's hooks run in.
  local function WireBarButton(b, catId, tooltip)
    b:SetScript("OnEnter", function(self)
      Theme.SetPlateHover(self, true)
      TintEmptyCaption(self)
      Theme.TipBegin(self, "ANCHOR_RIGHT")
      Theme.TipTitle(tooltip or self.__pbOverflowText or self._label)
      ST.Bar.Hint()
      GameTooltip:Show()
      self._tipShown = true
    end)
    b:SetScript("OnLeave", function(self)
      Theme.SetPlateHover(self, false)
      TintEmptyCaption(self)
      if self._tipShown then
        GameTooltip:Hide()
        self._tipShown = nil
      end
    end)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(_, button)
      if button == "RightButton" then
        ST.Bar.Toggle(panel)
        return
      end
      ST.Bar.Close(panel)
      OpenContactMenu(panel, catId)
    end)
    StyleBarButton(b)
  end

  local categories = {
    { id = "recent",  label = L["CONTACT_RECENT"] },
    { id = "alts",    label = L["CONTACT_ALTS"] },
    { id = "friends", label = L["CONTACT_FRIENDS"] },
    { id = "guild",   label = L["CONTACT_GUILD"] },
  }
  for i = 1, #categories do
    local cat = categories[i]
    local b = CreateBarButton(cat.id)
    AddTileLabel(b, cat.label)
    WireBarButton(b, cat.id)
    panel.ContactTiles[#panel.ContactTiles + 1] = b
    panel.ContactButtons[#panel.ContactButtons + 1] = b
  end

  -- All is the fifth TILE, and it wears the word rather than a glyph.
  --
  -- It used to probe four candidate atlases for a group/roster glyph and fall
  -- back to the word only where none of them existed, which bought the four
  -- named categories a little width and cost the bar its uniformity: the
  -- recipient manager's identical row of filters says "All" in words, so the
  -- same category was a picture in one window and a word in the other, and
  -- which one you got depended on the client build. A category bar whose
  -- members are not drawn alike is a bar the eye has to read twice.
  --
  -- The width is affordable: five tiles plus the star come to ~85px each at the
  -- minimum window, and "All" is the shortest label in every locale Postbox
  -- ships (Tous / Alle / Todos / Все), so it is the tile with the most room to
  -- spare rather than the least.
  --
  -- The label is the manager's own key, so the two bars cannot drift apart.
  local allButton = CreateBarButton("all")
  AddTileLabel(allButton, L["RM_FILTER_ALL"])
  WireBarButton(allButton, "all")
  panel.ContactTiles[#panel.ContactTiles + 1] = allButton
  panel.ContactButtons[#panel.ContactButtons + 1] = allButton
  panel.AllButton = allButton

  -- Favourites. Sized to its own content rather than taking a sixth equal share:
  -- six word tiles would take each from ~102px to ~85px at the default window
  -- width, and this is the one whose meaning a glyph carries alone.
  local star = CreateBarButton("favorites")
  star._isStar = true
  star:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)

  -- The empty state's own position and width, so the glyph and the count that
  -- hangs off it are anchored from the moment they exist. LayoutFavoriteGroup
  -- owns both from here on and runs below, in the first RefreshContactBar,
  -- before any of this is on screen.
  local starIcon = AddIcon(star)
  star:SetWidth(BAR_ICON_W)
  starIcon:SetPoint("LEFT", star, "LEFT", BAR_ICON_PAD, 0)
  -- RefreshContactBar re-picks the filled/hollow art from the live state; this
  -- is only the initial draw.
  ApplyFavoriteIcon(starIcon, false)

  -- Gold, and only ever on screen when there is something to count. No fixed
  -- width and no wrap: the string sizes itself and the group is measured from
  -- it, which is the combination that cannot clip. It rides on the glyph, so
  -- moving the glyph moves the pair.
  star.Count = Theme.CreateText(star, "bodySmall")
  star.Count:SetPoint("LEFT", starIcon, "RIGHT", BAR_COUNT_GAP, 0)
  star.Count:SetJustifyH("LEFT")
  star.Count:SetWordWrap(false)
  Theme.SetColor(star.Count, "accent")
  star.Count:Hide()

  star:SetScript("OnEnter", function(self)
    Theme.SetPlateHover(self, true)
    Theme.TipBegin(self, "ANCHOR_RIGHT")
    Theme.TipTitle(L["CONTACT_FAVORITES"])
    local count = self._favoriteCount or 0
    if count > 0 then
      Theme.TipLine(L("CONTACT_FAV_COUNT", count))
      Theme.TipHint(L["CONTACT_FAV_OPEN"])
    else
      -- Says what the empty state is, then how to leave it -- both ways, a
      -- name's star here and the manager's, in one sentence: a line of the
      -- tooltip, not a gesture hint. Both are needed: "no favourites" alone
      -- is a dead end.
      Theme.TipLine(L["CONTACT_FAV_NONE"])
      Theme.TipLine(L["CONTACT_FAV_HINT"])
    end
    ST.Bar.Hint()
    GameTooltip:Show()
  end)
  star:SetScript("OnLeave", function(self)
    Theme.SetPlateHover(self, false)
    GameTooltip:Hide()
  end)
  -- Opens even with nothing favourited. A well-written empty state teaches how
  -- to favourite someone; a button that declines to respond teaches that it is
  -- broken.
  -- A right-click: the bar's menu, as on any tile (ST.Bar).
  star:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  star:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      ST.Bar.Toggle(panel)
      return
    end
    ST.Bar.Close(panel)
    OpenContactMenu(panel, "favorites")
  end)
  panel.FavoriteButton = star

  -- Synchronously, at build. The size hook is for genuine resizes only; nothing
  -- on this screen is positioned by a deferred callback.
  bar:SetScript("OnSizeChanged", function() LayoutContactBar(panel) end)
  LayoutContactBar(panel)
  RefreshContactBar(panel)
end

-- The queue pane (section 18a): what is waiting, in the order it will be
-- attached, in the space to the right of the slots -- which stood empty
-- above a queue that could only exist once every slot was full. The count
-- is its caption ("7 more queued", right-click clears the queue), and under
-- it a grid of small dimmed icons, as many as the pane holds across and
-- down, the last cell "+N" for the rest; the caption's tooltip still lists
-- everything. Right-click an icon to take that item out -- the gesture that
-- takes an item out of a slot. Nothing here changes the area's height: the
-- pane is as tall as the rows beside it. Redrawn whenever the queue
-- changes, the rows change, or the pane's width does.
-- button, link -> whether a click was the game's item rules, and answered
-- so: a modified left-click on an item of the mail's, attached or queued,
-- as on the Mail tab's item tiles and the game's own -- Shift links it,
-- Ctrl tries it on (HandleModifiedItemClick) -- and never the plain click.
function ST.ModifiedItemClick(button, link)
  if button ~= "LeftButton" or not link then return false end
  local modified
  if type(IsModifiedClick) == "function" then
    modified = IsModifiedClick()
  else
    modified = IsShiftKeyDown() or IsControlKeyDown() or IsAltKeyDown()
  end
  if not modified then return false end
  if type(HandleModifiedItemClick) == "function" then HandleModifiedItemClick(link) end
  return true
end

function ST.RefreshQueueStrip(panel)
  local pane = panel and panel.QueueStrip
  if not pane then return end
  local queue = panel._queue or {}
  pane:SetShown(#queue > 0)
  if #queue == 0 then return end

  local icons = pane.icons
  local step = K.QUEUE_STRIP_H + M.tightGap
  local top = LabelHeight() + M.tightGap
  local width = pane:GetWidth() or 0
  local height = (pane:GetHeight() or 0) - top
  local cols = (width > 0) and max(1, floor((width + M.tightGap) / step)) or 4
  local rowsFit = (height > 0) and max(1, floor((height + M.tightGap) / step)) or 1
  local cells = cols * rowsFit
  local shown, rest = #queue, 0
  if #queue > cells then
    shown = cells - 1
    rest = #queue - shown
  end

  for i = 1, max(#icons, shown) do
    local icon = icons[i]
    if i <= shown then
      if not icon then
        icon = CreateFrame("Button", nil, pane)
        icon:SetSize(K.QUEUE_STRIP_H, K.QUEUE_STRIP_H)
        icon.Icon = icon:CreateTexture(nil, "ARTWORK")
        icon.Icon:SetAllPoints()
        CropIconBorder(icon.Icon)
        icon.Icon:SetAlpha(0.65)
        Theme.ApplySlot(icon)
        -- Hover feedback as an attached slot has it (CreateAttachmentSlot).
        local highlight = icon:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
        highlight:SetBlendMode("ADD")
        icon:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        icon:SetScript("OnClick", ns.Guard(function(self, mouseButton)
          -- Shift links and Ctrl tries on, as on an attached slot; a plain
          -- left-click does nothing here.
          if mouseButton == "LeftButton" then
            local entry = panel._queue and panel._queue[self.index]
            ST.ModifiedItemClick(mouseButton, entry and entry.link)
            return
          end
          if mouseButton ~= "RightButton" then return end
          local q = panel._queue
          if q and q[self.index] then
            table.remove(q, self.index)
            GameTooltip:Hide()
            if RefreshQueueLabel then RefreshQueueLabel(panel) end
          end
        end))
        icon:SetScript("OnEnter", function(self)
          local entry = panel._queue and panel._queue[self.index]
          if not entry then return end
          -- The house's (Theme section 5b), as a slot's: the item's own
          -- tooltip, where it waits muted and the question to come in the
          -- warning tone, then the gesture after the blank line.
          local muted = Theme.TIP_MUTED
          Theme.TipBegin(self, "ANCHOR_RIGHT")
          if entry.link then GameTooltip:SetHyperlink(entry.link) else Theme.TipTitle("?") end
          GameTooltip:AddLine(L["QUEUE_TIP_TITLE"], muted, muted, muted)
          if entry.asks then Theme.TipLine(Theme.TipTone("warning", L["QUEUE_STRIP_TIP_ASKS"])) end
          Theme.TipHint(L["QUEUE_STRIP_TIP_REMOVE"])
          GameTooltip:Show()
        end)
        icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
        icons[i] = icon
      end
      local entry = queue[i]
      local col, row = (i - 1) % cols, floor((i - 1) / cols)
      icon.index = i
      icon:ClearAllPoints()
      icon:SetPoint("TOPLEFT", pane, "TOPLEFT", col * step, -(top + row * step))
      local texture = entry.link and C_Item and type(C_Item.GetItemIconByID) == "function"
        and C_Item.GetItemIconByID(entry.link) or nil
      icon.Icon:SetTexture(texture or "Interface\\Icons\\INV_Misc_QuestionMark")
      icon:Show()
    elseif icon then
      icon:Hide()
    end
  end

  if rest > 0 then
    local col, row = shown % cols, floor(shown / cols)
    pane.More:SetText(Theme.Colorize("textSecondary", "+" .. rest))
    pane.More:ClearAllPoints()
    pane.More:SetPoint("TOPLEFT", pane, "TOPLEFT", col * step, -(top + row * step))
    pane.More:SetSize(K.QUEUE_STRIP_H, K.QUEUE_STRIP_H)
    pane.More:Show()
  else
    pane.More:Hide()
  end
end

local function BuildAttachmentArea(panel)
  local area = CreateFrame("Frame", nil, panel)
  area:SetPoint("LEFT", panel, "LEFT", M.inset, 0)
  area:SetPoint("RIGHT", panel, "RIGHT", -M.inset, 0)
  area:SetPoint("BOTTOM", panel, "BOTTOM", 0, BottomBands())
  area:SetHeight(ItemAreaHeight(1))   -- one row; grows on refresh
  panel.ItemArea = area
  panel._attachRows = 1

  local label = Theme.CreateText(area, "label")
  label:SetPoint("TOPLEFT", area, "TOPLEFT", M.inset, 0)
  label:SetHeight(LabelHeight())
  label:SetText(L["LABEL_ATTACHMENTS"])
  if Theme.OnWindow then Theme.OnWindow(label, "window") end
  -- The slot refresh writes "Attachments 3/12" onto it.
  panel.AttachLabel = label
  -- Hovering the caption teaches the ways in, one of which -- Alt+right-click,
  -- every stack at once -- nothing on screen would otherwise suggest.
  panel.AttachHit = CreateFrame("Frame", nil, area)
  panel.AttachHit:SetAllPoints(label)
  panel.AttachHit:EnableMouse(true)
  panel.AttachHit:SetScript("OnEnter", function(self)
    Theme.TipBegin(self, "ANCHOR_RIGHT")
    Theme.TipTitle(L["LABEL_ATTACHMENTS"])
    Theme.TipLine(L["ATTACH_TIP_HOW"])
    Theme.TipHint(L["ATTACH_TIP_CLEAR"])
    GameTooltip:Show()
  end)
  panel.AttachHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- Right-click takes everything out, as right-click on a slot takes out its
  -- one item and on the queue's count forgets the queue; the queue goes too
  -- (ST.TakeAllOut), as with the Clear key beside it.
  panel.AttachHit:SetScript("OnMouseUp", ns.Guard(function(self, mouseButton)
    if mouseButton ~= "RightButton" or not self:IsMouseOver() then return end
    ST.ClearByHand(panel)
  end))
  -- At the caption's end, the key that attaches every stack of one kind of
  -- material (section 18b).
  ST.Kind.Build(panel, area, label)
  ST.BuildClear(panel, area, panel.AttachHit)

  -- The attachment queue's count (section 18a), to the right of the label:
  -- "8 more queued", the items themselves in its tooltip, and a click to
  -- forget them. Hidden while nothing is queued, which is nearly always.
  -- The queue pane: the space to the right of the slots, from the caption's
  -- band down to the area's bottom edge. The count is its caption, the grid
  -- of queued icons is drawn under it by ST.RefreshQueueStrip, and the
  -- whole pane is hidden while nothing is queued.
  local pane = CreateFrame("Frame", nil, area)
  pane:SetPoint("TOPLEFT", area, "TOPLEFT", M.inset + K.SEND_SLOTS_PER_ROW * K.SLOT_STEP_X, 0)
  pane:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", -M.inset, 0)
  pane.icons = {}
  pane.More = Theme.CreateText(pane, "secondary")
  pane.More:SetJustifyH("CENTER")
  pane.More:Hide()
  pane:SetScript("OnSizeChanged", function() ST.RefreshQueueStrip(panel) end)
  pane:Hide()
  panel.QueueStrip = pane

  local queueButton = CreateFrame("Button", nil, pane)
  queueButton:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, 0)
  queueButton:SetHeight(LabelHeight())
  queueButton:SetWidth(1)
  queueButton.Text = Theme.CreateText(queueButton, "secondary")
  queueButton.Text:SetPoint("LEFT", queueButton, "LEFT", 0, 0)
  queueButton.Text:SetJustifyH("LEFT")
  queueButton.Text:SetWordWrap(false)
  queueButton:SetScript("OnEnter", function(self)
    local queue = panel._queue
    if not queue or #queue == 0 then return end
    -- The house's (Theme section 5b): what waits, then how the queue works,
    -- then the gesture, muted after the blank line.
    local muted = Theme.TIP_MUTED
    Theme.TipBegin(self, "ANCHOR_RIGHT")
    Theme.TipTitle(L["QUEUE_TIP_TITLE"])
    local shown = math.min(#queue, K.SEND_SLOT_COUNT)
    for i = 1, shown do
      local entry = queue[i]
      local line = entry.link or "?"
      if (entry.count or 1) > 1 then line = line .. " x" .. entry.count end
      -- An item the client will ask about before attaching is marked, so
      -- the questions to come are no surprise.
      if entry.asks then line = line .. "  " .. Theme.Colorize("warning", L["QUEUE_TIP_ASKS_MARK"]) end
      GameTooltip:AddLine(line, 1, 1, 1)
    end
    if #queue > shown then
      GameTooltip:AddLine(L("MEMORY_WAITING_MORE", #queue - shown), muted, muted, muted)
    end
    Theme.TipLine(L["QUEUE_TIP_HOW"])
    -- The questions to come are explained only when one will come.
    for i = 1, #queue do
      if queue[i].asks then
        Theme.TipLine(L["QUEUE_TIP_ASK"])
        break
      end
    end
    Theme.TipHint(L["QUEUE_TIP_CLEAR"])
    GameTooltip:Show()
  end)
  queueButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- RIGHT-click forgets the queue, as right-click on a slot returns its
  -- item to the bags: the same button means "take it back" in both places.
  queueButton:RegisterForClicks("RightButtonUp")
  queueButton:SetScript("OnClick", ns.Guard(function(_, mouseButton)
    if mouseButton ~= "RightButton" then return end
    panel._queue = nil
    GameTooltip:Hide()
    if RefreshQueueLabel then RefreshQueueLabel(panel) end
  end))
  queueButton:Hide()
  panel.QueueLabel = queueButton

  local function SlotEnter(self)
    if not self.itemLink then return end
    Theme.TipBegin(self, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(self.itemLink)
    -- The slot's gestures, in the Mail tab's hint form after its blank
    -- line, as a fan tile's; the try-on only for an item there is
    -- something to try on.
    local dress = C_Item and type(C_Item.IsDressableItemByID) == "function"
      and C_Item.IsDressableItemByID(self.itemLink)
    Theme.TipHint(L[dress and "ATTACH_SLOT_HINT_DRESS" or "ATTACH_SLOT_HINT"])
    GameTooltip:Show()
  end

  local function SlotLeave() GameTooltip:Hide() end

  local function AfterSlotChange()
    Invalidate(panel, "slots")
    Invalidate(panel, "bags")
    Invalidate(panel, "cost")
  end

  local function SlotClick(self, button)
    if type(ClickSendMailItemButton) ~= "function" then return end
    local hasCursorItem = (type(CursorHasItem) == "function" and CursorHasItem())

    -- A modified left-click on an attached item is the game's item rules
    -- (ST.ModifiedItemClick). With an item on the cursor it is the plain drop.
    if not hasCursorItem and ST.ModifiedItemClick(button, self.itemLink) then return end

    if button == "RightButton" and not hasCursorItem then
      -- Native behaviour: right-click with an empty cursor returns the attached
      -- item to the bags.
      ClickSendMailItemButton(self.slotIndex, true)
    else
      -- Left-click toggles attach/detach; right-click with a cursor item drops
      -- it into this slot.
      ClickSendMailItemButton(self.slotIndex)
    end

    AfterSlotChange()
  end

  local function SlotReceiveDrag(self)
    if type(ClickSendMailItemButton) ~= "function" then return end
    ClickSendMailItemButton(self.slotIndex)
    AfterSlotChange()
  end

  panel.ItemSlots = {}
  for i = 1, K.SEND_SLOT_COUNT do
    local slot = CreateAttachmentSlot(area, i)
    slot:SetScript("OnEnter", SlotEnter)
    slot:SetScript("OnLeave", SlotLeave)
    slot:SetScript("OnClick", ns.Guard(SlotClick))
    slot:SetScript("OnReceiveDrag", ns.Guard(SlotReceiveDrag))
    panel.ItemSlots[i] = slot
  end
end

local function BuildMoneyRow(panel)
  local row = CreateFrame("Frame", nil, panel)
  -- Tight against the attachment area above it: this stack (attachments, gold,
  -- C.O.D., postage) sits directly over the Send button and every pixel it does
  -- not need belongs to the message body.
  row:SetPoint("TOPLEFT", panel.ItemArea, "BOTTOMLEFT", 0, -M.tightGap)
  row:SetPoint("RIGHT", panel, "RIGHT", -M.inset, 0)
  row:SetHeight(K.MONEY_ROW_H)
  panel.GoldArea = row

  local label = Theme.CreateText(row, "label")
  label:SetPoint("LEFT", row, "LEFT", M.inset, 0)
  label:SetText(L["LABEL_GOLD_SEND"])
  if Theme.OnWindow then Theme.OnWindow(label, "window") end

  local function CoinIcon(anchor, texture)
    local icon = row:CreateTexture(nil, "OVERLAY")
    icon:SetSize(M.iconSize, M.iconSize)
    icon:SetPoint("LEFT", anchor, "RIGHT", 2, 0)
    icon:SetTexture(texture)
    return icon
  end

  local goldWrap
  goldWrap, panel.GoldBox = CreateMoneyInput(row, label, 58, 7)
  local goldIcon = CoinIcon(goldWrap, "Interface\\MoneyFrame\\UI-GoldIcon")

  local silverWrap
  silverWrap, panel.SilverBox = CreateMoneyInput(row, goldIcon, 38, 2)
  local silverIcon = CoinIcon(silverWrap, "Interface\\MoneyFrame\\UI-SilverIcon")

  local copperWrap
  copperWrap, panel.CopperBox = CreateMoneyInput(row, silverIcon, 38, 2)
  local copperIcon = CoinIcon(copperWrap, "Interface\\MoneyFrame\\UI-CopperIcon")

  -- Tab walks the amount left to right, the way it is written.
  panel.GoldBox:SetScript("OnTabPressed", function() panel.SilverBox:SetFocus() end)
  panel.SilverBox:SetScript("OnTabPressed", function() panel.CopperBox:SetFocus() end)
  panel.CopperBox:SetScript("OnTabPressed", function() panel.GoldBox:SetFocus() end)

  -- The boxes are numeric-only, so any change is a real change.
  -- Ctrl+Enter sends from the amount as from the draft's other fields (8b),
  -- through the same ST.CtrlEnter and so the same questions; a plain Enter
  -- here does what it always did, nothing.
  local function MoneyEnter() ST.CtrlEnter(panel) end
  local moneyBoxes = { panel.GoldBox, panel.SilverBox, panel.CopperBox }
  for i = 1, #moneyBoxes do
    moneyBoxes[i]:HookScript("OnTextChanged", function() Invalidate(panel, "guidance") end)
    moneyBoxes[i]:SetScript("OnEnterPressed", MoneyEnter)
  end

  -- C.O.D. toggle. Both skin tags are required: __postboxCheck is how the skins
  -- find the box and __label is how they find its caption. Without them this was
  -- the one control on the compose screen no skin styled at all.
  local cod = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  cod:SetSize(K.MONEY_INPUT_H, K.MONEY_INPUT_H)
  cod:SetPoint("LEFT", copperIcon, "RIGHT", M.gap * 2, 0)
  cod.text = Theme.CreateText(cod, "label")
  cod.text:SetPoint("LEFT", cod, "RIGHT", 2, 0)
  cod.text:SetText(L["LABEL_COD_SHORT"])
  if Theme.OnWindow then Theme.OnWindow(cod.text, "window") end
  cod.__postboxCheck = true
  cod.__label = cod.text
  -- Grayed while the game has C.O.D. switched off (ST.SyncCOD), and its
  -- tooltip still shows then: that Blizzard turned it off, then the game's
  -- own reason, quoted, in place of what C.O.D. does.
  cod:SetMotionScriptsWhileDisabled(true)
  cod:SetScript("OnEnter", function(self)
    Theme.TipBegin(self, "ANCHOR_RIGHT")
    Theme.TipTitle(L["TOOLTIP_COD_TITLE"])
    if ST.CODAllowed() then
      Theme.TipLine(L["TOOLTIP_COD_DESC"])
    else
      Theme.TipLine(Theme.TipTone("warning", L["TOOLTIP_COD_OFF"]))
      if type(COD_DISABLED) == "string" then
        Theme.TipLine(Theme.TipTone("muted", L("TOOLTIP_COD_GAME_SAYS", COD_DISABLED)))
      end
    end
    GameTooltip:Show()
  end)
  cod:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- Hooked rather than set: the template owns OnClick (the check sound), and
  -- replacing it to add one line would take the sound with it. Ticking C.O.D.
  -- changes what the money field MEANS, so the guidance line has to follow.
  cod:HookScript("OnClick", function() Invalidate(panel, "guidance") end)
  panel.CODCheck = cod
  ST.SyncCOD(panel)

  -- Postage. `secondary`, never red: red in this window means an error that has
  -- already happened, and postage is not one.
  panel.SendCostLabel = Theme.CreateText(row, "secondary")
  panel.SendCostLabel:SetPoint("RIGHT", row, "RIGHT", -M.tightGap, 0)
  panel.SendCostLabel:SetText("")
  if Theme.OnWindow then Theme.OnWindow(panel.SendCostLabel, "window") end
end

local function BuildSendControls(panel)
  local button = (Theme.CreateButton and Theme.CreateButton(nil, panel))
    or CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  button:SetHeight(K.SEND_BUTTON_H)
  button:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", M.inset, M.inset)
  button:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -M.inset, M.inset)
  button:SetText(L["BTN_SEND_MAIL"])
  if Theme.StyleButton then Theme.StyleButton(button, { fontRole = "normal" }) end
  button:SetScript("OnClick", ns.Guard(function() DoSendMail(panel) end))
  panel.FillButton = button
  -- The pointer leaving it lets go of the rows a press's last mail left
  -- held under it (ST.HoldSettle). Hooked once, here.
  button:HookScript("OnLeave", function() if panel._holdLeave then ST.HoldEnd(panel) end end)
  -- Ctrl+Enter at its right end, while the option is on (8b).
  ST.BuildSendHint(button)

  -- The guidance line, immediately above the button it is about. Anchored to the
  -- button rather than to the money row so it stays with the action even if the
  -- rows above it are ever re-spaced.
  --
  -- Wrapping and vertically centred: a warning that has to say two things runs
  -- to two lines in a narrow window, and the one-line notes then still sit level
  -- in the same band instead of hanging from its top edge.
  -- Its left edge is the panel's, not the button's: the Sent clock takes
  -- the button's left end (8d), and the line keeps the row's whole width.
  local guidance = Theme.CreateText(panel, "secondary")
  guidance:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", M.inset, M.inset + K.SEND_BUTTON_H + K.GUIDANCE_GAP)
  guidance:SetPoint("BOTTOMRIGHT", button, "TOPRIGHT", 0, K.GUIDANCE_GAP)
  guidance:SetHeight(GuidanceHeight())
  guidance:SetJustifyH("LEFT")
  guidance:SetJustifyV("MIDDLE")
  guidance:SetWordWrap(true)
  guidance:SetText("")
  if Theme.OnWindow then Theme.OnWindow(guidance, "window") end
  panel.GuidanceLabel = guidance
  -- Sent, from beside the button that sends (8d).
  ST.BuildSentClock(panel)
end

-- Events this panel answers ONLY while it is on screen.
--
-- BAG_UPDATE and ITEM_LOCK_CHANGED fire for every loot, every craft and every
-- item moved in a bag, anywhere in the world. A hidden frame still receives its
-- registered events, so with these registered permanently -- as they were --
-- the Send tab spent the whole session from the first mailbox visit to logout
-- allocating a closure and a C_Timer object per event, to schedule a drain that
-- returned immediately because the panel was hidden.
--
-- Nothing is missed by not listening. OnShow re-reads the send slots, the
-- postage and the guidance outright, which is a stronger guarantee than
-- replaying the events would have been: it reads the state, not the news about
-- it. Any dirty flags left over from before the tab was hidden are drained by
-- the same pass.
--
-- MAIL_SEND_SUCCESS and MAIL_FAILED stay registered permanently and
-- deliberately: the user can switch to the collect screen while the server is
-- still working, and the draft must still be settled when they do.
--
-- The last four are the contact sources reporting in (section 15b). They are
-- the chattiest events in the list -- BN_FRIEND_INFO_CHANGED fires for every
-- presence tick of every Battle.net friend -- which is exactly why they are
-- here rather than registered for the session: off the compose tab there is no
-- list of contacts on screen for them to fill in.
local VISIBILITY_EVENTS = {
  "MAIL_SEND_INFO_UPDATE", "ITEM_LOCK_CHANGED", "BAG_UPDATE", "MAIL_SUCCESS",
  "GUILD_ROSTER_UPDATE", "FRIENDLIST_UPDATE", "BN_FRIEND_INFO_CHANGED", "BN_CONNECTED",
  -- The attachment queue's second way in (section 18a): the client refusing
  -- a thirteenth attachment. Only while this tab is showing, because that is
  -- the only time the refusal can mean anything to it.
  "UI_ERROR_MESSAGE",
  -- Alt+right-click on a bag item (section 18a), which no click hook sees.
  -- One comparison per click, and only while this tab is showing.
  "GLOBAL_MOUSE_DOWN",
  -- A loading screen while this tab shows: every bag the kinds' look kept
  -- is read again (18b). Once per loading screen.
  "PLAYER_ENTERING_WORLD",
}

local function InstallEvents(panel)
  panel:RegisterEvent("MAIL_SEND_SUCCESS")
  panel:RegisterEvent("MAIL_FAILED")
  -- The attachment queue's wait on the client's non-refundable dialog
  -- (section 18a). Registered for good, like the send outcome: a run of
  -- mails carries on from the outcome whichever tab is showing.
  panel:RegisterEvent("MAIL_LOCK_SEND_ITEMS")
  panel:RegisterEvent("MAIL_UNLOCK_SEND_ITEMS")
  -- Blizzard's question before a send to someone it doesn't know (8c).
  ST.ListenForAsk()

  panel:SetScript("OnEvent", function(self, event, arg1, arg2)
    if event == "GLOBAL_MOUSE_DOWN" then
      ST.OnGlobalMouseDown(arg1)
      return
    elseif event == "PLAYER_ENTERING_WORLD" then
      ST.Kind.Forget()
      return
    end
    -- The send outcome is settled BEFORE any visibility guard: the user can
    -- switch to the collect screen while the server is still working, and the
    -- draft must still be handled correctly when they do.
    if event == "MAIL_SEND_SUCCESS" then
      -- A send whose question went unanswered may have gone after all (8c).
      if not pendingSend then ST.AskAfter() end
      FinishSend("success")
    elseif event == "MAIL_FAILED" then
      -- One naming an item is a take that failed, not the send: while a
      -- slow server still has the mail (ST.KeepWaiting), or Blizzard is
      -- asking about it (8c), that is not this. On Forever neither is one
      -- with no words while a take of Postbox's holds the channel: the
      -- take's own (a Cancel of the question about a stranger's gold), and
      -- the send is still with the server.
      -- Unless it names an item the waited-for send carries, with no take
      -- of Postbox's on the channel: that is the server's refusal of the
      -- send itself (ST.FailNamesSend).
      if not ((arg1 ~= nil or ST.TakeHoldsChannel()) and pendingSend and (pendingSend.late or pendingSend.asking))
         or ST.FailNamesSend(pendingSend, arg1) then
        FinishSend("failed")
      end
    elseif event == "UI_ERROR_MESSAGE" then
      ST.OnAttachRefused()
      ST.OnSendRefusal(arg2)
      ST.OnSendWords(arg2)
      return
    elseif event == "MAIL_LOCK_SEND_ITEMS" or event == "MAIL_UNLOCK_SEND_ITEMS" then
      ST.OnSendItemLock(event)
      return
    elseif event == "MAIL_SEND_INFO_UPDATE" then
      ST.OnSendItemLock(event)
    end

    -- The send frame's news (MAIL_SEND_INFO_UPDATE, MAIL_FAILED,
    -- MAIL_SUCCESS) asks for the bags' pass without saying any slot moved:
    -- an item locked or unlocked says so with ITEM_LOCK_CHANGED, and one
    -- that came or went with BAG_UPDATE, as the game's own bags hear them.
    -- So a slot the game's own repaint has judged since those (the hook on
    -- each button) is not judged again (ST.JudgeClientBags, ST._markGen).
    if event == "MAIL_SEND_INFO_UPDATE" or event == "MAIL_FAILED" then
      Invalidate(self, "slots")
      ST._bagsNews = true
      Invalidate(self, "bags")
      ST._bagsNews = false
      Invalidate(self, "cost")
    elseif event == "ITEM_LOCK_CHANGED" then
      -- The kinds' look reads that bag again (18b); a lock with no slot is
      -- one of the character's own equipment slots, and every bag is read.
      ST.Kind.Forget(arg2 ~= nil and arg1 or nil)
      Invalidate(self, "slots")
      ST._markGen = ST._markGen + 1
    elseif event == "BAG_UPDATE" or event == "MAIL_SUCCESS" then
      -- The bag BAG_UPDATE names; MAIL_SUCCESS names none (18b).
      ST.Kind.Forget(event == "BAG_UPDATE" and arg1 or nil)
      Invalidate(self, "slots")
      ST._bagsNews = event == "MAIL_SUCCESS"
      Invalidate(self, "bags")
      ST._bagsNews = false
    elseif event == "GUILD_ROSTER_UPDATE" or event == "FRIENDLIST_UPDATE"
        or event == "BN_FRIEND_INFO_CHANGED" or event == "BN_CONNECTED" then
      -- A contact source answered. Marking is all that happens here: whether
      -- there is anything on screen to fill in is section 15b's question, asked
      -- once on the next frame however many of these arrive in between.
      Invalidate(self, "contacts")
    end
  end)

  panel:SetScript("OnShow", function(self)
    -- Registered before the refresh below, so anything that fires during it is
    -- still coalesced into the same drain.
    for i = 1, #VISIBILITY_EVENTS do self:RegisterEvent(VISIBILITY_EVENTS[i]) end

    -- Once per mailbox visit (ST.Reset re-arms it at each open): fresh guild
    -- and friends lists asked of the server, and the recent-allies list marked
    -- for a re-read -- here, where the suggestions are about to be read,
    -- rather than at the mailbox opening, where every guild-aware addon then
    -- processed the roster for a visit that may never come to this tab.
    -- Before the category pass below, which reads the recent allies.
    if not self._contactsAsked then
      self._contactsAsked = true
      local CS = Contacts()
      if type(CS) == "table" and type(CS.RefreshForVisit) == "function" then
        CS.RefreshForVisit()
      end
    end

    ST.ActivateNativeSendMail()
    -- Drop MailRules' memos before anything asks it a question: opening the
    -- mailbox is the one moment the player's alt list or connected-realm group
    -- can have changed since they were last read.
    if ns.MailRules and type(ns.MailRules.Invalidate) == "function" then
      ns.MailRules.Invalidate()
    end
    -- And Attach by kind's answer for the name in the To box, and what it
    -- kept of the bags, whose news this tab did not hear while hidden (18b).
    if ST.Kind then
      ST.Kind.ownTo = nil
      ST.Kind.Forget()
    end
    ST.RefreshAttachmentSlots(self)
    ST.SyncCOD(self)
    ST.UpdateSendCost(self)
    ST.SyncSentClock(self)
    ST.UpdateSendGuidance(self)
    -- Favourites can change while this tab is hidden (the recipient manager is
    -- its own window and can sit open beside the mailbox), and so can what any
    -- of the categories hold -- so the dimming is re-decided before the bar is
    -- repainted from it. Timed on the visit's record (Postbox.lua, 5b): the
    -- first read of the contact lists in a session builds them, and the first
    -- frame needs its answer.
    ST.Timed("contacts", RefreshCategoryEmptiness, self)
    RefreshContactBar(self)
    -- The Send button's keys, in the font and width the tab shows at now.
    ST.FitSendHint(self)
    -- Whatever went stale while the tab was hidden, plus the bag pass.
    Invalidate(self, "bags")
    -- The side rack, where it is chosen (Core/KindLine.lua).
    if ns.KindLine then ns.KindLine.PanelShown(self) end
  end)

  panel:SetScript("OnHide", function(self)
    for i = 1, #VISIBILITY_EVENTS do self:UnregisterEvent(VISIBILITY_EVENTS[i]) end
    -- Rows a press's last mail left held for the pointer on Send go with
    -- the tab (ST.HoldSettle); OnShow draws the slots afresh. A run still
    -- going keeps its own.
    if self._holdLeave then ST.HoldEnd(self, true) end

    CloseOtherLists(self)
    ST.LeaveSendTab()
    -- Never leave C.O.D. / attached money armed on a tab the user has left. Any
    -- send sets both explicitly anyway, so this costs nothing and closes the
    -- window where an abandoned draft could influence a later mail.
    ClearSendMailMoneyState()
    -- Drop every scrap of extra window height this screen asked for -- the
    -- attachment row and the message extension both -- so the collect screen
    -- and the saved base size are not left inflated. The shell drops them too
    -- on a tab switch; this covers every other way the panel can be hidden.
    local UI = ns.MailboxUI
    if UI and UI.SetMessageExtraHeight then UI.SetMessageExtraHeight(0) end
    if UI and UI.SetAttachmentRows then UI.SetAttachmentRows(1) end
    -- The SLACK deliberately survives being hidden: it is what the user decided
    -- to scroll rather than see, and coming back to a screen they had made
    -- deliberately short must not undo that. It decays with the text on its own
    -- (section 16b), and a fresh draft clears it outright (ST.Reset).
    -- The side rack goes with the tab (Core/KindLine.lua).
    if ns.KindLine then ns.KindLine.PanelHidden() end
  end)
end

function ST.Build(parent)
  local panel = CreateFrame("Frame", nil, parent)
  panel:SetAllPoints()

  BuildRecipientField(panel)
  BuildContactBar(panel)

  panel.SuggestFrame = CreateSuggestionPopup(panel)

  -- Recipient input behaviour. Suggestions are only offered for text the player
  -- typed; the guidance line follows EVERY change, including the SetText that
  -- picking a name performs -- and including the inline completion's own, which
  -- is exactly right: the guidance, the postage and the Send button all describe
  -- the name that is VISIBLE, which is the one that would be written to.
  panel.ToBox:SetScript("OnTextChanged", function(self, userInput)
    if userInput and not panel._acGuard then
      NoteRecipientEdit(panel, self)
      ScheduleSuggestions(panel)
    end
    ST.UpdateSendGuidance(panel)
    -- The pin follows the box (19a).
    ST.Pin.PaintKey(panel.PinKey)
  end)
  panel.ToBox:SetScript("OnTabPressed", function() RecipientTabPressed(panel) end)
  -- Two stages: cancel the completion, then -- with nothing left to cancel --
  -- the field's own Escape, which PrepareEditBox set to ClearFocus.
  panel.ToBox:SetScript("OnEscapePressed", function(self)
    if RecipientEscapePressed(panel) then return end
    self:ClearFocus()
  end)
  -- Enter is "done, next field", as it is in the client's own send frame.
  -- Whatever the box holds -- typed, completed or taken by Tab -- is the
  -- answer; moving focus drops the selection and, after its grace, the popup.
  panel.ToBox:SetScript("OnEnterPressed", function()
    -- Ctrl+Enter sends from any field of the draft, while its option is on (8b).
    if ST.CtrlEnter(panel) then return end
    -- The completion in the box is the answer, and Enter makes it the
    -- proper one: the row taken whole -- capitalised, realm and all -- so
    -- the name in the box is visibly the name the mail will carry.
    if CompletionShowing(panel) and panel._acIndex and not panel._acTaken then
      TakeRow(panel, panel._acIndex)
    end
    if panel.SubjectBox then panel.SubjectBox:SetFocus() end
  end)
  panel.ToBox:SetScript("OnEditFocusGained", function(self)
    if self:GetText() ~= "" then self:HighlightText() end
    RefreshSuggestions(panel)
  end)
  panel.ToBox:SetScript("OnEditFocusLost", function()
    -- A short grace, so a click on a suggestion lands before the popup goes.
    local token = (panel._suggestToken or 0) + 1
    panel._suggestToken = token
    C_Timer.After(SUGGEST_GRACE, function()
      if panel._suggestToken == token then panel.SuggestFrame:Hide() end
    end)
  end)

  -- Subject
  local subjectLabel = CreateFieldLabel(panel, panel.ContactBar, "BOTTOMLEFT",
                                        0, -K.SUBJECT_LABEL_GAP, L["LABEL_SUBJECT"])
  panel.SubjectWrap, panel.SubjectBox = CreateFieldRow(panel, subjectLabel, false)
  -- The server's own cap (Blizzard's send frame uses the same number). Typed
  -- or pasted overflow is truncated here instead of failing the whole send
  -- with nothing but a generic error to explain it.
  panel.SubjectBox:SetMaxLetters(64)
  panel.SubjectPlaceholder = AttachPlaceholder(panel.SubjectWrap, panel.SubjectBox,
                                               L["DEFAULT_NO_SUBJECT"], false)
  panel.SubjectBox:SetScript("OnTextChanged", function(self)
    self._placeholder:SetShown(self:GetText() == "")
    -- The line saying what went stands only over the draft the send left.
    if ST.sent.line then Invalidate(panel, "guidance") end
    -- The pin follows the box (19a).
    ST.Pin.PaintKey(panel.SubjectPinKey)
  end)
  -- Its pin, inside the box at its right end (ST.Pin.Build).
  ST.Pin.Build(panel, ST.Pin.SUBJECT)
  panel.SubjectBox:SetScript("OnEditFocusGained", function(self)
    if self:GetText() ~= "" then self:HighlightText() end
  end)
  panel.SubjectBox:SetScript("OnEnterPressed", function()
    if ST.CtrlEnter(panel) then return end
    if panel.BodyBox then panel.BodyBox:SetFocus() end
  end)

  -- Message label. The field itself is built after the bottom bands, because it
  -- absorbs whatever height they leave.
  panel.MessageLabel = CreateFieldLabel(panel, panel.SubjectWrap, "BOTTOMLEFT",
                                        0, -K.BAND_GAP, L["LABEL_MESSAGE"])

  BuildAttachmentArea(panel)
  BuildMoneyRow(panel)
  BuildSendControls(panel)

  panel.BodyWrap, panel.BodyBox = CreateFieldRow(panel, panel.MessageLabel, true)
  -- The server's body cap, same number as Blizzard's send frame.
  panel.BodyBox:SetMaxLetters(500)
  -- Plain Enter is a new line, as it should be in a message; the chosen
  -- keys (Ctrl+Enter unless another is picked, 8b) send, from here as from
  -- the other two fields, while their option is on. (The line break the
  -- keypress adds, whichever keys, is trimmed with the rest of the draft's
  -- edges on send.)
  panel.BodyBox:SetScript("OnEnterPressed", function()
    ST.CtrlEnter(panel)
  end)
  -- The body's vertical anchors belong to one function, which is also where the
  -- message box's hard minimum is enforced.
  ST.ApplyBodyBounds(panel)
  -- Every pixel a taller window adds lands in the message box, and a window that
  -- somehow got shorter than the derived floor still cannot crush it.
  --
  -- The panel fills the window, so its OnSizeChanged IS the window's resize
  -- path -- a drag on the grip, a programmatic SetSize, the extra height a
  -- second row of attachments asks for. Every list this screen can open is
  -- anchored to something that has just moved and sized to a width that has
  -- just changed, so all three are closed rather than left hanging at their
  -- old geometry. Nothing here reopens: CloseListsForResize cancels the
  -- debounced type-ahead pass as well, and re-laying the body out cannot ask
  -- for a list. See the note in CloseListsForResize about the To: box.
  panel:SetScript("OnSizeChanged", function(self)
    ST.ApplyBodyBounds(self)
    CloseListsForResize(self)
    ST.FitSendHint(self)
  end)
  panel.BodyPlaceholder = AttachPlaceholder(panel.BodyWrap, panel.BodyBox,
                                            L["DEFAULT_BODY"], true)
  panel.BodyBox:SetScript("OnTextChanged", function(self)
    self._placeholder:SetShown(self:GetText() == "")
    -- The message just changed shape -- a line typed, a line deleted, a paste --
    -- so ask the window for the height it now needs. Coalesced onto the next
    -- frame because the edit box has not re-measured itself yet, and because a
    -- held key must not cost a resize per repeat.
    Invalidate(panel, "body")
    if ST.sent.line then Invalidate(panel, "guidance") end
  end)
  panel.BodyBox:SetScript("OnEditFocusGained", function(self)
    if self:GetText() ~= "" then self:HighlightText() end
  end)

  InstallEvents(panel)

  return panel
end
