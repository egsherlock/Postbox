# Combat Taint Issue — Mailbox open/close in combat (retail 12.0+)

> Status: **known, benign, unresolved.** The addon is fully functional. These are
> log-only errors that occur **only** when opening/closing the mailbox **while in
> combat**. Documented here so a future fix attempt doesn't start from zero.
>
> Last investigated against **Interface 120001 (The War Within / "Midnight" 12.0.x)**.
> Committed working state at time of writing: `e8f6999`.
>
> **Re-checked for 12.1 (Curse of Ula'tek, 2026-08-11, Interface 120100).** The 12.0.5 /
> 12.0.7 / 12.1 API change lists contain **no** changes to the mail APIs, the UI-panel
> functions (`SetUIPanelAttribute`, `UpdateUIPanelPositions`, `HideUIPanel`), or
> `PlayerInteractionFrameManager`. 12.1's addon work is the aura "disarmament"
> (`AuraContainer`/`AuraButton`, forbidden aura buttons), which Postbox does not touch.
> So everything below still stands unchanged — no new taint vectors.
>
> **§7 fix #3 is now implemented** (see §7). Two taint sources are gone with it: the
> close no longer writes to `MailFrame` at all, and the `MailFrame:HookScript("OnShow", …)`
> that tainted the frame at login has been removed. `MailFrame:SetAlpha(0)` on open
> remains, so **the in-combat open error is unchanged** — see the "important caveat" in
> §7 #3.
>
> **The grid reservation is removed (2026-11-11, GitHub issue 5).** Its
> `UpdateUIPanelPositions` call tainted Blizzard's panel manager for the session, which
> on WoW Forever broke the bank out of combat. §4 has the mechanism. Postbox writes
> nothing to the panel layout.
>
> **The room beside the window is back by another road (2026-11-11).** While docked,
> Postbox makes the invisible `MailFrame` as wide as its own window (`MailFrame:SetWidth`,
> a widget setter like the `SetAlpha(0)`), and the manager, which measures a panel by its
> frame when no `width` attribute is set, leaves the room the next time it lays out on
> its own. No attribute, no table write, no manager call. §4 has the source lines, what it
> does and does not cover, and the one thing only the game can confirm.
>
> **With docking off, the same width the other way (2026-11-28).** The invisible
> `MailFrame` stood at the game's 338 in the left slot, so a window opened beside the
> mailbox (the character sheet) landed 370 units right of where it would with no mailbox,
> beside an empty space. With docking off Postbox now makes it 1 unit wide, by the same
> setter under the same combat rule, and keeps it so between visits (never before the
> session's first mailbox). The window lands at 49 instead of 16; the 33 left are the
> manager's own spacing (32) and the 1. §4 has the numbers.
>
> **Correction to an earlier note here.** `FrameScriptObject:CanBeAccessedInContext` and
> `HasAccessConstraints` (12.1; absent on live 12.0.7) are **not** the taint probe this
> header once hoped for.
> * Both are declared `SecretReturnsForAspect = { Enum.SecretAspect.ObjectSecurity }`, so
>   in tainted execution — exactly when you would want to ask — the returned boolean can
>   be a **Secret value**, and branching on a secret raises. Any use needs an
>   `issecretvalue()` / `canaccessvalue()` guard, never a bare `if`.
> * They answer *"is this object forbidden / access-restricted"*, **not** *"will
>   `HideUIPanel` on it be blocked right now"*. They are not a substitute for
>   `InCombatLockdown()` and they cannot tell you whether a frame is tainted.
>
> They do replace `CanAccessObject`, which was never a C API in the first place: it was a
> plain FrameXML global, `function CanAccessObject(obj) return issecure() or not obj:IsForbidden() end`,
> in `Blizzard_DebugTools/DebugObjectUtil.lua` — a file 12.1 deletes, with Blizzard's own
> call sites migrated to `obj:CanBeAccessedInContext()`. Postbox does not use it.

---

## 1. Symptoms

Two distinct errors, both only in combat, both rooted in the same cause.

### A. Opening the mailbox in combat (after the first open)

```
[ADDON_ACTION_BLOCKED] AddOn 'Postbox' tried to call the protected function 'SendMailFrame:Hide()'.
[C]: in function 'Hide'
[Blizzard_MailFrame/MailFrame.lua]:140: in function 'MailFrameTab_OnClick'
[Blizzard_MailFrame/MailFrame.lua]:65: in function 'showFunc'
[Blizzard_UIPanels_Game/Shared/PlayerInteractionFrameManager.lua]:246: in function 'ShowFrame'
[Blizzard_UIPanels_Game/Shared/PlayerInteractionFrameManager.lua]:284: in function <...PlayerInteractionFrameManager.lua:281>
[C]: in function 'TurnOrActionStop'
[TURNORACTION]:4: in function <[string "TURNORACTION"]:1>
```

Key fact: **the stack is 100% Blizzard code.** No Postbox frame appears in it.
The function being blocked (`SendMailFrame:Hide()`) is called by Blizzard's own
mailbox-open path. It is blamed on Postbox because Postbox **tainted `MailFrame`
earlier**, and Blizzard's code touches `MailFrame` here.

The mailbox still opens — `SendMailFrame:Hide()` is just hiding an already-hidden
sub-frame, so the failed call has no visible effect.

### B. Closing the mailbox with ESC in combat

`Interface action failed because of an AddOn` (red `UIErrorsFrame` text in chat).
Closing with the **close button does not** produce this — see §4.

---

## 2. The decisive diagnostic

Run after a fresh `/reload` (a reload wipes all taint for the session):

| Step | Result |
|---|---|
| Enter combat, open mailbox for the **first time** in combat | **Clean — no error** |
| Close it (still in combat), open it **again** | **Error appears** |
| Then ESC-close | **"Interface action failed"** |

This isolates the cause precisely:

- The **first** open is clean because `HookScript` runs our `OnShow` handler **after**
  Blizzard's original. So Blizzard's `MailFrameTab_OnClick → SendMailFrame:Hide()`
  executes on a still-clean `MailFrame` first. *Then* our hook runs and taints it.
- Our hook calls `HideMailFrame()` → `MailFrame:SetAlpha(0)`. **That insecure write
  taints `MailFrame`** for the rest of the session.
- The **second** open: Blizzard's `MailFrameTab_OnClick` reads the now-tainted
  `MailFrame`, the execution becomes tainted, and `SendMailFrame:Hide()` (a protected
  op in combat) is blocked.
- Same tainted `MailFrame` is why ESC-close (which routes through the interaction
  manager and touches `MailFrame`) then fails.

Crucially, in this combat-only test the **grid space-reservation was NOT involved**
— it is deferred while in combat (see §4). The hide alone reproduced it.

> **Run it without other addons that write to `MailFrame`.** A combat-open taint
> test is a test of Postbox only on a client where nothing else touches the mail
> frames. **atrocityEssentials** (part of the atrocityUI setup) does, at login,
> before any mailbox is opened (read 2026-09-30):
> * `QoL/MoveFrames.lua:112-119` lists `MailFrame` with `SendMailFrame`,
>   `MailFrameInset` and `OpenMailFrame` as movable frames, and `:537-543` calls
>   `SetMovable`, `SetClampedToScreen` and `EnableMouse` on each and hooks their
>   `OnMouseDown` / `OnMouseUp` scripts (`SecureHookScript`, i.e. `HookScript`).
> * `Skinning/Frames/Mail.lua:53-56` skins `MailFrame` itself (`S.Frame`, a strip
>   and backdrop), `:100-108` strips `SendMailFrame` and post-hooks
>   `SendMailFrame_Update`, `OpenMail_Update` and `InboxFrame_Update`, and `:176`
>   registers all of it to run early (`S:RegisterEarly`).
>
> Every one of those is an insecure write to the frames §3.1 says a write taints
> for the session. So on a machine with atrocityEssentials loaded,
> `ADDON_ACTION_BLOCKED` on an in-combat open says nothing about Postbox either
> way — the blame lands on whichever addon's taint reached the blocked call.
> Disable it (and any other mail skin or frame mover) for the test.

---

## 3. Background a fixer needs: WoW taint + the 12.0 mail rework

### 3.1 The taint model (the part that actually matters here)

- Execution starts **secure** when triggered by a hardware event (keypress, click).
- When **insecure** (addon) code runs in that path, or writes to a frame, taint spreads.
- **Writing to a frame from insecure code taints that frame** (the object), and the
  taint **persists for the whole session** (until `/reload` or relog).
- When **secure** code later **reads or uses a tainted frame/value**, the secure
  execution becomes tainted too.
- A **protected action** (e.g. `Show`/`Hide`/`SetPoint` on a protected frame, or
  setting protected attributes) called from a tainted execution is **blocked** —
  but **only while `InCombatLockdown()` is true**. Out of combat the same code runs
  fine (which is why everything works peacefully and only combat trips it).
- `ADDON_ACTION_BLOCKED` fires and names the addon whose taint reached the blocked call.
- `securecall()` and `hooksecurefunc()` isolate taint from the secure caller.
  **`frame:HookScript()` does not** — our hook’s writes taint the frame itself.

Practical consequence for us: **any** insecure write to `MailFrame` (`SetAlpha`,
`Hide`, `SetUIPanelAttribute`, `SetPoint` on `MailFrame` itself, etc.) permanently
taints it, and the **next in-combat** mailbox open/close then fails inside Blizzard’s
own code.

### 3.2 What changed in 12.0 (why this is "new")

- The mailbox is now a **player interaction** driven by
  `Blizzard_UIPanels_Game/Shared/PlayerInteractionFrameManager.lua`
  (`Enum.PlayerInteractionType.MailInfo`, numeric value **17**).
- Opening it goes `TurnOrActionStop → PlayerInteractionFrameManager:ShowFrame →
  showFunc → MailFrameTab_OnClick`. That Blizzard chain **reads/writes `MailFrame`
  and `SendMailFrame`** as part of normal open, so any prior taint on those frames
  detonates here.
- These interaction frames are more strictly secured than the pre-11.0 `UIPanel`
  era. Touching them from an addon is far more taint-sensitive than it used to be.
- The mailbox close also runs through the interaction manager (fires
  `PLAYER_INTERACTION_MANAGER_FRAME_HIDE` with arg 17 / `MailInfo`, and `MAIL_CLOSED`).

---

## 4. Where Postbox touches `MailFrame` (the taint sources)

All in `Core/MailboxUI.lua` unless noted. Postbox’s whole design = hide the native
`MailFrame` and overlay our own window, which inherently means writing to `MailFrame`.

| Write | Function | When | Taints? | Combat-guarded? |
|---|---|---|---|---|
| `MailFrame:SetAlpha(0)` | `HideNativeMailFrame` | every open | **yes** (confirmed culprit) | no — runs always |
| `frame:SetPoint("TOPLEFT", MailFrame, ...)` | `DockToSlot` (grid positioning) | open | **no** — anchoring *our* frame to MailFrame only reads MailFrame; does not taint it | n/a |
| `hooksecurefunc(MailFrame, "SetAlpha", …)` | `HideNativeMailFrame` (once, first open) | first open | **no** new taint — a secure post-hook; the original runs untouched and the hook runs after it. The frame is already tainted by the `SetAlpha(0)` above, and the hook's own re-zero is that same write again | no — a `SetAlpha` on a protected frame is not a combat-protected call |
| `MailFrame:SetWidth(w)` | `SyncSlotWidth` (section 4), from `ApplyWindowLayout`, the drag's start, `OnMailClosed` | docked open, a resize's end, a scale change, the docking switch; given back at undock, drag and close. With docking off: 1 unit, from the session's first mailbox open (or the switch turned off after it) and kept between visits; given back when docking is turned on (the docked rule then applies) and on a visit Postbox steps aside from (`UI.StepsAside`) | the same class of write as `SetAlpha(0)`: a widget setter, no Lua value stored, nothing of the manager's run. See "The room beside the window" below | **yes, skipped**: `SetWidth` is `IsProtectedFunction`, so in combat nothing is written either way and the width stands until the next layout out of combat |

**Removed by §7 fix #3** (kept here because the reasoning matters if anyone reinstates them):

| Was | Where | Why it is gone |
|---|---|---|
| `HideUIPanel(MailFrame)` (calls `UpdateUIPanelPositions`) | `CloseMailbox`, out of combat | `CloseMail()` is now the whole close, in combat and out. Blizzard's own `MailFrame_Hide` reaches the *same* `HideUIPanel(MailFrame)` from secure execution, so the panel is still released — without the taint. |
| `MailFrame:SetAlpha(1)` + `MailFrame:Hide()` | `OnMailClosed`, out of combat | Blizzard performs the hide. Restoring alpha only to hide again bought a "tidy" state nothing reads, and made the frame visible at a moment when re-hiding it is not guaranteed to be allowed. |
| `MailFrame:HookScript("OnShow", …)` | `UI.Initialize` | Installing a script handler on a protected frame from insecure code is itself a write to it — this tainted `MailFrame` at **login**, before any mailbox was opened. It was also redundant: `MAIL_SHOW` and `PLAYER_INTERACTION_MANAGER_FRAME_SHOW` are both registered, both call `OnMailShow`, and Blizzard's only route to showing `MailFrame` is `PlayerInteractionFrameManager:ShowFrame → MailFrame_Show`, which that interaction event drives. |
| `SetUIPanelAttribute(MailFrame,"width",..)` + `UpdateUIPanelPositions(MailFrame)` | `ReserveGridWidth` (grid space-reservation), every docked open, deferred in combat to `PLAYER_REGEN_ENABLED` | It tainted the **panel manager itself**, not just `MailFrame`, and that broke other windows out of combat (GitHub issue 5, WoW Forever: open and close a mailbox, then the bank refuses `PurchaseBankTab()`). `UpdateUIPanelPositions` sets attributes on Blizzard's `FramePositionDelegate`, whose `OnAttributeChanged` then runs the whole layout pass with Postbox's taint and writes the delegate's own fields from it (`self.updatingPanels`, set and cleared on every pass; the layout offsets `CENTER_OFFSET`/`RIGHT_OFFSET`). Every later `ShowUIPanel` reads those fields first (`RepairUIPanelState` checks `updatingPanels`), so the next window shown through the manager runs its `OnShow` tainted; each later pass reads the tainted flag and writes it back tainted, so a close does not clean it. The Forever bank calls `C_Bank.PurchaseBankTab` from `OnShow` for a character's free first tab and is refused. Retail runs the same manager code and is tainted the same way; its bank's `OnShow` happens to call nothing protected. Docking does not need it: `DockToSlot` anchors Postbox's own frame. The room other panels leave for Postbox's extra width now comes from `MailFrame`'s own width (the `SetWidth` row above, and the notes below). |

Notes:
- **Grid positioning (`DockToSlot`) is taint-free** and is all docking does now.
  The "window opens where the mailbox is / snaps after resize" behavior is this.
- **Grid space-reservation is gone** (removed for GitHub issue 5, see the table
  above). Postbox writes nothing to the panel layout: no attribute, no call into
  the manager. The writes to a Blizzard frame left are `MailFrame:SetAlpha(0)` and
  `MailFrame:SetWidth` (Postbox's width while docked, 1 unit with docking off). `SetAlpha(0)` taints `MailFrame` alone: the
  panel manager never reads `MailFrame`'s alpha, it stores and moves the frame by
  reference, and after the mailbox closes `MailFrame` sits in no panel slot. That is
  why the issue's reporter could keep it and still use the bank. The width is the
  subject of the next note. `MailboxUI.lua` consults `InCombatLockdown()` in one
  place, to skip the width write in combat. Since 2026-11-12 one thing waits for
  `PLAYER_REGEN_ENABLED`: when that write was skipped while it would have changed
  something (the mailbox open and docked, a width Postbox set still to be given
  back: an undock, a drag off the slot or a close in combat, or with docking off the
  1-unit width not yet set), Postbox listens for it
  on its own event bus, and at combat's end syncs the width once as things then
  stand (`UI.SyncAfterCombat`, the same `MailFrame:SetWidth`, or the width given
  back) and stops listening. No attribute, no panel-manager call, nothing written in
  combat.
- **The room beside the window (2026-11-11), and why it is clean.** `MailFrame` is
  `{ area = "left", pushable = 0 }` in `UIPanelWindows` (both clients,
  `Mainline/UIPanelWindows.lua:21`; line numbers below are retail's). The manager
  places a panel beside it (the
  center slot: character sheet, dressing room, guild and communities, group finder,
  professions book, the pushable ones) at
  `centerOffset = leftOffset + GetUIPanelWidth(frame) + xOff`
  (`Shared/UIParentPanelManager.lua:635`, both clients), and
  `GetUIPanelWidthUnscaled` reads `GetUIPanelAttribute(frame, "width") or frame:GetWidth()`
  (`:935`; `GetUIPanelWidth` multiplies by `frame:GetScale()`, `:951`). The
  attribute is `nil` unless someone writes it: `SetFrameAttributes` copies only the
  `UIPanelWindows` entry, which declares no width. So with no attribute the manager
  measures the frame itself, and Postbox, while docked, makes the invisible frame as
  wide as its own window (`SyncSlotWidth` in `MailboxUI.lua`, converted to
  `MailFrame`'s units under a window scale). The layout runs when Blizzard shows a
  panel: `ShowUIPanel` → `FramePositionDelegate:SetUIPanel("center", frame)` →
  `securecall("UpdateUIPanelPositions", frame)` (`:488`), all from the player's own
  click, so every value in that pass comes from secure code: the attribute read
  (`nil`), the C getter `MailFrame:GetWidth()`, the layout constants. The fault
  removed for issue 5 was Postbox *calling* `UpdateUIPanelPositions`, which ran the
  whole pass, and its writes to the delegate's fields (`self.updatingPanels`,
  `:610`/`:745`) and to `CENTER_OFFSET`/`RIGHT_OFFSET` (`:636`, `:713`), in Postbox's
  execution; nothing of that happens now. In 12.x the API documentation marks
  `GetWidth` `SecretWhenAnchoringSecret` and `SetWidth` `SecretArguments =
  "AllowedWhenUntainted"`: an addon's plain number never makes the width secret.
  Same files on both clients; Forever's manager differs only by its `EventRegistry`
  broadcasts.
  - *Unproven until the game says so:* that the client attaches no taint to a
    widget's geometry set by addon code. That is the documented model (taint lives on
    Lua values and the execution), and the manager already reads `GetWidth`,
    `GetScale` and `GetHeight` of `MailFrame` (alpha set by Postbox) and of panels
    that frame movers scale, on every layout; but only `/console taintLog 2` after a
    docked visit, a character sheet opened beside it and a bank visit can confirm it.
    If it ever shows Postbox in that pass, the same write can be made from a
    restricted snippet (`RestrictedFrames.lua` has `HANDLE:SetWidth`) instead.
  - *What it covers:* a panel shown while the mailbox is open, on both clients,
    out of combat and in it (the read happens in Blizzard's pass whenever it runs).
    *What it does not:* a panel already open when the mailbox opens (the manager
    lays it out before Postbox widens `MailFrame`, and Postbox will not call the
    layout to move it), and a resize while a panel stands beside the window (it
    moves at the next layout). In combat the width is not written (`SetWidth` is
    `IsProtectedFunction`); a docked open in combat keeps the width the frame has
    until combat ends, and a drag off the slot or a close in combat keeps Postbox's
    width until then; at combat's end it is synced once, to Postbox's width if the
    mailbox is still open and docked, else back to the game's.
    A screen too narrow for the wider window plus the panel makes the manager close
    the mailbox, as it did with the old reservation (`CanShowCenterUIPanel`, `:999`).
  - *What else reads `MailFrame`'s width:* no script in its template chain
    (`ButtonFrameTemplate` → `PortraitFrameBaseTemplate`, 338×424) handles
    `OnSizeChanged`; `MailFrame_OnLoad` reads it once, at load, for the tab width.
    Forever anchors `OpenMailFrame` to `MailFrame`'s right edge (Postbox never shows
    it). `MailFrame` has `enableMouse`; widened only to Postbox's width and under
    Postbox's DIALOG window, it catches nothing it did not before, except where the
    invisible frame is taller than Postbox (a strip below the window, as before,
    now as wide as the window).
  - *The house rule.* "Postbox never touches Blizzard's mail code" is kept in the
    sense it has always had here: no Blizzard function, table, attribute or script is
    replaced, hooked or called. It is bent in the way `SetAlpha(0)` already bends it:
    a second widget setter on the frame itself.
  - *With docking off (2026-11-28).* The window is Postbox's own and the game's windows
    should open as if the mailbox were not there. Read against wow-ui-source `live`
    12.1.5 (70961) and `forever` 1.60.1 (71139), same code on both: with no left panel a
    "left"-area window such as the character sheet (`UIPanelWindows`, `area = "left"`,
    no `xoffset`) goes to the left slot at `LEFT_OFFSET + xoffset` = 16
    (`UIParentPanelManager.lua:634`, Forever `:644`); with `MailFrame` there it is pushed
    to the center slot at `centerOffset + xoffset + PANEl_SPACING_X`
    (`:635`/`:679`, Forever `:645`/`:689`), `centerOffset = 16 + GetUIPanelWidth(MailFrame)`.
    The constants are `UIPanelLayoutFrame` attributes (`Shared/UIPanelLayoutFrame.lua`:
    `LEFT_OFFSET = 16`, `PANEl_SPACING_X = 32`), written by nothing outside the manager
    on either client. In UIParent units, at `MailFrame` scale 1: mailbox closed, 16;
    docking off until now, 16 + 338 + 32 = 386; now 16 + 1 + 32 = 49. The 32 cannot go
    without writing the manager's layout attribute or a `UIPanelWindows` entry, and 0
    would save one unit at the cost of a frame with no width. So with docking off,
    `SyncSlotWidth` sets 1 from the session's first mailbox open (never before it: §2)
    and keeps it between visits, so a window already open at a later open, which the
    manager lays out in `MailFrame_Show` before Postbox's open runs, finds it narrow
    too. At the session's first undocked visit such a window keeps the gap until it is
    next laid out; one opened during that visit has none. The true width is kept
    (`slotNativeW`) and given back when docking is turned on (the docked rule then
    widens from it) and on a visit Postbox steps aside from on Forever
    (`UI.StepsAside`, a controller player's visit in Blizzard's own mailbox), the one
    path where the game's mail frame is used instead of Postbox's window; elsewhere it
    stays at alpha 0 (the TSM notice and the options preview never show it). On such a
    visit the width comes back after the game has placed the windows (the manager lays
    out in `MailFrame_Show`, before `MAIL_SHOW` reaches `UI.StepsAside`): on Forever with
    docking off, a gamepad visit after a keyboard one this session, with the character
    sheet open, finds the sheet placed beside a 1-unit `MailFrame` (49), and the game's
    own mailbox, 338 again and shown, overlaps it for that one visit, until the sheet is
    next laid out. *Reasoned from the manager's order (review, 2026-12-01), not seen in
    game.* Docking on
    is unchanged: a headless run of both versions against a stub `MailFrame` and a copy
    of the manager's formula gives identical widths, writes and combat syncs in twelve
    docked scenarios.
  - *What reads a 1-unit `MailFrame`.* On retail `InboxFrame` and `SendMailFrame` have
    fixed sizes (384×512, anchored `TOPLEFT`) and keep them; on Forever both are anchored
    `TOPLEFT` + `BOTTOMRIGHT` and become 1 wide, as they become Postbox's width while
    docked. The template's children anchored to both edges (`TitleContainer`, `Inset`,
    `NineSlice`, the `Bg`) get a negative extent and draw nothing, at alpha 0 anyway. The
    one Lua read of a width it reaches is `SendMailFrame_Update` on Forever
    (`MailFrame.lua:1376`): `areax = SendMailFrame:GetWidth() - 14` then divides by
    `ATTACHMENTS_PER_ROW_SEND - 1` (6), a constant, and places the attachment buttons,
    which Postbox never shows; nothing divides by a width. No `OnSizeChanged` anywhere in
    `Blizzard_MailFrame` or the template chain on either client (Forever's gamepad
    `FrameGlow`/jump hints and page indicators included). `MailFrame_OnLoad` reads the
    width once, at load. Forever's `OpenMailFrame` (anchored to `MailFrame`'s right edge)
    moves with it and is never shown by Postbox. *Only the game can confirm* that a
    1-unit frame draws and lays out as read here, and the taint log as for the docked
    width.
- **Postbox stepping aside instead (assessed, not built).** After a panel is shown
  beside the mailbox, read where it went (`GetUIPanel("center")`) and narrow or move
  Postbox's own window. Forever's manager fires `EventRegistry`
  `"UIParentPanelManager.ShowUIPanel"` / `"…HideUIPanel"` / `"…ForcePanelHide"`;
  retail's fires none, so retail would need `hooksecurefunc("ShowUIPanel", …)`. It
  cannot make the room: the panel lands at `MailFrame`'s right edge plus 32
  (338 + 32 from the window's left), and Postbox's narrowest window is 480, so
  narrowing clears nothing at the default width, and the window already stands at the
  left offset, so moving it left is not possible either. Only a move to somewhere
  else entirely (below, or past the panel) would clear it.
- Every close — close button, ESC, walking away — goes through `CloseMail()` (a
  plain C API that touches no frame), never the `HideUIPanel` path that reads the
  tainted `MailFrame`. Combat no longer changes the close path in any way.
- **Function names in this document have moved on.** `HideMailFrame`/`RestoreMailFrame`
  are `HideNativeMailFrame`/`ShowNativeMailFrame` (the latter no longer exists) and
  `SetMailFrameSpacerWidth` became `ReserveGridWidth`, since removed. Named here so the old names remain
  greppable against the history.

`Core/SendTab.lua`: `ActivateNativeSendMail`/`DeactivateNativeSendMail` used to
`SendMailFrame:Show()/:Hide()` and `PanelTemplates_SetTab(MailFrame, ..)`. **Those
were removed** — they tainted `SendMailFrame`/`MailFrame` and were purely cosmetic
(the native frame is invisible). Right-click-to-attach only needs
`SetSendMailShowing(true)` (a non-frame C API, taint-free). Removing them also fixed
a "needed two ESC presses on the Send tab" bug (the native send name editbox was
auto-focusing on `SendMailFrame:Show()` and eating the first ESC).

`Core/Arrange.lua`, the arrange mode's Escape: **reviewed, correct** (1.50 final
review, 2026-09-30). Out of combat a keyboard frame of Postbox's own, on UIParent and
shown only while the mode is open, hears keys with propagation on (set before it is
ever shown) and keeps only the game-menu key, for one press, when the mode is what that
press would reach; propagation goes back on the next frame, at the key's release, on
show and hide, and at `PLAYER_REGEN_DISABLED`, before the lockdown. In combat, where
`SetPropagateKeyboardInput` is refused to addons, the frame hides for the fight (hiding
our own frame is always allowed) and never calls it. The combat net is the
`UISpecialFrames` swap: the entries naming Postbox's own windows are rewritten in place
to a small frame of ours (no entry shifts, none of Blizzard's is touched) and put back
however the mode ends. `UISpecialFrames` is a plain list that `CloseAllWindows` reads
by name; writing Postbox's own names in it is what every addon registering a window
does. No binding, no `SetOverrideBinding`, no `RegisterGameMenuEscHandler` (which would
taint Blizzard's handler list), and nothing of `MailFrame` or the panel layout.

`Core/WhatsNew.lua`, the Escape of the What's new window and of the update notice
(e16628e): **the arrange mode's pattern, reviewed** (1.50 UI review, 2026-10-12). Out of
combat, while the window or the notice is up, a keyboard frame of Postbox's own, on
UIParent at the window's strata, hears keys with propagation on (set before it is ever
shown) and keeps only the game-menu key, for one press, when the arrange mode's own test
(`AR.EscapeReachesAddOns`: no popup, menu, cast, focused edit box or Blizzard window that
answers first) says that press would reach the addons' windows; the press closes the
window, or answers the notice as OK does, and nothing else. Propagation goes back on the
next frame, at the key's release, on show and hide, and at `PLAYER_REGEN_DISABLED`,
before the lockdown. In combat, where `SetPropagateKeyboardInput` is refused to addons,
the frame hides for the fight (hiding our own frame is always allowed) and never calls
it; Escape is then the client's pass as before, with the window's own name in
`UISpecialFrames` as its net (registered once, as every addon's window is; the notice
is a card on the mail window and goes with it). The frame listens for the two combat
events only while there is something of ours to close. No binding, no
`SetOverrideBinding`, no `RegisterGameMenuEscHandler`, and nothing of `MailFrame` or the
panel layout.

The same frame, and no other, also closes the Postbox windows one at a time (2.0): it is
up, out of combat, while two or more of them are shown, and a kept press hides the top one
(the editors and the bug report, then the options' preview, then the options, then Mail
Memory) with the plain `Hide` the client's pass would give it. The mail window is the
floor: one window alone, the arrange mode, combat and a controller's Escape are the
client's pass as before, which closes everything in one press. The windows' own show and
hide (hooked on Postbox's frames in `Helpers.RegisterEscClose`) keep it in step; nothing
of Blizzard's is read beyond what `AR.EscapeReachesAddOns` already reads.

Before any window, the same frame closes an open popup of Postbox's own (2.0): a
select's list or a menu, the Send tab's contact picker and type-ahead list, a character
list. It is up, out of combat, while one is shown, and a kept press hides the highest
one alone. Each popup registers itself as it is made (`Helpers.RegisterEscPopup`, a
hook on its own show and hide); none is put in `UISpecialFrames`, so in combat Escape
is the client's pass as before. The frame looks no further than the key's name for any
key that cannot be the game-menu key (`AR.MENU_KEYS`).

`Postbox.lua`: Postbox installs no error handler (since 2.1.0; until then an error trap
called `seterrorhandler` and chained the one before, which was never a taint source: the
handler is a plain global function reference). It now only notes the errors it catches
itself (`ns.NoteError`) and reads BugGrabber's list when a report is built, so another
addon's error runs no Postbox code.

---

## 5. What we tried

| Attempt | Outcome |
|---|---|
| Defer `SetMailFrameSpacerWidth` in combat + re-apply on `PLAYER_REGEN_ENABLED` | Stops *our* call erroring in combat, but does **not** fix it — taint from earlier (peaceful) writes persists into combat. **Kept** (committed). |
| `CloseMail()` in combat instead of `HideUIPanel` | Close button works cleanly in combat. **Kept — and since superseded by fix #3, which uses `CloseMail()` unconditionally.** |
| ESC-close: defer `CloseMailbox` off the secure ESC keypath (`OnHide → C_Timer.After(0)`) | Makes ESC actually close the mailbox (it previously orphaned the interaction). **Kept.** |
| Skip touching `MailFrame` in `OnMailClosed` while in combat | **Kept — and since superseded by fix #3, which does not touch it at all.** |
| **Fix #3, implemented in full** — `CloseMail()` always, no `HideUIPanel(MailFrame)`, no `MailFrame:Hide()`, no alpha restore, no `OnShow` hook | Close-side taint gone; behaviour unchanged. Does **not** silence the in-combat open error — see §7 #3. **Kept.** |
| Remove `SendMailFrame`/`InboxFrame`/`PanelTemplates_SetTab` writes from SendTab | Correct cleanup; removed a taint vector and fixed the double-ESC. **Kept.** Did **not** fix the open block (that’s `MailFrame` taint, not `SendMailFrame`). |
| **Secure-handler hide** — `SecureHandlerWrapScript(MailFrame, "OnShow", header, [[ self:SetAlpha(0) ]])` to hide in the secure sandbox (taint-free) | **FAILED / reverted.** `MailFrame` stayed **visible** behind Postbox. See §6. |
| Gutting the grid reservation entirely | Reverted — it’s a wanted, working feature; deleting it was the wrong call. |
| **Removing the grid reservation, for good** (2026-11-11) | GitHub issue 5 showed the cost the earlier revert did not know: the write taints the panel manager, not only `MailFrame`, and breaks other windows **out of combat** (the Forever bank). A layout nicety does not outweigh another window failing. **Kept.** Docking stays (`DockToSlot`). |
| **The room back through `MailFrame`'s own width** (2026-11-11) | `MailFrame:SetWidth` to Postbox's width while docked, given back at close; the manager measures the frame when no attribute is set and leaves the room in its own pass. No attribute, no manager call. **Kept**, pending the in-game taint log (§4). |
| **No room with docking off, through the same width** (2026-11-28) | With docking off the game's 338 left an empty space beside the floating window. `MailFrame:SetWidth(1)` from the session's first open, kept between visits, given back when docking is turned on and on a visit Postbox steps aside from; the gap left is the manager's own 32 plus 1. Docking on unchanged (headless, identical in twelve scenarios). **Kept**, pending the in-game taint log and a look at a 1-unit frame on both clients (§4). |

The committed state (`e8f6999`) keeps every feature and all the *partial* combat
guards above; it accepts the residual log noise.

---

## 6. Why the secure-handler hide failed (leads for next time)

The theory is sound — a snippet running in the restricted/secure environment can
call `SetAlpha` **without tainting** the frame. But our attempt left `MailFrame`
visible. Unverified hypotheses, in rough order of likelihood:

1. **The interaction manager fades `MailFrame` in.** If `ShowFrame`/`showFunc`
   drives an alpha animation (or sets alpha) **after** `OnShow`, our single
   `OnShow` `SetAlpha(0)` is overridden. The *old insecure* hide "worked" only
   because it brute-forced `SetAlpha(0)` from **many** triggers (`OnMailShow`,
   `UI.Show`, `MAIL_SHOW`, `PLAYER_INTERACTION_MANAGER_FRAME_SHOW`, the OnShow
   hook), re-applying after the fade. A one-shot secure snippet can’t do that.
   → **Verify:** does `MailFrame` have an alpha `AnimationGroup` that plays on show?
   Is alpha set in `showFunc` (MailFrame.lua:65) or in `ShowFrame`?
2. **`self` binding in the wrapped snippet.** Confirm whether, in
   `SecureHandlerWrapScript`’s pre/post body, `self` is the **wrapped frame**
   (MailFrame) or the **header**. If it’s the header, `self:SetAlpha(0)` did nothing
   to MailFrame. (Real-world usage suggests `self` = wrapped frame, but confirm.)
   Safer: `header:SetFrameRef("mail", MailFrame)` then `self:GetFrameRef("mail")`.
3. **`SetAlpha` not in the restricted method whitelist** for this frame/context →
   the snippet errors silently (the `pcall` only guards *setup*, not snippet runtime).
4. **Pre- vs post-body ordering.** We used the pre-body (runs before Blizzard’s
   OnShow). Try the post-body (5th arg) so our alpha set is last.

### Things to actually instrument before trying again
Add a temporary `/postbox debug` (or `print`) that, on each `MAIL_SHOW` /
`PLAYER_INTERACTION_MANAGER_FRAME_SHOW` and a frame or two later, logs:
`MailFrame:GetAlpha()`, `MailFrame:IsShown()`, `MailFrame:IsProtected()`,
`issecurevariable(MailFrame, ...)` if useful, and whether a show animation exists.
Flying blind on secure-handler internals is what cost us rounds here.

---

## 7. Candidate fixes (with trade-offs)

1. **Accept the noise (current).** Zero risk, all features. Errors only when
   opening/closing the mailbox mid-combat (rare).

2. **Secure-handler hide, done properly.** Fixes the `SetAlpha` taint cleanly and
   keeps every feature. Needs the §6 investigation (likely must defeat/disable a
   fade-in and/or re-apply). Note: this fixes the **hide** taint only — a *peaceful*
   open still runs the reservation `SetUIPanelAttribute` write, which also taints,
   so peaceful-open-then-combat could still error unless reservation is addressed too.

3. **Make the close fully taint-free.** ✅ **IMPLEMENTED.**

   What changed, all in `Core/MailboxUI.lua`:
   - `CloseMailbox` is now `CloseMail()` unconditionally — in combat and out. If a
     client ever stops exporting that global it falls through to
     `C_PlayerInteractionManager.ClearInteraction(Enum.PlayerInteractionType.MailInfo)`,
     and only if *both* are missing does it reach a last-ditch `HideUIPanel(MailFrame)`,
     which cannot happen on a client that can open a mailbox at all. The old
     `if not MailFrame then return end` guard is gone: neither `CloseMail` nor
     `ClearInteraction` needs the frame, and bailing on a missing one would have left
     the interaction orphaned.
   - `OnMailClosed` no longer touches `MailFrame`. The `SetAlpha(1)` + `Hide()` pair
     and the in-combat `SetAlpha(0)` (which re-set an alpha that was already 0) are
     both gone; `ShowNativeMailFrame` was deleted with them. The frame stays at alpha
     0 for the session, which is what the next open wants anyway, and a `/reload`
     restores it.
   - `MailFrame:HookScript("OnShow", …)` is gone from `UI.Initialize` (see §4).

   Everything else is preserved: the close button, ESC (still deferred a frame off
   the secure keypath with `C_Timer.After(0)`), walking away, and the deferred grid
   reservation.

   *Why it is behaviour-neutral*, traced through the shipped Blizzard source
   (12.0.7.68887): `MailFrame`'s XML `OnHide` handler
   (`Blizzard_MailFrame/MailFrame.xml:864-872`) calls `CloseMail()` itself, then
   `HideUIPanel(OpenMailFrame)`, clears the three send-mail edit boxes, plays the
   close sound and calls `SetSendMailShowing(false)`. `CloseMail()` ends the
   interaction, which fires `PLAYER_INTERACTION_MANAGER_FRAME_HIDE`;
   `PlayerInteractionFrameManagerMixin:HideFrame`
   (`PlayerInteractionFrameManager.lua:253-273`) looks up
   `[Enum.PlayerInteractionType.MailInfo] = { frame = "MailFrame", hideFunc = "MailFrame_Hide" }`
   and calls `MailFrame_Hide()`, which is `HideUIPanel(MailFrame)`
   (`Blizzard_MailFrame/MailFrame.lua:71-76`) plus `C_ChatInfo.CancelEmote()` and
   `CloseAllBags()`. So the two paths **converge on the same `HideUIPanel(MailFrame)`**;
   the only difference is whether *we* call it (insecure, taints) or Blizzard's own
   secure handler does (does not). The feared "out-of-combat close leaving the UIPanel
   layout engine confused" does not materialise — the panel is released, by Blizzard,
   on the same frame.

   *What to watch for in game.* Close with the X, then open the character sheet or
   the bags: do other UI panels sit correctly, or offset as if an invisible window
   were still docked? (That is the one real risk and the thing that would disprove
   the convergence above.) Close with ESC: does the mailbox actually shut, and does
   the emote/close sound still play? Reopen in the same session: does `MailFrame`
   stay invisible now that the alpha is never restored?

   *The important caveat.* This removes the **close-side** taint only. §2's decisive
   diagnostic pinned the session-poisoning write on the **open-side**
   `HideNativeMailFrame()` → `MailFrame:SetAlpha(0)`, which still runs on every open,
   plus the reservation `SetUIPanelAttribute` in §4. So #3 does **not** stop the
   `ADDON_ACTION_BLOCKED` on an in-combat open, and it was never going to. It is
   hygiene, and a prerequisite for a real fix.

4. **Reservation without tainting `MailFrame`.** The space reservation is the one
   piece that *cannot* be done in a secure snippet (`SetUIPanelAttribute` /
   `UpdateUIPanelPositions` aren’t in the restricted env). Options:
   - Register **our own** `PostboxFrame` in `UIPanelWindows` so *it* reserves space,
     instead of overriding `MailFrame`’s width. But `ShowUIPanel`/`HideUIPanel` are
     protected in combat, and this changes our window’s whole lifecycle — significant
     rework, needs care.
   - Accept that reservation ⇒ taint, and make it a user toggle ("reserve space —
     may log a harmless error if you open the mailbox in combat").

5. **Cover instead of hide.** Don’t write to `MailFrame` at all; place an opaque
   frame *we* own, sized to `MailFrame`’s rect (reading its size is taint-free),
   between `MailFrame` and Postbox. Fully taint-free. Risk: where `MailFrame` extends
   past Postbox (it can be taller than the default 440px window), the cover shows as
   a plain rectangle — needs visual care, and must track MailFrame’s size/position.

6. **Replace the interaction frame.** ⭐ **Viable, and the strongest lead in this
   document.** Worth a spike before any more effort goes into #2.

   The earlier reading — "`InteractionManagerFrameInfo` is file-local, there is no
   registration function, dead end" — is true as far as it goes and **misses how the
   handlers are resolved**. The entry is declared with *string* names:

   ```lua
   [Enum.PlayerInteractionType.MailInfo] = {
       frame = "MailFrame", showFunc = "MailFrame_Show", hideFunc = "MailFrame_Hide"
   },
   ```

   and `ShowFrame` / `HideFrame` resolve them **lazily out of `_G` on first use**,
   caching the result back into the table
   (`PlayerInteractionFrameManager.lua:241-247`, `:265-271`):

   ```lua
   if type(frameInfo.showFunc) == "string" then
       frameInfo.showFunc = _G[frameInfo.showFunc];
   end
   ```

   So replacing the globals `MailFrame_Show` and `MailFrame_Hide` before the first
   mailbox interaction of the session makes the manager call **our** functions, and
   `MailFrame` is **never shown at all**. No hook of the manager, no `SetAlpha`, no
   `Hide`, no `HookScript` — every §4 taint source except the grid reservation
   disappears at once. Our replacement runs as tainted code called from secure
   execution, which does not taint `MailFrame` (we never touch it) and is fine as long
   as the replacement does nothing protected, which it need not.

   **Costs, all of which need deciding before anyone builds this:**
   - **Timing is one-shot.** The replacement must be installed before the first
     `ShowFrame` for `MailInfo`; after that the table holds a function reference and
     swapping the global does nothing. `PLAYER_LOGIN` is early enough.
   - **It is an unsupported de-facto mechanism**, not an API. It can break on any
     patch, and it is hostile to other addons that `hooksecurefunc("MailFrame_Show", …)`
     — chain to the original rather than discarding it if that matters.
   - **Blizzard's own mailbox setup stops running.** `MailFrame_Show`
     (`Blizzard_MailFrame/MailFrame.lua:52-68`) does `ShowUIPanel(MailFrame)`,
     `C_GuildInfo.GuildRoster()` when the roster is empty, `OpenAllBags(MailFrame)`,
     `SendMailFrame_Update()`, `MailFrameTab_OnClick(nil, 1)`,
     `MailFrame_RefreshInbox()` and `C_ChatInfo.PerformEmote("READ")`. Postbox would
     have to re-implement, item by item, whichever of those it wants: it already does
     its own roster request and its own inbox refresh, but the bag-opening and the
     read emote are user-visible. `MailFrame_Hide` (`:71-76`) does `CancelEmote`,
     `HideUIPanel(MailFrame)`, `CloseAllBags`, `SendMailFrameLockSendMail:Hide()` and
     `StaticPopup_Hide("CONFIRM_MAIL_ITEM_UNREFUNDABLE")`.
   - **It kills the grid reservation, and that is the real cost.** The whole mechanism
     (§4) works by overriding the width of a `MailFrame` that is *in the UI-panel
     layout*. If `MailFrame` is never shown there is no slot to reserve and no frame to
     dock against — `DockToSlot` anchors to `MailFrame`'s rect. So this pairs
     **mandatorily** with #4's first option (register `PostboxFrame` in `UIPanelWindows`
     so it reserves its own space), which is the significant rework #4 already flags.

**#6 + #4(own-frame)** is a genuinely taint-free architecture and is strictly better
than the **#2 + #3** combo this document used to propose: it removes the taint at the
source rather than routing around it. It is also more work. #3 is done and was worth
doing either way — it is a prerequisite for both routes.

---

## 8. Key references

- `Core/MailboxUI.lua` — `HideNativeMailFrame` (was `HideMailFrame`), `ReserveGridWidth`
  (was `SetMailFrameSpacerWidth`; removed for GitHub issue 5), `SyncSlotWidth` (the room
  beside the window since), `DockToSlot`, `ApplyWindowLayout`, `CloseMailbox`,
  `OnMailShow`/`OnMailClosed`, `UI.Initialize` (the event registrations).
- `Core/SendTab.lua` — `ActivateNativeSendMail`/`DeactivateNativeSendMail`,
  `SetSendMailShowing`.
- Blizzard: `Blizzard_MailFrame/MailFrame.lua` (`MailFrameTab_OnClick`, `showFunc`),
  `Blizzard_UIPanels_Game/Shared/PlayerInteractionFrameManager.lua` (`ShowFrame`),
  `FrameXML/SecureHandlers.lua` (`SecureHandlerWrapScript`, `SecureHandlerSetFrameRef`,
  `SecureHandlerExecute`, restricted-environment method whitelist).
- APIs: `InCombatLockdown()`, `CloseMail()`,
  `C_PlayerInteractionManager.ClearInteraction(Enum.PlayerInteractionType.MailInfo)`,
  `Enum.PlayerInteractionType.MailInfo` (== 17), `SetSendMailShowing()`,
  `issecurevariable()`.

## 9. One-line summary for future-you

> Postbox hides the native, now-secure `MailFrame` by writing to it (`SetAlpha` on
> open; its width while docked is the other write left). That taints `MailFrame` for the session; Blizzard’s own
> mail open/close code then reads that tainted frame and is **blocked in combat**. The
> grid reservation (`SetUIPanelAttribute` + `UpdateUIPanelPositions`) is gone: it
> tainted the panel manager itself and broke the bank on WoW Forever out of combat
> (GitHub issue 5), so Postbox never writes the panel layout, and docking is
> Postbox anchoring its own frame plus, out of combat, `MailFrame`'s own width set to
> Postbox's, which the manager reads in its own secure pass to leave the room beside the
> window; with docking off that width is 1, so no room is left (§4; confirmed clean only
> once the game's taint log says so). The close side is fully taint-free (§7 #3,
> implemented). The remaining routes for the alpha write are a secure snippet
> (finicky — fights the interaction-manager fade), covering it with our own frame, or
> replacing the globals `MailFrame_Show`/`MailFrame_Hide` before the first mailbox so
> `MailFrame` is never shown at all (§7 #6), which loses the slot docking anchors to.
> Everything works; the errors are combat-edge log noise.

---

## 10. The game's own bags: Postbox stopped running their repaint (2026-11-24)

**Source.** A report from WoW Forever, on the game's own bag windows: the
`ADDON_ACTION_FORBIDDEN` popup naming Postbox on a bag right-click of a potion, out of
combat. The research behind this section read `ContainerFrame.lua` on wow-ui-source
`forever` (1.60.1) and `live` (12.1.5) and every path from Postbox to an item use.

**What was there.** While the Send tab was up, and on leaving it, Postbox called
`ContainerFrame_UpdateAll()` whenever one of the game's own bag frames was on screen,
and walked those frames with `ContainerFrameUtil_EnumerateContainerFrames()` (to find
their buttons and to ask whether any was visible). The repaint only existed to run
Postbox's own hook on each slot (`UpdateItemContextMatching`), which draws the gray and
the padlock, and, on leaving the tab, to let the game set each slot's desaturation back
to "locked or not", which undid the gray Postbox puts on a queued item. Neither client
has a mail item context (`ItemButtonUtil.GetItemContext` has no mail case on either
branch), so nothing the game itself draws on its bags depends on that call.

**Why it had to go.** By the documented taint rules, running Blizzard's bag code from
an addon leaves that addon's name on what the code writes: `ContainerFrameMixin:Update`
writes the frame's `refresh` and `BagItemSearchBox.anchorBag`, `UpdateItems` writes on
every button, the enumerator builds its two frame lists on the first call after they
were cleared, and `EnumerateValidItems` calls `GetBagSize`, which writes `size` when it
is unset. A later bag open by the game reads `self.refresh` first thing
(`if self.refresh then`) and would run as Postbox from there on. Blizzard's own comment
on `SetBagID` ("Prevent bagID from tainting all interaction with items") shows the class
of failure this belongs to.

**What Postbox does now** (`Core/SendTab.lua`, section 17). It finds the game's frames
by name only (`ContainerFrameCombinedBags`, then `ContainerFrame1..N` until the names
run out; `ST.ClientBag`), reads their `Items` list, `size` field and visibility, and
judges the slots itself (`ST.JudgeClientBags`): the Send tab's verdict on each slot in
range, or, off the tab, Postbox's marks cleared and a queued item's gray taken back
(`InventoryLock.UnmarkQueued`, which leaves it gray where the game reports the item
locked, as the game's redraw did). No call into the game's bag code, no enumerator, no
write to a field of the game's other than Postbox's own (`pbLockShade`,
`pbLockOverlay`, `pbQueuedGrey`) and the `hooksecurefunc` on each button's
`UpdateItemContextMatching`, both as before. Right-click-to-attach is untouched (it is
the game's answer to `SetSendMailShowing`).

**Proved headless** (a model of both clients' container code, retail and Forever,
individual and combined bags, a 27/28-step visit): every slot's padlock, gray and
desaturation identical to 1eb28cd at every step; the only difference is Postbox's own
`pbQueuedGrey` flag, now cleared where it used to be left set. EllesmereUI bags,
Baganator and both together (also with EllesmereUI's compat backend): slot dumps
byte-identical. Calls Postbox makes into the game's bag code over the visit: from
hundreds (18 `ContainerFrame_UpdateAll`, 56 enumerator calls, 90 frame `Update`s on
retail's separate bags) to none.

**Not proven.** That this was the popup's cause. The plain right-click path reads only
`bagID` off the button, which Blizzard routes through an attribute, so the last step
from "the bags open under Postbox's name" to "the use is refused" is not in the source.
Only the game's taint log (`/console taintLog 2`) or `issecurevariable(ContainerFrame1,
"refresh")` after a Send-tab visit can say whether the repaint was it. If the log names
Postbox at `ContainerFrameItemButton_OnClick` or `UseContainerItem` instead, the two
post-hooks for the attach queue (section 17's `hooksecurefunc` on both) are next.

**Still standing, for the record.** The post-hooks `hooksecurefunc(button,
"UpdateItemContextMatching", ...)` on every game bag button,
`hooksecurefunc("ContainerFrameItemButton_OnClick", ...)` and
`hooksecurefunc(C_Container, "UseContainerItem", ...)`; Postbox's two textures created
on each game bag button and `icon:SetDesaturated` on its icon (widget calls); and the
error trap in `Postbox.lua`. On that last one, §4 above calls it "not a taint source";
the game calls the installed handler bare from secure code (`CallErrorHandler`,
`assertsafe`, and `xpcall(callback, CallErrorHandler)` in `ContinuableContainer`, which
the bag refresh uses), so after an error caught that way the rest of that run can be
blamed on whichever addon installed its handler last. It is not changed here: removing
it costs the bug report its record of errors raised outside Postbox's event bus.
