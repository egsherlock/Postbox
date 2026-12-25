# Changelog

## 2.2.1

### New

- **Clear, beside "Attachments"**: one click takes everything out of the mail
  you are writing, and out of the queue. It shows only while something is
  attached. The right-click on the word "Attachments" still works too.

### Improved

- **A slow mailbox stays quiet**: when the game is late with your mail list,
  Postbox asks again without the "No list yet" message, as the list nearly
  always comes a moment later. If it still doesn't come, the title bar says
  so, and that a /reload helps.
- **The side rack is where a new setup starts** (Options > Send tab > Attach
  shortcuts): on the right, from the bottom. If you already use Postbox,
  yours stays as you have it, until you use Reset this tab.
- **Coins level with their figures** (every list with Gold written as Coins):
  each coin now sits in line with the numbers beside it, in every window
  style, font and text size.

### Fixed

- Mail Memory and the minimap count, on Retail: selling an item bit by bit
  counts as one mail for each price, as on WoW Forever since 2.2.0. The
  count shows a "+" there, for the odd time the game sends more.

## 2.2.0

**Reply from the letter you are reading, a side rack for sending by kind,
and auctions that ended while you were away, counted.**

*Restart the game once after updating (a /reload is not enough).*

### At the mailbox

- **Reply to a letter**: a letter from another player has a Reply button,
  which opens the Send tab addressed to them. If you have a mail started
  there, it asks before clearing it. Mail that cannot be answered (the
  auction house, the game's own mail) has none, as before.
- **Read letters stay in Done**: when your mailbox holds more mail than the
  game lists at a time, a letter you have read stays in Done, with Mail
  Memory's mark where its read dot stood. Click it to read it again or to
  reply; its x and Delete are gray until the game lists it again, and
  pointing at either says why.
- **Combined bag** (the button after Sort and filter): One bag's new name,
  the game's own. The button, what it shows and its setting (Options > Mail
  tab > Combined bag button) are the same.
- **Sold auction icon** (Options > Mail tab): AH Sold icon's new name. Its
  two choices (Item icon, Gold) and what it does are the same.
- **Arrange once, for every list** (arranging, the cards of Gold, Time left
  and, on WoW Forever, Sender): what a column shows and how it is written is
  now the same in the Mail tab, Larger mail rows, History and Mail Memory.
  Which columns stand, and where, is still each list's own. If your lists
  differed, they all take what your mail rows had, and Coins on any list is
  now Coins on all.
- **Gold down to silver or copper everywhere** (arranging, the Gold column's
  card): Down to now reaches History and Larger mail rows too, so a mail
  reads the same after you collect it. If you use Larger mail rows, it is
  set to Silver for you, so they still show 8g 73s.
- **Coins the size of the figures** (every list with Gold written as Coins,
  and the totals under the list): each coin is as tall as the numbers
  beside it. They stood taller.
- Also: arranging, the Slots card and History's Age card head their choice
  Written as, like Gold's; the counts on the gray rows past the game's 100
  ("× 107") start at the left of their column, one under another (Mail tab
  and Mail Memory); the History clock (Mail tab) is a touch smaller, with
  the same room around it as Sort and Combined bag.

### Sending

- **The side rack** (Options > Send tab > Attach shortcuts): a square for
  each group in your bags (Materials, Consumables, Gems and recipes, Unbound
  gear) in a drawer that comes out of the window's side. A click on a square
  attaches every stack in that group; rest the pointer on it and its kinds
  open in a list, as under the +, to take one by one.
- **Where the side rack stands, and how big** (Options > Send tab > Rack
  position, Rack size): any side of the window (right or left in the
  Blizzard look), from either end or in the middle, in three sizes.
- **Attach shortcuts** (Options > Send tab): Menu under the +, where a new
  setup starts, keeps the + after Attachments as it was; Side rack puts
  the rack in the +'s place; Off takes both away.
- **Choose the recipient bar's buttons** (right-click the bar; Options >
  Send tab > Recipients > Buttons on the bar): show or hide Recent, Alts,
  Friends and Guild. A hidden button's names are still under All (for
  Recent, the latest few); the star and All always stay.
- **Choose who is suggested as you type** (Options > Send tab > Suggested
  as you type): the Offer ticks are now only about typing. All and Manage
  Recipients list everyone, and a tick no longer takes a button off the
  bar. Your bar stays as it was: a button a tick had hidden is unticked in
  Buttons on the bar, where you can bring it back.
- **Choose the keys that send** (Options > Send tab > Keys): Ctrl+Enter,
  Shift+Enter or Ctrl+Shift+Enter. Ctrl+Enter is still the default, and
  the tick above it still turns the keys off.
- Also (Send tab): the Manage Recipients icon at the end of the To field is
  a touch smaller, to match the History clock; the + menu and the side
  rack read your bags with far less work, looking again only at a bag that
  changed.

### Minimap icon

- **Alt-click snoozes every kind**: New mail, Mail waiting here or Mail on
  other characters. The icon rests as Nothing waiting until more mail comes
  for any of your characters; Alt-click again to undo the snooze. With
  Nothing waiting unticked, the icon is off the map until then.
- **zZ means snoozed**: the small zZ shows only while you have snoozed the
  icon, so mail you put off no longer looks like no mail. With nothing
  waiting the icon is plain, and the Snooze mark tick (Options > Minimap) is
  gone.
- **A long break ends the snooze**: log in after an hour or more away and
  the icon shows your mail again. A /reload or a quick relog keeps it
  snoozed.
- **One icon at a time**: changing from one kind to another, the old icon
  fades out before the new one fades in, so the two never show at once.
- **The number sits on its own mail** (Options > Minimap > Count on icon):
  on This character it shows on New mail and Mail waiting here; on All
  characters, on every kind but Nothing waiting.
- **Play shows where it is** (Options > Minimap, the preview): four short
  bars under the enlarged view show which kind is playing and how long
  until the next. A kind Play skips is faint.

### Auctions and Mail Memory

- **Auctions that ended while you were away** (Mail Memory and the minimap
  tooltip): each auction of a single item counts as one mail, on a gray
  "AH Ended" line by item. Its tooltip asks "Sold or expired?" and says to
  visit a mailbox to see, then to relist what came back. For a stack, or
  where Postbox cannot be sure, the count keeps its "+". If the auction
  house is slow to list or cancel an auction, Postbox goes by the auction
  house's own list of your auctions.
- **A "+" says why** (the minimap icon's tooltip, under In the mailbox; Mail
  Memory, pointing at the name at the top): one short line a reason, such
  as mail that came uncounted, auctions that may have ended, old mail that
  may have run out, or a buyer's gold that may come in more than one mail.
  "Nothing waiting." no longer shows under a "+".
- **History in Mail Memory**: the Mail tab's History clock is here too. A
  click shows that character's History away from a mailbox, Received and
  Sent, to search, sort and filter as on the Mail tab, every character's at
  once included. Click the lit clock, or the name, to go back to the box.

### Window and looks

- **Letters on the game's own paper** (Blizzard look): an open letter sits
  on the game's letter paper in its letter font, with From and Subject above
  it, and what you write looks like what you read. Both follow Row texture
  (Options > Window).
- **EllesmereUI's Rounded Buttons** (EllesmereUI style, with Blizz UI
  Enhanced on): Postbox's tabs, buttons, search bars and the boxes you type
  in round their corners like EllesmereUI's own, in the mailbox window,
  Options and Manage Recipients.
- **One joined bar** (Send tab, the recipient buttons; Manage Recipients,
  the filters): the buttons stand as one bar with a thin line between
  them, like the To field above them, and the filters end in line with the
  sort button. The Blizzard look already drew them this way.

### Fixed

- Mail tab, collecting: a stack that tops up one you already carry, or
  joins another stack of the same item from the mail, needs no new bag
  slot, so All mail and the other collect buttons ask about bag room only
  when it truly will not all fit. With Keep bag slots free set they do not
  ask: a run takes what fits above your kept slots, and the title bar says
  where it stopped.
- Mail tab, the first visit after logging in: a letter whose sender the
  game had not named yet (Unknown) shows the name a moment later, with
  no need to reopen the mailbox, and Mail Memory and History keep it.
- Mail Memory, and the Mail tab's gray rows past the game's 100: a sale
  shows the gold its mail holds (the price less the auction house's cut,
  plus your deposit back). Where that is not known yet, as for an auction
  posted while Postbox was not running, the row shows no gold and its
  tooltip gives the price you asked until the mail lands.
- Mail Memory and the minimap count, on WoW Forever: selling an item bit by
  bit no longer counts as lots of mails. The game puts the gold for one item
  at one price into one mail, however many people bought it, so Postbox
  counts it as one.
- Mail Memory and the minimap count, on WoW Forever: canceling an auction
  of a stackable item counts the mail that brings it back.
- Minimap icon: once snoozed with Alt-click, it lights again when gold
  arrives from a sale made before you snoozed it, on this character or
  another. It used to stay quiet.
- Mail Memory and the minimap tooltip: On its way counts every sale,
  several auctions bought in one purchase included, and shows when each
  item's gold arrives, from its first sale to its last.
- Minimap icon and its count: a sale whose gold comes in more than one mail
  no longer shows the Mail waiting look, or a "+" on the count, while its
  gold is still on its way. Once its gold starts to arrive, the "+" stays
  until the last of it is in and you have visited the mailbox, a second
  visit soon after the first included, and then goes.
- Minimap icon and its count, and Mail Memory: while your sales' gold is
  on its way, the icon keeps its look, snoozed included, and the count
  shows no "+"; both change when the first sale's gold arrives, an hour
  after the sale. A letter from anyone else in that hour still shows at
  once.
- Mail Memory and the character list: a mailbox whose listed mail has
  passed its date no longer reads "new mail" when nothing new came.
- Mail Memory and the minimap tooltip: a letter that arrived while a
  character was logged out, beside a purchase or sale already counted,
  gives that character's count its "+" on your other characters too.
- Mail tab and Mail Memory, a mail's tooltip: it no longer repeats the gold
  where Down to already has the row show all of it.
- Mail Memory: mail you send to one of your own characters stays counted
  on that character, with its row, until it opens its mailbox or the
  mail's 30 days are up. History still shows only the days you chose to
  keep.
- Mail Memory, and the Mail tab showing another character's box: the
  name at the top always shows its mail count whole; a long name
  shortens instead.
- Minimap icon, at a mailbox: the expiry marker and the tooltip's warning
  follow the mail as you collect it.
- Options, EllesmereUI style: a setting that is always on shows a gray
  tick, as New mail's does (Options > Minimap, When it shows); its box
  looked empty.
- Send tab: when one press sends several mails, each carries the subject
  and message you pressed Send on, whatever you type while they go out. If
  a later one is not sent, the gold that went with the first is out of the
  gold boxes.
- Send tab, EllesmereUI style: the Sent clock and Send mail are one button
  again with EllesmereUI 10's new button look, rounded or square to match
  your EllesmereUI buttons.
- The mail window and Postbox's other windows: opening one for the first
  time in a session while in combat (a mailbox right-clicked mid-fight,
  say) no longer puts an "action blocked" error from Postbox in your error
  log.
- Also fixed: in Mail Memory and the minimap count, an item that sells
  again while an earlier sale of it is still in your mailbox counts when
  its gold arrives, more than a hundred auction results noted between
  visits give the count its "+" once their gold starts arriving, and
  canceling many auctions quickly counts every returned item; the Preview
  in Options > Mail tab shows sold auctions as Sold auction icon says (the
  item that sold, or the gold coin).

## 2.1.0

**Your mail as one bag, a minimap icon you set up for each kind of mail,
and auctions counted the moment they happen.**

*Restart the game once after updating (a /reload is not enough).*

### The one bag

- **One bag** (Options > Mail tab > One-bag button): the button after Sort
  and filter shows the mail on screen as one bag, a tile for each item.
  A click takes every stack of it; the lit button offers four views:
  Stacked, Every stack, By mail and By kind.
- **Try it on Test mail** (the Test mail switch over the options'
  Preview): the One-bag button shows the sample mail as a bag, in every
  view, though nothing can be taken. Your own mail comes back as you had it.
- Also: Shift-click asks how many; right-click lists the mails that hold
  an item; a C.O.D. asks once; Alt-click sends an item's mail back, asking
  first when that is more than the tile shows. History and other
  characters' boxes show as a bag too, where nothing can be taken.

### At the mailbox

- **Return and Delete with Alt** (Options > Mail tab): hold Alt and click
  a mail to send it back, or to delete Done mail. A click on mail that can
  be neither, such as auction mail, says why in its tooltip, and the title
  bar counts what you send back and delete ("Returned: 3 · Deleted: 2").
- **All mail button takes** (Options > Mail tab): choose which kinds of
  mail All mail collects: Auction house, The game, My alts, Other players.
- **Letters open to read** (Mail tab): a click on an unread letter with
  nothing attached opens it, on either button; once read, it joins Done
  mail.
- **All mail leaves letters for you** (Mail tab, All mail and the buttons
  by kind): an unread letter with nothing attached, from a player, your
  alts or the game, stays in the list, unread and out of the buttons'
  counts, until you open it. Auction house mail is taken as before.
- **Progress line** (Mail tab and Send tab; Options > General > Alerts): a
  thin line under the title bar fills as mail is collected or sent.
- **Bags filled stack by stack** (Mail tab): when not everything fits, a
  run asks first, then takes as many stacks as there is room for, down to
  Keep bag slots free, where it used to stop at the first mail without
  room.
- **All mail says what fits your bags** (Mail tab, All mail button;
  Options > Mail tab, Show free slots on All mail button): its right end
  reads "66 free", "fits 36 · 4 kept" or "bags full" before you click.
- **See the mail past the game's 100** (Mail tab, under the mail to
  collect, over Done mail), and in Mail Memory too.
- **New mail shows while the mailbox is open** (Mail tab): when the game
  says mail has arrived, the list picks it up on its own, with no need
  to close and open the mailbox again.
- **History takes about a third less memory** (Mail tab > History). Back
  on 2.0.0, its older mails show without their items; nothing is lost.
- Also (Mail tab): special bags (an herb bag, a quiver, a profession bag)
  count only for what fits them; an opened mail's Delete is grayed where
  the game will not delete it, and says why; collecting does a third less
  work per mail. In Options > Mail tab: Gold summary in chat can be
  unticked, Bar says can say Letters, and AH Sold icon has a row.

### Sending

- **Attach by kind** (Send tab, the + after Attachments): every stack of
  one kind from your bags, or Unbound gear by quality.
- **Recipient and Subject pins** (Options > Send tab): pin a subject as
  you pin a recipient. The pins replace After sending, keep.
- **Whispered and nearby players, a switch each** (Options > Send tab >
  Recipients): players you whispered are still offered as you type a
  name, after your own lists; players near you only once you tick Offer
  players near you.
- **Several mails to your own character go without a question** (Send
  tab). Gold, and any other name, still ask first.
- **Other addons can fill the Send tab for you**, and you still press
  Send. For addon authors: PostboxAPI, on GitHub.

### Alerts

- **Each expiring-mail warning has its own switch** (Options > General >
  Alerts, and Options > Minimap > Expiry marker): Chat line at login by
  its tick, the Expiry marker by its Shape. Warn about expiring mail says
  which mail they speak of, Deleted or Deleted or sent back, and grays
  nothing on the Minimap tab. If you had it on Off, your chat line and
  marker stay off, as you had them.
- **Alerts in a new order** (Options > General > Alerts): Progress line,
  Chat line at login, the two sounds, Warn about expiring mail, then a
  line under them saying the minimap icon's alerts are on the Minimap tab;
  click the line to go there.
- Also: Warnings first (Options > General > Character order) always puts
  the warnings first; the minimap icon's tooltip names expiring mail while
  either warning is on.

### Minimap icon

- **When it shows** (Options > Minimap): New mail, Mail waiting here, Mail
  on other characters and Nothing waiting each get a tile. Click one and
  its own Icon, Size, Color, Glow, Pulse and Shadow are right under the
  tiles. Your 2.0 settings carry over.
- **Size, Dimmed and Glow** (Options > Minimap, each kind's rows): full
  size or small, a Dimmed tick beside Color, and a glow in the color you
  pick or none. Every kind can be dimmed or bright: New mail can sit back
  dimmed, and your other characters' mail and Nothing waiting can show
  bright. Mail waiting here can mix all three any way.
- **Pulse** (Options > Minimap, each kind's rows): Off, Gentle, Medium or
  Strong. Off keeps the glow on and still.
- **New mail's glow swells as mail arrives** (minimap icon; Options >
  Minimap, New mail's Glow and Pulse): the icon changes first, then its
  glow comes up with one soft swell and breathes at your Pulse. More mail
  while New mail shows swells it again. With Pulse Off or no glow, the
  icon stays still. Flash on new mail is gone from Options > General.
- **A calmer change from one kind to the next** (minimap icon): the glow
  waits until the icon has changed, and on the way back it fades from
  where its pulse is, instead of jumping bright first, before the icon
  changes. Where two kinds wear the same icon, the icon stays as it is
  and only the glow changes. Play in the Minimap tab's preview shows it,
  swell included.
- **Default icon** (Options > Minimap, each kind's Color): the icon in its
  own painted colors.
- **Snooze mark** (Options > Minimap > Nothing waiting, beside Icon): a
  small zZ on whatever icon Nothing waiting wears.
- **Placing the icon** (Options > Minimap > Icon): Anchor (Blizzard's
  default, Inside Minimap, Outside Minimap or Anywhere on screen),
  Position (a corner, or Custom) and Offset to nudge it from there. Reset
  position, beside Lock position, puts it back inside the minimap at the
  top right. Point at an Anchor or a Position and the preview shows it
  there. Shift-drag rides the minimap's edge inside or outside; pull it
  away and it goes anywhere on screen. Your icon stays where it is.
- **The preview** (Options > Minimap, beside the settings): your icon at
  its real size and place on a minimap shaped like yours, round or square,
  with an enlarged view under it level with its settings. On its Preview
  line, Play shows each kind in turn, and the key before it shows or hides
  the expiry marker there.
- **Expiry marker** (Options > Minimap): a heading of its own. Shape is
  one list (Off, or a shape, with Diamond and X new), Size is new (Small,
  Normal or Large), Anchor is now Position, Offset's X and Y share a row,
  and the preview shows the marker enlarged as you choose.
- **Icon lists** (Options > Minimap, each kind's Icon): pictures only,
  in groups with a heading each: Same as New mail and the Group icons
  (for other characters' mail) first, then **Blizzard** (Game's own, the
  game's own mail icon on Retail and on WoW Forever, with Retail
  envelope right beside it on WoW Forever), **Flat** (Flat letter and
  Minimal letter) and **Painted** (every other style from A to Z, Flag
  down among them).
- **Seven more icons for other characters' mail** (Options > Minimap >
  Mail on other characters > Icon): Letter for you, Two pillar boxes,
  Two mail sacks, Two letters, Two sealed letters, Two parcels and Open
  with two letters, beside Group and Group letter.
- **A new setup's icon** (Options > Minimap): New mail's glow breathes at
  Strong, other characters' mail shows the Group icon, nothing waiting
  shows your icon with its snooze mark, and the expiry marker is a "!".
  Settings you already have stay, your Pulse included.
- **Nothing waiting** (Options > Minimap): on Small, the icon stays on the
  map, small, and grows when mail comes.
- **Alt-click the minimap icon** to quiet New mail until more comes: the
  icon then shows as if this character had no mail waiting. Nothing is
  marked read.
- **Ctrl-click the minimap icon** to lock or unlock its place (Alt-click
  in 2.0). Shift-drag still moves it.
- **Count on icon** (Options > Minimap): a plain number, in a size of your
  choice, with a + where there may be more than it could count (242+). It
  counts everything in the mailbox, Done mail included, the same number
  Mail Memory and the tooltip's lines for your other characters show, on
  any icon but a Small one.
- Also (minimap icon): its tooltip opens with In the mailbox, the number
  your mailbox will show, and each other character's line says how long
  ago it was seen.

### Auctions and Mail Memory

- **Auctions are counted as they happen** (Mail Memory): each one you win,
  sell, cancel or let run out is a row at once. A sale on its way reads
  "On its way" in gray, and green "AH Sold" once its gold lands.
- **Sound on a sale** (Options > General > Alerts) plays when an auction
  sells; four cash-register sounds join the list.
- **Expired mail looks gone** (Mail Memory and other characters' boxes)
  and no longer asks you to log in for it.
- **The auction house's own list helps the count** (Mail Memory and the
  minimap icon's count): whenever it shows your auctions (its Auctions
  tab, or an auction addon's), Postbox notes when each one ends, also
  ones posted before Postbox or on another computer, so a + comes when one
  ends while you are away.
- **A number that may be out of date wears a ?** (the minimap icon's
  count, its tooltip and Mail Memory): when unread mail Postbox remembers
  was opened on another computer, or with Postbox off, your own mailbox
  reads 249? and says "Some mail was opened since." until your next visit.
  While new mail is announced, it reads 249+ with New mail arrived, as for
  any arrival, and the ? comes back once you quiet it.
- **A sale's gold time from the auction house** (Mail Memory's On its way,
  and the minimap icon's count): once the auction house's own list of your
  auctions has shown an item you sold, the time its gold arrives comes from
  there, not an hour after the sale, and the count goes up then.
- Also (Mail Memory): a sold auction's row says the gold its mail will
  hold, and its gold coin wears a thin gold edge; mail that came since you
  last looked glows softly as the window opens; the rows stand as the
  Mail tab's do.

### Tooltips

- **A mail's tooltip says when it expires** (Mail tab and Mail Memory):
  "Expires: Oct 21 03:13", orange when it is short.
- **History's tooltip is the whole record** (Mail tab > History): sender,
  gold, every stack, and a sale's price, deposit and fee.
- **A letter you collected from says what it held** (Mail tab and Mail
  Memory), when, and the first two lines of what it said.

### Window and looks

- **Window position** (Options > Window): Beside game windows, or Where I
  leave it, which keeps the window wherever you drag it.
- **Keep a window size of your own** (the resize grip of the mailbox
  window, Mail Memory and Manage Recipients): Shift-click it to save the
  size, right-click to go back to it.
- **Items wear their quality color**, as in your bags (the one bag, a
  row's icon, a mail's attachments and the Send tab's slots).
- **What's new takes you to the settings it names** (Options > What's
  new?): a place that names a setting opens Options on that row.
- **Search the options by everyday words** (Options, the search in the
  title bar): hide, move, skin, autocomplete or money finds the setting.
- **The Mail tab's preview reads clean** (Options > Mail tab, beside the
  settings): nothing in it is cut to "..." any more.
- **Blizzard look**: the close button sits inside the title bar, and the
  Progress line no longer runs into it.
- Also: the mailbox window is a little wider, for longer item names;
  Down to (Arrange > Gold column) writes sums to the gold, silver or
  copper; menus unroll as they open; the mailbox window fades in under
  EllesmereUI's window animation; with ElvUI and EllesmereUI both on, the window wears ElvUI's
  look (Options > Window > Window style); ElvUI's bags gray what cannot be
  mailed; a one-time notice with TradeSkillMaster; Report a bug lists only
  Postbox's own errors.

### WoW Forever

- **Mail rows can show senders by last name** (Arrange > Sender column).

### Fixed

- Send tab: Send no longer sticks on "Sending..." when the server refuses
  a mail, and stays busy until a press's last mail has gone.
- Mail tab: when the game has not sent a mailbox's list, the title bar
  says "No list yet" and Postbox asks again, so new mail shows without a
  /reload.
- Mail tab: opening the mailbox no longer shows "Your mailbox is empty."
  and "Inbox (0)" for a moment before your mail appears.
- Mail tab: right after you take a mail, the list no longer says more
  mail is waiting, and the Inbox count, All mail and the minimap icon no
  longer count the mail you just took.
- Mail tab, Blizzard look: a lit sort button no longer glows past the
  edge of the search box.
- Your bags: using an item should no longer be blocked after a mailbox
  visit.
- Minimap icon: it no longer blinks out, and other addons' map pins
  (Questie's among them) no longer cover it.
- Mail Memory and the minimap icon: mail taken before a /reload or logout
  is no longer counted again.
- Mail Memory and the minimap icon: after you log back in, your own
  mailbox's count wears a + while auctions you left running could have
  sold or run out, until your next visit, as other characters' do.
- Mail Memory and the minimap icon: mail you send with Postbox to one of
  your characters still counts in its mailbox once you log onto it, until
  you open the mailbox there.
- Mail Memory and the minimap icon: mail that arrives in the hour after
  an auction you bought or sold now puts a + on the count, as any other
  mail Postbox cannot name does.
- Mail Memory and the minimap icon: when you are outbid, the mail that
  brings your bid back counts as one, with your bid, where the auction
  house has shown that bid as yours; otherwise the count wears a + for
  it, until your next visit.
- Mail Memory and the minimap icon: a bid of yours that ended while you
  were away (won, or outbid) counts as one mail once the auction house
  next shows your bids without it.
- Mail Memory: an auction you posted on another computer, before Postbox
  or with it off now shows its price on its sale's row, once the auction
  house has shown it in your auctions with a buyout and no bidding.
- Mail Memory and the minimap icon: unread mail you open on another
  computer, or with Postbox off, no longer reads as new mail arrived with
  a + on the count.
- Mail Memory and the minimap icon: in a mailbox holding more than the
  game's 100, the mail past the 100 stops counting once the listed mail
  starts to expire, and the count wears a + for what may still be there.
- Mail Memory and the minimap icon: mail one of your characters sent
  another that runs out unopened now counts in the sender's mailbox from
  the day the game sends it back.
- Mail Memory and the minimap icon: a stack that sells in parts is one
  sale on its way, and the count wears a + until the next visit, as the
  game may send its gold in one mail or several.
- Mail Memory and the minimap icon: for an auction posted on a character
  you then left, the + comes when the auction really ends, by the length
  you listed it for, not two days after you posted it.
- Mail Memory and the minimap icon: when the auction house says it holds
  back the mail for a purchase or a canceled auction a while, that mail
  counts when it arrives, not before.
- Mail Memory and the minimap icon: a crafting reagent bought at the
  auction house counts as one mail, not two.
- Send tab: a C.O.D. the game would refuse stops at Send with the reason:
  over 10,000 gold, or on WoW Forever while Blizzard has C.O.D. off.
- Send tab: a stack the game will not attach no longer holds up the
  stacks queued behind it.
- Send tab: a pinned name opens the next visit after a send, and your own
  name can no longer be pinned.
- Mail tab, Blizzard look: every row of the list sits on parchment with
  Done mail folded or open, the open Done bar fills its row edge to edge,
  and the closed Done button sits over the list's own rows and their lines
  at any window height, with no row or line of its own.
- Mail tab, Blizzard look: the closed Done button stays at the bottom of
  the list at any window height and UI scale, as in the other looks, and
  Done mail opened ends there too, with no empty parchment under it.
- Mail tab, Blizzard look: the Done button, the open Done bar and the
  totals under the list draw a clean gold edge at any UI scale, with no
  gray line or dark edge outside it.
- Mail tab: the rows no longer shift sideways when Done mail is folded or
  opened.
- Mail tab: after you open or fold Done mail, a quick second click no
  longer lands on the mail that has just come up under the pointer.
- Mail tab, Island look: the Done island opens at the first click or
  wheel step on any visit, also while the game is still sending the list.
- Mail tab, the Done button at the foot of the list: its round ends no
  longer show a faint light line on either side.
- Mail tab, the Done button and the open Done bar: their words sit in the
  middle, not a pixel low, where a font pack replaces the game's own font.
- Mail tab, Send tab and Mail Memory: the small icon buttons (in the
  search box, on the title bar, History, Sent, Manage Recipients and the
  pins) sit centered at any UI scale.
- Also fixed: Where I leave it opens the game's windows at the left of the
  screen; canceled and expired auctions leave no "AH Canceled" or "AH
  Expired" row behind; Delete on an opened mail names what it still
  holds; a resize grip's hint comes back after a drag; buttons that open
  and close something say what the next click does; a caged battle pet
  is named in its tooltip; Options > Window under ElvUI follows ElvUI's
  colors after you change them.

### License

- From 2.1.0 Postbox is under the PolyForm Noncommercial License 1.0.0
  with four notes (the LICENSE file): free to use, read, change and fork;
  nobody earns money from a copy, and only the author publishes it on
  addon sites. 2.0.0 and earlier stay under the GPL v3.

## 2.0.0

*Restart the game once after updating (a /reload is not enough).*

### New

- **Blizzard look** (Options > Window > Window style): rebuilt from the
  game's own art (its window frame, red and dark buttons, tabs, boxes and
  dropdowns, and your mail on its letter paper), and the default on the
  game's own UI. If you never chose a Window style, this is the look you
  meet after updating; a style you chose is kept. Its own settings
  (Options > Window): Row texture (Light parchment, Dark parchment or
  None), Buttons (which are red) and Background opacity.
- **Sent mail** (Mail tab > History): History has **Received** and
  **Sent**. Sent lists what you mailed, to whom, with its gold and any
  C.O.D. On the Send tab, the clock at the left of Send mail opens it
  while History is on.
- **Mail you send your own characters shows in their box** (Mail tab and
  Mail Memory): what you sent or returned to another of your characters
  since its last mailbox visit, under "Sent by you since its last visit",
  and its count is a number where it said "new". It covers mail sent or
  returned through Postbox while History is on. A mail you returned is
  also in History > Sent, marked Returned with the expiry marks' arrow.
- **New since last visit** (Options > Minimap > When to show): the icon
  shows only while mail has arrived since you last opened this
  character's mailbox. It needs Remember mailboxes.
- **Sort and filter** (Mail tab, the sort button in the search box): order
  your mail by date, time left, gold or sender (click a sort again to
  reverse it; its arrow shows which way), or show only unread mail, mail
  with gold or mail with items. History has it too, and Mail Memory and
  Manage Recipients have the same button to sort by.
- **Search finds mail by its items** (Mail tab, History and Mail Memory):
  type an item's name to find any mail it's attached to.
- **Sold auctions show the item that sold** (Inbox, History and Mail
  Memory): an AH Sold mail wears that item's icon wherever Postbox can
  tell which it was. Prefer the gold coin? Set AH Sold icon to Gold on the
  Item icon's card while arranging.

### Mail tab

- **A new way to switch characters** (Mail tab > Inbox): click Inbox for
  your character list and pick a character to see their mail; your own is
  always first. Right-click Inbox to come back to your own mail. Inbox
  wears your class icon, and Mail Memory switches characters the same way.
- **A simpler bar above the mail list** (Mail tab): Inbox, the History
  clock, and one box for search and sort. Click the lit History clock
  again to go back to Inbox. Inbox and Done keep their width while a
  collect run counts them down, and the History clock is underlined while
  History is on screen, as Inbox is.
- **Several filters at once** (Mail tab, the sort menu): each filter you
  tick shows as a small chip under the sort button, with an x to let it
  go. The collect buttons take only the mail you can see.
- **Gold as coins** (Arrange > Gold column > Written as): mail rows can
  show gold as coin icons instead of letters.
- **Attachments on hover** (Options > Mail tab, and the Item icon's card
  while arranging): on Fan out, a mail's items open from its own icon, as
  one piece. Fan out is the default on a new install and after a reset;
  updating, you keep what you had.
- **Easier to read rows**: item names, time left, gold, slots, the totals
  strip and the Search placeholder are a size larger on the default UI,
  and the same size on every client and in every window style.
- **An auction mail shows the item it holds** (Mail tab): when the game's
  subject names one item and the mail holds another, the row and the
  opened mail show the item inside. Its tooltip still shows the game's
  own subject.
- **History shows when each mail was collected** (Mail tab > History), at
  the row's far end, where the Inbox keeps its time left. A History layout
  you arranged yourself stays as it is.
- **Done keeps its own sort order** (Mail tab): an order you pick on Done
  leaves the Inbox's alone. Until you pick one, Done follows the Inbox.
- **Class icons** (Options > General > Characters > Class icons): the art
  for your characters on the Inbox button and in its character list: the
  game's own, Painted, Pixel, Comic, Glyphs in class colors, or the game's
  round portraits (Game (round)). With EllesmereUI installed its sets are
  offered too, under a thin rule, and None shows no icon. The row's box
  shows the chosen style's icon at its left.
- **Character order** (Options > General > Characters): how the Inbox
  button's character list is ordered: Warnings first (as before),
  Expiring soonest, Most mail, Name or Last played. The character you are
  playing is always first. Warnings first stays in the list, gray, while
  Warn about expiring mail is Off.
- **Hidden characters** (Options > General > Characters) is one list:
  tick a name to hide that character, tick it again to show it, or Show
  all. While your other characters are all hidden, the Inbox button keeps
  its class icon and list, so they are one click away under Hidden. The
  row stays usable while Remember mailboxes is off.
- The mail list opens at its top after a visit that ended in a search, a
  filter or another character's mail.

### Send tab and Manage Recipients

- **Manage Recipients is a table**: one line per name, in columns
  (Category, Class, Level, Played, Mailed), with a note, a hide and a
  delete mark at the end of each row. Category names every list a name is
  in (Guild, Friends, Recent).
- **Favorite and hide in Manage Recipients**: double-click a name (or
  click its star) to favorite it, right-click to hide it. Shift-click and
  Ctrl-click select several names, and the buttons at the bottom favorite,
  hide or delete them together.
- **Notes** (Manage Recipients): each name's note in a column of its own;
  click a note, or its empty place, to write or change it.
- **Mailed** (Manage Recipients): when you last mailed each name, and you
  can sort by it.
- **Recipient pin** (Options > Send tab): pin a name in the Send tab's
  Recipient box and that character starts every mailbox with it, until
  you click the pin again. Your other characters are left alone. The
  option turns the pin off.
- **Right-click hides a name** (Send tab, the names offered under the
  Recipient box and the contact list); the star at the end of a name
  favorites it. Hidden names wait under Hidden at the foot of both lists,
  Favorites included, one click from coming back. Under the Recipient box
  the line shows up to three names that match what you typed, then See
  all opens Manage Recipients.
- **Choose where suggested names come from** (Options > Send tab): your
  alts, your guild, your friends, people you mailed recently, and players
  you grouped with recently. Favorites stay whatever you switch off.
- **Recently mailed and Recently grouped** (Send tab, All): the people you
  mailed are under Recently mailed, and a new Recently grouped section,
  above Guild, lists the five you grouped with last. Manage Recipients'
  Category says Recently mailed too.
- **The people you mail come first** (Send tab, the names offered as you
  type): favorites, then the people you mail most, then everyone else.
  Only names that match what you typed are listed, as before.
- **Delete also hides** (Manage Recipients): Delete on a name your guild,
  friends or recently grouped list still offers also hides it, so the
  Send tab stops offering it, and the question says so. Show, under
  Hidden, brings it back.
- **A hidden name is listed only under Hidden** (Manage Recipients): after
  Hide or Delete the row leaves the list you are on; Hidden is the one
  place to find it and Show it.
- Manage Recipients can delete a saved name that no list offers any more,
  and its Guild list fills in by itself once the roster arrives.

### Options and Arrange

- **Five tabs** (Options), in a new order: General, Window, Mail tab, Send
  tab, Minimap, with expiring-mail warnings and new-mail sound and flash
  under **Alerts** on General.
- **Search the options** (the options' title bar): finds any setting and
  takes you to it, on whichever tab it is, highlighted for a moment
  wherever your pointer goes; a setting on an Arrange card opens arranging
  on that card. Down and Up choose a result, Enter opens it.
- **Text size** (Options > Window) works in every window style, and all
  of Postbox's text is a comfortable size on the default UI.
- **Sound on new mail** (Options > General > Alerts): six new soft sounds
  of Postbox's own (Soft rise, Marimba, Bubble, Glass tick, Three notes and
  Low bump), and EllesmereUI's own alert sounds while it is loaded. Wood
  tap is now called Tock. Envelope has left the list; if you had chosen
  it, you hear the mail chime until you pick another.
- **Arrange**: each column's card holds its own settings (stack counts,
  quality marks, expiry marks), and the options step aside while you
  arrange.
- **The last 7 days** (Options > General): a weekly summary of gold earned
  and spent by mail, and mails collected and sent, on one line, for all
  your characters or this one (the people button at its right end). Point
  at Earned or Spent for its parts, in coins: auction sales, the auction
  house's cut, deposits, auctions bought, C.O.D. and gold sent. Deposits
  and the cut count from this version on. On a tight line, large gold is
  written short (482k) and the tooltips give the exact sum.
- **Nothing waiting** (Options > General): when no character has mail
  waiting, the summary shows a quiet mark and when a mailbox was last
  seen, in place of an empty box.
- **Keep History for** (Options > General > Memory and history) goes up
  to a year: 60, 90 and 180 days and 1 year join the list, with Never at
  its top.
- **History holds** (Options > General > Memory and history): how many
  mails History keeps for each character, 1,000 (as before), 2,500 or
  5,000, Received and Sent each. Each 1,000 adds about 0.3 MB to Postbox's
  saved file, for each character.
- **What's new** (Options > What's new?): on retail, the Forever mark and
  **Now on Forever** at the left of its title bar say Postbox runs on
  Forever too. Its headings stand apart, with a thin rule after each, and
  wear Postbox's gold when your accent is white or gray.
- **What's new no longer opens by itself**: after an update, a small dot
  on the cog on the mail window's title bar shows there is news until you
  open the options, and one on What's new? at their foot stays until you
  open it.
- **Tooltips name their gestures the same way**, one per action:
  `Click: sort · Right-click: reset`.
- **The sort buttons say their order the same way** in Mail Memory and
  Manage Recipients as on the Mail tab: `Sort: Name, A to Z`.
- **The sort button's arrow shows the order** (Mail tab, Mail Memory and
  Manage Recipients): up for smallest first (A to Z, oldest, least gold),
  down for largest first (newest, most gold, Z to A). The chosen row in
  its menu points the same way.
- **Reset in the sort menus** has its own button at their foot, lit only
  when there is something to reset.
- **Remember sort order** (Options > Mail tab): on, each list keeps the
  order you chose; off, every list is back to newest first at your next
  visit. Filters are always let go when the mailbox closes.
- **Escape closes one thing at a time**: an open menu or list first (the
  sort menu, the character list, the Send tab's contact list, any
  dropdown), then an editor, then the options, then the mailbox. In a
  search box with words in it, the first press clears it and the second
  leaves it.
- **Warn about expiring mail** (Options > General > Alerts), the new name
  of Warn about: Off, Deleted, or Deleted or sent back.
- **The expiring-mail marker is set on the Minimap tab** (Options >
  Minimap > Expiring mail marker): Minimap marker and its shape, color,
  anchor, offsets and Larger when alone. Alerts (Options > General) keeps
  Warn about expiring mail, the chat line, and new mail's sound and flash,
  and its Minimap marker row has a button to the marker's settings.
- **Position and Lock position** (Options > Minimap) stand under When to
  show, in the When it shows group; the Place heading is gone. Position's
  places read Top right, Top left, Bottom right, Bottom left and Custom.
- **Count on icon** (the minimap icon): from 100 up the number is a touch
  smaller so it stays on the icon, and reads 99+ only when it is too wide
  even then.
- **Reset this tab** (Options > Minimap) also puts back the minimap icon's
  size and place under EllesmereUI's minimap.
- **The Minimap tab's name is gray while the minimap icon is off**.
- **The minimap icon's tooltip** wears the same gray as every other
  Postbox tooltip.
- **Every row is always listed** (Options): Text style and Border size
  are grayed with the reason when they don't apply, where they used to be
  hidden, and the options' search finds them.
- **A grayed setting says first why it is gray** (Options): the line that
  tells you what to turn on opens its description, in your accent color.
- **Plain setting names** (Options): white in Dark and dark ink in Light,
  so your accent marks the group headings and the values you have chosen.
  In Light, the dropdown arrows and the icons on Arrange, Character Groups
  and Manage Recipients wear your accent. The Blizzard look keeps its gold
  names.
- **Shorter descriptions** (Options > Mail tab): Finished mail's seven
  settings and the tab's own text about Arrange each say only what the row
  can't show.
- **The description under the Preview stays** (Options) on the last
  setting you pointed at, and the Preview keeps showing it when the
  pointer moves away; only the ring on the Preview goes out. A long
  description ends in "..." rather than cover the Preview, and shows whole
  in a tooltip when you rest the pointer on it.
- **The Preview shows each item's name whole** (Options > Window), with AH
  at the left of its row and your own gold as your name and the amount.
- **Test mail** has its own switch over the options' Preview, and reads
  **Testing** while it is on, lit so it is easy to spot: a ring and tint of
  your accent, or in the Blizzard look the game's button held down or lit.
- **Reset to defaults** (Options footer): Reset everything and Reset
  settings ask in fewer words: one line says what happens, then what is
  cleared and what is kept, recipient pins included.
- **The footer's tooltips stand by their button** (Options: Reset to
  defaults, Report a bug), and each reset's tooltip stands beside the menu.
- **Buttons that match the dropdowns** (Options): Arrange, Character
  Groups and Manage Recipients, with room between each icon and its
  words. A dropdown's list with icons (Class icons, Bar icon, Icon style)
  opens flush with its box.
- **Dropdown lists that scroll line up with their box**, and the
  highlight runs right up to the scroll bar.
- **If you picked EllesmereUI's or ElvUI's look and play without it,**
  Postbox wears the Blizzard look until that UI is back (Options > Window
  > Window style).
- **Text style and Text weight** (Options > Window): Text outline is now
  called Text style, and a new Text weight under it offers Bold for Barlow
  Semi Condensed and the five new fonts.
- **Five new fonts** (Options > Window > Font): Expressway (with
  Typodermic's permission), Fira Sans Condensed, Noto Sans, Overpass and
  Roboto Condensed, each in Regular and Bold, on Latin and Russian clients
  alike. The Font list draws each name in its own font, and your choice
  too when the list is closed.
- **Postbox's own cog** on the title bar, plain gray, takes your accent
  only while the options are open; the Blizzard look keeps the game's
  gear.
- **Every window's close X sits level with the cog**, the same distance
  from its edge.
- **New icons for Mail Memory, Character Groups and Manage Recipients**:
  on the options' General tab in your accent color, on the buttons that
  open them, and on their own title bars. Mail Memory's is an envelope
  with a clock.
- **New small icons on the Mail tab's bar**: the History clock, the
  every-character toggle and the sort button are one set, fitted to whole
  pixels so their lines stay crisp. The Send tab's Sent clock and Manage
  Recipients button, and the options' search box, Report a bug and Reset
  to defaults, wear the same set.
- **The every-character toggle** (the Search box on the Mail tab and in
  Mail Memory) shows one figure, and two while every character's mail is
  shown.
- **The Sent clock is part of Send mail** (Send tab), in a cell of its own
  at its left, in the Postbox, EllesmereUI and ElvUI styles and the
  Blizzard look.
- **The Manage Recipients button** (Send tab, end of the Recipient box) is
  a key like History and the sort button, in the window's neutral gray.
- **Item icon** is the new name of the Icon column, in Arrange and in the
  options' search.
- New installs start with three category buttons under the mail list: All
  bought, All sold and All expired. Yours stay as they are.
- Mail counts always show on Inbox, the collect buttons and each
  character's box; the setting for them is gone.

### WoW Forever

- Mail rows can show senders by first name (Arrange > Sender column).
- An auction mail's tooltip names the auction house it came from (Mail
  tab), since WoW Forever has three.

### Fixed

- Mail tab: an auction mail the game gives no title shows the item it
  holds. Where the game's subject stays "Retrieving data", the row, its
  tooltip and the opened mail name the item inside, and History and Mail
  Memory keep it under that name. With no title to say how the auction
  ended, the row says **AH Mail** where the sender goes, its tooltip says
  why, and All mail collects it.
- Mail Memory and another character's box on the Mail tab: a sold,
  expired or won auction listed before its mail lands wears the item's
  icon, where a question mark showed while the game had not loaded it.
- Mail tab: a friend's or guild member's name wears its class color the
  first time the mail is listed, on every visit, in Mail Memory and History
  too. It stayed plain until the Send tab had been shown once after a
  login or a reload.
- Send tab: the Recipient box keeps a name you typed in full. With "Bob"
  typed and a longer "Bob-Draenor" suggested, the box stays on Bob.
- Send tab: your own character is no longer suggested to itself when you
  favorited it on another character.
- The bank and other game windows work after a visit to the mailbox with
  Dock beside game windows on, in WoW Forever too: docking leaves the
  game's window layout alone. A game window you open beside the docked
  mail window, such as the character sheet or the group finder, still
  opens clear of it, beside its right edge.
- Mail tab, History and Mail Memory: a row's tooltip follows the row under
  the pointer, so when you take a mail and the next moves up, or the list
  scrolls, it describes the mail now under it; the same goes for names in
  Manage Recipients and the Send tab's contact list.
- History records what you paid for an auction you won, also when its
  mail was still unread.
- Character list and the minimap icon's tooltip: a character whose mail
  Postbox couldn't count says **new** (or **2+**) instead of 0.
- An auction you posted counts as mail on its way once it has
  surely ended, so that character says **new** rather than 0 until you
  open its mailbox.
- History: changing between Received and Sent lets a filter go, so
  neither list hides entries behind a filter set on the other.
- After a fight, a game window opened beside the mailbox sits where it
  should, also when the Postbox window was moved or closed during combat.
- Tooltips say what a click does right now: the options cog says **Click:
  close** while the options are open, the minimap icon says **Click:
  Characters** at a mailbox, and a favorite's row in Manage Recipients says
  its click removes the star.
- Mail tab's Inbox and Mail Memory: the character list opens clear of its
  button's tooltip, which goes when you click and is back the next time
  you point at the button.
- Mail tab: scrolled to the end, the list stops at its last finished mail,
  with no strip of empty space under it.
- Mail tab and Mail Memory: a won auction's tooltip gives its exact price
  whenever the row shows it short (35s for 35s 40c).
- Send tab: the contact list closes when you click elsewhere, and queued
  items can be linked (Shift-click) and tried on (Ctrl-click) like attached
  ones.
- Send tab: the favorites, the other name lists and the names offered as
  you type always open over the Subject box. After the game had asked you
  to confirm a send, they could open underneath it until a reload.
- Character Groups: a group dragged in the groups window lifts the moment
  you press its grip and lands where you drop it, and the list shows
  everyone in the group first.
- Mail tab: a character group made of only the character you are on no
  longer shows an empty button on that character; it shows on your others.
- History opens and searches quickly however long it gets.
- The words on the bar over finished mail sit dead center at any scale.
- Send tab: the fields are evenly spaced, and the Ctrl+Enter hint on Send
  mail is smaller.
- The hint lines at the foot of Postbox's tooltips sit safely beside
  addons that restyle the game's tooltips.
- The window's resize grip resets on a right-click's release, and only the
  left button resizes.
- Options: grayed rows on the General and Minimap tabs name the right
  setting to turn on.

## 1.60.0

**Postbox now runs in World of Warcraft: Forever as well as retail**, from
the same download. Found a bug? Open an
[issue on GitHub](https://github.com/egsherlock/Postbox/issues) or leave a
CurseForge comment (**Report a bug**, at the foot of the options, gives you
a report to paste in). *Restart the game once after updating.*

### World of Warcraft: Forever

- **Full names everywhere:** first name and surname in recipients, replies,
  Character Groups, Mail Memory and History. Type "Abla Stone" or
  "Abla-Stone".
- **Forever's mail rules:** characters are filed by ruleset, and Postbox
  warns before mail to another ruleset or to a first name alone.
- **A slow send isn't called failed,** and Reload works after a style
  change. Controller players get Blizzard's mailbox.

### Expiring mail

- **Expiring mail says where it goes:** in its last three days (one for
  C.O.D.), a curved arrow means it returns to its sender, a bin that it
  will be deleted.
- **Warn about** (General) sets what the login line and the minimap marker
  warn of: mail to be deleted, deleted or sent back, or nothing.

### The bar over finished mail

- Quieter and out of the way: a small island at the list's foot that opens
  into the bar when you scroll to it or click it.
- **Finished mail** (Options, Mail tab) sets its look, words, count, icon
  and colors.

### At the mailbox

- **Gold from strangers waits for your answer** where the game asks first;
  Postbox never answers for you.
- A C.O.D. price is red, as spent gold is, so amber means only time running
  out.
- Tooltips end with one gesture per line.

### Options

- **A General tab comes first,** with every character's mail as its box was
  last seen.
- **Choose the sound for new mail,** with a button to hear it.
- **Test** tries your settings on sample mail, at a mailbox or away.
- Windows open beside what opened them, and a grayed-out setting says what
  turns it on.

### Fixed

- The Send tab waits when the game asks you to confirm a send to someone it
  doesn't know, and Cancel keeps your draft.
- Sending more than 12 items in one press sends every mail in full.
- Delete when done deletes every letter you empty, and History keeps its
  words.
- A new C.O.D. mail no longer sets off the expiry warnings early.
- Reset this tab on the Minimap tab also forgets where you dragged the icon.

## 1.50.0

**Make Postbox yours.** Arrange the window your way, pick the new Postbox
style in Dark or Light, and let Postbox do more of the work at the mailbox.
*Restart the game once after updating (a /reload is not enough). Coming from
1.40? So much changed that your settings start fresh on 1.50's defaults: on
the default UI that's the new Postbox style (the Blizzard look is under
Options, Window). Your recipients, Mail Memory and History are kept.*

### Arrange your window

- **Arrange:** click the mark beside the cog, then drag any column by its
  heading or straight from a row, right-click to hide it, click it for its
  choices. The totals, All mail and the category buttons move too. A panel
  beside the window explains it all, and Escape steps back.
- **Each list keeps its own layout:** one-line rows, Larger mail rows and
  History. **Test mail** fills the list while you arrange, even away from a
  mailbox.
- **Row layout:** Columns lines every figure up like a table; Packed keeps
  each mail's figures together and gives the subject the rest of the row.
- **Character Groups:** put characters together (bank alts, crafters) and
  give each group its own collect button.

### New looks

- **The Postbox style** replaces Postbox Modern and is the default on the
  game's own UI: Dark or **Light mode** (crisp dark text on paper, your
  accent in the underlines and ticks), with your accent (Gold, White, your
  class color or any color), background, border, corners, row stripes,
  font and text size. In Dark, the tabs, Inbox and History and the other
  buttons like them are a clean neutral gray whose words brighten when you
  point at them; under EllesmereUI the Mail and Send tabs match the options.
- **Window scale** from 80% to 130%, in every style.
- **Text stays readable** at any opacity: in the Postbox style its color
  follows what it sits on, and an accent too dark to read is lifted, under
  EllesmereUI and ElvUI too.

### At the mailbox

- **Collecting follows your list:** every button, search and selection
  takes mail in the order shown, and a mail with several stacks of a
  limited item gives you the largest first.
- **Keep bag slots free** (1 to 12) while collecting. **Full bags stop a
  run cleanly**, saying how many mails are left; make room and click again.
- **Stuck** means one mail's own problem: a small triangle and the game's
  own words, cleared as soon as the mail can come out.
- **Sort by time left:** newest first or expiring first, on the Mail tab
  and in Mail Memory, remembered.
- **Senders in their class color**, **stack counts and larger quality marks
  on item icons**, and **time left on every mail** ("9h", "3d").
- **Take one item without opening the mail:** set Attachments on hover to
  Fan out and click the one you want. C.O.D. still asks first.
- **Tooltips read the same everywhere**, with only what the row doesn't
  already show.
- **The status line counts what you send too:** "Collected: 20 · Sent: 1".
- **An opened letter shows only the buttons it needs:** nothing to collect,
  no Collect button, and emptying a mail while it's open leaves exactly the
  buttons reopening it would show.
- **Category buttons are off by default**, so All mail and the list get the
  room. **Show category buttons** (Options, Mail tab) brings back the sweeps
  by kind and your groups' buttons.

### The minimap icon

- **When to show:** New mail, Mail on any character, or Always (resting in
  gray until something arrives).
- **Expiring mail:** a small marker, red unless you pick another color, when
  mail on any character is close to being lost. Choose its shape (dot, ring,
  square, bar, "!" or a triangle that fits its spot), put it on any corner,
  side or the center of the icon, and nudge it a pixel at a time with
  **Offset X** and **Offset Y**. On **Always** it stays on the map while the
  icon is hidden, the same size and in the same place; **Larger when alone**
  makes it bigger there.
- **Glow color:** gold, your accent, your class color, white or any color you
  pick, for the glow, its pulse and the new-mail flash. It replaces Accent
  tint.
- **A tidier Minimap tab** in five groups (When it shows, Icon, Glow,
  Expiring mail, Place), with a big live preview beside the icon at its
  real size. Settings with choices show them side by side, and a
  grayed-out setting says what turns it on.
- **Count on icon**, and sizes from 16 to 40 px.
- **A tidier tooltip:** your own mailbox first, then each of your other
  characters with mail.
- **The Minimal badge style is retired:** its dot clashed with the
  expiring-mail marker.

### History and Mail Memory

- **History has its own layout**, shows when you collected ("3d ago" or the
  date), and its search can look through every character.
- **Keep History for: Never** turns History off, after asking.
- **Mail Memory shows what each mail holds**, and you can hide characters
  you no longer play.

### Sending

- **Sending gold asks first**, and asks again if the name, the amount or
  C.O.D. changes before you answer.
- **Ctrl+Enter sends** from any box, the gold included (a setting, on by
  default).
- **After sending, keep** nothing, the recipient, or the recipient and
  subject.
- **Shift-click** an attached item to link it, **Ctrl-click** to try it on.

### Options and commands

- **Five tabs**, and a panel beside them that explains and previews
  whatever you point at, in a sentence or two.
- **The Window and Mail tabs preview the Mail window, small:** its tabs,
  mail rows, the totals band, the category buttons and All mail, wearing
  each tab's settings live.
- **Reset to defaults** opens a menu: Reset this tab, Reset settings or
  Reset everything, each saying what it clears before it asks.
- **What's new?** in game, from the options or `/postbox whatsnew`.
  **`/pb`** works like `/postbox`, and either on its own opens the options.
- **French, German and Spanish** with their proper accents; Chinese gold
  amounts in 万/亿 and 萬/億.

### Fits your UI

- **EllesmereUI:** your font everywhere from login, your accent, and
  **Match EllesmereUI** opacity and border, like the windows beside Postbox
  (atrocityEssentials' included). EllesmereUI's Blizzard Style puts Postbox
  in its Blizzard look to match.
- **ElvUI:** your ElvUI accent, live.
- **Baganator and EllesmereUI bags** gray out unmailable items correctly
  when you switch to Send.

### Lighter

- **A fraction of the memory garbage:** a 50-mail list refresh leaves under
  2 KB behind (35 KB in 1.40), a collect run about a third of before, and
  switching Mail/Send redraws your bags once. Away from a mailbox, nothing
  runs on a repeating timer.

### Fixed

- Updated for patch 12.1.5.
- Everything Postbox does stays with the exact mail you chose, even when the
  mailbox reorders itself while it works: a C.O.D. you confirm pays once,
  and "C.O.D. paid" appears only once the payment is seen; deleting in bulk
  only ever removes finished mail you chose.
- Send refuses C.O.D. with queued attachments instead of sending, and
  Ctrl+Enter sends a mail once.
- A C.O.D. mail with several items comes out whole after you pay.
- A letter holding only gold keeps its words in History, and Delete when
  done removes every letter you empty, the first after login included.
- A slow server reply no longer marks a mail stuck, and the reagent bag no
  longer counts as room for collecting.
- Collecting auction mail no longer flashes a "Read, nothing left (1)" bar.
- Grayed-out bag items keep one steady gray while you attach, and Baganator
  repaints cleanly.
- Short gold figures never round up: 12,960g reads 12.9k.
- The mail list stops at its last mail, its scroll arrows point the right
  way, and slot counts are never cut short.
- Postbox's questions open in front of its other windows.
- On EllesmereUI: your look is there from login, a chosen border no longer
  shows a shadowed frame inside the window, and the icon sits right on
  round minimaps and the Classic ring.
- Flash on new mail plays for the mail that brings the minimap icon up.
- Recent recipients remember their realm: a name you mailed on one realm is
  offered with its realm on every other, and your characters on other realms
  wear their class color in the Send tab, Manage Recipients and the groups.

## 1.40.1

### Improved

- **Read mail stays in the list**, under a divider that waits at the foot of
  a long inbox with **Delete all**. Click the divider to fold it away;
  Postbox remembers.

### Fixed

- No more stray scroll bar on a list that already fits.
- The resize hint no longer reappears while you drag.
- The "Read, nothing left" bar no longer shows mail through it or leaves a
  gap at the bottom.

## 1.40.0

**The biggest Postbox update yet.** Every character's mailbox in one place, a
History of everything you collect, and a tidier inbox.
*After updating, restart the game once (a /reload is not enough) so Postbox
shows up in the minimap's addon menu.*

### New

- **Every character's mailbox, in one place.** Mail Memory remembers what each
  of your characters has waiting. Check any of them from the minimap icon,
  wherever you are, or right in the Mail tab when you are at a mailbox, and
  search all of them at once.
- **History.** The clock beside Inbox lists everything Postbox collected: when,
  from whom, what it was worth, and what each letter said. It keeps a week, or
  up to a month if you like.
- **Warnings before mail is lost.** Postbox tells you when mail on another
  character is about to expire, or has been waiting on a character you have
  not played in weeks.
- **See new mail before you reach a mailbox.** Auctions that sell, expire or
  are bought while you are away show up in Mail Memory by item name.
- **From alts.** A new button collects everything your own characters sent
  you, on any realm.
- **Alt+right-click attaches every stack** of an item at once; whatever does
  not fit waits in the queue.
- **Postbox speaks Traditional Chinese (繁體中文),** translated by samuelbears,
  who also brought us Simplified Chinese. Thank you! If a word reads oddly,
  please say so on GitHub.

### Improved

- **One tidy inbox.** Mail still to collect comes first. Read mail with
  nothing left in it folds away under a divider that deletes it in one click.
  Rather have it elsewhere? Options can give it a tab of its own, or delete it
  for you as you go (History keeps what it said).
- **Compact rows by default,** lined up in neat columns. You choose what each
  row shows (gold, slots, time left) and in what order; "Larger mail rows"
  brings the two-line rows back.
- **Clearer counts.** Inbox counts everything in the box, each button counts
  what it would collect, and a button with nothing to do is greyed out.
- **Crafted items and reagents show their quality mark** on the icon.
- **Handy shortcuts:** click "Stuck" in the title bar to see only the mail the
  game would not hand over, right-click "Attachments" to empty a mail you are
  writing, and clear a search with one click. "AH Bought" is back, and its
  button now leads the row.
- **Faster** on big mailboxes and long histories, and the options fit on
  screen again.
- Also: names without the realm, searching "sold" or "AH" finds auction mail,
  Mail Memory can list what expires first and be made wider, the resize grips
  explain themselves, and the new-mail sound and flash work with Mail Memory
  switched off.

### Fixed

- The minimap icon's tooltip could say "Nothing waiting" on a character whose
  mail had arrived while it was logged out.
- "Stuck" warnings could appear on mail that was never refused.
- Buying from the auction house played the new-mail alert twice.
- The Postbox Modern look could interfere with other addons' tooltips.
- Mail Memory lost track past 50 mails, and one of its tooltips could cause an
  error.

## 1.39.0

### New

- **Postbox speaks Simplified Chinese**: every window, message and tooltip,
  translated by samuelbears. Thank you!
- Traditional Chinese still shows English. It needs a translation of its own,
  and contributions are welcome.

## 1.38.0

### New

- **The queue is visible.** Items waiting to be sent sit in a grid beside the
  attachment slots, in order, and are greyed in your bags. Hover one for
  details, right-click to take it out.
- **A run of mails explains itself.** Send confirms the run first (mails,
  items, total postage), counts it off as it goes ("Sending 2 of 3..."), and
  says when the game is waiting for your answer about an item.
- **Ctrl+Enter sends**, from any field.
- **Padlocks in EllesmereUI's bags and Baganator** on items that cannot be
  mailed, while the Send tab is open.

### Improved

- **Money has its own column** in the mail list: green for gold arriving,
  amber for a C.O.D. price, red for what a won auction cost.
- **Time left shows on the row only when a mail is about to go** (under three
  days, or under a day for C.O.D.). The tooltip always has it.
- **Enter takes a completed name whole**, realm included, and **Tab moves
  straight to the next suggestion.**
- **A mail with no subject is titled after its first item**, as the game does
  it.
- Also: the totals line is shorter and stays inside the window, resizing is
  free again, and "All bought" is now "All won".

### Fixed

- A queued item the game asks about first (a recent purchase you could still
  return) repeated its dialog after the first mail went. It is now asked once,
  on its turn.
- Attached and unmailable items lost their greying in EllesmereUI's bags and
  Baganator after switching tabs.
- The postage shown covered only the first mail of a run.

## 1.37.0

### New

- **Pick the mails to collect.** Shift-click selects a range, Ctrl-click picks
  single rows, and the big button reads "Collect 5 selected".
- **Right-click the resize grip** to put the window back to its default size.
- **Gold in a mail is a coin tile** in the reading view: click it to take just
  the gold.

### Improved

- **Auction rows say what happened**: "AH Won", "AH Sold", "AH Expired" or
  "AH Cancelled", with the item's name.
- **The options panel is two columns**, in the window's order.
- **A slim scroll bar** on every list, shown only when something is off
  screen.
- Also: a tidier reading view, whole rows at the smallest window size, and
  "Attachments 3/12" counts up with the queued count beside it.

### Fixed

- Queuing a thirteenth attachment did nothing under some bag addons. It works
  with every bag addon now.
- A recipient favourited from the recipient manager could be filed under a
  lowercase name.

## 1.36.0

### New

- **Post more than twelve items in one go.** With every slot full,
  right-clicked items queue up, and "Send 3 mails" posts them all to the same
  person. Gold and C.O.D. go with the first mail.
- **Search the inbox** by sender or subject. The big button then reads
  "Collect shown".
- **Return to sender** on any mail the game lets you return, not only C.O.D.
- **An unsent draft survives leaving the mailbox**: recipient, subject and
  message come back at the next one. Attachments and gold cannot, because the
  game drops them.

### Improved

- Enter moves from Recipient to Subject to the message, as in the game's own
  send window.

## 1.35.0

### New

- **"Keep recipient after send"**: the name stays in the Recipient box after a
  mail goes, for a run of mails to the same alt. Off to begin with.
- **"Show category buttons"**: switch it off to hide the five sweep buttons
  under the list and give the list two more rows. On to begin with.

### Improved

- **If another addon brings Blizzard's mail window back beside Postbox's,
  Postbox puts it away again**, and `/postbox debug` names the addon.

### Fixed

- Tab in the recipient box skipped rows and sometimes seemed not to move. It
  now steps down one row per press, Shift+Tab steps back, and Escape still
  restores what you typed.
- Cyrillic names in the address book: a favourite's first letter drew as a
  box, a chosen name arrived one letter short, and picking one from Alts,
  Friends or Guild did nothing. A Cyrillic name typed in lowercase is found
  now, and accented names sort under their own letter.

## 1.34.0

### Improved

- **Right-clicking a bag item at the mailbox uses it again**, instead of
  attaching it to a new mail, so you can equip or open what just arrived.
  Prefer the old way? Switch on "Attach from the Mail tab". The Send tab
  attaches on right-click either way.
- **`/postbox debug` makes a report worth pasting**: every setting (the ones
  you changed marked), your window and look, realm, address book size, other
  addons that touch mail, bags or skinning, and Postbox's last five errors. It
  leaves out your character name and your full addon list.
- The report window is bigger, so the report fits.

## 1.33.4

### Fixed

- The dot beside "Inheriting EllesmereUI settings" is level with the text at
  last.

## 1.33.3

### Fixed

- The dot beside "Inheriting EllesmereUI settings" moves back down: 1.33.2
  had moved it the wrong way.
- Every section heading in the options sits the same distance above its box.

## 1.33.2

### Improved

- The badge on the Appearance heading reads "Inheriting EllesmereUI
  settings".

### Fixed

- The badge's dot sat below the middle of the letters.
- The Appearance heading sat closer to its box than every other section's.

## 1.33.1

### Improved

- **"Strong" borders look strong.** They were too close to "Light".
- "Following your EllesmereUI settings" moved onto the Appearance heading,
  where the Minimap section's switch sits.

### Fixed

- On Postbox Modern, a larger border size ate into the window instead of
  drawing a thicker border. The background now runs to the window's edge,
  with the border on top.

## 1.33.0

### New

- **Choose Postbox's own look even with EllesmereUI or ElvUI.** Your UI
  pack's look is still the default, but the Window style dropdown now offers
  your pack, Blizzard and Postbox Modern.
- **Postbox Modern has its own border and transparency settings**, applied
  the moment you pick them.

### Improved

- **The options say which look is in use**: "Following your EllesmereUI
  settings" or "Overriding EllesmereUI". Your minimap icon stays your pack's
  either way.
- **Style and Appearance are one section**, and its controls follow the style
  you choose.
- Under a UI pack, Postbox Modern leaves your tooltips alone.

## 1.32.3

Nothing you can see changed.

## 1.32.2

### Improved

- **The timer added in 1.32.1 is gone.** Postbox checks EllesmereUI's icon
  only when you hover or click, and runs no repeating timers at all.

### Fixed

- The new-mail flash never showed under EllesmereUI.

## 1.32.1

### Fixed

- Under EllesmereUI, hovering anywhere on the minimap made the mouseover
  button row flash.

## 1.32.0

### Improved

- **Under EllesmereUI, the mail icon does everything it does elsewhere**: the
  full Postbox tooltip, left-click for the mailbox memory, right-click for the
  options. Where it sits and when it shows stay EllesmereUI's business.

## 1.31.0

### Improved

- **The new-mail flash is smooth**: a soft halo swells behind the icon, twice,
  instead of the icon growing in visible steps. The icon itself never moves.

## 1.30.5

### Fixed

- The window could not be dragged by the right-hand end of its title bar,
  where the "Collected / Stuck" line sits. Every window style was affected;
  all are fixed.
- The mailbox memory window can be dragged from anywhere on it too.

## 1.30.4

### Improved

- **The new-mail flash grows again**, without sliding across the minimap: the
  icon breathes once and settles.

### Fixed

- Postbox Modern's title, close button and cog line up with the title bar and
  with each other.

## 1.30.3

### Improved

- **The new-mail flash is the glow breathing deeper**: behind the icon, twice,
  then fading back into it.

### Fixed

- Postbox Modern's title bar stopped short of the window, leaving a gap at the
  left and the close button outside it.

## 1.30.2

### Improved

- **The new-mail flash is a soft halo**, swelling and fading twice, instead of
  the icon jumping in size.
- A stuck mail in the mailbox memory wears the same warning triangle as in
  the mail list.
- The mailbox memory shows a tooltip only when you hover the item, so
  scanning the list no longer drags one along.

### Fixed

- The mailbox memory's "new mail arrived" tooltip showed "%d" instead of the
  count.

## 1.30.1

### Fixed

- Postbox Modern's title, close button and cog sat low in the title bar.
  They line up now.

## 1.30.0

### Improved

- **Postbox Modern styles its own tooltips** and leaves every other tooltip
  as it was. Under EllesmereUI or ElvUI nothing changes.
- **The minimap tooltip separates waiting from refused**: "Waiting to
  collect: 5", "Could not be collected: 1". A stuck mail no longer counts
  twice.
- **Changing the window style offers to reload** (Reload now or Later)
  instead of printing an instruction in chat.
- Also: a stuck mail is marked in the same place in the mailbox memory as in
  the mail list, and Modern's title sits centred in its bar.

## 1.29.0

### Improved

- **Colour means something again**: green for good news (mail arrived),
  orange for attention (something could not be collected), and the accent for
  what you picked.
- **The Mail tab's dot shows the state**: orange when something could not be
  collected, the accent otherwise.
- **Mail alerts have their own section** in the options: sound, flash and the
  mailbox memory, out of the Minimap section.
- A stuck mail is marked in the mailbox memory too, with the same orange "!".

## 1.28.0

### Improved

- **The minimap tooltip is Postbox's own**: what has arrived since you last
  looked, what is waiting by sender, and how many the game refused to hand
  over.
- **The dropdown selection marker is a dot**, and every caption starts in the
  same place.
- **Borders land on whole pixels**, so hairlines look even at any UI scale.

### Fixed

- A mail you opened but could not empty, such as a stuck Postmaster mail, was
  missing from the tooltip. It counts now, with "1 could not be collected"
  underneath.

## 1.27.0

### New

- **Optional alerts when mail arrives**: a sound (the game's mail chime) and a
  flash on the icon. Both off by default, in the Minimap section.

### Improved

- **Postbox Modern's edges are clean**: a faint light hairline instead of a
  black one that smeared where two elements sat close.
- **Modern has a title bar again**, and skins the scroll bars too.
- **The minimap tooltip breaks your mailbox down by sender** ("Auction House
  x5") instead of the game's three bare names.
- The Mail tab's caption defaults to the quiet dot.

## 1.26.0

### New

- **The All view can be switched off**, with a new General option.

### Improved

- **A Style section in the options** names the skin painting the window, or
  offers the choice when there is none. The footer keeps the version and a
  **Report a bug** label.
- **The mailbox memory's new-mail badge is a real badge**; hover it for a
  summary by sender.
- **Postbox Modern draws its own close button**, a crisp X in the accent.
- The Mail tab drops its standing note about C.O.D. mail; the confirmation
  dialog says it when it matters.

## 1.25.0

### New

- **A window style of your own: "Postbox Modern".** On the plain Blizzard UI,
  a Style choice offers Blizzard (still the default) or Postbox Modern: flat
  near-black surfaces, hairline borders, the accent doing the talking. Under
  EllesmereUI or ElvUI the choice does not appear. Takes effect after a
  /reload.
- **German, Spanish and Russian are fully translated**: about ninety strings
  each no longer fall back to English.

### Improved

- **The minimap icon's tooltip leads with what your mailbox held** ("Last seen
  2 h ago — 12 mails"), so you know whether the trip is worth it.

## 1.24.7

### Improved

- The mailbox memory window closes itself when you open a real mailbox.

## 1.24.6

### Fixed

- The "+ new mail" badge could never show if a mailbox visit ended without
  Postbox noticing. It now catches that and keeps the arrivals.

## 1.24.5

### Improved

- The Manage Recipients button is a neutral near-black instead of warm
  brown.

### Fixed

- Buying at the auction house did not light the "+ new mail" badge when you
  already had unread mail, because the game sends no signal then. Postbox
  reacts to the purchase itself now, and the badge credits the Auction House.

## 1.24.4

### Fixed

- After updating, the "+ new mail" badge needed one more mailbox visit before
  it could work. It works straight away now.

## 1.24.3

### Fixed

- The "+ new mail" badge kept missing arrivals. It now watches for them three
  ways, which even catches mail that arrived while you were logged out.
- The Manage Recipients button was see-through on the plain UI. It has a real
  background now.

## 1.24.2

### Improved

- The sealed letters are one family, **Sealed letter 1–4**, with the two
  Letter bundles right after them in the icon list.

### Fixed

- The "+ new mail" badge stayed lit for anyone with unread mail. It now marks
  only arrivals Postbox saw this session.
- The Manage Recipients portrait reads as a button on the plain UI.

## 1.24.1

### Improved

- Clearer names: "Blizzard's own spot" is now "Blizzard's default", and icon
  variants that said "clean" are now "2" ("Letter 2", "London Postbox 2").
- The Manage Recipients portrait has a slightly lifted tone on the plain UI,
  so it reads as a button rather than a hole.

### Fixed

- A missed event could hide the "+ new mail" badge. The badge also checks the
  game's new-mail flag whenever the memory window opens.

## 1.24.0

### Improved

- **Right-click-to-attach is simply how Postbox works now**, and the option is
  gone: with a mail window open, right-clicking an item flips to Send with it
  attached, as Blizzard's own Send tab does.
- **The minimap icon's tooltip lists its gestures** (Click, Right-click,
  Shift-drag, Alt-click), each only while it applies.
- **Mailbox memory opens at six rows**, and its "+ new mail" badge appears the
  moment mail lands, even with the window open.
- The position list says "Minimap" instead of "Map edge".

### Fixed

- The Manage Recipients button looked smeared on the plain UI, and the
  options cog sat off the title's line.

## 1.23.0

### Improved

- **Switching the minimap icon on looks good straight away**: fresh setups
  get the Letter icon at the top right with glow, pulse and shadow on.
  Existing setups keep their choices.
- **The position list says where each choice anchors**: "Blizzard's own
  spot", "Map edge - top right", "Map edge - custom", "Anywhere on screen".
- **Alt-click the minimap icon to lock or unlock its position**; its tooltip
  says which.
- **The mailbox memory separates "seen" from "since"**: a "+ new mail" badge
  appears only for mail that arrived after the list was taken. Hover it for
  the senders.
- The Accent option's tooltip is right on every UI, not only under
  EllesmereUI.

## 1.22.0

### Improved

- **Minimap icon placement is one list**: Blizzard default (new, and the
  default for fresh installs: the icon sits where the stock mail indicator
  does), the four corners, Custom (shift-drag along the map edge) and Free
  (shift-drag anywhere). The detach checkbox is gone, and a drag updates the
  list.
- Left-clicking the minimap icon while your mailbox is open says so in chat
  instead of doing nothing.

## 1.21.0

### Improved

- **The mailbox memory window grew manners**: it opens beside the minimap,
  shows eight rows and scrolls the rest, resizes with a corner grip, and shows
  the real item tooltip where it can. It has its own switch in the minimap
  card, on by default.
- **Minimap icon placement is three plain controls**: the position dropdown, a
  "Detach from minimap" checkbox, and a new "Lock position" checkbox that
  stops shift-drag.
- **The attach option is called "Right-click attaches items"**, with a
  one-sentence tooltip.

## 1.20.0

### New

- **Left-click the minimap icon to see what your mailbox held, from
  anywhere.** Postbox remembers your inbox as you last saw it: sender,
  subject, gold, C.O.D. or items, and time left. It says when you looked,
  tells you when new mail has arrived since, and greys mail that has run out.
  Nothing runs while you play.

## 1.19.1

### Fixed

- "Attach from the Mail tab" did not work: the game switched it off a moment
  after the mailbox opened, so a right-clicked bag item was used instead of
  attached.
- The textures from 1.18.1 matched neither a clean install nor a UI pack.
  Postbox draws Blizzard's own art again, so it matches whichever you have.

## 1.19.0

### New

- **The minimap icon can leave the minimap edge**: a "Detached" position lets
  shift-drag place it anywhere on screen. It still follows the minimap and
  can never be lost off-screen.

### Improved

- **The options open with a right-click on the minimap icon**, not a
  left-click.

## 1.18.1

### Improved

- **Postbox looks right under UI packs that replace the game's textures**
  (AtrocityUI, NaowhUI), instead of turning into a dark see-through shell.
- **Paying and deleting leave a receipt in chat**: "C.O.D. paid: 12g 50s",
  "Deleted: 8 mails".

### Fixed

- Clicking an attachment in a C.O.D. mail's preview could pay it without
  asking. It asks now, like the Collect button.
- Greying out unmailable bag items reset the tint another addon had given
  them.

## 1.18.0

### New

- **Right-click a bag item while reading mail and the window flips to Send
  with it attached.** While the mailbox is open, bag items answer to the mail.
  A new option, "Attach from the Mail tab" (on by default), turns it off.

### Improved

- The recipient, subject and message fields stop at the length the server
  accepts, so a long paste no longer fails the send.

### Fixed

- A confirmation dialog could act on the wrong mail if the inbox changed
  while it waited. Each one re-checks its mail when you accept.
- Bulk collection can never pay a C.O.D., even if the inbox changes mid-run.
- A subject you wrote, like "Ore (20) and bars (40)", could have its numbers
  rewritten. Only a count at the very end of a subject is touched now.

## 1.17.2

### Fixed

- Walking away mid-collection could mark mail as stuck when a retry would
  have taken it. Such a marker also clears itself once the mail is collected.

## 1.17.1

### Improved

- The "Remaining" note from 1.17.0 is gone again: the leftovers are ordinary
  mail the counts already show.

## 1.17.0

### Improved

- **Walking away from a run leaves a note you can see**: reopening the
  mailbox shows "Remaining: 4" beside any stuck line, until the rest is
  collected.

## 1.16.5

### Fixed

- Stuck-mail triangles came back after a relog only if a finished run had
  recorded them. They now come back however the mail got stuck.

## 1.16.4

### Improved

- A run that collected nothing leads with the problem alone: "Stuck: 1", not
  "Collected: 0 - Stuck: 1".

## 1.16.3

### Improved

- The "Last visit: N mails could not be taken" sentence is gone. After a
  relog, stuck mail wears its triangle and the usual "Stuck: N" line.

## 1.16.2

### Improved

- The run outcome has one colour per fact: Collected in green, Stuck in
  amber, Incomplete in red.

## 1.16.1

### Improved

- The Manage Recipients bundle sits on a quiet accent glow.

## 1.16.0

### Improved

- **The recipient popup shows the row Tab is holding**, and the mark moves as
  you cycle.
- **The Mail tab caption defaults to Nothing**, and its button names the mode
  you picked. Every dropdown marks its current choice.
- The Manage Recipients portrait lines up with the button beneath it, with a
  bigger bundle icon.

### Fixed

- The second Tab in the recipient field sometimes did nothing. Tab is two
  presses again: accept the completion, then step down the list.

## 1.15.1

### Fixed

- The options panel from 1.15.0 showed an error when opened.

## 1.15.0

### Improved

- The General card reads as two clean columns again, with a full-width "Mail
  tab caption" button.
- The bug-report window's close button matches the options panel's, and its
  report scrolls inside its box.

## 1.14.2

### Fixed

- With the minimap icon on under EllesmereUI, mail that arrived after a fresh
  login showed no icon.

## 1.14.1

### Improved

- **The run outcome reports the whole run**: "Collected: 12", or with
  "Stuck: 1" or "Incomplete: 3 left" beside it when something went wrong.
- `/postbox debug` includes the minimap icon's state.

## 1.14.0

### New

- **Choose the Mail tab's caption** in General: still to collect over total
  (the default), total only, a quiet dot while anything waits, or nothing.

### Improved

- **Stuck mail speaks with one voice**: "Stuck: N" everywhere, and hovering
  the status line lists which mails and what the game said.
- **The warning triangles survive a relog**, until the mail is collected,
  returned or expires.
- The icon picker sits flush with the preview.

## 1.13.1

### Improved

- The tab's count turns grey when nothing is left to collect.

### Fixed

- The Mail tab's caption was drawn twice, over itself, under a host skin.
- The long "Last visit" line ran under the window title. It is cut short now,
  with the full line on hover.

## 1.13.0

### Improved

- **The main tab is called Mail** and, at a mailbox, shows the inbox at a
  glance: "Mail (3/12)", still to collect over total.

## 1.12.0

### Improved

- Manage Recipients is translated into German, Spanish and Russian.

### Fixed

- On the stock Blizzard UI, the options panel's cards, the status band and the
  bug-report window had no background.
- "Last visit: N mails could not be taken" was wiped the moment the mailbox
  opened, so it never survived a relog.
- With the minimap icon on under EllesmereUI, EllesmereUI's mouseover button
  row flashed when mail arrived.
- The bug-report window closes on Escape and opens centred, and its copy
  boxes can no longer be edited by accident.
- Also: the icon picker's scroll bar keeps its track under host skins, and a
  retired icon style falls back to Letter everywhere.

## 1.11.4

### Improved

- The Send tab's recipient-manager button sits inside the right end of the
  recipient field, and typed text stops short of it.

## 1.11.3

### Improved

- The bug-report window uses the standard close button.

### Fixed

- Under host skins, the bundle icon did not show on the Manage Recipients
  button or on the Send tab's recipient-manager button.

## 1.11.2

### Improved

- The Send tab's recipient-manager button is a proper button with the bundle
  icon, and Manage Recipients shows the icon at full strength.
- The EllesmereUI mode line is centred, and a switched-off minimap card stops
  its preview pulse.

## 1.11.1

### Improved

- **Manage Recipients is a portrait button** with its live count, and a
  matching button sits at the right end of the Send tab's recipient field.
- The EllesmereUI note in the options is one quiet line, with the full
  explanation in its tooltip.

## 1.11.0

### New

- **Pulse**: the glow's slow breathe, on by default.

### Improved

- The minimap options are a 2x2 grid (Glow, Shadow, Accent, Pulse) beside the
  preview, on a ground where the shadow shows. All four preview live.
- Manage recipients is a tall button beside the General checkboxes, which
  makes the card a row shorter.
- The bug-report window has a proper little x to close it.

## 1.10.1

### Improved

- The minimap section is a compact block, three rows shorter: a larger
  preview with Accent, Glow and Shadow toggles beside it.
- "Accent colour" is just "Accent", and its tooltip says what it colours: the
  glow and any tintable icon style.

## 1.10.0

### New

- **Run memory.** Warning triangles and the Stuck count survive closing the
  mailbox, and a run that ended badly is remembered to your next visit:
  "Last visit: N mails could not be taken".

### Improved

- The icon picker shows the current icon large, wearing the live accent, glow
  and shadow.
- The bug-report window is opaque and holds a copyable report, and
  `/postbox debug` opens it from anywhere.

## 1.9.1

### Fixed

- The author reads egsherlock, matching GitHub and CurseForge.

## 1.9.0

### New

- **Shadow**: a soft dark shadow behind the minimap icon, beside Glow.

### Improved

- The icon picker's list shows every icon beside its name.
- The bug-report popup is a proper little window, movable and opaque, with the
  address selected so Ctrl+C is all it takes.

### Fixed

- EllesmereUI faded the picker's preview and the status band's green light.
- The version footer read "vv1.8.0".

## 1.8.0

### Improved

- The addon-list icon is the clean London Postbox.
- The icon picker is a live preview beside a full-width dropdown.
- The status band shows a green light and the version; click it for a
  bug-report popup with a copyable setup summary.

## 1.7.0

### New

- **Eight "clean" icon restyles**, each beneath its original in the picker.
  The pillar postbox is now **London Postbox**, and the flat glyphs are
  **Envelope minimal** and **Badge minimal**. The red, white and iron
  mailboxes are retired.

### Improved

- The icon picker scrolls, opens on your current choice, and is no longer
  see-through.
- The minimap checkbox sits on its section heading, and the footer says whose
  style is in use ("Options synced with EllesmereUI").

## 1.6.2

### Improved

- The pillar postbox is the addon-list icon.

## 1.6.1

### Improved

- Nine of the painted icons have cleaner edges.

## 1.6.0

### New

- **Fifteen more hand-painted minimap icons**: open letter, scroll, red, white
  and iron mailboxes, mail bag, satchel, quill and ink, stamped and weathered
  envelopes, letter bundle, pillar postbox, and stone, wooden and golden
  crests. Letter stack and Plate are retired, and Letter is the new default.

### Improved

- The minimap section's checkbox sits above its card, and unticking it greys
  the card out.

## 1.5.0

### New

- **Five hand-painted minimap icons**: Letter, Sealed letter, Parcel, Wax seal
  and Letter stack. The flat icons and Blizzard's envelope are still there.

### Improved

- The glow is the soft disc from 1.4.0 again; the halo read as an explosion
  in game.
- The options panel puts General, Minimap and Appearance on cards of their
  own.

## 1.4.1

### Improved

- The glow is a soft ring around the icon, so a tinted icon stays crisp.
- Accent colour is off by default for the minimap icon; the glow follows the
  accent either way.

## 1.4.0

### New

- **Three minimap icons drawn for small sizes**: Envelope, Plate and Badge,
  all tintable. "Minimal" and "Mailbox" are gone; if you used one, you now
  have Envelope.

### Improved

- The options panel has General, Minimap and Appearance headings, and a line
  at the bottom says which style is painting Postbox.

## 1.3.0

### Improved

- **With EllesmereUI's minimap, Postbox styles its mail icon instead of
  adding a second one**: your icon style, tint and glow, in EllesmereUI's
  place. Switch the option off and theirs is restored exactly.

## 1.2.0

### Improved

- The minimap mail icon sits inside the map edge, with a position dropdown:
  top right by default, any corner, or Custom by shift-drag.

### Fixed

- Under EllesmereUI, the minimap's mouseover button bar flickered when mail
  arrived, and its own mail icon popped up beside Postbox's. Mail already
  waiting at login can still show theirs until it is collected.

## 1.1.0

### New

- **Minimap mail icon**, off by default (in the options, or
  `/postbox minimap`). Postbox's own icon replaces the default new-mail
  indicator: four styles, four sizes, an optional accent tint, and a soft glow
  that pulses while mail waits. Shift-drag it along the rim. Switch it off and
  the default indicator comes back intact.

## 1.0.0

Initial public release.

### New

- **Collect**: the whole inbox on three tabs (Collect / Done / All), one-click
  category sweeps, and bulk collection that skips what the server refuses
  instead of stopping, and says so when a run cannot finish. Preview any mail
  without collecting it; mail the game will not hand over shows its reason.
- **Send**: name completion (Tab accepts, Tab cycles), recipients in Recent,
  Alts, Friends and Guild, favourites, and guidance on what will happen before
  you send.
- **Recipient manager** (`/postbox recipients`): search, sort, favourite,
  hide and annotate every name Postbox can offer.
- **Optional EllesmereUI and ElvUI skins** that follow your own settings;
  without either, Postbox uses its own theme.
- Five languages: English, Français, Deutsch, Español, Русский.
