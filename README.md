<p align="center">
  <img src="docs/screenshots/hero.gif" alt="Postbox: the mailbox Azeroth deserves. Its window collects all its mail in one click while it changes look: the Postbox style, the game's own look on Retail and on Forever, ElvUI and EllesmereUI. Then a search takes only the ore, and one item is taken from a mail without opening it. For Retail and Forever, each beside its game's own emblem, with the Blizzard UI, ElvUI or EllesmereUI" />
</p>

<p align="center">
  <b>A modern, lightweight replacement for the World of Warcraft mailbox.</b><br />
  Collect everything or just what sold, keep track of every character's mail and what's about to expire, send with names that finish themselves, and shape the window to fit your UI.
</p>

<p align="center">
  <b>Runs on retail WoW (12.0.7–12.1.x) and, since 1.60, World of Warcraft: Forever (1.60.1), from one download.</b><br />
  On the Blizzard UI it wears the game's own look or its own Dark or Light style; under ElvUI or EllesmereUI it matches them.<br />
  No dependencies, no libraries &nbsp;·&nbsp;
  <a href="https://www.curseforge.com/wow/addons/postboxmail">CurseForge</a> &nbsp;·&nbsp;
  <a href="CHANGELOG.md">Changelog</a> &nbsp;·&nbsp;
  <a href="https://github.com/egsherlock/Postbox/issues">Report a bug</a>
</p>

## At a glance

| | |
|---|---|
| **Mail tab** | One-click collection in the order your list shows, search, sort and filter, row selection, buttons by kind (three on by default) and for your own character groups, Done mail under one quiet bar, a Combined bag view of every item, Return and Delete with Alt, and a History of what you collected and sent. |
| **Arrange** | Drag, hide and set up every column and button right in the window; each list keeps its own layout. |
| **Mail Memory** | Every character's last-seen mailbox, from anywhere, searchable across characters, with warnings before mail is lost. |
| **Send tab** | Names complete as you type, a line says what a send will do, gold always asks first, every stack of an item, a kind of material or your unbound gear attaches at once, and more than twelve items go out in one press. |
| **Minimap icon** | Optional: two dozen hand-painted styles, a size, color and glow for each kind of mail, a count of the mail in your mailboxes, and a marker for mail about to expire. |
| **Looks** | Follows EllesmereUI or ElvUI; on the game's own UI, wears the Blizzard look (the default: the game's frames, buttons and letter paper) or the Postbox style in Dark or Light. |
| **Options** | Five tabs, General first with every character's mail and your last 7 days at a glance, a search that finds any setting, and a panel that explains and previews whatever you point at. |
| **WoW Forever** | The same download: full names, Forever's mail rules, slow sends waited for, and Blizzard's mailbox for controller players. |

Found a bug, on retail or in WoW Forever? Please report it: open an
[issue](https://github.com/egsherlock/Postbox/issues) or leave a comment on
[CurseForge](https://www.curseforge.com/wow/addons/postboxmail). **Report a
bug**, at the foot of the options (or `/postbox debug`), gives you a report
to paste in, with no character names in it.

## World of Warcraft: Forever

Since 1.60 the same download runs in WoW Forever: CurseForge lists it under
WoW Forever, and WowUp offers it for a Forever install. By hand, copy the
`Postbox` folder into `World of Warcraft\_forever_\Interface\AddOns\`.
Forever keeps its own settings, separate from retail's.

- **Full names.** Write the whole name, "Abla Stone" or "Abla-Stone" (the
  same character either way). Postbox uses the full name everywhere, so two
  of your characters with the same first name never get mixed up.
- **Rulesets.** Mail can't cross rulesets, so Postbox files your characters
  by ruleset (Normal, PvP, RP and RP-PvP) and warns before mail to one it
  has seen on another. It knows a character once you've logged in on it
  with Postbox, and never adds a realm to a Forever address.
- **Sending.** The Send tab warns about a first name alone, never suggests
  the Warband bank, and promises instant delivery between your characters
  only when the game does. A slow server isn't called a failure: if you
  close the mailbox while it waits, Postbox tells you to check your mailbox
  before sending again.
- **Gold from strangers.** The game asks before you take gold from someone
  it doesn't know, and Postbox waits for your answer. You answer the game's
  question; Postbox never answers it for you.
- **First or last names in the Sender column.** Mail rows can write a
  sender's **First name** or **Last name** in place of the **Full name**
  (Arrange > Sender column > Show), so characters that share one half read
  apart by the other. Each writes the whole name where it fits and steps
  down only as far as it must ("Wegnerd I.", "W. Ironfoot", then the
  half). Two senders who share the half you chose keep their full names,
  and a row's tooltip always names the sender whole.
- **Reload and controller.** After a style change, **Reload now** reloads;
  in combat it asks you to type `/reload`. With the Gamepad interface style
  you get Blizzard's own mailbox, and a style change made with the mailbox
  open applies the next time you open it.
- **Known limit.** Postbox is built for Forever 1.60.1, so a Forever patch
  can show it as "out of date" until Postbox is updated.

## The Mail tab

<img src="docs/screenshots/mail.png" width="420" align="right" alt="The Mail tab" />

One inbox. Mail that still holds something comes first; Done mail (read,
with nothing left in it) sits under a bar at the foot of the list: click it to fold it away, or
delete it all at once. When everything fits, Done rests on the list's floor
with the room above it, so it stays still while you collect. While it is out
of view the bar waits as a small island over a soft shadow at the list's
foot; scroll to it or click it and it opens, its letters rising with it.
Folded in the Island look, it waits there as the island too; click it, or in
a long list keep scrolling down once you reach the end, and it opens. A mailbox that
opens with nothing to collect says so, the island waiting at its foot until
you click it or scroll. How the bar looks (the **Island**, a thin **Hairline** or a **Full
row**), what it says (your own words too), its count, its icon and its colors
are yours to choose (**Bar look**, **Bar says**, **Count**, **Bar icon**,
**Bar color**, **Shadow color**). Done mail can go to a **Done** tab
instead, or be deleted the moment Postbox empties it (**Done mail**,
**Where it goes**: **Delete when Done**).

- **All mail** collects everything still holding something, one server
  command at a time, in the order the list shows. Under a search it collects
  what's shown; with rows selected (Shift-click a range, Ctrl-click one) it
  collects your picks. C.O.D. mail is never swept. An unread letter with
  nothing attached, from a player, your alts or the game, is left for you,
  out of the buttons' counts (auction house mail is taken as always): a click on
  it, either button, opens it to read, and Back finds it under the bar
  (Shift and Ctrl still pick it, and your picks collect it). A run, or a click on
  one mail, with more than one thing to take draws a thin line under the
  title bar that glides
  with every item and gold taken (one press of Send that sends two mails
  or more draws it too, mail by mail); if it stops
  early, the line fades where it stopped, holding a moment first in the
  color of the words beside it when they say why. **Progress line**
  (Options > General > Alerts) turns the line off.
- **Hold Alt** to send back or delete from the list: a return arrow takes
  the read dot's place on every mail that can go back, Done mail keeps
  its x, and auction mail still holding something shows a faded x (it can
  only be taken). While the marks show, a click anywhere on a row does
  what its mark shows (the arrow sends that mail back, the x deletes
  Done mail) and a right-click opens the mail as usual and puts the
  marks away; the row lights to say which. A click on mail that can be
  neither, such as auction mail, says why in its tooltip, and the title
  bar counts what you send back and delete ("Returned: 3 · Deleted: 2",
  the Combined bag's returns included) until you next collect or close the
  mailbox. Double-tap Alt to keep them on (a small chip in the title
  bar and a line along the top of the list say so); one tap, or a click
  on the chip, ends it. Alt does nothing while you are typing, and a
  click acts only once the marks are fully showing. **Return and Delete
  with Alt** (Options > Mail tab > Collecting) turns it off. In the
  Combined bag the marks show on your own Inbox's tiles: one mail holding
  only that item goes back at the click; anything more asks first, naming
  every sender and what else their mails hold, then sends back exactly
  those mails.
- **All mail button takes** (Options > Mail tab > Collecting) ticks the
  kinds of mail All mail takes: **Auction house**, **The game**, **My alts**
  and **Other players**, all four by default (**Every mail**). What you
  untick stays in your mailbox, unread, for you to take yourself, and the
  title bar says "Not taken: 3"; one kind always stays ticked. Your
  alts are the characters you have logged into with Postbox installed.
  Collect shown, the other buttons and a click on a mail take what they
  always do.
- **Gold summary in chat** (Options > Mail tab > Collecting) is the line
  chat prints after a run that moved gold ("Earned 412g"). Untick it and
  chat stays quiet; the title bar still says what was collected.
- **Sort and filter:** the button at the end of the search box sorts by
  date, time left, gold or sender (click again to reverse) and can show only
  unread mail, mail with gold or mail with items, several at once. Each
  filter shows as a chip under the button, with an x to let it go.
  **Remember sort order** (Options > Mail tab) keeps your order between
  visits; filters let go when the mailbox closes. Done keeps an order of
  its own; until you pick one it follows the Inbox. When your bags fill,
  what's left is the bottom of the list.
- **Time left** turns amber under three days (one for C.O.D.). On a mail that
  still holds something, a curved arrow in front says it goes back to its
  sender, a bin that it is deleted (**Expiry marks**, on the Time left card
  in Arrange, turns them off); the
  tooltip's **On expiry:** line says the same.
- **Largest stack first:** a mail holding several stacks of an item you can
  only carry so many of gives you the largest first.
- **Bags are checked before anything opens.** A stack that tops up one
  you already carry needs no new slot, and is counted that way. When not
  everything fits, a run asks first, counting stacks, then takes stack by
  stack, a mail's stacks included, to the last slot. **Keep bag slots
  free** (1 to 12) leaves room for loot and is your answer already: a run
  takes what fits above the kept slots without asking, gold still comes
  out, and the title bar says `Kept free: 6 slots` where it stopped. If
  the bags fill anyway, the run stops and the title bar says how many
  mails are left. Nothing is collected behind your back. Special bags (an
  herb bag, a quiver, a profession bag, the reagent bag) count only for
  the items that fit them, and a run that has reached the slots it keeps
  free goes on taking what fits one of those or tops up a stack.
- **Combined bag:** the pouch button after Sort shows the list on screen as
  a bag: one tile for each kind of item with its total, gold first,
  green items and better framed in their quality color as in your bags
  (so are a row's icon, a mail's attachments and the Send tab's
  slots). A
  click takes every stack of that item as one collect run and leaves the
  rest of each mail; Shift-click or Shift-right-click asks how many (with
  a chat box open Shift-click links the item), right-click lists its mails and the bag is back when
  you clear the search. A C.O.D. mail has one tile for each item and asks
  once before anything is paid; unread letters with nothing attached have
  a line under the tiles ("2 unread letters"; one letter opens on a click). It follows a search, the sort and the filters,
  and shows another character's box and History too, where a click takes
  nothing and a small lock says so. While the bag shows, a click on the
  button opens a small menu of its views: **Stacked** (a tile for each
  item), **Every stack** (a tile for each stack, and a click takes that
  one stack), **By mail** (a line for each mail, who sent it and its
  subject, with its gold and stacks under it, a click taking one stack)
  and **By kind** (the tiles under Materials, Consumables, Gems and
  recipes, Gear and Other). A right-click, or Show the list in the menu,
  goes back to the list; the bag comes back in the view you used last.
  Options > Mail tab > Combined bag button takes it away.
- **All mail can say what fits your bags** at its right end, off by
  default: **Show free slots on All mail button** (Options > Mail tab, or
  the All mail card in Arrange). It reads "66 free · 4 kept"; "fits 36 ·
  4 kept" when a click would stop short, the number orange only when your
  bags themselves are short; "bags full" when there is no room. It counts
  your backpack and bags, not the reagent bag or special bags, and follows
  your bags while the Mail tab is open. The button's tooltip says how many
  items a click takes.
- **Past the 100 mails the game lists at a time**, a line such as
  `45 more mails · the game lists 100 at a time` follows the mail to
  collect, and under it the mail Postbox already knows of, as gray rows you
  can read and search but not click; Done mail stays at the foot. They come
  out as the game lists them. A letter you have read stays in Done when the
  game stops listing it, with Mail Memory's mark: a click reads it again or
  replies, and its faded x says it cannot be deleted until the game lists
  it again.
- **If the game has not sent the mailbox's list** a few seconds after it
  opens, Postbox quietly asks again. If it still does not come, the title
  bar says so, and that a /reload helps.
- **Mail that arrives while the window is open** is listed without closing
  and opening the mailbox: when the game says new mail has come, Postbox
  asks for the list once, within the half minute the game allows between
  asks. It waits while mail is being collected or sent (a collect asks
  again as it ends), while rows are picked, and in History or another
  character's box until you are back on your own list.
- **An opened letter has Reply** where the game says it can be answered
  (a letter from another player): it opens the Send tab addressed to them,
  and asks first if you have a mail started there.
  Auction house mail and the game's own mail have none.
- **An opened mail's Delete is grayed** where the game will not delete the
  mail for what it still holds, with the reason in its tooltip; a delete
  the game turns down leaves the mail open and says so.
- **Stuck** means one mail's own problem: a small triangle, the game's own
  words, and `Stuck: N` in the title bar, which filters the list to those
  mails. It clears itself once the mail can come out (for example once you
  hold fewer of a limited item). A slow reply just gets one more try.
- **Gold from strangers:** where the game asks before you take gold from
  someone it doesn't know (WoW Forever, and retail from patch 12.1.7), the
  run pauses on that mail until you answer: Accept and the gold comes,
  Cancel and it stays in the mail while the rest carries on.
- **C.O.D. prices are red,** as spent gold is, so amber only ever means time
  running out; the totals under the list add the C.O.D. still to pay.
- **Category buttons** (on by default; **Show category buttons**): All
  bought, All sold and All expired, with All canceled, Other and From alts
  one right-click away in Arrange, and one for each **Character Group** you
  make: your bank alts, your crafters, a friend who sends you materials.
- **Rows:** compact by default, or **Larger mail rows** on two lines. **Row
  layout** is Columns (every figure under its heading) or Packed (each mail's
  figures together, the subject gets the rest). Columns: read mark, item
  icon, sender, subject, time left ("9h", "3d"), gold, slots.
- **Item icons** carry stack counts and crafting quality marks, as your bags
  do. Hover an icon and its items fan out: click one to take it (C.O.D.
  still asks first), or set **Attachments on hover** to **Tooltip** for a
  list of what the mail holds.
- **Senders wear their class color** when Postbox knows them (your alts,
  friends, guild), in your UI's own class colors.
- **A sold auction wears the item that sold** in the Inbox, History and
  Mail Memory, where Postbox can tell which it was; **Sold auction icon**
  (Options > Mail tab, and on the Item icon's card in Arrange) brings back
  the gold coin. The coin wears a thin gold edge, and a sale still on its
  way always wears it.
- **One tooltip format everywhere:** the subject and who sent it, then
  only what the row doesn't already show, and last what you can click,
  one gesture per line in smaller type. A letter you collected from also
  says what it held, when, and the first two lines of what it said. A
  mail's tooltip says when it expires, the day and the time, in the
  warning color when it is short.

<br clear="all" />

<p align="center">
  <img src="docs/screenshots/collect.gif" alt="A search for ore taking just those mails, All mail taking the rest, then History showing what came in and what you sent" />
</p>

<p align="center">
  <img src="docs/screenshots/finished.gif" alt="Scrolling down to the island at the list's foot: it opens into the bar over the read mail, and Delete all turns red under the pointer" />
</p>

<p align="center">
  <img src="docs/screenshots/expiry.gif" alt="Pointing at a short mail's bin: its tooltip says On expiry: deleted. Then at a player's mail's arrow: On expiry: returns to Kaelyth" />
</p>

<p align="center">
  <img src="docs/screenshots/groups.png" width="640" alt="A Character Group and its button among the category buttons" />
</p>

### History

<img src="docs/screenshots/history.png" width="420" align="right" alt="History searched across every character" />

The clock beside Inbox lists what Postbox collected on this character, newest
first: when, from whom, what came out and what it was worth, with the
letter's text kept after the mail is gone; a mail of yours that came
back says Returned in its tooltip. **Received** and **Sent** switch
between that and the mail you sent: who each went to, exactly as you
addressed it, what it carried, its gold and any C.O.D. After a send, the line
above Send mail says who it went to (click it, or the clock at the left of
Send mail, to open Sent). Pick another character to see their History and Sent.
**Keep History for** 7 days up to a year, or **Never** (asks, then clears
every character's). **History holds** 1,000, 2,500 or 5,000 mails of each
per character (Options > General > Memory and history). History has its own
layout, shows when you collected ("3d ago" or the date, either way), and
**Search every character** looks through all of them.

Every search, here, on the Mail tab and in Mail Memory, finds a mail by its
sender or recipient, its subject, or any item attached to it.

<br clear="all" />

## Arrange it your way

<p align="center">
  <img src="docs/screenshots/arrange.png" width="560" alt="Arranging the Mail tab" />
</p>

Click the arrange mark beside the options cog (Mail Memory's window has both
too):

- **A column header takes the top row's place**, each heading over its column.
  Drag a column by its heading or straight from any row; right-click to hide
  it, click it for its card, which holds that column's own settings: what
  Gold, Time left and Slots show (gold **Written as** letters or coins,
  and **Down to** Gold, Silver or Copper),
  stack counts and quality marks, expiry marks, and on the Item icon's card
  **Attachments on hover** and **Sold auction icon**.
- **The blocks under the list lift off:** the totals, All mail and the
  category buttons. Drag them into your order, move or hide single buttons,
  or hide the totals and buttons altogether.
- **A panel docks beside the window** and explains whatever you select.
  Escape steps back one thing at a time; **Done** finishes, and **Reset
  arrangement** goes back to the default after asking.

One-line rows (shared with Mail Memory), Larger mail rows and History each
keep their own columns and order; what a column shows is set once, for every
list. **Test mail** fills the list with sample mail
while you arrange, or on its own from the **Test mail** switch over the
Preview in the options, which reads **Testing** while it is on. The samples show what your
settings do: under **Delete when Done** there is no read mail and no
bar, resting on an item icon lists its items or fans them out, as
**Attachments on hover** is set, and the **Combined bag** button shows them as
a bag, though nothing can be taken. **Arrange**
works away from a mailbox too, opening the window beside the options.

## Mail Memory

<p align="center">
  <img src="docs/screenshots/mailmemory.png" width="520" alt="Mail Memory searching every character" />
</p>

A snapshot of each character's mailbox, taken at every visit (up to 100
mails). Away from a mailbox it opens from the minimap icon, the addon
compartment or `/postbox mail`; at a mailbox, click **Inbox** (it wears
your class icon) to open the character list and show any character's box
right in the Mail tab (right-click it to come back to your own). **Search
every character** looks through all of them at once. Every box says how
long ago it was seen; it never pretends to be live. When unread mail it
remembers was opened on another computer, or with Postbox off, your own
box's number wears a ? (249?) and its foot says "Some mail was opened
since.", until your next visit (while new mail is announced it reads 249+
instead, and the ? comes back once you snooze it). Mail you sent or
returned to one of your characters since then is listed on top, so you
know what is waiting there. Mail that came since you last looked glows softly as the window opens, then fades. Hover a mail to see what it holds. A character you no longer play can be hidden (right-click
it in the list, or tick it under Options > General > Characters > **Hidden
characters**), and **Character order** above it sets the list's order:
Warnings first, Expiring soonest, Most mail, Name or Last played.

- **Arrivals are detected, not guessed:** the game's new-mail signal, the
  unread flag, and the auction house's own sold / expired / bought notices.
  Whenever the auction house shows your auctions (its Auctions tab, or an
  auction addon's), Postbox notes when each ends, also ones it never saw
  posted, so the count wears a + once one ends while you are away. And
  your bids: when one you were winning is outbid, or ends while you are
  away, its mail counts as one.
- **Auctions are counted as they happen:** each auction a character wins,
  sells, cancels or lets run out is a row in its box at once, with its
  item and, where the game gives it, its price, and counts as one mail
  until the next mailbox visit lists the mail itself (a sale counts once
  its gold lands, an hour later, or when the auction house's list of your
  auctions said it would; a stack that sells in parts is one row
  and one mail, with a + on the count). A sold auction's
  row says the gold its mail will hold (the price less the cut, plus your
  deposit), with the price asked in its tooltip. An auction posted on
  another computer or before Postbox gets its price from the auction
  house's list of your auctions, where it can only sell for its buyout. Postbox reads the game's own mail and auction house messages. It needs no auction addon and asks the auction house for nothing, so it runs beside Auctionator; TradeSkillMaster has a mail window of its own, and Postbox tells you once how to keep just one.
- **Sales on the way:** until its gold lands, a sale reads "On its way"
  in gray, with an hourglass and the time of day the gold arrives (from
  the auction house's own list of your auctions where it has shown that
  item sold, otherwise an hour after the sale); its
  tooltip says when it sold and the price each where Postbox knows it.
  Two sales or more share one line, "On its way" and "12 sales", whose
  tooltip lists them by item. Once the gold lands, the row says AH Sold.
  The game puts an item's sales at one price in one mail, so they count,
  and show, as that one mail (on Retail with a "+", for the odd time it
  sends more).
- **Auctions that ended while you were away:** an auction of a single
  item whose time ran out with no sale heard counts as one mail and shows
  in gray as "AH Ended" with the item, in Mail Memory and the minimap
  tooltip. Whether it sold or expired is not known until you visit a
  mailbox, and the line's tooltip says so. Where Postbox cannot be sure
  (a stack, or an auction it lost track of), the count keeps its "+"
  instead. Postbox only reads the list of your auctions the game already
  has; it asks the auction house for nothing.
- **Expired mail** (time run out since that box's last visit) gathers at
  the foot of the box under its own line, says Expired with what became
  of it, and no longer asks you to log in for it; Earned and Spent count
  only what is still there.
- **Past the 100 mails the game lists at a time,** a box ends as the Mail
  tab's list does: a line such as `150 more mails · the game lists 100 at a
  time`, then the auctions Postbox knows are among the rest, as gray rows
  with Mail Memory's mark. Search finds them; they take no click. Once the
  first listed mail expires, the rest may have too: they stop counting and
  the count wears a +.
- **History here too:** the clock beside the name shows that character's
  History in Mail Memory, away from a mailbox: Received and Sent, the
  search, Sort and filter and every character's History, as on the Mail
  tab. Click the lit clock, or the name, to go back to the box.
- **One count everywhere:** Mail Memory and the character list give the
  same number for a mailbox, the mail the game has not listed yet and
  read mail you keep included. A count that wears a "+" says why in one
  short line: in the minimap icon's tooltip under **In the mailbox**, and
  in Mail Memory when you point at the name at the top.
- **Warnings** name any character with mail holding gold or items (or a
  C.O.D.) under three days (one for C.O.D.) from expiring, or with mail
  known to be on its way and no mailbox visit in over three weeks, the
  character you're on included. They come as a line in chat at login
  (**Chat line at login**, Options > General > Alerts, its own tick) and as
  the minimap icon's marker (**Expiry marker**, on the Minimap tab, switched
  by its Shape); while either is on, the minimap tooltip names them too.
  One choice, **Warn about expiring mail** (Options > General > Alerts),
  sets which mail they cover: **Deleted** or **Deleted or sent back** (mail
  last seen before 1.60 counts as possibly deleted, to be safe).
- **Mail in your mailboxes,** a card across the top of the options'
  General tab, lists each character's box as it was last seen (mail, gold,
  the soonest to expire with its arrow or bin, and how long ago), with a
  total for all of them. Mail about to go back or be deleted comes first,
  even on an alt you haven't played in months, then the characters you
  played most recently. Past three lines the list scrolls inside the card;
  past twenty characters it ends in "+N more in Mail Memory". Click a
  character to open its box in Mail Memory. Beside the list, Mail Memory,
  Character Groups and Manage Recipients are a click away. Under it, **The
  last 7 days**: gold earned and spent by mail, and mails collected and
  sent, for all characters or this one. With nothing waiting anywhere, the
  card says **Nothing waiting**.

## Sending

<img src="docs/screenshots/send.png" width="420" align="right" alt="The Send tab: a name completing, more than twelve items queued" />

- **Names complete in place** from your favorites, recent contacts, alts,
  guild, friends (Battle.net included) and players you grouped with
  recently; **Options > Send tab** chooses who is suggested as you type,
  and two more come after your own lists: **Offer players you
  whispered** (on) and **Offer players near you** (off). Tab and
  Shift+Tab walk the suggestions, Enter takes the whole name, and the
  realm is added only when it's another realm. Right-click a suggestion to
  hide it; the star at its end favorites it.
- **Choose the bar's buttons:** right-click the recipient bar to hide
  Recent, Alts, Friends or Guild. A hidden button's names are still
  under All (for Recent, the latest few).
- **Pin a name** with the small pin in the Recipient box and that
  character starts every mailbox with it: a miner that always mails your
  banker. The Subject box has the same pin. A pinned box keeps its words
  after every send and at every mailbox, and a mail you were still writing
  comes back as you left it. Click a pin again to unpin; your other
  characters are left alone. **Recipient and Subject pins** (Options >
  Send tab) turns the pins off.
- **A guidance line** says whether the mail arrives instantly or in about an
  hour, and whether a cross-realm send can carry what's attached. It advises;
  it never blocks.
- **Past twelve stacks**, right-clicks keep queuing; one press sends the rest
  as further mails to the same person, after one confirmation (none for
  your own characters unless gold goes too). **Clear**, beside
  "Attachments" while anything is attached, takes it all out, the queue
  too; a right-click on "Attachments" does the same.
- **Every stack at once:** Alt-right-click a bag item and every stack of
  it is attached. The small + after "Attachments" does the same for a
  kind: it lists what is in your bags in the game's own words under
  Materials (Cloth, Herb, Metal & Stone), Consumables, Gems and recipes
  (one entry, Recipes, on WoW Forever), and Unbound gear (weapons and
  armor that bind when equipped and are not bound yet, a line for each
  quality; on retail, with one of your own characters in To, warbound
  gear too),
  each line with the game's icon and how many stacks or items
  it would add. Click a heading
  for everything under it; a line's or a heading's tooltip lists the
  items first. Bound and quest items are left out of a kind. Either way,
  what is past twelve waits in the queue and goes as the next mail, and a
  stack the game will not attach is named in chat and leaves the rest to
  go on.
- **The side rack:** **Attach shortcuts** (Options > Send tab) chooses
  how the kinds in your bags are offered: a **Side rack** of squares in a
  drawer that comes out of the window's side (the default), a menu under a +
  after Attachments (**Menu under the +**), or nothing (**Off**).
  The rack has a square for each group in your bags (Materials,
  Consumables, Gems and recipes, Unbound gear): a click attaches every
  stack in the group, and resting the pointer on a square opens its kinds
  in a list to take one by one. **Rack position** stands it on any side of
  the window (right or left in the Blizzard look), from either end or in
  the middle, and **Rack size** has
  three sizes.
- **Gold asks first**, and asks again if the name, the amount, C.O.D. or the
  number of mails changes before you answer.
- **Ctrl+Enter sends** from any box (a setting, on by default; the Send button
  shows the keys; **Keys**, under it in Options > Send tab, changes them to
  Shift+Enter or Ctrl+Shift+Enter). After a send the form clears, and each pinned box takes
  its words back.
- Shift-click an attached item to link it, Ctrl-click to try it on.
- Unmailable items in your bags are grayed with a padlock while you compose,
  in the default bags, Baganator, EllesmereUI bags and ElvUI's bags.

**Manage Recipients** (`/postbox recipients`, works anywhere) is a table,
one line per name (Category, Class, Level, Played, Mailed, Note):
double-click a name to favorite it (or click its star), right-click to hide
it, click its note to write one, Shift- or Ctrl-click to select several, and
favorite, hide or delete them together. Category names every list a name is
in, and deleting a name your guild, friends or recently grouped list
still offers hides it too, since Postbox can't take anyone off those
lists.

<p align="center">
  <img src="docs/screenshots/recipients.png" width="560" alt="Manage Recipients: favorites, notes, hidden names and class colors" />
</p>

<br clear="all" />

## The minimap icon

<p align="center">
  <img src="docs/screenshots/minimap.png" width="520" alt="The minimap icon, its markers and tooltip" />
</p>

Optional, and off until you turn it on; while it's on, the game's own mail
icon steps aside.

- **When it shows:** **New mail** (come since you last opened this
  character's mailbox), **Mail waiting here** (unread, or still holding
  gold, items or a C.O.D.), **Mail on other characters** (as far as Mail
  Memory knows) and **Nothing waiting**, a tile each, side by side, each
  drawn as the map draws it. A kind's **tick** says whether it shows:
  untick it and the icon passes over it (Hidden), tick it again and the
  look it had comes back. New mail always shows, so its tick stays gray.
  **Click a tile** (its picture or its name) and that kind's settings are
  the rows right under the tiles, the same rows in the same places for
  every kind; New mail is the one selected when the options open. First
  its **Icon**: New mail's is **Icon style**, which the others wear while
  they are **Same as New mail**; another kind can take an icon of its own
  (**Group icons**: Group, Group letter, Letter for you, Two pillar boxes,
  Two mail sacks, Two letters, Two sealed letters, Two parcels and Open
  with two letters, for other characters) or any
  style. Every list puts its styles in three groups, each under its
  heading: **Blizzard**, with **Game's own**, the game's own mail icon
  (Retail's envelope, or WoW Forever's own), and on WoW Forever Retail's
  envelope beside it as Retail envelope; **Flat**, with Flat letter and
  Minimal letter; and **Painted**, every other style from A to Z.
  Then its **Size** (Full size or Small), its **Color**
  (Default icon, the art in its own colors, or Gray, Blue, Green, Purple,
  Gold, Class color or Custom) with a **Dimmed** tick beside it, its
  **Glow** (Off, or the color it glows in) and **Pulse**, and its
  **Shadow**. Every kind can be dimmed or bright. New mail is always full
  size; Mail on other characters and Nothing waiting never glow; Mail
  waiting here can mix them freely. A row a kind cannot use is grayed and says why. A
  closed list says its choice in words (Color and Glow with its color);
  open, the Icon list shows each choice's picture. Point at a choice and
  the preview and its tile show it before you pick it.
- **The preview**, beside the settings: the selected kind's icon at its
  real size and where it really stands on a minimap shaped like yours
  (round on the game's own UI, square or 4:3 where ElvUI or EllesmereUI
  make it so; on EllesmereUI's button where their Mail Position puts it),
  on a soft, blurred ground, and under it, joined by a fine line, the same
  scene enlarged level with the rows that set it, with its count and
  marker. **Play** (on the Preview line over the map) shows each kind in
  turn, as the map changes from one to the next; four short bars under
  the enlarged scene show which kind is playing and how long until the
  next (a kind Play skips is faint). It changes nothing, and
  stops when you click it again, choose a tile or leave the tab. The key
  before it shows or hides the expiry marker in the preview, to see the icon with
  and without it; it saves nothing. When more than one kind is true, the
  first tile decides; one that is unticked passes to the next, and the
  old icon fades out before the next one fades in, so the two never show at once (two kinds on the same icon change only their glow). New setups start with New mail
  glowing at Pulse Strong, Mail waiting here full size and bright, Mail on other
  characters as the Group icon, dimmed, in its Default icon colors, and
  Nothing waiting as your icon, small, dimmed and
  gray: with nothing waiting the icon waits small on the map and grows
  when mail comes. Settings from 2.0 carry over, and where 2.0 kept the
  icon off the map it stays off. Glow color, Pulse and Shadow you set
  before a kind had its own stay what every kind wears until you change
  that kind's; Reset this tab clears them all.
- **Alt-click the icon** to snooze it, whichever kind it shows (New mail, Mail
  waiting here or Mail on other characters), until more mail comes for any of
  your characters: it wears Nothing waiting's look with a small zZ and no
  count (the zZ shows at no other time), nothing is marked read, and the
  tooltip still counts your mail and says when you snoozed it. It lasts
  through a reload or a quick relog, and ends when more mail comes, a sale's
  gold included, when you open the mailbox, or when you log in after an hour
  or more away; Alt-click again undoes it. With Nothing waiting unticked, the
  icon is off the map until then.
- **Expiring mail:** a small marker, red unless you pick another color, when
  mail on any character is about to be deleted or sent back. Under
  **Expiry marker** (Options > Minimap): **Shape** (Off, or dot, ring,
  square, diamond, bar, X, "!" or a triangle that fits its spot, which
  turns it on; a new setup starts on "!"),
  its **Color**, its **Size** (Small, Normal or Large, still growing with
  the icon), its **Position** (any corner, side or the center of the
  icon) and its **Offset**, X and Y, a pixel at a time; the preview
  shows it enlarged as you choose. **Warn about expiring mail**
  (Options > General) says which mail counts. While it shows, the icon is
  on the map at full size, so the marker never moves.
- **Count on icon** (all the mail in the mailbox, Done mail included, the
  number Mail Memory shows; only on a picture about that mail: This
  character's on New mail and Mail waiting here, All characters' on any
  kind but Nothing waiting; never on a Small icon; always the plain number,
  with a + when mail came that Postbox could not count, a long one drawn
  smaller to fit, the same size for every number with as many digits) in
  a **Count size** of Small, Normal or Large. A kind's **Glow** is gold,
  your accent, your class color, white or any color you pick, and its
  **Pulse** Off (the glow on and still), Gentle, Medium or Strong, each kind its own. When mail arrives, the
  icon changes first, then New mail's glow comes up with one soft swell and breathes at its Pulse; more mail
  while it shows swells it again. With New mail's Pulse Off, or no glow, the icon stays still. Going back,
  the glow fades from where its pulse is before the icon changes.
- **The Minimap tab** reads in three groups (When it shows: the four
  tiles and the selected kind's rows; Icon: Count on icon, Count size,
  and Icon size, Anchor, Position, Offset and Lock position; Expiry
  marker). Beside them the
  preview, and under it what the setting you point at does. A grayed-out
  setting says what turns it on. What
  needs Mail Memory (Mail waiting here, Mail on other characters, Count
  on icon, the marker) is grayed out while it is off.
- Two dozen hand-painted styles from 16 to 40 px. **Anchor** (Options >
  Minimap > Icon) is what the icon hangs on: **Blizzard's default** (where
  the game keeps its mail icon), **Inside Minimap** or **Outside Minimap**
  (its **Position** a corner, or Custom where you Shift-dragged it), or
  **Anywhere on screen**. **Offset**, X and Y, moves it from there, and
  **Reset position**, beside Lock position, puts it back inside the
  minimap at the top right. Point at an Anchor or a Position and the
  preview shows it there. Shift-drag rides the minimap's edge, inside or outside; pull it
  away and it goes anywhere on screen (Ctrl-click locks it).
- **Its tooltip** shows your own mailbox first: **In the mailbox**, the
  number your mailbox will show, then **Waiting** with its senders, **Not
  listed by the game yet** for the part of it past the 100 mails the game
  lists at a time, **Done (read)** for read mail you keep with nothing
  left in it, **On its way** for sales whose gold has not landed, and
  **Last seen**, with "Some mail was opened since." under it while your
  numbers wear a ? (249?, on the icon's count too). Then each of your other
  characters with mail in its mailbox, how long ago it was seen ("Last
  seen 3h ago") and how much, Done mail included, as the icon counts it; "28+" while auctions you left it with could
  have sold or run out since, until its next mailbox visit (your own
  mailbox too, once you log back in). Click for Mail Memory,
  right-click for the options.
- Under EllesmereUI's minimap it restyles *their* mail button in place, and
  EllesmereUI keeps its size, place and its own Hide Mail setting.

## Options and looks

<p align="center">
  <img src="docs/screenshots/options.png" width="520" alt="The options" />
</p>

Five tabs (General, Window, Mail tab, Send tab, Minimap), one column
of settings, a search in the title bar that finds any setting and takes you
to it, and a panel beside it that explains whatever you point at and shows
it. **General** comes first: every character's mail and your last 7 days on
cards across the top, with **Mail Memory**, **Character Groups** and
**Manage Recipients** beside them; under them **Memory and history**
(Remember mailboxes, Keep History for, History holds), **Alerts**
(Progress line, Chat line at login, **Sound on new mail**, **Sound on a
sale** and Warn about expiring mail, then a line saying the minimap icon's
own alerts are on the Minimap tab; a click on the line opens that tab)
and **Characters** (Class icons, Character order, Hidden characters). The
sound is one of Postbox's own (nine soft sounds made for it, and four of
a cash register: Ker-ching, Quick ker-ching, Cash register and Register
bell), the mail chime or
another quiet sound of the game's, or any sound your other addons share
through LibSharedMedia, such as ElvUI's or a SharedMedia pack's, or
EllesmereUI's own alert sounds while it is loaded (with a button to hear
it first; it stays quiet for your own auction house purchases, which the
game already announces). **Sound on a sale** plays when the auction house
says one of your auctions has sold, in place of the mail sound: any of the
same sounds, or Off, and the game's loot coins until you choose (nothing
while Sound on new mail is Off). With Mail Memory on, the sale's gold
coming by mail an hour later makes no sound. The options open beside
whatever opened them: right of the Postbox
window from its cog, below Mail Memory from its cog (on General), left of the minimap
from the icon. With **Window position** on **Beside game windows** they
stay beside that window as it moves or resizes, so you can watch a setting
reshape it; drag them and they stay where you put them. The mail window
itself opens beside the game's other windows while **Window position**
(Options > Window) is **Beside game windows**, and goes back there at the
next mailbox if you drag it away; choose **Where I leave it** and it
remembers its position, stays wherever you leave it, and the game's
windows no longer make room for it. Shift-click a resize grip to
save the window's size as your own (the mail window, Mail Memory and
Manage Recipients); a right-click on the grip goes back to it. **Reset to defaults** opens a menu below it: **Reset this tab**, **Reset
settings** (your recipients, groups, Mail Memory and History are kept) or
**Reset everything**, each saying what it clears before it asks. **What's
new?** in the footer shows the latest releases; where a line's place
names a setting, a click on it opens the options there. It never opens by
itself: after an update a dot on the options cog says there is news until
you open the options, and one on What's new? stays until you read it.

<p align="center">
  <img src="docs/screenshots/looks.png" width="640" alt="Postbox under EllesmereUI, ElvUI, Blizzard and its own style" />
</p>

- **EllesmereUI:** its font for all of Postbox's text, its accent, and **Match
  EllesmereUI** opacity and border (the default), so Postbox matches the
  windows beside it, atrocityEssentials' included. With EllesmereUI 10's
  Relaxed Animations on, its dropdown lists unroll (Menus & Popups) and
  its window fades in (Blizzard Windows), as EllesmereUI's own do. With
  EllesmereUI's Rounded Buttons on (and Blizz UI Enhanced), Postbox's own
  tabs, buttons and typing boxes round their corners to match; with it
  off they are square. Under EllesmereUI's
  Blizzard Style or Classic WoW UI, or with EllesmereUI's skinning off for
  Postbox, Postbox wears its Blizzard look to match.
- **ElvUI:** its accent (value color) and class colors; a change you make
  there shows here at once. With both loaded, Window style offers ElvUI
  beside EllesmereUI, and ElvUI's look is the default unless EllesmereUI's
  Blizz UI Enhanced is on.
- **The Postbox style:** **Dark** or
  **Light** mode, accent (Gold by default, White and other presets, your
  class color or any color), background color, opacity, border (None, Edge,
  Thin or Thick) and its color, corners, row stripes, sheen, font (the
  game's, Barlow Semi Condensed, Expressway, Fira Sans Condensed, Noto Sans,
  Overpass or Roboto Condensed), text weight (Regular or Bold) and text size. In Light mode text is crisp dark ink and your accent stays in the
  marks; each mode keeps its own background. Dropdown lists and menus,
  the character list among them, unroll as they open.
- **Blizzard** (the default on the game's own UI), rebuilt from the game's
  own art: its window frame, red and dark buttons, tabs, boxes, dropdowns,
  checkboxes and scroll bars (bronze on WoW Forever), with your mail on the
  game's letter paper. An open letter and the Send tab's Message box are
  the game's own letter sheet in the game's letter font. Its own settings
  on the Window tab: **Row texture**
  (Light parchment, Dark parchment or None), **Buttons** (All red; Mail red,
  rest dark; All dark) and **Background opacity**, and its own Font, Text
  style and Text weight. Texture packs restyle it.
- **Class icons** (Options > General > Characters): how your characters'
  classes are drawn on the Inbox button and in its list: the game's own,
  Game (round), Painted, Pixel, Comic or Glyphs, EllesmereUI's sets while
  it is loaded, or None for no icon.
- **Window scale** from 80% to 130% in every look.

<p align="center">
  <img src="docs/screenshots/lightdark.png" width="640" alt="The Postbox style in Dark and Light" />
</p>

## How it's built

- **No libraries.** `Lib/` is a small hand-rolled foundation: saved-variable
  store, event bus, string and money formatting, an inventory-lock overlay and
  a few UI primitives. No Ace, no LibStub.
- **It never replaces Blizzard's mail code.** Postbox draws its own window and
  calls the mail API directly; its arranging is its own, never Blizzard's Edit
  Mode. The one known combat case is documented in
  [COMBAT_TAINT.md](COMBAT_TAINT.md).
- **Idle means idle.** Nothing runs on a repeating timer away from a
  mailbox, and per-frame work runs only while you drag, resize or arrange
  something, stopping when you let go.
- **Measured, not assumed.** A 50-mail list refresh leaves under 2 KB of
  garbage (35 KB in 1.40), a collect run about a third of what it did, and a
  Mail/Send switch redraws your bags once instead of three times.
  `/postbox perf` records each mailbox visit for a bug report, with the game's
  own profiler split into Postbox, other addons and the game.
- **Safe by design.** One C.O.D. confirmation pays once, for the mail you
  chose; deleting in bulk only ever removes Done mail you chose, a mail
  that still holds something asks before it goes and names what it
  holds, and every delete is
  re-checked right before it happens; every take follows its mail as the
  inbox moves.
- **One skin contract.** A look claims the window at login and answers
  `Apply`/`Refresh`; see [ELLESMEREUI_SKINNING.md](ELLESMEREUI_SKINNING.md).
- **A hand-off for other addons.** `PostboxAPI` lets an addon that sends
  materials to your alts fill the Send tab for you; you still press Send.
  See [docs/PostboxAPI.md](docs/PostboxAPI.md).

## Languages

English, Français, Deutsch, Español, Русский, 简体中文 and 繁體中文, complete
rather than partial, with plural rules per language (Russian's one/few/many
included). The Chinese translations began with **samuelbears**, and every
string since is kept complete. Corrections and new languages are welcome:
strings live in `Core/Locales.lua`.

## Install and commands

From CurseForge or any addon manager, or copy the `Postbox` folder into
`World of Warcraft\_retail_\Interface\AddOns\` (for WoW Forever,
`World of Warcraft\_forever_\Interface\AddOns\`). One download serves both
games. Settings are account-wide, and each game keeps its own. What changes
in WoW Forever is under [World of Warcraft: Forever](#world-of-warcraft-forever).

| Command | |
|---|---|
| `/postbox` or `/pb` | The options |
| `/postbox help` | The list of commands |
| `/postbox mail` | Mail Memory: every character's mailbox |
| `/postbox recipients` | Manage Recipients |
| `/postbox minimap` | Turn the minimap icon on or off |
| `/postbox whatsnew` | What's new in the latest releases |
| `/postbox perf` | Performance recording: off, on or detailed |
| `/postbox debug` | Report a bug: a copyable report (no character names, no full addon list) |

From 2.1.0, Postbox is licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE): free to use, read, change and fork, as long as nobody earns money from it, and only the author publishes it on addon sites. The name Postbox and its own art stay with the author. Versions up to 2.0.0 stay under the GPL v3. The fonts in `Media/Fonts/` and the Phosphor and Octicons icons in `Media/` carry their own licenses, in the files beside them. The Glyphs class icons in `Media/ClassIcons/` are by Lorc and Delapouite ([game-icons.net](https://game-icons.net), CC BY 3.0), recolored. The sale sounds Ker-ching, Quick ker-ching and Cash register in `Media/Sounds/` are recordings from [Freesound](https://freesound.org), edited: "Cha Ching.wav" by deleted_user_96253 (351304), "Purchase Ka-Ching" by Qvantor (878619) and "Cash Register Purchase" by Zott820 (209578), all CC0.

**Forking Postbox.** Forks and pull requests are welcome. A fork lives as code (on GitHub, say), keeps this license, earns its publisher nothing (no author rewards, ads or paid downloads), says it is based on Postbox by egsherlock with a link to this page, and goes by a name and icon of its own. It is not published on CurseForge, Wago, WoWInterface or other addon sites. `Media/forever-mark-16.tga` is the game's own art.
