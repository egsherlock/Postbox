# PostboxAPI: filling Postbox's Send tab from another addon

Postbox replaces the mailbox's look with its own window and keeps the game's
mail frame hidden; it never shows the game's Send Mail page. An addon that
waits for `SendMailFrame:IsShown()`, or writes `SendMailNameEditBox`, finds
nothing to work with while Postbox is installed. `PostboxAPI` is the way in:
a global table Postbox sets at load (Postbox 2.1.0 and later, Retail and WoW
Forever). It costs nothing until it is called: no frame, no event, no timer.

```lua
local api = _G.PostboxAPI
if api and api.version >= 1 then
  -- Postbox is installed: use it.
end
```

## PostboxAPI.GetMailWindow()

Postbox's mail window while a mailbox is open and the window is up, else
`nil`. A frame to anchor a panel beside, for example
`panel:SetPoint("TOPLEFT", api.GetMailWindow(), "TOPRIGHT", 8, -2)`. Read it
and anchor to it; please do not change it.

## PostboxAPI.PrepareMail(name, subject, stacks)

Fills Postbox's Send tab for `name` with the given bag stacks:

- the Send tab comes up and its To box takes `name`;
- `subject`, when given, goes in the Subject box if that box is empty;
- the stacks go into the attachment slots, and what does not fit waits in
  the Send tab's queue, which sends it after this mail, twelve at a time,
  with the same press of Send (exactly what Alt+right-click on a bag item
  does in Postbox).

The player still checks the mail and presses Send. `PrepareMail` never
sends, never writes gold or C.O.D., and never uses the game's own mail frame.

Arguments:

| | |
|---|---|
| `name` | The character to mail: `"Brannoc"` or `"Brannoc-Realm"`. 2 to 64 characters, no control characters, no `\|` escapes. |
| `subject` | `nil`, or a string of at most 64 characters (no control characters, no `\|` escapes). |
| `stacks` | A list of 1 to 120 tables, one per bag stack: `{ bag = 0, slot = 3, itemID = 2589, count = 20 }`. `bag` and `slot` are required numbers; `itemID` and `count` are optional numbers. |

Each stack is taken only if it is still there as described: the bag is one
of the character's bags (0 to the reagent bag, never the bank), the slot
exists, the item in it has that `itemID` and that `count` where you give
them. A stack that has moved, cannot be mailed (bound), is already attached
or already queued is skipped, never guessed at. Bags are read at the call,
so pass what is in the bags now.

Returns `true, taken, skipped, attached`:

| | |
|---|---|
| `taken` | How many of your stacks went into the attachment slots or the queue. |
| `skipped` | How many were skipped (see above). |
| `attached` | Of `taken`, how many are in this mail's attachment slots as the call returns. The other `taken - attached` wait in the queue and go out with the same press of Send. |

For example, 14 stacks for an empty mail return `true, 14, 0, 12`: 12
attached, 2 queued. A stack the game asks about first (an item you could
still get a refund for) counts in `attached` only once the player has
answered, so until then it is among the `taken - attached`.

Or it returns `false, reason`, and for `"other"` a third value, the name the
mail being written is for, as its To box spells it: `false, "other",
"Gilda Stone"`.

| reason | |
|---|---|
| `"combat"` | The player is in combat. Nothing is attached in combat; call again once it ends. |
| `"closed"` | No mailbox is open, or Postbox's window is not up there. |
| `"busy"` | A mail is being sent, the queue is filling the slots, Postbox is collecting mail, or an item is on the cursor. |
| `"name"`, `"subject"`, `"stacks"` | That argument is not as described above. Nothing was changed. |
| `"other"` | The mail being written already holds items for someone else: they stay theirs. Send it first. The third value names them. |
| `"money"` | The mail being written has gold or a C.O.D. price on it. |
| `"nothing"` | No stack could be taken (all skipped). The Send tab and its To box are filled all the same. |

For every reason but `"nothing"`, nothing in Postbox changed. The words the
player sees are yours: Postbox prints nothing for these calls.

Good to know:

- `"other"` compares names as the game does: case does not matter, a name
  without a realm is on the player's own realm (`"Brannoc"` and
  `"brannoc-YourRealm"` are one character, `"Brannoc-Draenor"` another). On
  WoW Forever pass the full name, `"Abla Stone"`.
- A second call for the same character adds to the mail: what is already
  attached stays, and a stack already attached or queued is skipped, not
  added twice.
- The attachment slots are the game's own send mail, so `GetSendMailItem(i)`
  reads them as usual. You need not count them to word your message:
  `attached` and `taken - attached` are this mail and the queue.
- Each mail the queue sends costs its own postage, and the game fires
  `MAIL_SEND_SUCCESS` for each.
- If your addon loads before Postbox, its `MAIL_SHOW` handler can run before
  Postbox's window is up, and `GetMailWindow()` is then `nil`. Ask again a
  frame later (`C_Timer.After(0, ...)`) before you place a panel.

Example:

```lua
local api = _G.PostboxAPI
if api and api.GetMailWindow() then
  local ok, a, b, c = api.PrepareMail("Brannoc", "Materials", {
    { bag = 0, slot = 3, itemID = 2589, count = 20 },
    { bag = 1, slot = 7, itemID = 2592, count = 12 },
  })
  if ok then
    -- a = taken, b = skipped, c = attached
    print(("%d attached, %d queued for Brannoc: check the mail and press Send."):format(c, a - c))
  elseif a == "other" then
    -- b = whom the mail being written is for
    print(("This mail already has items for %s: send it first."):format(b))
  else
    print("Postbox said: " .. a)
  end
end
```

Questions, or something you need that this does not do: open an issue on
Postbox's GitHub page.
