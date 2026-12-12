local _, ns = ...

-- Postbox :: the design system.
--
-- One palette, one surface treatment, one control plate, one set of text roles,
-- one spacing ladder, and the sizing helpers that make a control fit its own
-- translated caption. Everything the UI layer draws sources its colour, font
-- and spacing from this file; nothing below it introduces a colour, surface or
-- font of its own.
--
-- Two rules run through the whole of it, because breaking either one is what
-- the visual defects it was rewritten to fix had in common:
--
--   A control's legibility must not depend on the window's fill. The user owns
--   that fill and may make it nearly transparent; a plate that carries text
--   therefore brings enough opacity of its own to stay readable with the game
--   world behind it. See the plate tokens in section 1.
--
--   There is one accent, and exactly one place that decides what it is
--   (Theme.GetAccent). Nothing paints from the palette's accent constant --
--   even the accent-named tokens resolve through the live accent -- so a
--   host-UI user cannot end up with two accents in one window. See section 1b.
--
-- The foundation layer (Lib/UI/Theme.lua) owns the *painting*. This file owns
-- the *values* and the addon-specific entry points that tag a frame for the
-- optional host-UI skins. The palette here is pushed into the foundation
-- theme's own published tables at load, in place, so every existing consumer of
-- those tables -- including ns.Core.UI.RowStyling's aliases and the shared
-- dropdown's menu colours -- follows automatically.

ns.Theme = ns.Theme or {}
local Theme = ns.Theme

local Helpers    = ns.Core and ns.Core.UI and ns.Core.UI.Helpers or nil
local RowStyling = ns.Core and ns.Core.UI and ns.Core.UI.RowStyling or nil

if ns.Core and ns.Core.UI and ns.Core.UI.Theme and ns.Core.UI.Theme.BindAddon then
  ns.Core.UI.Theme.BindAddon(Theme)
end

local SharedTheme = Theme._sharedTheme

local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil

-------------------------------------------------------------
-- 1. The palette
--
-- Semantic names only. A caller asks for `accent` or `textSecondary`, never for
-- a number, so re-tinting the addon is one edit here.
--
-- The brand colour is #d3a44a. It was already the chat prefix and appeared
-- nowhere in the UI; the previous build instead carried seven near-identical
-- golds, five greys, and one cool blue-grey row stripe over a warm brown fill.
-- There is now exactly one accent HUE and exactly three text greys.
--
-- WHERE THE ACCENT IS ALLOWED, which is the rule the pass before this one broke:
-- an accent used everywhere is not an accent. Having established one gold, the
-- obvious next move was to put it on everything that had been grey -- every
-- plate ring, every unselected caption, every panel border, every row stripe --
-- and the result was a uniform tan cast over the entire chrome with nothing
-- left for the accent to stand out AGAINST. It also failed the host-UI case
-- badly: an EllesmereUI user's accent could be any hue at all, and an accent on
-- every border puts the whole window under it.
--
-- So: the accent marks MEANING -- the selected state, field captions, section
-- headings and rules, the favourites flag, and the semantic colours (money,
-- errors, warnings). Everything else -- rings, bevels, unselected captions,
-- panel and slot borders, row stripes, grain -- is CHROME, and chrome is
-- neutral. Every warm token below either names a meaning or is a mistake.
--
-- One hue, three tones. The single accent stays, but a control caption needs
-- more than one value of it: the selected member of a group has to beat its
-- unselected siblings by a step the eye reads instantly, and one colour cannot
-- be both the quiet one and the loud one. `accentMuted` was originally the
-- accent DARKENED to 72% of its value, which is not a muting -- on a dark
-- background a darker caption is simply a dimmer caption. It is now a genuine
-- muting: all but desaturated, and lifted to a bright fixed value.
--
-- The eye separates the two tones by CHROMA and not by brightness, which is
-- what makes them work at 12px: `bright` is a pale lit cream, `muted` is a
-- near-white with a whisper of the hue in it, and both are legible on their own
-- terms. Neither is a saturated swatch, and neither is dim.
--
-- All three tones are DERIVED (see Tone, below) rather than written out, so
-- they cannot drift apart, and so the same derivation can be applied to a host
-- UI's accent at paint time -- see section 1b.
-------------------------------------------------------------

local C = {
  -- Brand. Exactly #d3a44a (211, 164, 74) -- the values are written to that
  -- precision so Theme.Hex.accent derives back to "d3a44a" byte for byte.
  accent      = { 0.8275, 0.6431, 0.2902, 1.00 },
  -- Filled from `accent` immediately below. Declared here so the palette still
  -- reads as one table and so Theme.Hex covers them.
  accentBright = { 0, 0, 0, 1.00 },   -- the selected caption of a control group
  -- The quiet member of a pair of accent-toned marks -- Send's inactive
  -- category icons. NOT the unselected plate caption any more: that is
  -- plateCaption, and neutral. See "where the accent is allowed", above.
  accentMuted  = { 0, 0, 0, 1.00 },
  accentText   = { 0, 0, 0, 1.00 },   -- accent used as body/label text
  -- The accent as a wash behind a selected plate, and as a section rule. Both
  -- were low enough to be invisible over the window's own fill; a rule nobody
  -- can see is not a rule.
  --
  -- accentWash is now the ONLY thing that makes a selected plate warm -- the
  -- plate fills below are neutral -- which is what lets a host UI's accent
  -- actually light its own selection instead of lighting a hardcoded brown.
  accentWash  = { 0.8275, 0.6431, 0.2902, 0.14 },
  accentRule  = { 0.8275, 0.6431, 0.2902, 0.34 },
  -- The one accent-coloured RING left in the addon: a plate carrying the
  -- favourites flag. It survives the "does this colour mean something here"
  -- test where the idle and selected rings did not -- "there are favourites
  -- behind this tile" is a fact, and the glyph is too small to carry it -- and
  -- being the only gold ring is what makes it read as one. Held below the
  -- selected ring's weight so selection still wins; see PaintPlate.
  accentEdge  = { 0.8275, 0.6431, 0.2902, 0.45 },

  -- Three text greys. If a fourth is wanted, the design is wrong.
  --
  -- `plateCaption` further down is not a fourth: these three are read against
  -- the WINDOW, whose fill the user owns, and it is read against a plate, whose
  -- fill the plate owns. That is a different problem with a different answer,
  -- and it lives with the other plate chrome for exactly that reason.
  --
  -- Every one of these is read at a glance over bright, busy, moving scenery,
  -- through a window whose fill the user is free to make almost transparent.
  -- The old values were set for a document on an opaque page: secondary at 0.72
  -- and disabled at 0.45 are comfortable on white paper and dim over a snowfield.
  -- Each is raised to leave a margin rather than to pass a threshold.
  textPrimary     = { 1.00, 1.00, 1.00, 1.00 },
  textSecondary   = { 0.82, 0.82, 0.82, 1.00 },
  textDisabled    = { 0.56, 0.56, 0.56, 1.00 },
  -- Ghost text in an empty input. Not a fourth grey: it is textDisabled's
  -- neighbour at reduced alpha and is used for nothing else. It was 0.50 at
  -- alpha 0.65 -- an effective value of about 0.33, which is a hint the user
  -- has to hunt for. Neutral: it was warmed "so it reads as part of the field",
  -- which is a reason to tint a hundred pixels of chrome for no gain.
  textPlaceholder = { 0.60, 0.60, 0.60, 0.90 },

  -- Money and errors. Red means error: postage is not an error and is rendered
  -- textSecondary. C.O.D. is `negative` because it is money leaving the player.
  positive = { 0.2549, 0.8353, 0.3529, 1.00 },
  -- Good news that is not money coming in: an auction won, an arrival. A
  -- soft blue, so it neither reads as profit (green) nor as a warning
  -- (amber) nor as the brand (gold).
  info     = { 0.4200, 0.6800, 1.0000, 1.00 },
  negative = { 1.0000, 0.2667, 0.2667, 1.00 },
  -- Orange. The genuine middle severity -- "this will take an hour to arrive",
  -- "the server would not hand this over" -- is not an error and must not be
  -- red, but it is not neutral either.
  --
  -- Pushed from amber (1.00, 0.72, 0.26) to orange, because amber sat within a
  -- few percent of the gold accent: a stuck marker and a selection marker read
  -- as the same colour, so "something is wrong here" and "this is the chosen
  -- one" were indistinguishable at a glance. Attention is orange, selection is
  -- gold, good news is green, and no two of them can be confused.
  warning  = { 0.9800, 0.5600, 0.1800, 1.00 },

  -- The one card / popup / list surface. Opaque: at high-but-not-full alpha the
  -- borders of widgets behind bleed through as bright seams, and rows scrolling
  -- behind other content show through.
  surface       = { 0.05, 0.05, 0.06, 1.00 },
  -- The tiled stone grain over that fill, tinted down to the surface's own
  -- value so the panel reads near-black rather than brown. Both skins hide this
  -- texture; on a stock UI it is the only thing keeping a large black rectangle
  -- from looking like a hole. The tint is neutral: the source art is warm
  -- stone, so anything but a neutral multiplier compounds a hue the panel
  -- interior has no reason to have.
  surfaceGrain  = { 0.10, 0.10, 0.10, 1.00 },
  -- The single border colour for card surfaces -- and a border is chrome. This
  -- is the same luminance as the warm brown it replaces (0.37, matched rather
  -- than guessed) at the same alpha, so panels keep exactly the weight of edge
  -- they had and lose only the hue.
  surfaceBorder = { 0.38, 0.38, 0.38, 0.55 },

  -- The totals banner, and only the totals banner. It is a divider, not a
  -- panel: a quiet neutral tint with a lighter neutral border. The figures ON
  -- the band are gold (they are money); the band itself is chrome.
  --
  -- The SAME rule the plate tokens below encode applies here, and this token
  -- broke it for exactly as long as they did. The band was 34% opaque -- a
  -- text-bearing surface carrying the run's gold totals, two thirds of the way
  -- to a hole in the window -- so with the user's own fill turned down the
  -- earned/spent figures were read against whatever the player was standing in
  -- front of. It is now held at the plate opacity FLOOR (0.94), which is what
  -- makes "legible at the most transparent window setting" a property of the
  -- surface rather than a hope about the background.
  --
  -- The value is lowered as the alpha rises, so the band gains substance
  -- without gaining brightness: it stays quieter than plateSelected (it is a
  -- divider, and must never read as the loudest control on the screen) and a
  -- shade above plateIdle, which is what separates it from the plates rather
  -- than merely from the window.
  bandFill   = { 0.078, 0.078, 0.078, 0.94 },
  bandBorder = { 0.47, 0.47, 0.47, 0.50 },

  -- Item slots. The native empty-slot art is the look; nothing opaque goes over
  -- it. slotFill is transparent by definition -- it exists as a token so the
  -- fact that it must stay transparent is written down somewhere.
  slotFill   = { 0.00, 0.00, 0.00, 0.00 },
  slotShade  = { 0.02, 0.02, 0.02, 0.35 },
  -- The same border as a card, and for the same reason: it frames an item icon
  -- that supplies all the colour the slot needs.
  slotBorder = { 0.38, 0.38, 0.38, 0.55 },

  -- Row striping. Neutral, low alpha, each roughly double the previous. A
  -- stripe says "this is a different row", which is a fact about position and
  -- not about the addon, so it takes no hue -- and a warm hover wash laid over
  -- every row the pointer crosses was the largest single area of tan in the
  -- window. The alphas come from the luminance the warm values carried -- 0.72
  -- warm at alpha 0.05 contributes as much light as white at 0.032 -- rounded
  -- up onto the clean doubling ladder, which lands each stripe a shade brighter
  -- than its warm predecessor rather than a shade dimmer. Brighter is the
  -- direction wanted; dimmer would have traded one complaint for another.
  stripeOdd   = { 1.00, 1.00, 1.00, 0.04 },
  stripeEven  = { 1.00, 1.00, 1.00, 0.08 },
  stripeHover = { 1.00, 1.00, 1.00, 0.16 },

  -- Control plates: window tabs, view segments, recipient category tiles.
  --
  -- THE RULE THIS ENCODES: a control's legibility must never depend on the
  -- window's fill. The user owns that fill -- under EllesmereUI it follows the
  -- suite's own opacity setting and can be nearly transparent -- so a control
  -- that carries text has to bring its own ground or its caption ends up
  -- competing with whatever the player happens to be standing in front of.
  --
  -- The previous ladder failed twice over. It signalled prominence by REMOVING
  -- surface: idle was 45% black, hover 28%, selected 15%. So the selected
  -- plate -- the one that matters most and is the one the eye is sent to --
  -- was the most see-through thing on the screen, and at a transparent window
  -- setting the game world rendered straight through it. Prominence must add
  -- substance, never subtract it.
  --
  -- Both channels therefore rise together, idle -> hover -> selected: alpha
  -- 0.94 -> 0.96 -> 0.99 (so even the idle plate is at worst 6% see-through),
  -- and value #0d0d0d -> #171717 -> #222222. The plate stays DARKER than the
  -- caption on it in every state, which is what keeps the contrast steady: a
  -- plate that lightens to signal selection walks its own caption's contrast
  -- down at the same time.
  --
  -- The fills are NEUTRAL, including the selected one, which the pass before
  -- this one made a hardcoded brown (#251c0d) so that selection would read as
  -- "gold-lit". That was wrong twice: it put a brown chip in a window whose
  -- chrome is otherwise grey, and an EllesmereUI user running a blue accent got
  -- a brown plate with a blue wash on it. The lighting now comes entirely from
  -- accentWash, which resolves through the live accent -- so the selected plate
  -- composites to #3b3428 on the brand gold and to the equivalent of whatever
  -- accent the host publishes.
  plateIdle      = { 0.052, 0.052, 0.052, 0.94 },
  plateHover     = { 0.090, 0.090, 0.090, 0.96 },
  plateSelected  = { 0.135, 0.135, 0.135, 0.99 },
  -- A plate carrying a flag its glyph alone is too small to convey -- the
  -- favourites star with something behind it. One step up from idle, no more:
  -- selected still has to win.
  plateFlagged   = { 0.078, 0.078, 0.078, 0.95 },
  -- The 1px ring, at three alphas of one white.
  --
  -- It was warm brown at 0.90 idle, which put a prominent tan ring on every tab,
  -- every switch segment and every category tile at once -- five or six of them
  -- across a 480px window -- and that, more than anything else, is what gave the
  -- whole interface a warm cast. A ring is chrome. It gets no hue.
  --
  -- The idle ring is deliberately barely there (0.20): the plate fill is now
  -- near-opaque and does the work of defining the control, so the ring only has
  -- to stop the fill bleeding into the panel behind it. Prominence still rises
  -- with state, it just rises in alpha rather than in temperature.
  plateEdge         = { 1.00, 1.00, 1.00, 0.20 },
  plateEdgeHover    = { 1.00, 1.00, 1.00, 0.35 },
  plateEdgeSelected = { 1.00, 1.00, 1.00, 0.55 },
  -- A 1px inner line along the top edge. This is the whole of the "weight"
  -- trick: a lit top edge is what the eye reads as a raised, solid chip, and it
  -- costs one texture at a tenth of an alpha. White: a lit edge is a highlight,
  -- and a highlight is the colour of the light, not of the object.
  plateBevel     = { 1.00, 1.00, 1.00, 0.10 },
  -- The HIGHLIGHT-layer wash the client draws on mouse-over by itself. It sits
  -- on top of the hover fill, so it is deliberately slight.
  plateHighlight = { 1.00, 1.00, 1.00, 0.08 },
  -- The caption of an UNSELECTED plate. Bright, and neutral.
  --
  -- Not textSecondary, and not a fourth text grey: this is plate chrome, and it
  -- sits beside plateEdge and plateBevel because it is read against a known,
  -- near-opaque ground rather than against the window. It is the brightest
  -- neutral in the palette after textPrimary on purpose -- an unselected tab is
  -- still a control the user is meant to be able to read at a glance, and the
  -- previous value (accentMuted, a warm grey at 0.67) made every inactive
  -- caption both dimmer and browner than the one it had replaced.
  --
  -- The SELECTED caption is the accent's bright tone and stays that way: which
  -- member of a group is open is exactly the kind of fact the accent is for.
  plateCaption   = { 0.86, 0.86, 0.86, 1.00 },
  -- The idle caption of a WINDOW tab drawn from tokens of its own
  -- (Theme.SetPlateTokens) that name it: the Postbox style's in Light, and
  -- the creative styles' (#a5a5a5 here). The Postbox style's Dark tabs take
  -- the options footer's words instead (Core/Skin_Postbox.lua, TABS_DARK).
  tabCaption     = { 0.647, 0.647, 0.647, 1.00 },

  -- Unread / read dot on a mail row.
  unread = { 0.20, 0.80, 0.20, 1.00 },
  read   = { 0.40, 0.40, 0.40, 0.60 },

  -- A drawing's own inset ground and its edge: the options panel's sample
  -- rows, host badge and title-bar sketch, over a card.
  inset      = { 0.00, 0.00, 0.00, 0.45 },
  insetEdge  = { 0.17, 0.17, 0.17, 1 },
  -- The ink of chrome drawn at a fraction of an alpha -- hairlines, hover
  -- washes, a scroll track (Theme.FillChrome): white on a dark palette. Its
  -- alpha is a strength factor on the caller's own alpha.
  chromeInk  = { 1.00, 1.00, 1.00, 1.00 },
  -- The drop shadow a text face carries where the style asks for one.
  textShadow = { 0.00, 0.00, 0.00, 1.00 },
  -- The window's own fill, as a ground accent text is also read on: unused
  -- (alpha 0) on a dark palette, where the selected plate is the lighter
  -- ground and so the stricter one.
  sheet      = { 0.00, 0.00, 0.00, 0.00 },
}

Theme.Colors = C

-------------------------------------------------------------
-- 1b. Accent tones, and the one accent
--
-- WHICH accent: the host UI's when a host UI publishes one, the brand gold
-- otherwise -- uniformly, with no exceptions. The previous build was
-- inconsistent about this in a way that showed: the collect screen's view
-- segments painted from Theme.GetAccent() (so they followed the user's
-- EllesmereUI accent) while the window tabs painted from the palette constant
-- (so they stayed Postbox gold), and an EllesmereUI user running a non-gold
-- accent saw two different accents in one window. Everything below routes
-- through GetAccent, and the accent-named palette tokens are resolved through
-- it by Theme.SetColor / Theme.FillColor, so a control cannot pick the wrong
-- one by accident -- including controls in files that only ever pass the token
-- NAME and never touch a colour themselves.
--
-- WHICH TONE: three, derived from whatever that accent turns out to be.
--
--   base    the accent itself. Decorative only -- rules, the selection wash,
--           the selected underline, the favourites ring. Four consumers, all
--           of which mean something; see the note at the head of section 1.
--   text    the accent guaranteed legible as text. Identical to `base` for the
--           brand gold, which is already bright enough; a host accent that is
--           dark (a deep blue, say) is lifted, because a field caption must not
--           become unreadable just because the user likes a dark accent.
--   bright  the selected caption of a control group. Lit, not saturated.
--   muted   the quiet member of a pair of accent-toned marks. Nearly neutral
--           and bright, so the eye separates it from `bright` by CHROMA rather
--           than by one of the two being hard to read.
--
-- Derived, never cached. A repaint is re-driven when the host UI's looks change
-- -- Core/Skin_EllesmereUI.lua's Skin.OnHostLooksChanged, live off the host's
-- own signals on both backends -- so a cached tone would be stale from the
-- moment the user retuned their accent. The arithmetic is a dozen operations
-- and runs only on repaint.
-------------------------------------------------------------

-- Scaled until its brightest channel is white, then blended most of the way to
-- white again. The result is a PALE, lit version of the accent rather than a
-- saturated one: it lands on #ffe7b9 for the brand gold, a cream that reads as
-- "this caption is lit" instead of "this caption is yellow".
--
-- It used to stop at 0.96 peak and a tenth of a blend, which produced #f6c567 --
-- a fully saturated gold, on the selected member of every control group at
-- once. Loud is the job; saturated is not. A caption is small text, and small
-- saturated text on a dark plate reads as coloured before it reads as words.
local function ToneBright(r, g, b)
  local peak = max(r, g, b)
  local k = (peak > 0.01) and (1.00 / peak) or 1
  r, g, b = min(1, r * k), min(1, g * k), min(1, b * k)
  return r + (1 - r) * 0.58, g + (1 - g) * 0.58, b + (1 - b) * 0.58
end

-- Nearly all the way to the neutral of its own luminance -- a whisper of the hue
-- survives, the chroma does not -- then lifted to a fixed value so a quiet
-- accent is exactly as legible whatever accent the host publishes. The brand
-- gold lands on #dbd8d1, which is within a few levels of plateCaption (#dbdbdb)
-- and deliberately so: the two are used side by side (a Send-tab category bar
-- mixes captioned tiles with icon-only ones) and they must not read as two
-- different greys.
--
-- It was 0.78 desaturated and held at 0.672, i.e. #aba18e -- a warm grey, and a
-- dim one. Both halves of that showed: warm because it was on every inactive
-- caption in the window, dim because 0.672 against a 0.86 caption elsewhere on
-- the same screen reads as disabled.
local function ToneMuted(r, g, b)
  local lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
  r = r + (lum - r) * 0.94
  g = g + (lum - g) * 0.94
  b = b + (lum - b) * 0.94
  local peak = max(r, g, b)
  local k = (peak > 0.01) and (0.86 / peak) or 1
  return min(1, r * k), min(1, g * k), min(1, b * k)
end

-------------------------------------------------------------
-- 1c. The contrast guard
--
-- WCAG 2 contrast, (L1 + 0.05) / (L2 + 0.05) on relative luminance, and the
-- least move that reaches a target: the colour's OKLab lightness walked away
-- from the ground (up on a dark one, down on a light one), its hue kept and
-- its chroma cut only as far as sRGB requires, by bisection to the smallest
-- step that passes. A colour already passing is returned untouched, so the
-- brand gold is unchanged byte for byte. The rule and its table are in
-- .dev/design/postbox-style (spec.md 3.3, colour.py).
--
-- It replaced a floor that scaled an accent until its brightest channel
-- reached 0.80, which passed dark reds and blues that fail 4.5:1 (a Shaman
-- accent read at 2.9:1, ElvUI's blue at 3.4:1). Two dozen float operations a
-- step; run once per accent or palette change (the tone cache below), never
-- per paint.
-------------------------------------------------------------

local function Lin(v)
  if v <= 0.04045 then return v / 12.92 end
  return ((v + 0.055) / 1.055) ^ 2.4
end

local function Delin(v)
  if v <= 0 then return 0 end
  if v <= 0.0031308 then return 12.92 * v end
  return 1.055 * (v ^ (1 / 2.4)) - 0.055
end

local function Luminance(r, g, b)
  return 0.2126 * Lin(r) + 0.7152 * Lin(g) + 0.0722 * Lin(b)
end

local function Contrast(r1, g1, b1, r2, g2, b2)
  local a, b = Luminance(r1, g1, b1), Luminance(r2, g2, b2)
  if a < b then a, b = b, a end
  return (a + 0.05) / (b + 0.05)
end

local function Cbrt(x)
  if x < 0 then return -((-x) ^ (1 / 3)) end
  return x ^ (1 / 3)
end

-- sRGB -> OKLab (Ottosson).
local function ToLab(r, g, b)
  r, g, b = Lin(r), Lin(g), Lin(b)
  local l = Cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
  local m = Cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
  local s = Cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
  return 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
         1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
         0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
end

-- OKLab -> sRGB, unclamped, and whether it is inside the gamut.
local function FromLab(L, a, b)
  local l = L + 0.3963377774 * a + 0.2158037573 * b
  local m = L - 0.1055613458 * a - 0.0638541728 * b
  local s = L - 0.0894841775 * a - 1.2914855480 * b
  l, m, s = l * l * l, m * m * m, s * s * s
  local r = Delin(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)
  local g = Delin(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)
  local bb = Delin(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
  local inside = r >= -0.0005 and r <= 1.0005 and g >= -0.0005 and g <= 1.0005
    and bb >= -0.0005 and bb <= 1.0005
  return r, g, bb, inside
end

local function Clamp01(v)
  if v < 0 then return 0 end
  if v > 1 then return 1 end
  return v
end

-- The colour moved to OKLab lightness L with its hue, the chroma cut in
-- tenths until it fits sRGB.
local function AtLightness(a, b, L)
  local k = 1
  for _ = 1, 40 do
    local r, g, bb, inside = FromLab(L, a * k, b * k)
    if inside then return Clamp01(r), Clamp01(g), Clamp01(bb) end
    k = k * 0.9
  end
  local r, g, bb = FromLab(L, 0, 0)
  return Clamp01(r), Clamp01(g), Clamp01(bb)
end

-- r, g, b made to read at `target`:1 on the ground gr, gg, gb by the least
-- lightness move; returns the colour and whether it moved. On a ground too
-- close to the middle for any lightness to pass, the furthest it can go.
-- `up`, optional: the way to move (true: lighter), where the caller has
-- decided it from more than this one ground (a ground's range, section 2c);
-- by default, away from the ground.
local function Legible(r, g, b, gr, gg, gb, target, up)
  if Contrast(r, g, b, gr, gg, gb) >= target then return r, g, b, false end
  local L0, A, B = ToLab(r, g, b)
  if up == nil then up = Luminance(gr, gg, gb) < 0.18 end
  local lo, hi
  if up then lo, hi = L0, 1 else lo, hi = 0, L0 end
  for _ = 1, 24 do
    local mid = (lo + hi) / 2
    local mr, mg, mb = AtLightness(A, B, mid)
    local ok = Contrast(mr, mg, mb, gr, gg, gb) >= target
    if ok == up then hi = mid else lo = mid end
  end
  local cr, cg, cb = AtLightness(A, B, up and hi or lo)
  return cr, cg, cb, true
end

Theme.Contrast = Contrast
Theme.Luminance = Luminance
Theme.Legible = Legible
Theme.ToLab = ToLab
Theme.FromLab = function(L, a, b)
  local r, g, bb = FromLab(L, a, b)
  return Clamp01(r), Clamp01(g), Clamp01(bb)
end
Theme.AtLightness = AtLightness

-- What text is held to on a light palette: 5:1, not 4.5. Small text on paper
-- draws lighter than its colour, its strokes being thin (measured in game:
-- #474747 renders as #565656, #6f6f6f as #818181), so an ink set at exactly
-- 4.5:1 reads below it. A dark palette keeps 4.5, value for value.
local LIGHT_NEED = 5.0

-- An accent with less OKLCH chroma than this is a grey (White, or a host's
-- grey). On a light palette a grey has no hue to mark or tint with: its marks
-- are the ink (FillTones) and the selected plate takes no wash of it
-- (Theme.ApplyPalette).
local GREY_CHROMA = 0.035
local function IsGrey(r, g, b)
  local _, A, B = ToLab(r, g, b)
  return A * A + B * B < GREY_CHROMA * GREY_CHROMA
end

-- A window surface held where every text colour keeps its contrast (spec
-- 3.3, rule 5): on a dark palette no lighter than #1c1c1c in OKLab lightness,
-- on a light one no darker than #e2e2df; in both, no more than 0.030 OKLCH
-- chroma, so it stays nearly neutral. A surface inside the rule is returned
-- exactly as it is.
local SURF_C_MAX = 0.030
local SURF_L_DARK = (ToLab(0x1c / 255, 0x1c / 255, 0x1c / 255))
local SURF_L_LIGHT = (ToLab(0xe2 / 255, 0xe2 / 255, 0xdf / 255))

function Theme.ClampSurface(r, g, b, light)
  local L, A, B = ToLab(r, g, b)
  local C = math.sqrt(A * A + B * B)
  local moved = false
  if C > SURF_C_MAX then
    A, B = A * SURF_C_MAX / C, B * SURF_C_MAX / C
    moved = true
  end
  if light then
    if L < SURF_L_LIGHT then L, moved = SURF_L_LIGHT, true end
  elseif L > SURF_L_DARK then
    L, moved = SURF_L_DARK, true
  end
  if not moved then return r, g, b, false end
  local cr, cg, cb = FromLab(L, A, B)
  return Clamp01(cr), Clamp01(cg), Clamp01(cb), true
end

-- A surface with a whisper of a hue in it (the Postbox style's Tint): the
-- surface's own lightness, a little of the hue's direction added to its
-- chroma -- 0.022 on a dark palette, 0.016 on a light one, where the same
-- amount reads stronger -- then held by the rule above. A hue with no chroma
-- (white, a grey) tints nothing.
function Theme.TintSurface(r, g, b, hr, hg, hb, light)
  local L, A, B = ToLab(r, g, b)
  local _, ha, hb2 = ToLab(hr, hg, hb)
  local hc = math.sqrt(ha * ha + hb2 * hb2)
  if hc < 0.02 then return r, g, b end
  local k = (light and 0.016 or 0.022) / hc
  local cr, cg, cb = FromLab(L, A + ha * k, B + hb2 * k)
  cr, cg, cb = Theme.ClampSurface(Clamp01(cr), Clamp01(cg), Clamp01(cb), light)
  return cr, cg, cb
end

-- Black or white, whichever reads better ON the colour: text or a glyph laid
-- on a filled accent. The better of the two is at least 4.58:1 for every sRGB
-- colour, so the accent never has to move for it.
function Theme.InkOn(r, g, b)
  if Contrast(r, g, b, 0, 0, 0) >= Contrast(r, g, b, 1, 1, 1) then return 0, 0, 0 end
  return 1, 1, 1
end

local function StoreTone(color, r, g, b)
  color[1], color[2], color[3] = r, g, b
end

StoreTone(C.accentBright, ToneBright(C.accent[1], C.accent[2], C.accent[3]))
StoreTone(C.accentMuted,  ToneMuted(C.accent[1], C.accent[2], C.accent[3]))
-- The brand gold reads at 5.3:1 on the selected plate: its text tone is itself.
StoreTone(C.accentText,   C.accent[1], C.accent[2], C.accent[3])

-- Colour-escape strings, derived from the palette so there is still only one
-- source. Used where text has to be coloured inside a concatenated string
-- (money lines, C.O.D. markers) rather than on a whole font string.
--
-- These stay on the BRAND, deliberately: a chat line the user copies out of the
-- log should not change colour because they retuned their UI, and the escape is
-- baked into a string at the moment it is built rather than repainted.
local Hex = {}
Theme.Hex = Hex

local function ToHex(color)
  return ("%02x%02x%02x"):format(
    floor((color[1] or 0) * 255 + 0.5),
    floor((color[2] or 0) * 255 + 0.5),
    floor((color[3] or 0) * 255 + 0.5))
end

for token, color in pairs(C) do
  Hex[token] = ToHex(color)
end

-- The ink of a token on a ground (section 2c), once a style derives its text
-- colours from the grounds they stand on; nil while none does.
local InkOf

-- "|cffd3a44atext|r". An unknown token returns the text unchanged rather than
-- rendering a broken escape. `ground`, optional: the surface the text is
-- read on (section 2c), where a style derives its inks from it.
function Theme.Colorize(token, text, ground)
  local ink = InkOf and InkOf(token, ground)
  local hex = ink and ink.hex or Hex[token]
  if not hex then return tostring(text or "") end
  return "|cff" .. hex .. tostring(text or "") .. "|r"
end

-- The live accent: a host-UI skin may publish the user's own. Resolved on every
-- call and never cached -- Skin.OnHostLooksChanged re-drives the repaints, live
-- on both EllesmereUI backends, and a cached copy would be stale from the
-- moment the user retuned their accent.
--
-- This is the ONLY place the question "which accent" is answered. Nothing else
-- reads C.accent to paint with.
function Theme.GetAccent()
  local skin = ns.Skin
  if skin and type(skin.GetAccent) == "function" then
    local r, g, b = skin.GetAccent()
    if r then return r, g, b end
  end
  return C.accent[1], C.accent[2], C.accent[3]
end

-- The tones of the live accent, kept until the accent or the palette moves
-- (paletteGen): the guard is a bisection, too dear to run per
-- paint, and a paint asks for a tone per plate. Four slots of three, filled
-- in place.
--
--   text    the accent as text: 4.5:1 on the lightest ground accent text sits
--           on in the dark palette, the selected plate with its wash (spec
--           3.3, rule 1). In the light palette text never wears the accent:
--           this is the palette's ink, so every label, heading, value and
--           selected caption painted from an accent token is ink on paper,
--           and the accent lives in the marks and the selected plate's wash.
--   mark    the accent as a mark -- the selected underline, a tick, a solid
--           accent fill: 3:1 on the selected plate (rule 2). A grey accent
--           marks in the ink on a light palette (IsGrey).
--   bright  the selected caption of a control group: the pale, lit tone on a
--           dark palette; on a light one the ink, as text.
--   muted   the quiet member of a pair: a near-neutral bright grey on a dark
--           palette, a near-neutral dark grey on a light one.
--   icon    the accent on an icon in the chrome (Theme.TintAccentGlyph):
--           the text tone on a dark palette, the mark tone on a
--           light one (where the text tone is the ink), either held at 3:1 on
--           the strip at its darkest and its lightest as the opacity in force
--           shows it (HoldOnStrip): a control stays legible at any opacity.
-- `grey`: whether the accent is a grey (IsGrey).
local tones = { r = -1, g = -1, b = -1, gen = -1, grey = false,
  text = { 0, 0, 0 }, mark = { 0, 0, 0 }, bright = { 0, 0, 0 }, muted = { 0, 0, 0 }, icon = { 0, 0, 0 } }
local paletteGen = 0
local lightPalette = false
-- The skin generation's own half (Theme.SkinGeneration, beside RepaintPlates).
local skinGen = 0

-- The generation the tones were made at: the palette's; where a style
-- derives its inks from their grounds (section 2c), the grounds' too, since
-- a mark's ground moves with the opacity.
local function ToneGeneration()
  local GR = Theme._Grounds
  if GR and GR.on and Theme.GroundGeneration then return Theme.GroundGeneration() end
  return paletteGen
end

-- The plates a mark sits on (an underline, a tick, the Mail tab's dot), the
-- one it reads worst on, as it shows: r, g, b. On a dark palette the
-- lightest, on a light one the darkest. Where a style derives its inks from
-- their grounds, every plate's ground (selected or not, a window tab's
-- tokens or the palette's) at the opacity in force; otherwise the selected
-- plate on a dark palette and the idle one, laid over the sheet, on a light
-- one. `gr, gg, gb`: the selected plate under its wash.
local MARK_GROUNDS = { "plateSelected", "tabSelected", "plate", "tab" }
local function MarkGround(gr, gg, gb)
  local GR = Theme._Grounds
  if GR and GR.on and GR.Range then
    local best, mr, mgg, mb
    local e = lightPalette and 0 or 3
    for i = 1, #MARK_GROUNDS do
      local t = GR.Range(MARK_GROUNDS[i])
      if t then
        local l = Luminance(t[e + 1], t[e + 2], t[e + 3])
        if not best or (lightPalette and l < best) or (not lightPalette and l > best) then
          best, mr, mgg, mb = l, t[e + 1], t[e + 2], t[e + 3]
        end
      end
    end
    if mr then return mr, mgg, mb end
  end
  if not lightPalette then
    local plate = C.plateSelected
    return plate[1], plate[2], plate[3]
  end
  local mg, sheet = C.plateIdle, C.sheet
  local mr, mgg, mb = mg[1], mg[2], mg[3]
  if sheet and (sheet[4] or 0) > 0 then
    local k = mg[4] or 1
    mr, mgg, mb = sheet[1] + (mr - sheet[1]) * k, sheet[2] + (mgg - sheet[2]) * k, sheet[3] + (mb - sheet[3]) * k
  end
  return mr, mgg, mb
end

-- r, g, b moved in OKLab lightness, its hue kept (AtLightness, as the
-- guard moves a colour), the least that brings its luminance to at least
-- `y` (`up`) or at most `y`.
local function ToLuminance(r, g, b, y, up)
  local L0, A, B = ToLab(r, g, b)
  local lo, hi = 0, 1
  if up then lo = L0 else hi = L0 end
  for _ = 1, 24 do
    local mid = (lo + hi) / 2
    local lum = Luminance(AtLightness(A, B, mid))
    if up then
      if lum >= y then hi = mid else lo = mid end
    elseif lum <= y then
      lo = mid
    else
      hi = mid
    end
  end
  return AtLightness(A, B, up and hi or lo)
end

-- r, g, b held at 3:1 on the title strip (the ground "strip") at its
-- darkest and its lightest as the opacity in force shows it: returned
-- untouched where it already reads so at both ends, else moved the least
-- that makes it. On a light palette the icon is darker than both ends and
-- is darkened as far as the darker end needs (Legible). On a dark one the
-- strip's ends part as the opacity falls -- near black over a dark scene,
-- a grey or the scene itself over a bright one -- and an icon can read at
-- both by being lighter than both, between them or darker than both: it
-- takes the nearest of those that reads 3:1 at both ends, and where none
-- can at this opacity, the luminance between them that reads best at both.
-- Where a style lays no strip ground, as it is.
local function HoldOnStrip(r, g, b)
  local GR = Theme._Grounds
  local t = GR and GR.on and GR.Range and GR.Range("strip")
  if not t then return r, g, b end
  if lightPalette then
    r, g, b = Legible(r, g, b, t[1], t[2], t[3], 3.0, false)
    return Legible(r, g, b, t[4], t[5], t[6], 3.0, false)
  end
  local need = 3.0
  if Contrast(r, g, b, t[1], t[2], t[3]) >= need and Contrast(r, g, b, t[4], t[5], t[6]) >= need then
    return r, g, b
  end
  local Y = Luminance(r, g, b)
  local Yd, Yl = Luminance(t[1], t[2], t[3]), Luminance(t[4], t[5], t[6])
  -- The luminance bands that read `need` at both ends, and how far each is.
  local above = need * (Yl + 0.05) - 0.05
  local midLo, midHi = need * (Yd + 0.05) - 0.05, (Yl + 0.05) / need - 0.05
  local below = (Yd + 0.05) / need - 0.05
  local dist, target, up
  if above <= 1 and (not dist or above - Y < dist) then dist, target, up = max(0, above - Y), above, true end
  if midLo <= midHi then
    local d, ty, u = 0, Y, true
    if Y < midLo then d, ty, u = midLo - Y, midLo, true elseif Y > midHi then d, ty, u = Y - midHi, midHi, false end
    if not dist or d < dist then dist, target, up = d, ty, u end
  end
  if below >= 0 and (not dist or Y - below < dist) then dist, target, up = max(0, Y - below), below, false end
  if not target then
    target = math.sqrt((Yd + 0.05) * (Yl + 0.05)) - 0.05
    up = target > Y
  end
  return ToLuminance(r, g, b, target, up)
end

local function FillTones(r, g, b)
  local plate, wash = C.plateSelected, C.accentWash[4] or 0.14
  local gr = plate[1] + (r - plate[1]) * wash
  local gg = plate[2] + (g - plate[2]) * wash
  local gb = plate[3] + (b - plate[3]) * wash
  -- A mark sits on the selected plate, and on an idle one too (the Mail
  -- tab's dot): 3:1 on the one it reads worst on (MarkGround).
  local mr, mgg, mb = MarkGround(gr, gg, gb)
  if lightPalette then
    -- Text is the ink, and the accent its marks: a grey accent's marks are
    -- the ink too, having no hue to mark with (the tones above).
    local ink = C.textPrimary
    StoreTone(tones.text, ink[1], ink[2], ink[3])
    StoreTone(tones.bright, ink[1], ink[2], ink[3])
    if IsGrey(r, g, b) then
      StoreTone(tones.mark, ink[1], ink[2], ink[3])
    else
      StoreTone(tones.mark, Legible(r, g, b, mr, mgg, mb, 3.0))
    end
    StoreTone(tones.icon, HoldOnStrip(tones.mark[1], tones.mark[2], tones.mark[3]))
    local qr, qg, qb = ToneMuted(r, g, b)
    local k = 0.36 / 0.86
    StoreTone(tones.muted, qr * k, qg * k, qb * k)
  else
    local tr, tg, tb = Legible(r, g, b, gr, gg, gb, 4.5)
    local sheet = C.sheet
    if sheet and (sheet[4] or 0) > 0 then
      tr, tg, tb = Legible(tr, tg, tb, sheet[1], sheet[2], sheet[3], 4.5)
    end
    StoreTone(tones.text, tr, tg, tb)
    StoreTone(tones.icon, HoldOnStrip(tr, tg, tb))
    -- A mark moved to its need, where a style derives its inks from their
    -- grounds, is held to the 8 bits a channel the screen and the Mail tab's
    -- dot escape show it in, rounded away from its ground, as a moved ink is
    -- (section 2c): the mark shown still reads 3:1, not a rounding under it.
    local kr, kg, kb, moved = Legible(r, g, b, mr, mgg, mb, 3.0)
    local GR = Theme._Grounds
    if moved and GR and GR.on then
      if Luminance(kr, kg, kb) >= Luminance(mr, mgg, mb) then
        kr, kg, kb = min(1, ceil(kr * 255 - 1e-6) / 255), min(1, ceil(kg * 255 - 1e-6) / 255), min(1, ceil(kb * 255 - 1e-6) / 255)
      else
        kr, kg, kb = floor(kr * 255 + 1e-6) / 255, floor(kg * 255 + 1e-6) / 255, floor(kb * 255 + 1e-6) / 255
      end
    end
    StoreTone(tones.mark, kr, kg, kb)
    StoreTone(tones.bright, ToneBright(r, g, b))
    StoreTone(tones.muted, ToneMuted(r, g, b))
  end
  tones.grey = IsGrey(r, g, b)
  tones.r, tones.g, tones.b, tones.gen = r, g, b, ToneGeneration()
end

-- The live accent in one of the tones described above:
-- "base" (default: the accent itself) | "text" | "mark" | "bright" | "muted"
-- | "icon".
function Theme.GetAccentTone(tone)
  local r, g, b = Theme.GetAccent()
  if tone ~= "text" and tone ~= "mark" and tone ~= "bright" and tone ~= "muted" and tone ~= "icon" then return r, g, b end
  if tones.r ~= r or tones.g ~= g or tones.b ~= b or tones.gen ~= ToneGeneration() then FillTones(r, g, b) end
  local t = tones[tone]
  return t[1], t[2], t[3]
end

-- Whether the live accent is a grey (IsGrey): White, or a host's grey,
-- which has no colour to set a heading apart from the words under it.
function Theme.AccentIsGrey()
  return IsGrey(Theme.GetAccent())
end

-- The brand gold's text and mark tones in the palette in force, as the
-- live accent's would be were it the gold (FillTones): text r, g, b, then
-- mark r, g, b. For what must not go colourless with a grey accent (What's
-- new's headings). Worked out in the tone slots, which are then marked
-- stale, so the next ask for the live accent's tones makes them again.
function Theme.BrandTones()
  local gold = C.accent
  FillTones(gold[1], gold[2], gold[3])
  local t, m = tones.text, tones.mark
  local tr, tg, tb, mr, mg, mb = t[1], t[2], t[3], m[1], m[2], m[3]
  tones.gen = -1
  return tr, tg, tb, mr, mg, mb
end

-- Whether the accent's text or mark tone had to move from the accent itself,
-- and the ratios they read at: for the options' accent row. On a light
-- palette the text is the ink rather than the accent moved, so only the mark
-- answers whether the accent was.
function Theme.AccentReadout()
  local r, g, b = Theme.GetAccent()
  if tones.r ~= r or tones.g ~= g or tones.b ~= b or tones.gen ~= ToneGeneration() then FillTones(r, g, b) end
  local plate, wash = C.plateSelected, C.accentWash[4] or 0.14
  local gr = plate[1] + (r - plate[1]) * wash
  local gg = plate[2] + (g - plate[2]) * wash
  local gb = plate[3] + (b - plate[3]) * wash
  local t, m = tones.text, tones.mark
  local ir, ig, ib = Theme.InkOn(m[1], m[2], m[3])
  local ct = Contrast(t[1], t[2], t[3], gr, gg, gb)
  local sheet = C.sheet
  if sheet and (sheet[4] or 0) > 0 then ct = min(ct, Contrast(t[1], t[2], t[3], sheet[1], sheet[2], sheet[3])) end
  local mr, mgg, mb = MarkGround(gr, gg, gb)
  local moved = m[1] ~= r or m[2] ~= g or m[3] ~= b
  if not lightPalette then moved = moved or t[1] ~= r or t[2] ~= g or t[3] ~= b end
  return ct, Contrast(m[1], m[2], m[3], mr, mgg, mb),
    Contrast(ir, ig, ib, m[1], m[2], m[3]), moved
end

-- The accent-named palette tokens, and how each resolves against the LIVE
-- accent. Every one of them is a tone plus an alpha; the palette entries of the
-- same names exist so Theme.Colors and Theme.Hex stay complete, but Theme.SetColor
-- and Theme.FillColor answer from here, which is what makes a caller that only
-- knows the token name -- and there are several, in files that never see a
-- colour -- follow the host accent for free.
-- token -> its tone. The alpha is the palette entry's own, read live, so a
-- palette (the Postbox style's light one) may carry its own wash and rule
-- strengths.
local ACCENT_TOKENS = {
  accent       = "base",
  accentText   = "text",
  accentBright = "bright",
  accentMuted  = "muted",
  accentWash   = "base",
  accentRule   = "base",
  accentEdge   = "base",
}

-- Text wants the legible tone, and a solid mark -- the accent token painted
-- on a texture -- the mark tone; a wash, a rule or a ring at a fraction of an
-- alpha wants the accent as it is -- but for a grey accent on a light
-- palette, whose marks are the ink (FillTones): a white rule or ring at half
-- its alpha on paper is no rule at all. All come from the one token so no
-- caller has to know the difference.
local function ResolveAccentToken(token, asText)
  local tone = ACCENT_TOKENS[token]
  if not tone then return nil end
  if tone == "base" then
    if asText then tone = "text"
    elseif token == "accent" then tone = "mark"
    elseif lightPalette then
      local r, g, b = Theme.GetAccent()
      if tones.r ~= r or tones.g ~= g or tones.b ~= b or tones.gen ~= ToneGeneration() then FillTones(r, g, b) end
      if tones.grey then tone = "mark" end
    end
  end
  local r, g, b = Theme.GetAccentTone(tone)
  return r, g, b, (token == "accent" or token == "accentText" or token == "accentBright"
    or token == "accentMuted") and 1 or (C[token][4] or 1)
end

-------------------------------------------------------------
-- 2. Push the palette into the foundation theme
--
-- Lib/UI/Theme.lua publishes Palette / RowColors / MenuColors "as data so a
-- host-UI skin can read or override it". This is that override, done in place
-- so the aliases held elsewhere (RowStyling.ROW_COLOR_*) point at the same
-- tables and follow without being reassigned.
-------------------------------------------------------------

local function Recolor(dest, src)
  if type(dest) ~= "table" or type(src) ~= "table" then return end
  dest[1], dest[2], dest[3], dest[4] = src[1], src[2], src[3], src[4]
end

local function PushPalette()
  if not SharedTheme then return end
  local palette = SharedTheme.Palette
  if type(palette) == "table" then
    -- `list` and `card` are now the same surface. They stay as two names
    -- because the foundation layer's variant argument is a string, not because
    -- they differ.
    for i = 1, 2 do
      local scheme = palette[i == 1 and "list" or "card"]
      if type(scheme) == "table" then
        Recolor(scheme.bg, C.surface)
        Recolor(scheme.border, C.surfaceBorder)
        scheme.surface = true
      end
    end
    if type(palette.controls) == "table" then
      Recolor(palette.controls.bg, C.bandFill)
      Recolor(palette.controls.border, C.bandBorder)
      palette.controls.surface = false
    end
  end

  local rows = SharedTheme.RowColors
  if type(rows) == "table" then
    Recolor(rows.odd, C.stripeOdd)
    Recolor(rows.even, C.stripeEven)
    Recolor(rows.hover, C.stripeHover)
  end

  -- The shared dropdown's list panel is the third of the three popups the audit
  -- found wearing three different surfaces. It now wears this one.
  local menu = SharedTheme.MenuColors
  if type(menu) == "table" then
    Recolor(menu.fill, C.surface)
    Recolor(menu.border, C.surfaceBorder)
    Recolor(menu.hover, C.stripeHover)
  end
end

PushPalette()

-- A window style's own values for palette tokens: `map` is token -> { r, g,
-- b, a }, written into the palette in place (so every table aliasing an entry
-- follows) and pushed into the foundation theme again. For the Postbox style,
-- which claims once at login; the accent tokens are not in here, because the
-- accent is answered live by Theme.GetAccent. Nothing else calls it, so the
-- palette above is exactly the values written in it for every other look.
function Theme.OverridePalette(map)
  if type(map) ~= "table" then return end
  for token, color in pairs(map) do
    local dest = C[token]
    if type(dest) == "table" and type(color) == "table" and not ACCENT_TOKENS[token] then
      Recolor(dest, color)
    end
  end
  PushPalette()
end

-------------------------------------------------------------
-- 2b. The light palette, and switching palettes live
--
-- Every value above is set for a dark ground. PALETTE_LIGHT is the same
-- tokens for a light one: paper greys, dark ink, and a light-ground twin of
-- each semantic colour. A named table so any style drawing a light window
-- can take it whole (the Postbox style's Light mode is the first; a paper
-- style would be the next); tokens it does not name keep their dark values.
--
-- The semantic twins are the dark colours moved by the contrast guard
-- (Theme.Legible, section 1c) to 4.5:1 on the light sheet (#ebebe8), hue
-- kept; the unread dot, a mark, to 3:1 on the list (#fafaf8). Set at that
-- exact ratio, they also read at 3.7:1 on the dark tooltip Postbox's own
-- tooltip lines keep, where a warning or a price in them lands. Painted,
-- each is the ink worked out on its ground, which a light palette holds at
-- 5:1 (LIGHT_NEED; section 2c).
--
-- Ink and marks: on a light palette text never wears the accent. Every text
-- painted from an accent token is the ink (the accent's tones, section 1b),
-- and so is a game font's gold (CopyInk); the accent stays in the marks --
-- an underline, a tick, a rule, the Mail tab's dot, the cog -- and in the
-- selected plate's wash.
-------------------------------------------------------------

-- "rrggbb" [, alpha] -> { r, g, b, a }: the colour table every palette here
-- is written in, and the Postbox style's and the creative styles' as well.
local function Hex4(h, a)
  return { tonumber((h:sub(1, 2)), 16) / 255, tonumber((h:sub(3, 4)), 16) / 255,
           tonumber((h:sub(5, 6)), 16) / 255, a or 1 }
end
Theme.HexColor = Hex4

Theme.PALETTE_LIGHT = {
  textPrimary       = Hex4("1a1a1a"),
  textSecondary     = Hex4("474747"),
  textDisabled      = Hex4("6f6f6f"),
  textPlaceholder   = Hex4("6a6a6a", 0.90),
  positive          = Hex4("007c00"),
  info              = Hex4("2a6bb8"),
  negative          = Hex4("d60420"),
  warning           = Hex4("b14c00"),
  unread            = Hex4("00a900"),
  read              = { 0.55, 0.55, 0.55, 0.70 },
  surface           = Hex4("fafaf8"),
  -- No grain: paper is a flat sheet. The tiled stone art under the grain is
  -- grey (flat grey in a texture pack), and a tint can only darken it: over
  -- a card's fill it stood grey under ink worked out for the fill, on every
  -- card no skin painted over (the arrange inspector, the options' tiles).
  -- At no alpha the card is its fill.
  surfaceGrain      = { 0.96, 0.96, 0.95, 0.00 },
  surfaceBorder     = { 0.00, 0.00, 0.00, 0.20 },
  bandFill          = Hex4("efefec", 0.94),
  bandBorder        = { 0.00, 0.00, 0.00, 0.18 },
  slotShade         = { 1.00, 1.00, 1.00, 0.30 },
  slotBorder        = { 0.00, 0.00, 0.00, 0.28 },
  stripeOdd         = { 0.00, 0.00, 0.00, 0.025 },
  stripeEven        = { 0.00, 0.00, 0.00, 0.050 },
  stripeHover       = { 0.00, 0.00, 0.00, 0.090 },
  plateIdle         = Hex4("e6e6e3", 0.94),
  plateHover        = Hex4("efefec", 0.96),
  plateSelected     = Hex4("ffffff", 0.99),
  plateFlagged      = Hex4("ececea", 0.95),
  plateEdge         = { 0.00, 0.00, 0.00, 0.16 },
  plateEdgeHover    = { 0.00, 0.00, 0.00, 0.26 },
  plateEdgeSelected = { 0.00, 0.00, 0.00, 0.40 },
  plateBevel        = { 1.00, 1.00, 1.00, 0.70 },
  plateHighlight    = { 0.00, 0.00, 0.00, 0.04 },
  plateCaption      = Hex4("333333"),
  -- An idle window tab's or options tab's caption: the plates' own dark
  -- grey, which reads as text on the idle tab's grey; the open tab says
  -- itself by its white plate, its ink and the accent's underline.
  tabCaption        = Hex4("333333"),
  -- The brand's rgb, a light palette's strengths: a wash and a rule over
  -- white need more of the hue to be seen at all.
  accentWash        = { 0.8275, 0.6431, 0.2902, 0.16 },
  accentRule        = { 0.8275, 0.6431, 0.2902, 0.50 },
  accentEdge        = { 0.8275, 0.6431, 0.2902, 0.60 },
  inset             = { 1.00, 1.00, 1.00, 0.55 },
  insetEdge         = { 0.00, 0.00, 0.00, 0.16 },
  chromeInk         = { 0.00, 0.00, 0.00, 1.25 },
  -- No textShadow: dark ink on paper is drawn clean, with no shadow or
  -- outline under it (DressCopy).
  sheet             = Hex4("ebebe8"),
}

-- Every token as written above: what a switch back to the dark palette puts
-- back. Taken once, here, before any style has overridden anything.
local BASE = {}
for token, color in pairs(C) do BASE[token] = { color[1], color[2], color[3], color[4] } end

-- A token as the dark palette writes it, whatever palette is in force:
-- r, g, b, a (nil for no such token). For a mark that stands on the world
-- rather than in a window (the minimap icon's dot, glow and halo), where a
-- paper palette's twin of it would not belong.
function Theme.DarkColor(token)
  local c = BASE[token]
  if not c then return nil end
  return c[1], c[2], c[3], c[4] or 1
end

function Theme.IsLight() return lightPalette end

-- The palette for `mode` ("light" | anything else: dark), then `extra` (a
-- style's own values, token -> colour, as OverridePalette takes) on top.
-- Rewritten in place, so every table aliasing an entry follows; the colour
-- escapes (Theme.Hex) are derived again, the accent's tones forgotten, and
-- the foundation theme repainted. What is already on screen is the caller's
-- to repaint (Theme.RepaintTracked and the style's own pass).
--
-- The generation (paletteGen) moves only when a colour actually changed: a
-- style re-resolving its look for an accent or an opacity writes the same
-- palette back, and what keys on the generation (the accent's tones, the
-- plate sweep) has nothing new to do for it.
do
  -- token -> the colour it had when the generation last moved: one small
  -- table per token, made once.
  local shadow = {}

  local function Overlay(map)
    if not map then return end
    for token, color in pairs(map) do
      local dest = C[token]
      if type(dest) == "table" and type(color) == "table" and not ACCENT_TOKENS[token] then Recolor(dest, color) end
    end
  end

  function Theme.ApplyPalette(mode, extra, extra2)
    local wasLight = lightPalette
    lightPalette = (mode == "light")
    local light = Theme.PALETTE_LIGHT
    for token, base in pairs(BASE) do
      local dest = C[token]
      if dest then Recolor(dest, lightPalette and light[token] or base) end
    end
    Overlay(extra)
    Overlay(extra2)
    -- A light palette lays no wash of a grey accent under a selected plate:
    -- a grey on white has no hue to tint with, only a smudge to lay (IsGrey).
    -- The accent in force, which is the one a style applies its palette for.
    if lightPalette and IsGrey(Theme.GetAccent()) then C.accentWash[4] = 0 end
    local changed = wasLight ~= lightPalette
    for token, color in pairs(C) do
      Hex[token] = ToHex(color)
      local s = shadow[token]
      if not s then
        s = {}
        shadow[token] = s
        changed = true
      end
      if s[1] ~= color[1] or s[2] ~= color[2] or s[3] ~= color[3] or s[4] ~= color[4] then
        s[1], s[2], s[3], s[4] = color[1], color[2], color[3], color[4]
        changed = true
      end
    end
    if changed then paletteGen = paletteGen + 1 end
    PushPalette()
  end
end

-- A grey level set for a dark ground -> the grey of the same rank on the
-- palette's ground. On a dark palette, itself. On a light one, read off
-- anchors in OKLab lightness: white is the primary ink, the secondary and
-- disabled greys their light twins, black the sheet itself, and levels
-- between them in proportion, so a hierarchy of greys keeps its order.
do
  local anchors
  -- The palette the anchors and the memo were made for: the sheet moves
  -- with the light paper and the opacity (Theme.ApplyPalette's generation).
  local anchoredAt = -1
  -- level -> its light grey. The levels callers use are a few dozen
  -- constants, so this stays that size.
  local memo = {}
  local function LOf(v) return (ToLab(v, v, v)) end
  local Map
  function Theme.Grey(v)
    if not lightPalette then return v end
    if anchoredAt ~= paletteGen then
      anchoredAt = paletteGen
      anchors = nil
      for k in pairs(memo) do memo[k] = nil end
    end
    local known = memo[v]
    if known then return known end
    known = Map(v)
    memo[v] = known
    return known
  end
  function Map(v)
    if not anchors then
      local L = Theme.PALETTE_LIGHT
      -- Black is the sheet the greys are read on: the window as it shows,
      -- at its opacity floor (C.sheet), where a style has one.
      local s = C.sheet
      local sheetL = ((s[4] or 0) > 0) and (ToLab(s[1], s[2], s[3])) or LOf(L.sheet[1])
      anchors = {
        { LOf(1.00), LOf(L.textPrimary[1]) }, { LOf(0.82), LOf(L.textSecondary[1]) },
        { LOf(0.56), LOf(L.textDisabled[1]) }, { LOf(0.30), LOf(0.64) }, { 0, sheetL },
      }
    end
    local x = LOf(max(0, min(1, v)))
    for i = 1, #anchors - 1 do
      local a, b = anchors[i], anchors[i + 1]
      if x >= b[1] then
        local t = (a[1] > b[1]) and (x - b[1]) / (a[1] - b[1]) or 0
        local r = Theme.FromLab(b[2] + (a[2] - b[2]) * t, 0, 0)
        return r
      end
    end
    return Theme.FromLab(anchors[#anchors][2], 0, 0)
  end
end

-- The semantic colour an accent sits too close to, if any: its mark tone
-- within 0.065 OKLab of the palette's warning, profit, loss or info colour,
-- where a stuck marker and a selection may look alike at 12 px (spec 3.3,
-- rule 6). A note for the options, never a change. -> token, or nil.
function Theme.NearSemantic()
  local r, g, b = Theme.GetAccentTone("mark")
  local L, A, B = ToLab(r, g, b)
  local best, bestD
  for _, token in ipairs({ "warning", "positive", "negative", "info" }) do
    local c = C[token]
    local l2, a2, b2 = ToLab(c[1], c[2], c[3])
    local d = math.sqrt((L - l2) ^ 2 + (A - a2) ^ 2 + (B - b2) ^ 2)
    if d < 0.065 and (not bestD or d < bestD) then best, bestD = token, d end
  end
  return best
end

-- A text colour chosen for a dark ground, made right for the palette's:
-- itself on a dark palette; on a light one a grey takes its rank's grey
-- (Theme.Grey) and a hue the guard's 5:1 on the sheet (LIGHT_NEED). Where a
-- style derives its inks from their grounds (section 2c), the colour is made
-- right for `ground` instead (the controls and lists, "content", by default): a
-- class colour too dark for a dark list is lifted as one too light for a
-- paper one is darkened.
local InkRGB
function Theme.InkFor(r, g, b, ground)
  if InkRGB then
    local ir, ig, ib = InkRGB(r, g, b, ground)
    if ir then return ir, ig, ib end
  end
  if not lightPalette then return r, g, b end
  if max(r, g, b) - min(r, g, b) < 0.06 then
    local v = Theme.Grey((r + g + b) / 3)
    return v, v, v
  end
  local s = C.sheet
  local lr, lg, lb = Legible(r, g, b, s[1], s[2], s[3], LIGHT_NEED)
  return lr, lg, lb
end

-------------------------------------------------------------
-- 2c. Grounds, and the ink each text takes from its own
--
-- A text colour is right or wrong only against what is behind it, so every
-- text names the ground it stands on and its ink is worked out from that
-- ground, not chosen beside it. A ground is a name -- "list", "band",
-- "button", "plate", "window" ... -- and two colours: the darkest and the
-- lightest it can show, its own fill laid over whatever is under it at the
-- opacity the settings allow, over a black world and over a white one (a
-- creative style's art, over its grain's darkest and lightest). The style
-- that paints the grounds says what they are (Theme.SetGroundRange, the
-- Postbox style's ResolveLook); nothing here guesses.
--
-- The ink of a token on a ground: its own colour where it already reads at
-- 4.5:1 on both ends (5:1 while the palette is light: LIGHT_NEED, section
-- 1c) -- byte for byte, so a look that passed keeps its colours -- else
-- the least lightness move that makes it (Legible, hue
-- kept). Its polarity is the ground's, never the palette's: a light ink on a
-- dark ground, a dark one on a light ground, a token made for the other
-- polarity taking its twin first (the dark palette's colour on a dark
-- ground, the light palette's on a paper one), so the light palette's
-- figures read in the dark tooltip and the dark palette's on the post box's
-- white enamel.
--
-- A ground that shows both darker and lighter than any ink could read on --
-- the bare window at a low opacity over a bright world -- carries no text by
-- itself: text on it is given a plate of its own (Theme.OnWindow), whose
-- opacity is the least that makes every ink of the window read, and none at
-- all where the window already carries them. That is a rule, not a colour.
--
-- Worked out once per change of the palette or the grounds and kept, a
-- small table per (ground, token) rewritten in place: painting a text is a
-- table lookup, as it always was, and nothing is made per row or per paint.
-- Off -- every call answers nil, and every look paints exactly as it did --
-- until a style turns it on (Theme.UseGrounds): the Postbox style and the
-- creative styles. A host UI's look and the Blizzard look never do.
-------------------------------------------------------------
-- region -> the ground it was told it stands on (Theme.SetGround).
local regionGround = setmetatable({}, { __mode = "k" })
-- font string -> the plate laid under it (Theme.OnWindow).
local textPlates = setmetatable({}, { __mode = "k" })
local Grounds = { on = false }
Theme._Grounds = Grounds
-- The ground a region was told it stands on, or nil: for the debug report
-- and the contrast checker.
function Grounds.Of(region) return regionGround[region] end

do
  -- name -> { darkest r, g, b, lightest r, g, b }, as the style sets them.
  local ranges = {}
  -- The ranges as they were when the generation last moved.
  local snap = {}
  -- union name -> its member grounds; its range is their widest.
  local UNIONS = {
    content = { "list", "band", "button", "select", "field", "card", "plate" },
  }
  local unions = {}
  -- The ground a token's text stands on unless told: the controls and the
  -- lists for body text; a plate's own caption on the plate.
  local HOME = { plateCaption = "plate", tabCaption = "tab", accentBright = "plateSelected" }
  -- Grounds text may stand on bare, given a plate where they cannot carry
  -- it: the window, the always-solid windows, the window's title strip.
  local PLATED = { window = true, solid = true, strip = true }
  -- The inks the window's own texts take, for which its plate is made:
  -- the status line's and the hints' greys and tones, the captions' accent;
  -- on the always-solid windows the quiet notes' disabled grey too. An ink
  -- not among them is worked out on the plated ground like any other.
  local PLATE_TOKENS = {
    window = { "textPrimary", "textSecondary", "accentText", "positive", "warning" },
    strip = { "textPrimary", "textSecondary", "accentText", "positive", "warning" },
    solid = { "textPrimary", "textSecondary", "textDisabled", "accentText", "positive", "warning" },
  }
  -- ground -> token -> { r, g, b, a, hex = ..., gen = ..., ... }
  local inks = {}
  -- ground -> { alpha, gen }
  local plates = {}
  local gen = 0
  -- What a text must read at on its ground: 4.5:1, and 5:1 while the
  -- palette is light (LIGHT_NEED). The palette's generation moves with it,
  -- so every ink and plate kept here is worked out again at the other.
  local function Need() return lightPalette and LIGHT_NEED or 4.5 end

  Grounds.HOME, Grounds.PLATED, Grounds.UNIONS = HOME, PLATED, UNIONS

  function Theme.UseGrounds(on)
    Grounds.on = on and true or false
    -- Texts already told they stand on the window (Theme.OnWindow) get the
    -- plates they waited without.
    if Grounds.on and Theme._PlateWaiting then Theme._PlateWaiting() end
  end

  -- The ground `name` shows from `lr, lg, lb` (its darkest) to `hr, hg, hb`
  -- (its lightest). Written in place; Theme.GroundsChanged says when a set
  -- of them is complete.
  function Theme.SetGroundRange(name, lr, lg, lb, hr, hg, hb)
    local t = ranges[name]
    if not t then
      t = {}
      ranges[name] = t
    end
    t[1], t[2], t[3], t[4], t[5], t[6] = lr, lg, lb, hr or lr, hg or lg, hb or lb
  end

  -- The ranges are all set: the inks are worked out again where any moved.
  -- -> whether one did (a repaint is then due).
  function Theme.GroundsChanged()
    local moved = false
    for name, t in pairs(ranges) do
      local s = snap[name]
      if not s then
        s = {}
        snap[name] = s
        moved = true
      end
      for i = 1, 6 do
        if s[i] ~= t[i] then s[i] = t[i]; moved = true end
      end
    end
    if moved then gen = gen + 1 end
    return moved
  end

  function Theme.GroundGeneration() return gen + paletteGen end

  local function Range(ground)
    local members = UNIONS[ground]
    if not members then return ranges[ground] end
    local u = unions[ground]
    if not u then
      u = { gen = -1, pgen = -1 }
      unions[ground] = u
    end
    if u.gen == gen and u.pgen == paletteGen and u[1] then return u end
    local lo, hi, any = math.huge, -1, false
    for i = 1, #members do
      local t = ranges[members[i]]
      if t then
        any = true
        local l = Luminance(t[1], t[2], t[3])
        if l < lo then lo = l; u[1], u[2], u[3] = t[1], t[2], t[3] end
        local h = Luminance(t[4], t[5], t[6])
        if h > hi then hi = h; u[4], u[5], u[6] = t[4], t[5], t[6] end
      end
    end
    if not any then return nil end
    u.gen, u.pgen = gen, paletteGen
    return u
  end
  Grounds.Range = Range

  -- Whether text on `ground` is dark ink on a light ground.
  function Grounds.IsLight(ground)
    local t = Range(ground)
    if not t then return lightPalette end
    return Luminance(t[1], t[2], t[3]) >= 0.18
  end

  -- r, g, b made to read at `need` on gr, gg, gb when laid on it at alpha a
  -- (the placeholder's 0.9), moving lighter (`up`) or darker: the guard,
  -- then raised until the laid colour passes too.
  local function LegibleA(r, g, b, a, gr, gg, gb, need, up)
    r, g, b = Legible(r, g, b, gr, gg, gb, need, up)
    if a >= 1 then return r, g, b end
    local want = need
    for _ = 1, 8 do
      local cr, cg, cb = r * a + gr * (1 - a), g * a + gg * (1 - a), b * a + gb * (1 - a)
      if Contrast(cr, cg, cb, gr, gg, gb) >= need then return r, g, b end
      want = want + 0.35
      r, g, b = Legible(r, g, b, gr, gg, gb, want, up)
    end
    return r, g, b
  end

  -- Which way an ink must go on range t: "light", "dark", or nil where no
  -- ink reads on both of its ends. `room`: how much better than `need` the
  -- extreme ink (white, black) must read for the ground to carry inks of
  -- its own -- the bare window's, where a ground that only white or black
  -- can read on would leave every grey and the accent the same white; it
  -- gets a plate under its text instead (section 3a), and the greys keep
  -- their order.
  local function Polarity(t, need, room)
    room = room or 1
    local lumLo, lumHi = Luminance(t[1], t[2], t[3]), Luminance(t[4], t[5], t[6])
    local canLight = (1.05) / (lumHi + 0.05) >= need * room
    local canDark = (lumLo + 0.05) / 0.05 >= need * room
    local preferLight = (lumLo + lumHi) / 2 < 0.18
    if preferLight then
      if canLight then return "light" end
      if canDark then return "dark" end
    else
      if canDark then return "dark" end
      if canLight then return "light" end
    end
    return nil
  end

  -- The ink r, g, b on range t: its twin where it was made for the other
  -- polarity, then the guard against the stricter end. -> r, g, b, moved.
  local function OnRange(r, g, b, a, t, need, twinOf, room)
    local way = Polarity(t, need, room)
    if not way then return r, g, b, false end
    local lum = Luminance(r, g, b)
    local e = 0
    if way == "light" then
      e = 3
      if lum < 0.18 and twinOf then
        local tw = BASE[twinOf]
        if tw then r, g, b = tw[1], tw[2], tw[3] end
      end
    elseif lum >= 0.18 and twinOf then
      local tw = Theme.PALETTE_LIGHT[twinOf]
      if tw then r, g, b = tw[1], tw[2], tw[3] end
    end
    local r0, g0, b0 = r, g, b
    r, g, b = LegibleA(r, g, b, a, t[e + 1], t[e + 2], t[e + 3], need, way == "light")
    -- A moved ink is held to the 8 bits a channel the screen and a colour
    -- escape show it in, rounded away from the ground, so the colour shown
    -- still reads at the ratio it was worked out for.
    if r ~= r0 or g ~= g0 or b ~= b0 then
      if way == "light" then
        r, g, b = min(1, ceil(r * 255 - 1e-6) / 255), min(1, ceil(g * 255 - 1e-6) / 255), min(1, ceil(b * 255 - 1e-6) / 255)
      else
        r, g, b = floor(r * 255 + 1e-6) / 255, floor(g * 255 + 1e-6) / 255, floor(b * 255 + 1e-6) / 255
      end
    end
    return r, g, b, true
  end
  -- The bare window's margin (Polarity's `room`): white or black must read at
  -- 1.25 times the need on it, about 5.6:1 (6.25:1 on a light palette), for
  -- its inks to be worked out on it rather than a plate laid under them.
  local ROOM = 1.25

  local function BaseOf(token)
    local r, g, b, a = ResolveAccentToken(token, true)
    if r then return r, g, b, a end
    local c = C[token]
    if not c then return nil end
    return c[1], c[2], c[3], c[4] or 1
  end

  -- Whether r, g, b (at alpha a) reads on both ends of range t with a plate
  -- of the palette's surface at alpha p laid over it.
  local function PassesPlated(r, g, b, a, t, p)
    local s = C.surface
    for e = 0, 3, 3 do
      local gr = s[1] * p + t[e + 1] * (1 - p)
      local gg = s[2] * p + t[e + 2] * (1 - p)
      local gb = s[3] * p + t[e + 3] * (1 - p)
      if Contrast(r * a + gr * (1 - a), g * a + gg * (1 - a), b * a + gb * (1 - a), gr, gg, gb) < Need() then return false end
    end
    return true
  end

  -- The least alpha a plate of the palette's surface needs under every
  -- window ink for each to read on range t, as its own colour: 0 where the
  -- range carries them by itself.
  local function PlateAlpha(t, tokens)
    local worst = 0
    for i = 1, #tokens do
      local r, g, b, a = BaseOf(tokens[i])
      if r and not PassesPlated(r, g, b, a or 1, t, worst) then
        local lo, hi = worst, 1
        if PassesPlated(r, g, b, a or 1, t, 1) then
          for _ = 1, 14 do
            local mid = (lo + hi) / 2
            if PassesPlated(r, g, b, a or 1, t, mid) then hi = mid else lo = mid end
          end
        end
        worst = hi
      end
    end
    return worst
  end

  -- The alpha of the plate under text on `ground` (0: none).
  function Grounds.PlateAlpha(ground)
    if not (Grounds.on and PLATED[ground]) then return 0 end
    local p = plates[ground]
    if not p then
      p = { 0, gen = -1, pgen = -1 }
      plates[ground] = p
    end
    if p.gen ~= gen or p.pgen ~= paletteGen then
      p.gen, p.pgen = gen, paletteGen
      local t = Range(ground)
      p[1] = (t and not Polarity(t, Need(), ROOM)) and PlateAlpha(t, PLATE_TOKENS[ground]) or 0
    end
    return p[1]
  end

  -- The plated range of a ground, into `out` (6 numbers).
  local platedOut = {}
  local function Plated(ground, t)
    local p = Grounds.PlateAlpha(ground)
    if p <= 0 then return t end
    local s = C.surface
    for e = 0, 3, 3 do
      platedOut[e + 1] = s[1] * p + t[e + 1] * (1 - p)
      platedOut[e + 2] = s[2] * p + t[e + 2] * (1 - p)
      platedOut[e + 3] = s[3] * p + t[e + 3] * (1 - p)
    end
    return platedOut
  end

  InkOf = function(token, ground)
    if not Grounds.on then return nil end
    ground = ground or HOME[token] or "content"
    local byGround = inks[ground]
    if not byGround then
      byGround = {}
      inks[ground] = byGround
    end
    local e = byGround[token]
    local accent = ACCENT_TOKENS[token]
    if e and e.gen == gen and e.pgen == paletteGen then
      if not accent then return e end
      local r, g, b = Theme.GetAccent()
      if e.ar == r and e.ag == g and e.ab == b then return e end
    end
    local r, g, b, a = BaseOf(token)
    if not r then return nil end
    local new = not e
    if new then
      e = { 0, 0, 0, 1 }
      byGround[token] = e
    end
    local t = Range(ground)
    if t then
      local room
      if PLATED[ground] then t, room = Plated(ground, t), ROOM end
      r, g, b = OnRange(r, g, b, a, t, Need(), (not accent) and token or nil, room)
    end
    e[1], e[2], e[3], e[4] = r, g, b, a
    e.gen, e.pgen = gen, paletteGen
    if accent then e.ar, e.ag, e.ab = Theme.GetAccent() end
    e.hex = ToHex(e)
    -- The ink the texts in it were painted in, as Theme.InksMoved last saw
    -- it: a text painted now is painted in this one.
    if new then e.seen = e.hex end
    return e
  end
  Grounds.InkOf = InkOf

  -- After the grounds moved: whether any ink worked out so far, or a window
  -- plate's opacity, came out different from the one its texts were last
  -- painted in -- every one of them worked out again in place. Most changes
  -- of the opacity move none (each ink already read on its ground and kept
  -- its colour), and the texts are then left as they are painted rather
  -- than all painted again; most changes of the accent move only the
  -- accent's own and those on its wash, and the inks that moved are kept for
  -- the repaint to paint those alone (Grounds.Moved). Only on a settings
  -- change.
  local plateWas = {}
  -- ground -> token -> true: the inks the last look found moved. The inner
  -- tables are kept and emptied.
  local movedInks = {}
  function Theme.InksMoved()
    local moved = false
    for _, set in pairs(movedInks) do
      for token in pairs(set) do set[token] = nil end
    end
    for ground, byGround in pairs(inks) do
      for token, e in pairs(byGround) do
        local now = InkOf(token, ground)
        local hex = now and now.hex or nil
        if hex == nil or hex ~= e.seen then
          moved = true
          local set = movedInks[ground]
          if not set then
            set = {}
            movedInks[ground] = set
          end
          set[token] = true
        end
        e.seen = hex
      end
    end
    for ground in pairs(PLATED) do
      local p = Grounds.PlateAlpha(ground)
      if plateWas[ground] ~= p then
        plateWas[ground] = p
        moved = true
      end
    end
    return moved
  end

  -- Whether a text painted in `token` on `ground` (as Theme.SetColor was
  -- told it, nil for its token's own) is due a repaint after the last
  -- Theme.InksMoved: its ink moved, or none was worked out for it.
  function Grounds.Moved(token, ground)
    ground = ground or HOME[token] or "content"
    local set = movedInks[ground]
    if set and set[token] then return true end
    local byGround = inks[ground]
    return not (byGround and byGround[token])
  end

  -- A colour that is no token (a class colour, a button font's gold) on a
  -- ground: the same rule, kept for the few such colours there are -- a ring
  -- of answers filled in place, room for the classes on the lists and in the
  -- tooltip and the buttons' fonts.
  local ring, ringN, ringAt, RING = {}, 0, 0, 32
  InkRGB = function(r, g, b, ground)
    if not Grounds.on or type(r) ~= "number" then return nil end
    ground = ground or "content"
    for i = 1, ringN do
      local m = ring[i]
      if m.r == r and m.g == g and m.b == b and m.ground == ground and m.gen == gen and m.pgen == paletteGen then
        return m[1], m[2], m[3]
      end
    end
    local t = Range(ground)
    if not t then return nil end
    local room
    if PLATED[ground] then t, room = Plated(ground, t), ROOM end
    local ir, ig, ib = r, g, b
    -- A grey keeps its rank on a light palette, as before -- on a ground
    -- that takes dark ink. On one that takes light ink in a light palette
    -- (the game's tooltip, dark in Light mode) a grey is the light ink it
    -- was given as: a Priest's white stays white there.
    if lightPalette and max(r, g, b) - min(r, g, b) < 0.06 and Polarity(t, Need(), room) ~= "light" then
      local v = Theme.Grey((r + g + b) / 3)
      ir, ig, ib = v, v, v
    end
    ir, ig, ib = OnRange(ir, ig, ib, 1, t, Need(), nil, room)
    -- Overwrites the oldest once full: the ring wraps.
    ringAt = (ringAt % RING) + 1
    if ringAt > ringN then ringN = ringAt end
    local m = ring[ringAt]
    if not m then
      m = {}
      ring[ringAt] = m
    end
    m.r, m.g, m.b, m.ground, m.gen, m.pgen = r, g, b, ground, gen, paletteGen
    m[1], m[2], m[3] = ir, ig, ib
    return ir, ig, ib
  end
end

-- The inks the lines that colour words inside them are written in -- a row's
-- figures and tones, the status line's, the totals', the Mail tab's dot --
-- as one string: what a style compares across a change of its grounds, to
-- write those lines again only when one of these inks moved. Only on a
-- settings change.
do
  -- ground, token: the pairs those lines are written in.
  local PAIRS = {
    "content", "positive", "content", "negative", "content", "warning", "content", "info",
    "content", "textSecondary", "content", "textDisabled", "content", "accentText", "content", "accent",
    "band", "positive", "band", "negative",
    "strip", "positive", "strip", "warning", "strip", "accent",
    "window", "warning", "solid", "warning", "solid", "textSecondary",
  }
  local parts = {}
  function Theme.EscapeInkSignature()
    local n = 0
    for i = 1, #PAIRS, 2 do
      n = n + 1
      local ink = InkOf and InkOf(PAIRS[i + 1], PAIRS[i])
      parts[n] = ink and ink.hex or "-"
    end
    -- And the accent's mark tone, the Mail tab's dot: on a light palette
    -- every accent's text is the one ink, and the mark is all that moves
    -- with the accent.
    n = n + 1
    local r, g, b = Theme.GetAccentTone("mark")
    parts[n] = ("%02x%02x%02x"):format(floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
    return table.concat(parts, "", 1, n)
  end
end

-- The escape colour of a token on a ground ("rrggbb"): its ink where a
-- style derives them, the palette's otherwise.
function Theme.InkHex(token, ground)
  local ink = InkOf and InkOf(token, ground)
  return ink and ink.hex or Hex[token]
end

-- r, g, b, a of a token as text on a ground: its ink where a style derives
-- them, its own colour (an accent token's text tone) otherwise.
function Theme.Ink(token, ground)
  local ink = InkOf and InkOf(token, ground)
  if ink then return ink[1], ink[2], ink[3], ink[4] end
  local r, g, b, a = ResolveAccentToken(token, true)
  if r then return r, g, b, a end
  local c = C[token]
  if c then return c[1], c[2], c[3], c[4] or 1 end
  return 1, 1, 1, 1
end

-- Whether `token`'s text on `ground` (its home ground where nil, as
-- Theme.Ink reads it) is dark ink on a light ground: the light palette, or
-- a light ground in a dark one (the test Theme.FontFor dresses a light copy
-- by). Text there is drawn clean, no shadow and no outline (DressCopy), so
-- an inline texture drawn in that ink goes without its keyline too.
function Theme.InkOnLight(token, ground)
  if lightPalette then return true end
  if not Grounds.on then return false end
  return Grounds.IsLight(ground or Grounds.HOME[token] or "content") and true or false
end

-------------------------------------------------------------
-- 3. Text roles
--
-- A role says what the text *means*. The font object follows from that.
--
-- The rule this exists to enforce: secondary metadata is highlight-small tinted
-- textSecondary, never the disabled font object. The previous build rendered
-- the mail row's money / C.O.D. / expiry line, the detail info line and the
-- screen hint in GameFontDisableSmall, so the most information-dense line on
-- screen read as inactive. `disabled` is for controls that genuinely cannot be
-- used, and nothing else.
-------------------------------------------------------------

local TEXT_ROLES = {
  title       = { font = "GameFontNormalLarge",    color = "textPrimary" },
  heading     = { font = "GameFontNormalSmall",    color = "accent" },
  label       = { font = "GameFontNormalSmall",    color = "accent" },
  -- Tabs, view segments and category tiles: accentBright when selected,
  -- plateCaption -- a bright neutral -- when not. Apply the role, then re-tint
  -- with Theme.SetColor on selection, or let Theme.CreatePlate do both, which
  -- is what it is for.
  --
  -- The unselected state is the one carrying the colour rule: five tiles, two
  -- tabs and a pair of view segments are on screen together, so whatever colour
  -- "not selected" is, it is most of the text in the window. It is therefore
  -- neutral, and the accent is left to mark the one that is selected.
  --
  -- `segment` was GameFontHighlightSmall (10px). A caption on a control is not
  -- metadata; at 10px on a 22px plate it read as a word floating on the panel
  -- rather than as the control's own label, which is half of "the tiles look
  -- thin". At 12px it fills its plate. The tiles that use this role are all
  -- measured from the rendered string and truncate with a tooltip when a
  -- translation still will not fit, so the extra two points cannot clip
  -- anything -- see Theme.FitText and Theme.LayoutRow.
  tab         = { font = "GameFontNormal",         color = "plateCaption" },
  segment     = { font = "GameFontNormal",         color = "plateCaption" },
  body        = { font = "GameFontHighlight",      color = "textPrimary" },
  bodySmall   = { font = "GameFontHighlightSmall", color = "textPrimary" },
  value       = { font = "GameFontHighlightSmall", color = "textPrimary" },
  secondary   = { font = "GameFontHighlightSmall", color = "textSecondary" },
  placeholder = { font = "GameFontHighlightSmall", color = "textPlaceholder" },
  disabled    = { font = "GameFontDisableSmall",   color = "textDisabled" },
  -- `gameFace`: the count on an icon keeps the game's number font under a host
  -- UI's face too, as the host's own item buttons do (see Theme.HostFont).
  number      = { font = "NumberFontNormal",       color = "textPrimary", gameFace = true },
  numberSmall = { font = "NumberFontNormalSmall",  color = "textPrimary", gameFace = true },
}

Theme.TextRoles = TEXT_ROLES

local FONT_FALLBACK = { "GameFontHighlightSmall", "GameFontHighlight", "GameFontNormal" }

-- A host UI's face on Postbox's text: EllesmereUI's font, set on every string
-- Postbox makes, where the game's own font objects would otherwise leave rows,
-- headings and buttons in the game font unless the player has EllesmereUI swap
-- every game font ("Apply to All Game Text").
--
-- A copy of each game font object Postbox uses, in the host's face and outline
-- and at the object's own size -- never under its floor (below) -- times the
-- player's Text size, so Postbox's size hierarchy is the game's as ever.
-- Copies rather than a font set on each string:
-- a string wears its copy for nothing at all per bind, a button's own state
-- fonts can wear them (a button puts its state's object back on its label
-- whenever it is enabled or disabled, which would undo a font set on the
-- label), and when the host's face moves, re-dressing the handful of copies
-- moves every string wearing one.
--
-- In every look. A skin may publish a face (ns.Skin.GetFontFace: the
-- EllesmereUI skin, and the Postbox style's font); with none -- the Blizzard
-- look, ElvUI, which re-fonts the game's objects itself, or a host skin before
-- its handshake -- the copies keep each object's own face, flags and shadow,
-- and only the size is Postbox's. Copies are made the first time a string
-- asks; a host that re-fonts the game's objects after that (a login pass, a
-- font or size changed mid-session) reaches them the next time a Postbox
-- window opens (Theme.CheckHostFonts).
--
-- A face is four values: the font file, the outline flags, the shadow and a
-- size factor. A skin may answer `false` for the file and the flags and nil
-- for the shadow, meaning "the game object's own". The size factor is the
-- player's Text size (Theme.GetTextScale), one setting for every look,
-- whatever a skin answers for it.
--
-- The floor. The game sizes its small text for a UI of its own (10 for a
-- list row, 12 for a heading), and a UI that resizes the game's fonts
-- (atrocityEssentials, ElvUI) draws them larger; Postbox reads best at the
-- larger sizes, so it never draws an object under them, whatever the player
-- runs: the 9 class at 10, the 10 class at 12, the 12 class at 13, 13 to 15
-- at 14, 16 and up as they are, and the game's white text a step higher
-- (FLOOR_RAISED). The class is the object's by its name -- the
-- size the game ships it at -- never the size it has now, which a host may
-- have changed; a host that draws an object larger than its floor is
-- followed. Postbox's own fonts made from a game object take that object's
-- floor (Theme.FloorAs); any other font has none.
-- `pending`: the game objects asked for while no skin published a face, which
-- the strings set in them are still wearing (Theme.AdoptHostFace).
-- `light`: the copies made for light grounds while the palette is dark (the
-- post box's white enamel), each beside its base in `lightCopies`; `baseOf`
-- answers the game object a copy of either kind was made from.
-- `ownInk`: Postbox's own font objects whose colour is already the ink for
-- the palette in force (Theme.KeepInk), which their copies wear as it is.
-- `halo`: counts the copies dressed anew in place (section 3b): a text that
-- took its object before the last count may still draw the halo it had.
-- `floorOf`: font object -> its floor, or false for none (FloorOf).
-- `sawPath`, `sawSize`, `sawFlags`: each object a copy was made from, as it
-- was when the copy was last dressed (Theme.CheckHostFonts).
-- `gameCopies`, `gameBases`: the number fonts at their floor in the game's
-- own face (Theme.GameFaceFont).
local HF = { copies = {}, bases = {}, isCopy = {}, failed = {}, pending = {}, n = 0, gen = 0, halo = 0,
  lightCopies = {}, lightBases = {}, baseOf = {}, ownInk = setmetatable({}, { __mode = "k" }),
  floorOf = {}, sawPath = {}, sawSize = {}, sawFlags = {}, gameCopies = {}, gameBases = {} }

-- The size each game font object Postbox sets text in is shipped at, by
-- name: its class for the floor. Its siblings in the game's font families
-- too, so an object a later change sets text in has its floor already.
local STOCK_SIZE = {
  GameFontWhiteTiny = 9, GameFontNormalTiny = 9, GameFontHighlightExtraSmall = 9,
  GameFontNormalSmall = 10, GameFontHighlightSmall = 10, GameFontDisableSmall = 10,
  GameFontNormalSmallLeft = 10, GameFontHighlightSmallLeft = 10, GameFontDisableSmallLeft = 10,
  GameFontWhiteSmall = 10, GameFontGreenSmall = 10, GameFontRedSmall = 10,
  GameFontHighlightSmallOutline = 10,
  GameFontNormalSmall2 = 11, GameFontHighlightSmall2 = 11,
  GameFontNormal = 12, GameFontHighlight = 12, GameFontDisable = 12,
  GameFontNormalLeft = 12, GameFontHighlightLeft = 12, GameFontDisableLeft = 12,
  GameFontHighlightRight = 12, GameFontHighlightCenter = 12, GameFontHighlightOutline = 12,
  GameFontGreen = 12, GameFontRed = 12, GameFontWhite = 12,
  GameTooltipText = 12, NumberFontNormalSmall = 12,
  GameFontNormalMed1 = 13, GameFontHighlightMedium = 14, GameFontNormalMed2 = 14,
  NumberFontNormal = 14,
}

-- A class's floor (a stock size -> the least Postbox draws it at), or nil.
local function FloorFor(stock)
  if stock >= 16 then return nil end
  if stock >= 13 then return 14 end
  if stock >= 12 then return 13 end
  if stock >= 10 then return 12 end
  return 10
end

-- The white text a step over its class: the game's white objects inherit
-- their gold sibling's size, so a UI that resizes the game's fonts in turn
-- resizes them twice and draws them a step over it (the small white 13 over
-- the small gold 12, the white 14 over the gold 13). Postbox draws them
-- there everywhere -- the Mail tab's item names, figures, totals and the
-- Search placeholder are 13 on any client -- while the gold ones (the
-- sender, headings, tabs) keep their class. The objects inheriting each
-- take its floor.
local FLOOR_RAISED = {
  GameFontHighlightSmall = 13, GameFontHighlightSmallLeft = 13, GameFontHighlightSmallOutline = 13,
  GameFontHighlight = 14, GameFontHighlightLeft = 14, GameFontHighlightRight = 14, GameFontHighlightCenter = 14,
}

-- A game object's name -> its floor, or false for none.
local function FloorNamed(name)
  if not name then return false end
  local raised = FLOOR_RAISED[name]
  if raised then return raised end
  local stock = STOCK_SIZE[name]
  return stock and FloorFor(stock) or false
end

-- A font object -> its floor, or nil: a game object's by its name, one of
-- Postbox's own by the object it was made from (Theme.FloorAs).
local function FloorOf(base)
  local f = HF.floorOf[base]
  if f == nil then
    f = FloorNamed(base:GetName())
    HF.floorOf[base] = f
  end
  return f or nil
end

-- One of Postbox's own font objects, copied from game object `like` (the
-- Postbox style's select value): it takes that object's floor, so a copy of
-- it is never drawn under it either, and when a host re-fonts the game's
-- objects it is copied from `like` again, keeping its own colour
-- (Theme.RefreshHostFonts, `force`).
HF.madeFrom = {}
function Theme.MadeFrom(font, like)
  if not (font and type(like) == "table" and type(like.GetName) == "function") then return end
  HF.floorOf[font] = FloorNamed(like:GetName())
  HF.madeFrom[font] = like
end

-- A font object of Postbox's own dressed at its size already (the Postbox
-- style's window titles): Theme.HostFont answers it as it is, never a copy.
function Theme.OwnFont(font)
  if font then HF.isCopy[font] = true end
end

-- The player's Text size: one factor on all of Postbox's text, in every
-- look, live. Saved where the Postbox style first kept it (pbTextScale, so a
-- size picked there keeps its effect); nil is 100%.
local TEXT_SCALES = { 0.90, 1.00, 1.10, 1.20 }

function Theme.GetTextScaleChoices() return TEXT_SCALES end

function Theme.GetTextScale()
  local Store = ns.Store
  local profile = Store and type(Store.Get) == "function" and Store.Get("profile") or nil
  local saved = type(profile) == "table" and tonumber((profile.pbTextScale)) or nil
  if not saved then return 1 end
  return max(TEXT_SCALES[1], min(TEXT_SCALES[#TEXT_SCALES], saved))
end

function Theme.SetTextScale(value)
  value = tonumber(value)
  local Store = ns.Store
  if not value or not (Store and type(Store.EnsurePath) == "function") then return end
  value = max(TEXT_SCALES[1], min(TEXT_SCALES[#TEXT_SCALES], value))
  local profile = Store.EnsurePath("profile")
  if not profile then return end
  profile.pbTextScale = (value ~= 1) and value or nil
  Theme.FontsMoved()
end

-- `object` where it is a font object with a name -- the game's, a host's,
-- Postbox's own (CreateFont("Postbox...")) -- else nil. An unnamed font read
-- off a widget is the widget's own font instance: an edit box answers its own
-- from GetFontObject always, a font string once it was given a face of its
-- own (SetFont). Set back on that widget, or a font copied from it set there,
-- and the widget's font inherits from itself: the client recurses in C until
-- the process dies (STACK_OVERFLOW, 12.1.5), which no pcall can stop. So
-- Postbox sets, copies from and takes again only named fonts.
local function NamedFont(object)
  if type(object) == "table" and type(object.GetName) == "function" and object:GetName() then return object end
  return nil
end
Theme.NamedFont = NamedFont

-- A font object of Postbox's own whose colour is set for the palette in
-- force, not for a dark ground as a game font's is (the Postbox style's
-- select value, in the ink worked out on the select): its copy wears that
-- colour as it is (CopyInk). Made right for a ground again, a light
-- palette's ink would read as a dark ground's grey and be lightened.
function Theme.KeepInk(object)
  if object then HF.ownInk[object] = true end
end

-- path, flags, shadow, scale of the face the copies wear: the one a skin
-- publishes, else each object's own (false, false, nil); the scale is the
-- player's Text size. A face with a file and flags keeps the rules the
-- EllesmereUI skin was built on (flags a string, the shadow a boolean); one
-- that keeps the object's file or flags keeps whatever of the object's own it
-- was not given.
local function HostFace()
  local scale = Theme.GetTextScale()
  local skin = ns.Skin
  local get = skin and skin.GetFontFace
  if type(get) ~= "function" then return false, false, nil, scale end
  local ok, path, flags, shadow = pcall(get)
  if not ok or (path ~= false and (type(path) ~= "string" or path == "")) then
    return false, false, nil, scale
  end
  if path == false or flags == false then
    if flags ~= false and type(flags) ~= "string" then flags = false end
    if shadow ~= nil then shadow = shadow and true or false end
    return path, flags, shadow, scale
  end
  return path, (type(flags) == "string") and flags or "", shadow and true or false, scale
end

-- The colour a copy wears, from its game object's r, g, b, a, where it takes
-- one of its own (a light ground, or a style that derives its inks: see
-- DressCopy). On a light palette the object's own colour, set for a dark
-- ground, is made right for it (Theme.InkFor): white text becomes the
-- primary ink and a grey its rank's grey; a colour of its own -- Blizzard's
-- gold, the Blizzard look's accent -- is the ink as well, text never wearing
-- an accent there (section 2b). A copy for a light ground in a dark palette
-- takes the light palette's ink: the strings wearing one set their own
-- colour on it.
-- Where a style derives its inks (section 2c) the copy's colour is made
-- right for the button it is the caption of, on either palette -- the
-- strings that are not a button's set their own -- so a disabled button's
-- grey reads on the button at any opacity. `base`, optional: the object the
-- colour is read from; one of Postbox's own that keeps its ink
-- (Theme.KeepInk) gives its copy for the palette's own ground that colour as
-- it is.
local function CopyInk(r, g, b, a, light, base)
  if base and HF.ownInk[base] and (lightPalette or not light) then return r, g, b, a or 1 end
  if lightPalette and max(r, g, b) - min(r, g, b) >= 0.06 then
    local ir, ig, ib = Theme.Ink("textPrimary", "button")
    return ir, ig, ib, a or 1
  end
  if lightPalette or not light then
    local ir, ig, ib = Theme.InkFor(r, g, b, "button")
    return ir, ig, ib, a or 1
  end
  local ink = Theme.PALETTE_LIGHT.textPrimary
  return ink[1], ink[2], ink[3], a or 1
end

-- A game button font's colour (r, g, b, as its object has it) as a copy of
-- it is painted (CopyInk): for a drawing of a button's caption, the options'
-- drawing of the window.
function Theme.ButtonInk(r, g, b)
  local ir, ig, ib = CopyInk(r, g, b, 1, lightPalette)
  return ir, ig, ib
end

-- The copy made again from its game object, in the face given: the object's
-- colour, spacing and size, the host's face and outline, and the host's shadow
-- (a drop shadow where it draws no outline, none where it does, as its own
-- strings are primed). A shadow only renders when a font object carries it,
-- which is the other reason these are objects. Where the face keeps the game
-- object's file, flags and size, the copy is left as copied.
--
-- `light`: the copy is for a light ground -- the light palette's text, or a
-- light ground in a dark one. Its halo follows the ground (the contrast
-- audit's C2): an outline is always black, a halo round light text on a dark
-- ground and a clog in every stroke of dark text on a light one, so a light
-- copy draws none, whatever the host set on the game's fonts (an outlining
-- font pack, ElvUI, EllesmereUI); and no drop shadow, whatever the face asks
-- or the object carries: dark ink on paper is drawn clean, a pale shadow
-- under it only thickening its strokes. The Postbox style's Text outline is
-- therefore Dark mode's alone.
local function DressCopy(copy, base, path, flags, shadow, scale, light)
  if type(copy.CopyFontObject) == "function" then pcall(copy.CopyFontObject, copy, base) end
  -- Its colour of its own, where it takes one (CopyInk).
  if (light or Grounds.on) and type(copy.SetTextColor) == "function" and type(base.GetTextColor) == "function" then
    local r, g, b, a = base:GetTextColor()
    if type(r) == "number" then copy:SetTextColor(CopyInk(r, g, b, a, light, base)) end
  end
  local basePath, size, baseFlags = base:GetFont()
  HF.sawPath[base], HF.sawSize[base], HF.sawFlags[base] = basePath, size, baseFlags
  if type(size) ~= "number" or size <= 0 then size = 12 end
  -- Never under its floor; the Text size on top.
  local least = FloorOf(base)
  local want = ((least and size < least) and least or size) * (scale or 1)
  if (shadow ~= nil or light) and type(copy.SetShadowColor) == "function" then
    if shadow and not light then
      local sh = BASE.textShadow
      copy:SetShadowColor(sh[1], sh[2], sh[3], sh[4])
      copy:SetShadowOffset(1, -1)
    else
      copy:SetShadowColor(0, 0, 0, 0)
      copy:SetShadowOffset(0, 0)
    end
  end
  if light then flags = "" end
  if path == false and flags == false and want == size then return true end
  if path == false then path = basePath end
  if type(path) ~= "string" or path == "" then path = STANDARD_TEXT_FONT end
  if flags == false then flags = baseFlags or "" end
  return pcall(copy.SetFont, copy, path, want, flags) and true or false
end

-- A number font -- a count drawn on an item's art -- at its floor, in the
-- game's own face, flags, shadow and colour (the host's own item buttons
-- keep it there too): never under the floor, and no Text size, the count
-- standing on art of a fixed size. -> whether it was dressed.
local function DressGameCopy(copy, base)
  if type(copy.CopyFontObject) == "function" then pcall(copy.CopyFontObject, copy, base) end
  local path, size, flags = base:GetFont()
  HF.sawPath[base], HF.sawSize[base], HF.sawFlags[base] = path, size, flags
  local least = FloorOf(base)
  if type(path) ~= "string" or path == "" or type(size) ~= "number" or not least or size >= least then return true end
  return pcall(copy.SetFont, copy, path, least, flags or "") and true or false
end

-- A copy dressed already, its face unchanged, given the colour DressCopy
-- would leave on it now -- its own (CopyInk), or else its object's, which
-- the copy took -- where that is not the colour it wears, within half a step
-- of 8 bits a channel, as the client keeps a colour in floats. -> whether it
-- took one.
local function RecolorCopy(copy, base, light)
  if not copy or type(copy.SetTextColor) ~= "function" or type(copy.GetTextColor) ~= "function"
     or type(base.GetTextColor) ~= "function" then
    return false
  end
  local r, g, b, a = base:GetTextColor()
  if type(r) ~= "number" then return false end
  if light or Grounds.on then
    r, g, b, a = CopyInk(r, g, b, a, light, base)
  else
    a = a or 1
  end
  local cr, cg, cb, ca = copy:GetTextColor()
  local abs = math.abs
  if type(cr) == "number" and abs(cr - r) < 0.002 and abs(cg - g) < 0.002 and abs(cb - b) < 0.002
     and abs((ca or 1) - a) < 0.002 then
    return false
  end
  copy:SetTextColor(r, g, b, a)
  return true
end

-- A copy for a light ground in a dark palette (`polarity` "light" below):
-- made the first time one is asked for, dressed beside the other copies.
local function LightCopy(base)
  local copy = HF.lightCopies[base]
  if copy then return copy end
  local path, flags, shadow, scale = HostFace()
  if path == nil or type(base) ~= "table" or type(base.GetFont) ~= "function"
     or type(CreateFont) ~= "function" then
    return nil
  end
  HF.n = HF.n + 1
  copy = CreateFont("PostboxHostFont" .. HF.n)
  if not copy or not DressCopy(copy, base, path, flags, shadow, scale, true) then return nil end
  HF.lightCopies[base], HF.isCopy[copy], HF.baseOf[copy] = copy, true, base
  HF.lightBases[#HF.lightBases + 1] = base
  return copy
end

-- A game font object -> the one to set on Postbox's text: its copy, in the
-- host's face where one is published, at Postbox's size.
-- `polarity` "light", where a string stands on a light ground in a dark
-- palette (Theme.SetGround): the copy dressed for one, without the host's
-- outline.
function Theme.HostFont(base, polarity)
  if base == nil then return base end
  -- A widget's own font instance is never copied (NamedFont): the copy, set
  -- back on that widget, would make its font inherit from itself. It stays
  -- as it is, and every caller sets nothing where the answer is what it
  -- asked with.
  if not NamedFont(base) then return base end
  if HF.baseOf[base] then base = HF.baseOf[base] end
  if polarity == "light" and not lightPalette then
    return LightCopy(base) or Theme.HostFont(base)
  end
  local copy = HF.copies[base]
  if copy then return copy end
  if HF.isCopy[base] or HF.failed[base] then return base end
  local path, flags, shadow, scale = HostFace()
  if path == nil or type(base) ~= "table" or type(base.GetFont) ~= "function"
     or type(CreateFont) ~= "function" then
    -- No face yet: the string is set in the object itself, and a face
    -- published later reaches it through this (Theme.AdoptHostFace).
    if path == nil and type(base) == "table" then HF.pending[base] = true end
    return base
  end
  HF.n = HF.n + 1
  copy = CreateFont("PostboxHostFont" .. HF.n)
  -- A copy the client will not make or dress is asked for once, not per string.
  if not copy or not DressCopy(copy, base, path, flags, shadow, scale, lightPalette) then
    HF.failed[base] = true
    return base
  end
  HF.copies[base], HF.isCopy[copy], HF.baseOf[copy] = copy, true, base
  HF.bases[#HF.bases + 1] = base
  HF.made = true
  HF.path, HF.flags, HF.shadow, HF.scale, HF.light = path, flags, shadow, scale, lightPalette
  return copy
end

-- The game object a copy of either kind (Theme.HostFont's) was made from;
-- nil for any other font. Asks nothing and makes nothing.
function Theme.CopyBase(object) return HF.baseOf[object] end

-- A number font (a text role's `gameFace`: a count on an item's art) -> its
-- copy at its floor in the game's own face (DressGameCopy); the object
-- itself where it has no floor or the client makes no copy.
function Theme.GameFaceFont(base)
  if not NamedFont(base) or type(base.GetFont) ~= "function" then return base end
  local copy = HF.gameCopies[base]
  if copy then return copy end
  if HF.isCopy[base] or not FloorOf(base) or type(CreateFont) ~= "function" then return base end
  HF.n = HF.n + 1
  copy = CreateFont("PostboxHostFont" .. HF.n)
  if not copy or not DressGameCopy(copy, base) then return base end
  HF.gameCopies[base], HF.isCopy[copy] = copy, true
  HF.gameBases[#HF.gameBases + 1] = base
  HF.made = true
  return copy
end

-- Moves every copy to the host's face as it is now, when it is not the face
-- they wear. Called on each of the host's looks passes (the EllesmereUI skin's
-- OnHostLooksChanged) and when the font or the Text size is changed; a pass
-- whose face did not move reads it and returns. `force`: the game objects
-- they are made from moved (Theme.CheckHostFonts), and every copy is dressed
-- again whatever the face. Strings
-- wearing a copy take the new face, and are laid out in it again
-- (Theme.RelayoutText): a copy is changed in place, and a string sized to
-- its text would keep the width it measured in the old face. A string set to
-- a size of its own (the arrange inspector's type) is told through
-- Arrange.OnFontsChanged.
function Theme.RefreshHostFonts(recolor, force)
  if not HF.made then return false end
  local path, flags, shadow, scale = HostFace()
  if path == nil then return false end
  -- A palette of the other polarity is another face too: its copies lose
  -- or take the host's outline (DressCopy).
  local same = path == HF.path and flags == HF.flags and shadow == HF.shadow and scale == HF.scale
    and HF.light == lightPalette and not force
  if same and not recolor then return false end
  if same then
    -- The face is where it was and only the palette or the grounds moved
    -- (`recolor`): each copy takes its colour again, and only where that
    -- moved (RecolorCopy) -- its face, size and shadow are the face's, and
    -- the face did not move -- then the sized fonts made from them take
    -- theirs. No width changed, and nothing is dressed again: a pick of the
    -- accent or the opacity, or a frame of the colour picker's drag, sets a
    -- colour on the few copies whose ink it moved and no font at all.
    for i = 1, #HF.bases do
      local base = HF.bases[i]
      RecolorCopy(HF.copies[base], base, lightPalette)
    end
    for i = 1, #HF.lightBases do
      local base = HF.lightBases[i]
      RecolorCopy(HF.lightCopies[base], base, true)
    end
    if SharedTheme and type(SharedTheme.RecolorDerived) == "function" then SharedTheme.RecolorDerived() end
    Theme.RedressEvenFonts(true)
    return true
  end
  HF.path, HF.flags, HF.shadow, HF.scale, HF.light = path, flags, shadow, scale, lightPalette
  -- A copy that would not dress in the face before is asked for again in this one.
  for base in pairs(HF.failed) do HF.failed[base] = nil end
  if force then
    -- Postbox's own fonts copied from a game object, from it as it is now.
    for font, like in pairs(HF.madeFrom) do
      local r, g, b, a = font:GetTextColor()
      pcall(font.CopyFontObject, font, like)
      if type(r) == "number" then font:SetTextColor(r, g, b, a) end
    end
  end
  for i = 1, #HF.bases do
    local base = HF.bases[i]
    DressCopy(HF.copies[base], base, path, flags, shadow, scale, lightPalette)
  end
  for i = 1, #HF.lightBases do
    local base = HF.lightBases[i]
    DressCopy(HF.lightCopies[base], base, path, flags, shadow, scale, true)
  end
  for i = 1, #HF.gameBases do
    local base = HF.gameBases[i]
    DressGameCopy(HF.gameCopies[base], base)
  end
  -- The buttons' pointed-at fonts after the copies they are made from.
  Theme.RedressEvenFonts()
  HF.gen = HF.gen + 1
  HF.halo = HF.halo + 1
  Theme.ForgetFits()
  -- The sized fonts made from the copies take the new face first, so the
  -- strings wearing them are laid out again in it, not in the one before;
  -- and every string takes its object again (section 3b), its halo with it.
  if SharedTheme and type(SharedTheme.RecolorDerived) == "function" then SharedTheme.RecolorDerived() end
  Theme.RelayoutText(true)
  local AR = ns.Arrange
  if AR and type(AR.OnFontsChanged) == "function" then pcall(AR.OnFontsChanged) end
  return true
end

-- Counts the host face's moves: what a string sized on its own compares.
function Theme.FontGeneration()
  return HF.gen
end

do
  -- Whether any object in `list` is not as it was when its copy was dressed.
  local function Moved(list)
    local sawPath, sawSize, sawFlags = HF.sawPath, HF.sawSize, HF.sawFlags
    for i = 1, #list do
      local base = list[i]
      local p, s, f = base:GetFont()
      if p ~= sawPath[base] or s ~= sawSize[base] or f ~= sawFlags[base] then return true end
    end
    return false
  end

  -- Whether a font of Postbox's own is no longer as the object it was
  -- copied from is (Theme.MadeFrom).
  local function Remade()
    for font, like in pairs(HF.madeFrom) do
      local p, s, f = like:GetFont()
      local p2, s2, f2 = font:GetFont()
      if p ~= p2 or s ~= s2 or f ~= f2 then return true end
    end
    return false
  end

  -- The screens that fit text to its width, measured again: after the fonts
  -- moved, in a look whose skin has no pass of its own for it.
  function Theme.RefitScreens()
    local UI = ns.MailboxUI
    if UI then
      if type(UI.RefreshCollectRowLayout) == "function" then pcall(UI.RefreshCollectRowLayout) end
      if type(UI.RefreshCollectTabCounts) == "function" then pcall(UI.RefreshCollectTabCounts) end
    end
    local MM = ns.MailMemory
    if MM and type(MM.Refresh) == "function" then pcall(MM.Refresh) end
    local panel = ns.OptionsPanel
    if panel and type(panel.RefreshControls) == "function" then pcall(panel.RefreshControls) end
    local RM = ns.RecipientManager
    if RM and type(RM.RefitText) == "function" then pcall(RM.RefitText) end
  end

  -- The fonts moved -- the Text size, or the game objects under the copies:
  -- the look's own pass over its fonts where it has one (the Postbox
  -- style's titles, the EllesmereUI skin's strings in its face), else the
  -- copies and the screens that fit text. A deliberate change, or a window
  -- opening after a host re-fonted the game; never per row.
  function Theme.FontsMoved()
    local skin = ns.Skin
    if skin and type(skin.ApplyFonts) == "function" then
      pcall(skin.ApplyFonts)
      return
    end
    Theme.RefreshHostFonts()
    Theme.RefitScreens()
  end

  -- A Postbox window opening: where a host re-fonted the game's objects
  -- since the copies were dressed from them -- its login pass, which may come
  -- after Postbox's first text, or a font or size changed mid-session -- the
  -- copies are dressed again from them, and every string follows. A
  -- comparison per object (a dozen) on each open; nothing otherwise, no
  -- timer and no polling.
  function Theme.CheckHostFonts()
    if not HF.made then return false end
    if not (Moved(HF.bases) or Moved(HF.lightBases) or Moved(HF.gameBases) or Remade()) then return false end
    Theme.RefreshHostFonts(false, true)
    Theme.FontsMoved()
    return true
  end
end

-------------------------------------------------------------
-- 3b. The halo: a text's shadow comes from its font object, as it took it
--
-- In the 12.x client a string's drop shadow is drawn from its font object
-- alone: SetShadowOffset and SetShadowColor on the string itself change no
-- pixel (EllesmereUI and atrocityEssentials record the same, and prime a
-- string with a font object for that reason). And a string does not
-- reliably draw its object as the object is now: in Light mode a plate's
-- caption -- the one label Postbox gives a button with SetFontString, on a
-- button with no state fonts -- drew the game font's black drop shadow under
-- its ink, while the copy it was given was clean: a button with no normal
-- font leaves its label on no font object at all, in the values of the game
-- font it was made from, when the label is registered (SetFontString) and at
-- its SetText (/postbox debug text, dev94: GetFontObject nil); and an object
-- changed in place need not reach the strings wearing it. So a string whose
-- halo moved takes its object again, a plate's caption keeps the named font
-- it was given and takes it again after its words change, and that font is
-- its button's normal font, and a
-- text Postbox keeps the halo of (a plate's caption, the arrange inspector's
-- words, the options' tiles) has the object's shadow colour set on itself
-- too, for a client that does draw a string's own. Only under a look that
-- derives its inks (the Postbox style, whose Mode and Text outline move the
-- halo while the game runs); every other look is left exactly as it was.
-- /postbox debug text says what the game reports of these texts.
-------------------------------------------------------------

-- `fs` takes `object` (by default the one it wears) again, as the object is
-- now. Set through a font object of Postbox's own first, so no client can
-- read it as the same object set again; the string's justification and line
-- spacing are put back as they were, for a client that takes those from the
-- object too. -> whether it did.
function Theme.Retake(fs, object)
  if not fs or type(fs.SetFontObject) ~= "function" or type(fs.GetFontObject) ~= "function" then return false end
  -- A font string, or an edit box Postbox gave its font (Theme.SetBoxFont),
  -- which takes that one: what an edit box answers from GetFontObject is its
  -- own font instance, and setting that back on it makes the font inherit
  -- from itself, and the client recurses until it crashes (STACK_OVERFLOW,
  -- 12.1.5). So the object must also be a named font, never a widget's own
  -- instance.
  local kind = type(fs.GetObjectType) == "function" and fs:GetObjectType()
  if kind == "EditBox" then
    object = fs.__pbFont
    if not object then return false end
  elseif kind ~= "FontString" then
    return false
  end
  object = NamedFont(object or fs:GetFontObject())
  if not object then return false end
  local primer = HF.primer
  if primer == nil then
    primer = type(CreateFont) == "function" and CreateFont("PostboxRetakeFont") or false
    if primer and _G.GameFontNormal and type(primer.CopyFontObject) == "function" then
      pcall(primer.CopyFontObject, primer, _G.GameFontNormal)
    end
    HF.primer = primer
  end
  if not (object and primer) or object == primer then return false end
  local h = type(fs.GetJustifyH) == "function" and fs:GetJustifyH() or nil
  local v = type(fs.GetJustifyV) == "function" and fs:GetJustifyV() or nil
  local spacing = type(fs.GetSpacing) == "function" and fs:GetSpacing() or nil
  fs:SetFontObject(primer)
  fs:SetFontObject(object)
  if h then fs:SetJustifyH(h) end
  if v then fs:SetJustifyV(v) end
  if spacing and type(fs.SetSpacing) == "function" then fs:SetSpacing(spacing) end
  return true
end

-- An edit box's font, set and kept on the box (`__pbFont`): the one it takes
-- again when the halo moves (Theme.Retake, Theme.RelayoutText) and the one
-- that moves to a host's face published late (Theme.AdoptHostFace). Never
-- read back with GetFontObject, which answers the box's own instance.
function Theme.SetBoxFont(box, object)
  if not (box and object) then return end
  box:SetFontObject(object)
  box.__pbFont = NamedFont(object)
end

-- The count the halo is at: a text kept by Theme.KeepHalo compares it.
function Theme.HaloGeneration() return HF.halo end

-- The shadow colour of the object `fs` wears, set on `fs` itself, and the
-- halo's count it was set at.
local function HaloColor(fs, object)
  if object and type(object.GetShadowColor) == "function" and type(fs.SetShadowColor) == "function" then
    local r, g, b, a = object:GetShadowColor()
    if type(r) == "number" then fs:SetShadowColor(r, g, b, a or 1) end
  end
  fs.__pbHalo = HF.halo
end

-- A text whose halo Postbox keeps, at each paint of it: the object it is
-- meant to wear (the copy, where it wears a game object a copy was made
-- from) is taken again where the halo moved since it last took it, where it
-- wears another, or -- `mode` "text" -- where its words changed since (a
-- button's SetText may put an object back on its label); `mode` "now" takes
-- it again whatever, and "took" not at all (the string has just taken it).
-- Then the object's shadow colour on the string itself. Nothing is made;
-- while nothing moved, four calls. -> the object it wears, or nil.
function Theme.KeepHalo(fs, mode)
  if not (fs and Grounds.on) or type(fs.GetFontObject) ~= "function" then return nil end
  -- A text with a face of its own answers its own font instance: it keeps
  -- that face, and nothing is taken again or handed back to set (a plate
  -- made that its button's normal font would put it back on its label).
  -- A plate's caption is the exception, by the named font Postbox gave it
  -- (`__pbFont`, CreatePlate): a button with no normal font leaves its
  -- label on no font object at all (at SetFontString, and at each SetText),
  -- drawing the game font's values and its black drop shadow, and the
  -- caption takes the font it was given again. A named one it is seen
  -- wearing is the one kept from then on.
  local wears = NamedFont(fs:GetFontObject())
  local want
  if wears then
    want = HF.copies[wears] or wears
    if fs.__pbFont then fs.__pbFont = wears end
  else
    want = fs.__pbFont
    if not want then return nil end
    want = HF.copies[want] or want
  end
  if mode ~= "took" then
    local text = (mode == "text") and fs:GetText() or nil
    if mode == "now" or want ~= wears or fs.__pbHalo ~= HF.halo or (text and fs.__pbHaloText ~= text) then
      Theme.Retake(fs, want)
    end
    if text then fs.__pbHaloText = text end
  end
  HaloColor(fs, want)
  return want
end

-- /postbox debug text: one text as the client reports it, for the times the
-- game and the headless model disagree. Its first 20 characters; its font
-- object, face, size and flags; its colour, its shadow's colour and offset
-- as the string answers them and as its object does; and the ground behind
-- it, the first plate or card up its parents: the colour Postbox painted
-- there, and a card's tiled grain where one shows. Made on demand only.
do
  local format = string.format

  local function Hex(r, g, b, a)
    if type(r) ~= "number" then return "?" end
    local f = math.floor
    return format("%02x%02x%02x@%.2f", f(r * 255 + 0.5), f((g or 0) * 255 + 0.5), f((b or 0) * 255 + 0.5), a or 1)
  end

  local function Shadow(object)
    if not (object and object.GetShadowColor and object.GetShadowOffset) then return "?" end
    local r, g, b, a = object:GetShadowColor()
    local x, y = object:GetShadowOffset()
    return format("%s (%s,%s)", Hex(r, g, b, a), tostring(x), tostring(y))
  end

  local function Ground(fs)
    local f = fs.GetParent and fs:GetParent()
    for _ = 1, 12 do
      if not f then break end
      if f.__pbPlateArt then
        local T = Theme.PlateTokens(f) or C
        local c = T.plateIdle
        if f.isSelected then c = T.plateSelected elseif f.__pbHover then c = T.plateHover elseif f.__pbFlagged then c = T.plateFlagged end
        local a = f._fill and f._fill.GetAlpha and f._fill:GetAlpha() or 1
        return format("plate %s x%.2f", Hex(c[1], c[2], c[3], c[4]), a or 1)
      end
      if f.__pbPlateArt == nil and f.isSelected ~= nil and f.Text then
        return "plate (painted by the skin)"
      end
      if f.__postboxPanel and f.GetBackdropColor then
        local br, bg, bb, ba = f:GetBackdropColor()
        local out = "card " .. Hex(br, bg, bb, ba)
        local grain = f.pbSurfaceTexture
        if grain and grain:IsShown() then
          local r, g, b, va = grain:GetVertexColor()
          out = out .. format(" | grain %s x%.2f", Hex(r, g, b, va), grain:GetAlpha() or 1)
        end
        if f.__pbPopupFloor then out = out .. " | floor" end
        if f.__postboxSkinned then out = out .. " | skinned" end
        return out
      end
      if f.__pbShell then return "window" end
      f = f.GetParent and f:GetParent()
    end
    return "?"
  end

  -- -> one line, or nil for a text that does not show. A text Postbox gave
  -- a named font to keep (a plate's caption, an edit box: `__pbFont`) says
  -- which, where it is not the one it answers it wears.
  function Theme.DescribeText(fs, where)
    if not (fs and fs.IsVisible and fs:IsVisible() and fs.GetText) then return nil end
    local text = fs:GetText()
    if type(text) ~= "string" or text == "" then return nil end
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|[TA].-|[ta]", "*"):gsub("\n", " ")
    local object = fs.GetFontObject and fs:GetFontObject()
    local name = object and object.GetName and object:GetName() or (object and "(unnamed)") or "-"
    local path, size, flags = fs:GetFont()
    path = type(path) == "string" and (path:match("[^\\/]+$") or path) or "?"
    local r, g, b, a = fs:GetTextColor()
    local kept = fs.__pbFont
    kept = (kept and kept ~= object and kept.GetName) and (" | kept " .. tostring((kept:GetName()))) or ""
    return format("%s \"%s\" | %s %s %s '%s' | text %s | shadow %s | object's %s%s | on %s",
      where or "?", text:sub(1, 20), name, path, type(size) == "number" and format("%.1f", size) or "?",
      tostring(flags or ""), Hex(r, g, b, a), Shadow(fs), object and Shadow(object) or "-", kept, Ground(fs))
  end

  -- Every visible text under `root` whose parent passes `keep` (all, when
  -- nil), described into `lines`, depth-first. `group`: one line for each
  -- look -- the same font, colours, shadow and ground -- its first text
  -- standing for the rest, and how many wear it ("x12"); edit boxes holding
  -- text are read too. -> lines.
  function Theme.DescribeTexts(root, where, lines, keep, group)
    if not root then return lines end
    local seen = group and {} or nil
    local function Add(r)
      local line = Theme.DescribeText(r, where)
      if not line then return end
      if seen then
        local look = line:match('^.-" | (.*)$') or line
        local at = seen[look]
        if at then
          at.n = at.n + 1
          return
        end
        seen[look] = { i = #lines + 1, n = 1 }
      end
      lines[#lines + 1] = line
    end
    local stack = { root }
    while #stack > 0 do
      local w = table.remove(stack)
      if w.GetChildren then
        if group and w.GetObjectType and w:GetObjectType() == "EditBox" then Add(w) end
        local regions = { w:GetRegions() }
        for i = 1, #regions do
          local r = regions[i]
          if r.GetStringWidth and r.SetText and (not keep or keep(w, r)) then Add(r) end
        end
        local kids = { w:GetChildren() }
        for i = #kids, 1, -1 do stack[#stack + 1] = kids[i] end
      end
    end
    if seen then
      for _, at in pairs(seen) do
        if at.n > 1 then lines[at.i] = lines[at.i] .. format(" | x%d", at.n) end
      end
    end
    return lines
  end
end

-- A face published after Postbox had already set text: a host skin that
-- claims late (EllesmereUI's, when its handshake had to be waited out, or
-- when its skinning is switched back on mid-session). Every string and edit
-- box in Postbox's windows that was set in a game object while no face was
-- published -- or in a size made from one (the foundation's HostDerived) --
-- moves to the object's copy, as it would have been set had the face been
-- there; one given a font of its own keeps it. Once per claim, never per
-- bind; with nothing set before the face, nothing is walked.
-- -> whether any text moved.
do
  local stack = {}

  local function Push(n, ...)
    for i = select("#", ...), 1, -1 do
      n = n + 1
      stack[n] = (select(i, ...))
    end
    return n
  end

  local function Adopt(fs)
    -- An edit box by the font Postbox gave it (Theme.SetBoxFont), never by
    -- what its GetFontObject answers: its own instance. A plate's caption
    -- too (CreatePlate), which its button may have left on none.
    local box = fs.__pbFont
    local object = box or fs:GetFontObject()
    if object == nil then return false end
    local want
    if HF.pending[object] then
      want = Theme.HostFont(object)
    elseif SharedTheme and type(SharedTheme.HostDerived) == "function" then
      want = SharedTheme.HostDerived(object)
    end
    if not want or want == object then return false end
    -- Only text wearing its object as it is.
    local p1, s1, f1 = fs:GetFont()
    local p2, s2, f2 = object:GetFont()
    if p1 ~= p2 or s1 ~= s2 or f1 ~= f2 then return false end
    local r, g, b, a = fs:GetTextColor()
    fs:SetFontObject(want)
    if box then fs.__pbFont = NamedFont(want) end
    if type(r) == "number" then fs:SetTextColor(r, g, b, a) end
    return true
  end

  local function Walk(root)
    local moved = 0
    local n = Push(0, root)
    while n > 0 do
      local w = stack[n]
      stack[n] = nil
      n = n - 1
      if type(w) == "table" and type(w.IsObjectType) == "function" then
        if (w:IsObjectType("FontString") or w:IsObjectType("EditBox"))
           and type(w.GetFontObject) == "function" and type(w.SetFontObject) == "function" then
          local ok, did = pcall(Adopt, w)
          if ok and did then moved = moved + 1 end
        end
        if type(w.GetChildren) == "function" then
          n = Push(n, w:GetRegions())
          n = Push(n, w:GetChildren())
        end
      end
    end
    return moved
  end

  -- A text laid out again where it stands: set to nothing, measured, then
  -- set to itself. The client sizes a string with no width of its own to its
  -- text when the text is set, and a font object changed in place under it
  -- does not size it again: a caption that grew with an outline or a shadow
  -- then wraps its last letter, or is cut short, in the width it measured
  -- before. The same text set again need not be news to the client, so it is
  -- set to nothing first; the measure in between makes the empty text one the
  -- client has laid out, so its own text is a change from it whether the
  -- client lays text out when it is set or when it is next drawn. A secret
  -- text (12.0) cannot be read back as a string and is left as it is. What
  -- is what is read off its methods, which costs no call into the client: a
  -- frame has children, a font string a text and a width of its own, a
  -- texture neither. -> how many texts.
  --
  -- `retake`: the copies' halo was dressed anew in place (section 3b), and
  -- under a look that derives its inks each string and edit box wearing its
  -- object as it is takes it again first; one with a font of its own keeps
  -- it, and a text whose halo Postbox keeps has its shadow colour set again.
  local function Retaken(w)
    local object = w:GetFontObject()
    if not object then return end
    local p1, s1, f1 = w:GetFont()
    local p2, s2, f2 = object:GetFont()
    if p1 ~= p2 or s1 ~= s2 or f1 ~= f2 then return end
    Theme.Retake(w, object)
    if w.__pbHalo ~= nil then HaloColor(w, object) end
  end

  -- An edit box Postbox gave its font (Theme.SetBoxFont) and wearing it as
  -- it is takes that font again: by the font it was given, never by what
  -- its GetFontObject answers, its own instance.
  local function RetakenBox(w)
    local p1, s1, f1 = w:GetFont()
    local p2, s2, f2 = w.__pbFont:GetFont()
    if p1 ~= p2 or s1 ~= s2 or f1 ~= f2 then return end
    Theme.Retake(w)
  end

  local function Relay(root, retake)
    local secret = type(issecretvalue) == "function" and issecretvalue or nil
    local count = 0
    local n = Push(0, root)
    while n > 0 do
      local w = stack[n]
      stack[n] = nil
      n = n - 1
      if type(w) == "table" then
        if w.GetChildren then
          if retake and w.__pbFont then pcall(RetakenBox, w) end
          -- A plate whose caption is a glyph: its halo as the caption
          -- font's now is (Theme.PaintGlyphHalo).
          if w.__pbGlyph then pcall(Theme.PaintGlyphHalo, w) end
          n = Push(n, w:GetRegions())
          n = Push(n, w:GetChildren())
        elseif w.GetStringWidth and w.SetText then
          if retake and w.GetFontObject then pcall(Retaken, w) end
          local text = w:GetText()
          if not (secret and secret(text)) and text and text ~= "" then
            w:SetText("")
            w:GetStringWidth()
            w:SetText(text)
            count = count + 1
          end
        end
      end
    end
    return count
  end

  local roots, nRoots = {}, 0
  local function AddRoot(frame) nRoots = nRoots + 1; roots[nRoots] = frame end

  -- Every Postbox window, and the two floating cards that belong to no
  -- window, into `roots`. -> how many.
  local function CollectRoots()
    nRoots = 0
    if type(Theme.ForEachWindow) == "function" then Theme.ForEachWindow(AddRoot) end
    if Theme._hint then AddRoot(Theme._hint) end
    local picker = ns.MailMemory and ns.MailMemory._picker
    if picker then AddRoot(picker) end
    return nRoots
  end

  -- `walk` over the first `n` roots (with `arg`), its counts summed; the
  -- roots and the stack let go after, however a walk ended.
  local function WalkRoots(walk, n, arg)
    local sum = 0
    for i = 1, n do
      local ok, m = pcall(walk, roots[i], arg)
      if ok then sum = sum + m end
      roots[i] = nil
    end
    for i = #stack, 1, -1 do stack[i] = nil end
    return sum
  end

  -- Every text in Postbox's windows laid out again in the face it wears now
  -- (Relay): after the face the host-font copies wear moved in place
  -- (RefreshHostFonts, AdoptHostFace). The cards Theme.AdoptHostFace walks,
  -- and the arrange inspector, a card of its own; an open dropdown list is
  -- its toggle's child, so its window's walk reaches it. Hidden text too, so
  -- it is laid out when it shows. Only on a deliberate settings change or a
  -- host's claim, never on a mailbox visit: one pass over the strings that
  -- exist, nothing made. `retake`: each takes its object again first, where
  -- the copies' halo moved (Relay). -> how many texts.
  function Theme.RelayoutText(retake)
    CollectRoots()
    local AR = ns.Arrange
    if AR and AR._insp then AddRoot(AR._insp) end
    return WalkRoots(Relay, nRoots, (retake and Grounds.on) and true or false)
  end

  function Theme.AdoptHostFace()
    -- The copies made before the face (each object's own face, at
    -- Postbox's size) take it now, and every string wearing one with them.
    local refreshed = Theme.RefreshHostFonts()
    if next(HF.pending) == nil or HostFace() == nil then return refreshed end
    local moved = WalkRoots(Walk, CollectRoots())
    for object in pairs(HF.pending) do HF.pending[object] = nil end
    if moved == 0 then return refreshed end
    HF.gen = HF.gen + 1
    Theme.ForgetFits()
    Theme.RelayoutText()
    local AR = ns.Arrange
    if AR and type(AR.OnFontsChanged) == "function" then pcall(AR.OnFontsChanged) end
    return true
  end
end

-- The foundation layer derives its sized fonts (the select control's captions
-- and lists) from the object a string wears; it asks here first.
if SharedTheme then SharedTheme.HostFont = Theme.HostFont end

-- role -> a font object that exists on this client, or nil. The TOC declares two
-- interface versions and the number fonts in particular are not guaranteed.
-- In the host's face where one is published (Theme.HostFont).
function Theme.FontObject(role)
  local spec = TEXT_ROLES[role] or TEXT_ROLES.bodySmall
  local object = _G[spec.font]
  if not object then
    for i = 1, #FONT_FALLBACK do
      object = _G[FONT_FALLBACK[i]]
      if object then break end
    end
  end
  if object then
    if spec.gameFace then object = Theme.GameFaceFont(object) else object = Theme.HostFont(object) end
  end
  return object, spec
end

-- A button's own fonts -- the ones it puts on its label as it is enabled,
-- disabled and pointed at -- and its label, in their copies (the host's
-- face, Postbox's size). Every push button as it is made, and again where a
-- host skin re-fonts one; the second time finds them in place.
function Theme.HostFontButton(button)
  if not button then return end
  -- Its pointed-at font back to the one it was made from first
  -- (Theme.EvenButtonFonts), so that one takes the host's face too; evened
  -- again below.
  local lit = type(button.GetHighlightFontObject) == "function" and button:GetHighlightFontObject() or nil
  if lit and HF.evenFrom[lit] then button:SetHighlightFontObject(HF.evenFrom[lit]) end
  local pairs_ = HF.buttonPairs
  if not pairs_ then
    pairs_ = { "GetNormalFontObject", "SetNormalFontObject", "GetHighlightFontObject",
               "SetHighlightFontObject", "GetDisabledFontObject", "SetDisabledFontObject" }
    HF.buttonPairs = pairs_
  end
  for i = 1, #pairs_, 2 do
    local get, set = button[pairs_[i]], button[pairs_[i + 1]]
    if type(get) == "function" and type(set) == "function" then
      local object = get(button)
      local face = object and Theme.HostFont(object)
      if face and face ~= object then set(button, face) end
    end
  end
  local label = type(button.GetFontString) == "function" and button:GetFontString() or nil
  if label and type(label.GetFontObject) == "function" then
    local object = label:GetFontObject()
    local face = object and Theme.HostFont(object)
    if face and face ~= object then label:SetFontObject(face) end
  end
  Theme.EvenButtonFonts(button)
end

-- A push button's words keep their size under the pointer. The button puts
-- its highlight font on its label while the pointer is on it, and its
-- normal font back after: the template's are two game fonts (and their
-- copies in a host's face), so whatever made those two differ -- a size,
-- an outline, a shadow, a UI pack's re-font of one of them -- made every
-- button's words grow or change the moment it was pointed at, on top of
-- the hover the button already draws. So a button's highlight font is made
-- its normal font with the highlight's colour: a copy of the normal one,
-- the highlight's colour set on it, one per pair and kept (a handful in a
-- session), named so the house can set it and never copied again in a
-- host's face (HF.isCopy). Its colour on the pointer, the wash or edge the
-- look draws there, stay as they were; nothing else moves. Dressed again
-- with the copies (Theme.RefreshHostFonts); a button the host skin
-- re-fonts takes its highlight back first and is evened again
-- (Theme.HostFontButton). Every push button goes through here as it is
-- made (Lib/UI/Theme.lua, Theme.CreateButton), a select's toggle too.
HF.evenLit, HF.evenFrom, HF.evenBase, HF.evenList, HF.evenN = {}, {}, {}, {}, 0

local function DressEven(lit, normal, high, colourOnly)
  if not colourOnly and type(lit.CopyFontObject) == "function" then pcall(lit.CopyFontObject, lit, normal) end
  if type(high.GetTextColor) ~= "function" or type(lit.SetTextColor) ~= "function" then return end
  local r, g, b, a = high:GetTextColor()
  if type(r) ~= "number" then return end
  a = a or 1
  if colourOnly and type(lit.GetTextColor) == "function" then
    local cr, cg, cb, ca = lit:GetTextColor()
    local abs = math.abs
    if type(cr) == "number" and abs(cr - r) < 0.002 and abs(cg - g) < 0.002 and abs(cb - b) < 0.002
       and abs((ca or 1) - a) < 0.002 then
      return
    end
  end
  lit:SetTextColor(r, g, b, a)
end

function Theme.EvenButtonFonts(button)
  if not button then return end
  local getN, getH, setH = button.GetNormalFontObject, button.GetHighlightFontObject, button.SetHighlightFontObject
  if type(getN) ~= "function" or type(getH) ~= "function" or type(setH) ~= "function" then return end
  local normal, worn = NamedFont(getN(button)), NamedFont(getH(button))
  if not (normal and worn) or HF.evenFrom[normal] then return end
  local high = HF.evenFrom[worn] or worn
  if high == normal then return end
  local byNormal = HF.evenLit[normal]
  if not byNormal then
    byNormal = {}
    HF.evenLit[normal] = byNormal
  end
  local lit = byNormal[high]
  if not lit then
    if type(CreateFont) ~= "function" then return end
    HF.evenN = HF.evenN + 1
    lit = CreateFont("PostboxEvenFont" .. HF.evenN)
    if not lit then return end
    DressEven(lit, normal, high)
    byNormal[high] = lit
    HF.evenFrom[lit], HF.evenBase[lit], HF.isCopy[lit] = high, normal, true
    HF.evenList[#HF.evenList + 1] = lit
  end
  if worn ~= lit then setH(button, lit) end
end

-- Every evened font after the fonts it is made from (`colourOnly`: only
-- their colours moved, and only a colour that moved is set).
function Theme.RedressEvenFonts(colourOnly)
  local list = HF.evenList
  for i = 1, #list do
    local lit = list[i]
    DressEven(lit, HF.evenBase[lit], HF.evenFrom[lit], colourOnly)
  end
end

-- The foundation layer makes the push buttons (Theme.CreateButton) and
-- evens each one as it is made, its state fonts and label in their copies
-- first (Theme.HostFontButton), in every look: a host skin that re-fonts the
-- button later does it again, which finds them in place.
if SharedTheme then SharedTheme.EvenButtonFonts = Theme.HostFontButton end

-- Font strings currently wearing an accent token -> that token.
--
-- A TEXTURE painted from an accent token is repainted by whatever owns it: a
-- plate repaints from its own state, and the EllesmereUI skin sweeps the window
-- for plates when the user's accent changes. A FONT STRING had nothing doing
-- that job -- SetTextColor writes a colour and forgets which token produced it
-- -- so every accent-toned heading, field caption and tile label kept the old
-- accent until something happened to re-apply its role. This table is the
-- missing half, and Theme.RepaintAccentText is what reads it.
--
-- Weak-keyed, so listing a font string here never keeps a discarded frame's
-- text alive. The entry is rewritten on EVERY SetColor, including to nil when
-- the new token is not an accent one, so a font string can never be repainted
-- to an accent it no longer wears.
local accentTexts = setmetatable({}, { __mode = "k" })

-- Font strings painted a step brighter than their token (Theme.SetColorLift)
-- -> how far toward textPrimary. Weak-keyed; any other paint of the string
-- clears its entry, so the lift lasts exactly as long as that paint does.
local lifted = setmetatable({}, { __mode = "k" })

-- Tints an existing region: text colour on a font string, vertex colour on a
-- texture that already has art. Alpha is carried.
--
-- Textures answer to both SetVertexColor and SetColorTexture and they are not
-- interchangeable -- tinting a texture with no art shows nothing at all -- so a
-- solid fill has its own entry point below rather than being guessed at here.
-- What was painted from what, for a style whose palette can change under a
-- window already drawn (the Postbox style's colours and Light mode). Off --
-- nil -- until such a style asks (Theme.TrackPaint), so every other look pays
-- one comparison per paint and keeps nothing. Weak-keyed throughout; a
-- region's entry is rewritten by each paint, so it always names the last.
local track

function Theme.TrackPaint()
  if track then return end
  local weak = { __mode = "k" }
  track = {
    tint = setmetatable({}, weak),       -- region -> token (SetColor)
    fill = setmetatable({}, weak),       -- texture -> token (FillColor)
    fillA = setmetatable({}, weak),      -- texture -> the alpha it was given, or nil
    chrome = setmetatable({}, weak),     -- texture -> alpha (FillChrome)
    vchrome = setmetatable({}, weak),    -- texture -> alpha (TintChrome)
    grey = setmetatable({}, weak),       -- region -> level (SetGrey)
    surface = setmetatable({}, weak),    -- themed panel -> its variant (PaintSurface)
  }
end

-- `ground`, optional: the ground a text stands on (section 2c), remembered
-- for its repaints; without one, the ground it was last told, else its
-- token's own.
function Theme.SetColor(region, token, ground)
  if not region then return end
  if lifted[region] then lifted[region] = nil end

  local isText = type(region.SetTextColor) == "function"
  if isText and Grounds.on then
    if ground then regionGround[region] = ground else ground = regionGround[region] end
    local ink = InkOf(token, ground)
    if ink then
      accentTexts[region] = ACCENT_TOKENS[token] and token or nil
      if track then track.tint[region] = token; track.grey[region] = nil end
      region:SetTextColor(ink[1], ink[2], ink[3], ink[4])
      return
    end
  end
  local r, g, b, a = ResolveAccentToken(token, isText)
  if isText then accentTexts[region] = r and token or nil end
  if track then track.tint[region] = token; track.grey[region] = nil end
  if not r then
    local color = C[token]
    if not color then return end
    r, g, b, a = color[1], color[2], color[3], color[4] or 1
  end

  if isText then
    region:SetTextColor(r, g, b, a)
  elseif type(region.SetVertexColor) == "function" then
    region:SetVertexColor(r, g, b, a)
  end
end

-- A font string a step brighter than `token`: its ink on `ground` (as
-- Theme.SetColor paints it, the ground remembered the same way) moved
-- `lift` of the way to textPrimary's ink on that ground. The two inks are
-- the look's own, so a neutral look stays neutral and no tint comes in;
-- the palette's repaint (Theme.RepaintTracked) and a later Theme.OnWindow
-- or Theme.SetGround keep the step. Theme.SetColor, SetTextRGB or SetGrey
-- on the string ends it. Nothing is made per paint.
-- The foot line's resting ink (the Mail tab's notes under the list,
-- CollectTab's AltNote and HistoryNote, BagView's BV.NoTakeEnd): on the
-- dark palette textSecondary's 0.82 lifted to 0.90 (f87 E05), the same
-- step between the light palette's two greys.
Theme.FOOT_LIFT = (0.90 - 0.82) / (1.00 - 0.82)

local function LiftedInk(token, lift, ground)
  local r, g, b, a = Theme.Ink(token, ground)
  local pr, pg, pb = Theme.Ink("textPrimary", ground)
  return r + (pr - r) * lift, g + (pg - g) * lift, b + (pb - b) * lift, a
end

function Theme.SetColorLift(region, token, lift, ground)
  if not region or type(region.SetTextColor) ~= "function" then return end
  if ground then regionGround[region] = ground else ground = regionGround[region] end
  lifted[region] = lift
  accentTexts[region] = nil
  if track then track.tint[region] = token; track.grey[region] = nil end
  region:SetTextColor(LiftedInk(token, lift, ground))
end

-- Tints a font string in a colour that is no palette token: a class colour.
-- It comes off the accent registry, so an accent retune never paints over
-- it; Theme.SetColor with a token puts the string back on.
function Theme.SetTextRGB(region, r, g, b, a)
  if not region or type(region.SetTextColor) ~= "function" then return end
  lifted[region] = nil
  accentTexts[region] = nil
  if track then track.tint[region] = nil; track.grey[region] = nil end
  region:SetTextColor(r, g, b, a or 1)
end

-- A grey at level `v` (as set for a dark ground) on a font string or a
-- texture's vertex colour: exactly (v, v, v) on a dark palette, the grey of
-- the same rank on a light one (Theme.Grey), and repainted with the palette.
function Theme.SetGrey(region, v)
  if not region then return end
  lifted[region] = nil
  if track then track.grey[region] = v; track.tint[region] = nil; accentTexts[region] = nil end
  local g = lightPalette and Theme.Grey(v) or v
  if type(region.SetTextColor) == "function" then
    region:SetTextColor(g, g, g, 1)
  elseif type(region.SetVertexColor) == "function" then
    region:SetVertexColor(g, g, g, 1)
  end
end

-- Chrome at a fraction of an alpha -- a hairline, a hover wash, a scroll
-- track: the palette's chrome ink (white on a dark ground, black on a light
-- one) at `a` times the ink's strength. FillChrome paints a solid texture,
-- TintChrome the vertex colour of one with art. On a dark palette exactly
-- SetColorTexture(1, 1, 1, a) and SetVertexColor(1, 1, 1, a).
-- The ink's strength applied to an alpha: the alpha itself at strength 1.
local function InkAlpha(a, k)
  if k == 1 then return a end
  return min(1, a * k)
end

function Theme.FillChrome(texture, a)
  if not texture then return end
  if track then track.chrome[texture] = a end
  local ink = C.chromeInk
  texture:SetColorTexture(ink[1], ink[2], ink[3], InkAlpha(a, ink[4] or 1))
end

function Theme.TintChrome(texture, a)
  if not texture then return end
  if track then track.vchrome[texture] = a end
  local ink = C.chromeInk
  texture:SetVertexColor(ink[1], ink[2], ink[3], InkAlpha(a, ink[4] or 1))
end

-- Re-tints every accent-toned font string from the LIVE accent.
--
-- Nothing to do on the default theme, where the accent is a constant; this
-- exists for the moment an EllesmereUI user retunes their accent, which
-- Skin.OnHostLooksChanged turns into one call. Bounded by the number of
-- accent-toned font strings on screen -- headings, field captions, tile
-- captions -- which is a couple of dozen, not by the number of font strings.
--
-- Iterating without mutating: SetTextColor is called directly rather than
-- through Theme.SetColor, so the registry cannot be rewritten mid-traversal.
--
-- Where paint is tracked (Theme.TrackPaint) every text listed here is a
-- tracked one too, and Theme.RepaintTracked paints it.
function Theme.RepaintAccentText()
  local inks = Grounds.on
  for region, token in pairs(accentTexts) do
    local ink = inks and InkOf(token, regionGround[region])
    if ink then
      region:SetTextColor(ink[1], ink[2], ink[3], ink[4])
    else
      local r, g, b, a = ResolveAccentToken(token, true)
      if r and type(region.SetTextColor) == "function" then
        region:SetTextColor(r, g, b, a)
      end
    end
  end
end

-- Whether the windows wear the game's own look: no style dresses them (a
-- host UI's skin standing down, or a session before any claim), or the
-- Blizzard style does (Core/Skin_Blizzard.lua), which is the game's art
-- laid on purpose. Every place that once read "no skin" as "the game's
-- look" asks this, so the Blizzard style's skin keeps their game answers
-- (the gear on the cog and its seat, the options' gold row names, the
-- preview's frame edge) while the Postbox style and the host skins keep
-- theirs.
function Theme.NativeLook()
  local skin = ns.Skin
  return (skin == nil or skin.IsBlizzardStyle == true) and true or false
end

-- An options cog (MailboxUI's BuildOptionsButton), painted from its state.
-- Chrome at rest, the accent only while the options window is open: that
-- is a state, and the accent marks states. Open wins over the pointer.
-- Where a style dresses the windows: the house cog (`button.glyph`, the
-- white Theme.GLYPHS "cog"), in the arrange mark's two greys beside it
-- (Core/Arrange.lua), the quiet one at rest and the bright one under the
-- pointer (`button.hover`), painted from their tokens so a palette change
-- paints it again; the game's additive glow is left out, the brighter grey
-- being the hover. Open, the cog in the accent's icon tone (as
-- Theme.TintAccentGlyph's glyphs, held on the title strip), out of the
-- palette's keeping so a palette repaint never greys it. Where no style
-- dresses the windows (the Blizzard look, or a host UI's skin standing
-- down): the game's own gear (`button.icon`), grey at rest, the game's glow
-- under the pointer, and the game's own gold, untinted, while the options
-- are open. A build without the cog's art keeps the game's gear, greyed
-- and tinted as the cog would be.
function Theme.PaintCog(button)
  local gear = button and button.icon
  if not gear then return end
  Theme.PaintNewsDot(button.newsDot, true)
  local native = Theme.NativeLook()
  local panel = ns.OptionsPanel and ns.OptionsPanel._frame
  local open = panel and panel:IsShown() and true or false
  local glow = button.GetHighlightTexture and button:GetHighlightTexture()
  if glow then glow:SetAlpha(native and 1 or 0) end
  local cog = button.glyph
  if native then
    if cog then cog:Hide() end
    gear:Show()
    if gear.SetDesaturated then gear:SetDesaturated(not open) end
    gear:SetVertexColor(1, 1, 1, 1)
    return
  end
  local icon = gear
  if cog then
    gear:Hide()
    cog:Show()
    icon = cog
  elseif gear.SetDesaturated then
    gear:SetDesaturated(true)
  end
  if open then
    if track then track.tint[icon] = nil; track.grey[icon] = nil end
    local r, g, b = Theme.GetAccentTone("icon")
    icon:SetVertexColor(r, g, b, 1)
    return
  end
  Theme.SetColor(icon, button.hover and "textPrimary" or "textDisabled")
end

-- The dot on a cog (`button.newsDot`) and at the top right of the options'
-- footer's What's new? (Core/OptionsPanel.lua): shown while this release's What's
-- new is unread (Core/WhatsNew.lua, section 5), a cog's (`cog` true) only
-- until the options are first opened, in the accent's mark tone
-- as the Mail tab's dot is, in every look; hidden once it is read. Out of
-- the palette's keeping (Theme.SetTextRGB), so a repaint never greys it:
-- the cogs' repaints (Theme.RepaintCog) and the footer's fit paint it
-- again. Still: no animation, no timer.
function Theme.PaintNewsDot(dot, cog)
  if not dot then return end
  local news = ns.WhatsNew
  local unread = news and (cog and news.CogUnread or news.Unread)
  if not (unread and unread()) then
    if dot:IsShown() then dot:Hide() end
    return
  end
  local r, g, b = Theme.GetAccentTone("mark")
  Theme.SetTextRGB(dot, r, g, b, 1)
  dot:Show()
end

-- Both options cogs, the Postbox window's and Mail Memory's, painted again:
-- after the palette, the accent or the strip they stand on moved, as every
-- caller has it, and as the options window opens and closes
-- (Core/OptionsPanel.lua's Build hooks its OnShow and OnHide once). The
-- glyphs kept in the accent's icon tone (Theme.TintAccentGlyph) follow too.
-- A cog the pointer rests on, whose tooltip is still up, has its tooltip
-- built again (MailboxUI's UI.CogTip): the window opens and closes under
-- it by its own click, the other cog, Escape, its close button, a slash
-- command or the arrange mode stepping it aside, and the click's hint
-- follows every one. OnShow and OnHide run with the window already shown
-- or hidden, so IsShown answers for the state it is in now.
function Theme.RepaintCog()
  local frame = ns.MailboxUI and ns.MailboxUI._frame
  if frame and frame.OptionsButton then Theme.RepaintOneCog(frame.OptionsButton) end
  frame = ns.MailMemory and ns.MailMemory._frame
  if frame and frame.OptionsButton then Theme.RepaintOneCog(frame.OptionsButton) end
  if Theme.RepaintAccentGlyphs then Theme.RepaintAccentGlyphs() end
end

function Theme.RepaintOneCog(button)
  Theme.PaintCog(button)
  if not (button.hover and GameTooltip and GameTooltip:IsOwned(button)) then return end
  local UI = ns.MailboxUI
  if UI and type(UI.CogTip) == "function" then UI.CogTip(button) end
end

-- The accent-tinted icons outside the plates and the text: the minimap mail
-- icon (outside every window, so repainted whether or not the mailbox has been
-- opened), the options cog, the Mail tab's view toggle and Mail Memory's
-- and Manage Recipients' rings (their RepaintLook), the Send tab's
-- Manage Recipients key's divider; and the arrange
-- mode's own parts while it is open (Arrange.RepaintLook).
function Theme.RepaintAccentIcons()
  if ns.MinimapButton and type(ns.MinimapButton.RefreshLook) == "function" then
    pcall(ns.MinimapButton.RefreshLook)
  end
  local AR = ns.Arrange
  if AR and type(AR.RepaintLook) == "function" then pcall(AR.RepaintLook) end
  -- Both cogs, Mail Memory's whether or not the mailbox has been opened.
  Theme.RepaintCog()
  -- Mail Memory's and Manage Recipients' rings and their find plates'
  -- dividers, as the Mail tab's below, whether or not a mailbox is open.
  local MM, RM = ns.MailMemory, ns.RecipientManager
  if MM and type(MM.RepaintLook) == "function" then pcall(MM.RepaintLook) end
  if RM and type(RM.RepaintLook) == "function" then pcall(RM.RepaintLook) end
  if ns.OptionsPanel and type(ns.OptionsPanel.RepaintLook) == "function" then pcall(ns.OptionsPanel.RepaintLook) end
  local frame = ns.MailboxUI and ns.MailboxUI._frame
  if not frame then return end
  local collect = frame.Tabs and frame.Tabs.collect
  if collect and ns.CollectTab and type(ns.CollectTab.RepaintViewToggle) == "function" then
    ns.CollectTab.RepaintViewToggle(collect)
  end
  -- The Send tab's Manage Recipients key: its divider on the To field.
  local send = frame.Tabs and frame.Tabs.send
  if send and send.ManageRecipients then Theme.PaintJoin(send.ManageRecipients) end
  -- And the Sent clock's, on Send mail.
  if send and send.SentClock then Theme.PaintJoin(send.SentClock) end
  -- And the recipient bar's ring, under its joined buttons.
  local bar = send and send.ContactBar
  if bar and bar.Ring and ns.MailMemory then ns.MailMemory.PaintRing(bar.Ring, send.FavoriteButton) end
end

-- Window tabs, view segments and category tiles sample the accent at paint
-- time (PaintPlate), so after an accent change they keep the old one until the
-- next hover or selection change. This sweeps a window for both kinds of
-- plate:
--
--   * one a host skin has taken over -- its art is retired and the skin's
--     selection override owns the look, so re-issuing the selection is how it
--     repaints (ELLESMEREUI_SKINNING.md section 6);
--   * one Postbox still paints -- repainted from its own state.
--
-- Guarded per node: one uncooperative widget must not truncate the sweep.
--
-- The walk keeps one stack for every sweep, filled in place (the same order
-- as walking each node's children in turn), so a sweep -- once per frame
-- while the accent picker is dragged -- makes no garbage. Under the Postbox
-- style, where Postbox alone paints the plates, a window already swept in
-- this accent and this palette is not swept again: its plates paint nothing
-- new. Under a host UI every sweep runs, since the host's own looks (which
-- no generation here sees) are what its selection override paints from.

-- The skin generation: moves when a window's skin walk could find something
-- new -- a control newly tagged for the skins, a palette change, or anything
-- a skin reports through Theme.SkinChanged (a host UI's looks, a new look of
-- Postbox's own). A window walked at the current generation needs no walk
-- on its next open (the skins' RefreshWindow).
function Theme.SkinChanged() skinGen = skinGen + 1 end
function Theme.SkinGeneration() return skinGen + paletteGen end

do
  local stack, depths = {}, {}
  local busy = false
  -- frame -> the accent and palette its plates were last swept in.
  local swept = setmetatable({}, { __mode = "k" })

  local function Push(st, dp, n, d, ...)
    for i = select("#", ...), 1, -1 do
      n = n + 1
      st[n], dp[n] = (select(i, ...)), d
    end
    return n
  end

  local function Sweep(frame, depth, st, dp)
    local n = Push(st, dp, 0, depth + 1, frame:GetChildren())
    while n > 0 do
      local c, d = st[n], dp[n]
      st[n], dp[n] = nil, nil
      n = n - 1
      if c then
        local override = c.__setSelectedOverride
        if override then
          pcall(override, c, c.isSelected and true or false)
        elseif c.__pbPlateArt then
          pcall(Theme.RepaintPlate, c)
        end
        if d <= 8 and type(c.GetChildren) == "function" then n = Push(st, dp, n, d + 1, c:GetChildren()) end
      end
    end
  end

  function Theme.RepaintPlates(frame, depth)
    depth = depth or 0
    if not frame or depth > 8 or type(frame.GetChildren) ~= "function" then return end
    if depth == 0 and ns.Skin ~= nil and ns.Skin == ns.PostboxSkin then
      local r, g, b = Theme.GetAccent()
      local last = swept[frame]
      -- The grounds' generation holds the palette's: a plate's caption takes
      -- its ink from its plate's ground.
      local now = Theme.GroundGeneration()
      if last and last.r == r and last.g == g and last.b == b and last.gen == now then return end
      if not last then
        last = {}
        swept[frame] = last
      end
      last.r, last.g, last.b, last.gen = r, g, b, now
    end
    if busy then
      -- A sweep started from inside a sweep (an override that repaints):
      -- its own stack, so the outer one is left as it was.
      Sweep(frame, depth, {}, {})
      return
    end
    -- Every caller runs the sweep under pcall and moves on, so a failure
    -- here ends it the same way; the stack is emptied either way.
    busy = true
    pcall(Sweep, frame, depth, stack, depths)
    for i = #stack, 1, -1 do stack[i], depths[i] = nil, nil end
    busy = false
  end
end

-- Paints a texture as a flat colour block. `alpha`, when given, replaces the
-- token's own.
function Theme.FillColor(texture, token, alpha)
  if not texture or type(texture.SetColorTexture) ~= "function" then return end
  if track then track.fill[texture] = token; track.fillA[texture] = alpha; track.chrome[texture] = nil end

  local r, g, b, a = ResolveAccentToken(token, false)
  if not r then
    local color = C[token]
    if not color then return end
    r, g, b, a = color[1], color[2], color[3], color[4] or 1
  end

  texture:SetColorTexture(r, g, b, alpha or a)
end

-- Everything painted from a token, a grey level or the chrome ink since
-- TrackPaint, painted again from the palette as it is now: the half of a
-- palette change the windows cannot do for themselves. Iterates without
-- writing (each region is painted directly), so the tables are safe to walk.
-- `onlyMoved`: right after Theme.InksMoved, a text whose ink did not move is
-- left as it is painted (Grounds.Moved); everything else is painted again
-- all the same.
function Theme.RepaintTracked(onlyMoved)
  if not track then return end
  local inks = Grounds.on
  local skip = onlyMoved and inks
  for region, token in pairs(track.tint) do
    local isText = type(region.SetTextColor) == "function"
    local lift = isText and lifted[region]
    if not (skip and isText and not lift and not Grounds.Moved(token, regionGround[region])) then
      local ink = isText and inks and not lift and InkOf(token, regionGround[region])
      local r, g, b, a
      if lift then
        r, g, b, a = LiftedInk(token, lift, regionGround[region])
      elseif ink then
        r, g, b, a = ink[1], ink[2], ink[3], ink[4]
      else
        r, g, b, a = ResolveAccentToken(token, isText)
      end
      if not r then
        local color = C[token]
        if color then r, g, b, a = color[1], color[2], color[3], color[4] or 1 end
      end
      if r then
        if isText then region:SetTextColor(r, g, b, a)
        elseif type(region.SetVertexColor) == "function" then region:SetVertexColor(r, g, b, a) end
      end
    end
  end
  for texture, token in pairs(track.fill) do
    local r, g, b, a = ResolveAccentToken(token, false)
    if not r then
      local color = C[token]
      if color then r, g, b, a = color[1], color[2], color[3], color[4] or 1 end
    end
    if r then texture:SetColorTexture(r, g, b, track.fillA[texture] or a) end
  end
  local ink = C.chromeInk
  local k = ink[4] or 1
  for texture, a in pairs(track.chrome) do texture:SetColorTexture(ink[1], ink[2], ink[3], InkAlpha(a, k)) end
  for texture, a in pairs(track.vchrome) do texture:SetVertexColor(ink[1], ink[2], ink[3], InkAlpha(a, k)) end
  -- A themed panel no skin painted over (one built after the skin's pass,
  -- as the options' tiles are) takes the palette's surface again; the
  -- backdrop itself is kept (the foundation applies it once).
  for frame, variant in pairs(track.surface) do
    if not frame.__postboxSkinned then Theme._PaintSurface(frame, variant, frame.__postboxPanel) end
  end
  for region, v in pairs(track.grey) do
    local g = lightPalette and Theme.Grey(v) or v
    if type(region.SetTextColor) == "function" then region:SetTextColor(g, g, g, 1)
    elseif type(region.SetVertexColor) == "function" then region:SetVertexColor(g, g, g, 1) end
  end
  Theme.RepaintTextPlates()
end

-- Applies a role's font object and colour to an existing font string.
function Theme.ApplyTextRole(fontString, role)
  if not fontString then return end
  local object, spec = Theme.FontObject(role)
  if object and type(fontString.SetFontObject) == "function" then
    fontString:SetFontObject(object)
  end
  -- Colour goes on the font string, never on the shared font object, so it can
  -- never bleed onto every other user of that object.
  if spec then Theme.SetColor(fontString, spec.color) end
end

-- The preferred way to make text: one call, correct font object and colour.
function Theme.CreateText(parent, role, layer)
  if not parent or type(parent.CreateFontString) ~= "function" then return nil end
  local spec = TEXT_ROLES[role] or TEXT_ROLES.bodySmall
  local fontString = parent:CreateFontString(nil, layer or "OVERLAY", spec.font)
  if not fontString then return nil end
  Theme.ApplyTextRole(fontString, role)
  return fontString
end

-------------------------------------------------------------
-- 3a. Text that stands on a ground of its own naming
--
-- Most text stands on a control or a list and takes its ink from there
-- (section 2c's "content", a plate's own caption). Text that stands
-- anywhere else says where:
--
--   Theme.SetGround(text, ground)  a named ground ("enamel", "tooltip" ...):
--     its ink, and on a light ground in a dark palette the face without the
--     host's outline (the halo follows the ground).
--   Theme.OnWindow(text, ground, hug)  the bare window ("window"), an
--     always-solid window's ("solid") or the title strip ("strip"). The
--     window is the player's to make nearly clear, and a bright world shows
--     through it, so this text gets a plate of its own under it: the
--     palette's surface at the least opacity that makes every window ink
--     read (section 2c), and no plate at all wherever the window carries its
--     text by itself -- the normal case, which keeps its look. `hug`
--     ("LEFT" | "RIGHT" | "CENTER") lays the plate round the words rather
--     than round the string's box, on the side it is justified to, measured
--     when its text is set and only while the plate shows.
--
-- Both are inert in a look that does not derive its inks (Theme.UseGrounds):
-- the ground is remembered, nothing is painted.
-------------------------------------------------------------
do
  local PAD_X, PAD_Y = 4, 2
  local FOLLOWED = { "SetText", "SetFormattedText", "Show", "Hide", "SetShown" }

  -- The face for `object` on `ground`: the light copy on a light ground in a
  -- dark palette, the usual copy otherwise.
  function Theme.FontFor(object, ground)
    if not object then return object end
    if Grounds.on and ground and Grounds.IsLight(ground) and not lightPalette then
      return Theme.HostFont(object, "light")
    end
    return Theme.HostFont(object)
  end

  function Theme.SetGround(region, ground)
    if not region then return end
    regionGround[region] = ground
    if not Grounds.on then return end
    if type(region.GetFontObject) == "function" and type(region.SetFontObject) == "function" then
      local object = region:GetFontObject()
      local want = object and Theme.FontFor(object, ground)
      if want and want ~= object then region:SetFontObject(want) end
    end
    local token = track and track.tint[region]
    if token and lifted[region] then
      Theme.SetColorLift(region, token, lifted[region], ground)
    elseif token then
      Theme.SetColor(region, token, ground)
    end
  end

  -- The plate round the words, on the side the text is justified to.
  local function Hug(fs, plate)
    if not plate.__pbHug then return end
    local w = fs:GetStringWidth() or 0
    local box = fs:GetWidth() or 0
    if box > 0 and w > box then w = box end
    plate:SetWidth(w + 2 * PAD_X)
  end

  local function Lay(fs, plate)
    plate:ClearAllPoints()
    local side = plate.__pbHug
    if side == "RIGHT" then
      plate:SetPoint("TOPRIGHT", fs, "TOPRIGHT", PAD_X, PAD_Y)
      plate:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", PAD_X, -PAD_Y)
    elseif side == "LEFT" then
      plate:SetPoint("TOPLEFT", fs, "TOPLEFT", -PAD_X, PAD_Y)
      plate:SetPoint("BOTTOMLEFT", fs, "BOTTOMLEFT", -PAD_X, -PAD_Y)
    elseif side == "CENTER" then
      plate:SetPoint("TOP", fs, "TOP", 0, PAD_Y)
      plate:SetPoint("BOTTOM", fs, "BOTTOM", 0, -PAD_Y)
    else
      plate:SetPoint("TOPLEFT", fs, "TOPLEFT", -PAD_X, PAD_Y)
      plate:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", PAD_X, -PAD_Y)
    end
  end

  -- Shown only under words that show: the plate is the text's parent's, so
  -- it does not hide with the text by itself.
  local function PaintTextPlate(fs, plate)
    local p = Grounds.PlateAlpha(regionGround[fs])
    local text = (p > 0.004) and fs:IsShown() and fs:GetText() or nil
    if not text or text == "" then
      if plate:IsShown() then plate:Hide() end
      return
    end
    local s = C.surface
    plate:SetColorTexture(s[1], s[2], s[3], p)
    -- Region alpha and colour alpha multiply: a skin's pass that faded the
    -- window's own textures (the Postbox style's, at its claim) would
    -- otherwise outlive the repaint.
    plate:SetAlpha(1)
    plate:Show()
    Hug(fs, plate)
  end

  -- The text was set, shown or hidden: its plate follows. One function for
  -- every plated text, hooked on its own methods; a lookup and a comparison
  -- while the window carries its text (the plate's alpha is 0).
  local function Follow(fs)
    local plate = textPlates[fs]
    if plate and Grounds.on then PaintTextPlate(fs, plate) end
  end

  -- Texts told while no look derives its inks: font string -> its hug (or
  -- false). Only the Postbox style's grounds ever lay a plate, and a look is
  -- claimed once, at login (a style change is a reload), so under every
  -- other look this is all a text costs: no plate made and none of its
  -- methods hooked. Should the grounds come on later all the same, the
  -- texts waiting here get theirs then (Theme.UseGrounds).
  local waiting = setmetatable({}, { __mode = "k" })

  function Theme.OnWindow(fs, ground, hug)
    if not fs or type(fs.GetParent) ~= "function" then return nil end
    ground = ground or "window"
    regionGround[fs] = ground
    if not Grounds.on then
      waiting[fs] = hug or false
      return nil
    end
    local plate = textPlates[fs]
    if not plate then
      local parent = fs:GetParent()
      if not parent or type(parent.CreateTexture) ~= "function" then return nil end
      -- Under its text, over the window's own fill and strip.
      plate = parent:CreateTexture(nil, "BACKGROUND", nil, 7)
      plate:Hide()
      plate.__pbTextPlate = true
      plate.__pbHug = hug
      textPlates[fs] = plate
      Lay(fs, plate)
      if type(hooksecurefunc) == "function" then
        for _, method in ipairs(FOLLOWED) do
          if type(fs[method]) == "function" then hooksecurefunc(fs, method, Follow) end
        end
      end
    end
    local token = track and track.tint[fs]
    if token and lifted[fs] then
      Theme.SetColorLift(fs, token, lifted[fs], ground)
    elseif token then
      Theme.SetColor(fs, token, ground)
    end
    PaintTextPlate(fs, plate)
    return plate
  end

  -- The grounds came on: the texts told before get their plates.
  function Theme._PlateWaiting()
    for fs, hug in pairs(waiting) do
      waiting[fs] = nil
      Theme.OnWindow(fs, regionGround[fs], hug or nil)
    end
  end

  -- Every text's plate, or `only` that text's: a text whose face was set
  -- on the string itself (a window title) after it was laid out.
  function Theme.RepaintTextPlates(only)
    if not Grounds.on then return end
    if only then
      local plate = textPlates[only]
      if plate then PaintTextPlate(only, plate) end
      return
    end
    for fs, plate in pairs(textPlates) do PaintTextPlate(fs, plate) end
  end
end

-------------------------------------------------------------
-- 4. Metrics
--
-- A spacing ladder, a set of control heights, and the scroll gutter.
--
-- SPACING. "One gap unit" was too few. A form built on a single gap is an even
-- stack of controls: nothing in the spacing says which caption belongs to which
-- field, or where one group of fields ends and the next begins, so the reader
-- has to work that out from the words. Grouping by proximity is free and it is
-- the cheapest structure a form can have -- but only if the gap INSIDE a group
-- is unmistakably smaller than the gap BETWEEN groups.
--
-- Hence a ladder, and three names for what a vertical gap MEANS. The ladder's
-- steps are far enough apart that no two can be mistaken for each other, which
-- is the whole point: a number not on the ladder is a bug, and a number one
-- step off is visible.
--
-- How a screen applies it, top to bottom through a form:
--
--   caption                 <- Theme.CreateText(parent, "label")
--     labelGap (2)             a caption and its field are ONE thing
--   field
--     fieldGap (8)             the next field in the same group
--   caption
--     labelGap (2)
--   field
--     sectionGap (14)          a different group: money, attachments, send
--   section heading
--
-- `inset` is what a panel gives up to its own edge, on both axes. `gap` is the
-- default step between two siblings that are merely adjacent, on either axis --
-- it is the same number as `fieldGap` and deliberately so; `fieldGap` exists to
-- say what a vertical one means, not to be a different value.
-------------------------------------------------------------

-- The ladder. Roughly x1.4 a step above `tight`, which is the closest two
-- spacings can sit and still be told apart at a glance.
local SPACE = {
  hair    = 2,   -- a caption and the field it names; a control's own hairline
  tight   = 4,   -- two lines of one block; padding inside a control
  snug    = 6,   -- two controls acting as one unit (the segments of a switch)
  base    = 8,   -- the default step between siblings, either axis
  panel   = 10,  -- what a panel gives up to its own edge
  group   = 14,  -- one group of fields to the next
  section = 20,  -- one region of a screen to the next
}

Theme.Space = SPACE

-- The classic scroll bar (UIPanelScrollFrameTemplate) anchors itself outside its
-- scroll frame's right edge, so a gutter narrower than the sum below puts the
-- bar on top of the container's border art. The previous build used four
-- different widths -- 22, 24, 24 and 26 -- for one bar; 22 was the one over the
-- art. Derived, not chosen:
--
-- Since 1.37 the lists pin the bar themselves (Core/CollectTab.lua's
-- PinScrollBar) to the container's right edge, so the gutter no longer has
-- to hold the template's outward offset: it is the bar's own width plus the
-- clearance to the edge, and the thumb sits right beside the rows instead of
-- a hand's width from them.
local SCROLLBAR_OFFSET    = 0   -- the bar is drawn here (section 9), not where the template puts it
local SCROLLBAR_WIDTH     = 6   -- the slim bar's width
local SCROLLBAR_CLEARANCE = 6   -- from the bar to the panel edge, and a little air before the rows

Theme.Metrics = {
  space = SPACE,

  -- Panel edges and stacking. `inset` was 8 while the compose screen used its
  -- own hardcoded 10, so the two tabs' content did not start at the same x and
  -- neither lined up with the tab bar above them. 10 is now the one answer.
  inset    = SPACE.panel,
  gap      = SPACE.base,
  tightGap = SPACE.tight,

  -- The vertical rhythm of a form, named by what each gap means. See above.
  labelGap   = SPACE.hair,
  fieldGap   = SPACE.base,
  sectionGap = SPACE.group,

  -- Control heights. One height for every control class was too blunt: a flat
  -- category tile, a segment of a switch and a push button with a caption do
  -- not want the same weight, and standardising them onto 22 took presence off
  -- all three. Four heights, each named for the class it serves, and each one
  -- step apart so the hierarchy is legible without being fussy.
  --
  -- controlHeight stays the name for "an inline control sitting beside a
  -- field", because that is what its consumers are; it is the same number as
  -- segmentHeight and that is not a coincidence.
  tileHeight    = 22,   -- a flat tile in a dense bar: the lightest control
  controlHeight = 24,   -- an inline control beside a field (was 22)
  segmentHeight = 24,   -- one segment of a segmented switch
  buttonHeight  = 26,   -- a push button carrying a caption
  tabHeight     = 28,   -- a window tab: the heaviest control on screen (was 26)

  rowHeight     = 44,
  listRowHeight = 18,

  iconSize = 14,
  slotSize = 36,

  -- Scrolling.
  scrollBarOffset    = SCROLLBAR_OFFSET,
  scrollBarWidth     = SCROLLBAR_WIDTH,
  scrollBarClearance = SCROLLBAR_CLEARANCE,
  scrollGutter       = SCROLLBAR_OFFSET + SCROLLBAR_WIDTH + SCROLLBAR_CLEARANCE,

  -- Measured sizing defaults (see section 5). buttonMinWidth was 56, which let
  -- a two-segment switch collapse to a pair of stubs next to a full-width field
  -- above it; 64 is the narrowest a captioned control looks deliberate at.
  buttonPadding    = 22,
  buttonPaddingMin = 10,
  buttonMinWidth   = 64,
  tileMinWidth     = 40,
}

local M = Theme.Metrics

-------------------------------------------------------------
-- 5. Measured sizing
--
-- German and Russian strings are materially longer than English. A fixed width
-- combined with word wrap switched off is what clipped them, and both halves of
-- that combination are banned together. Nothing whose caption comes from a
-- locale may carry a constant width.
--
-- Typical use, a row of buttons that must stay even and must fit:
--
--   local per = Theme.LayoutRow(buttons, panel:GetWidth() - 2 * M.inset,
--                               { minWidth = 80 })
--
-- Typical use, one control:
--
--   Theme.SizeToText(button, { minWidth = 80, maxWidth = 160 })
--
-- Typical use, a grid whose columns must meet the container edge exactly:
--
--   local cols = Theme.ColumnEdges(usableWidth, 3, M.gap)
--   button:SetPoint("LEFT", parent, "LEFT", cols[i].left, 0)
--   button:SetWidth(cols[i].width)
-------------------------------------------------------------

-- The rendered width of a widget's caption, or of a font string itself. Returns
-- 0 for anything with no text, which is never a reason to fail.
function Theme.TextWidth(widget)
  if not widget then return 0 end
  local fontString = widget
  if type(widget.GetFontString) == "function" then
    fontString = widget:GetFontString() or widget
  end
  if type(fontString.GetStringWidth) ~= "function" then return 0 end
  local width = fontString:GetStringWidth()
  return (type(width) == "number" and width > 0) and width or 0
end

-- One screen pixel in a frame's (or region's) own units, at the scale it
-- draws at: 768 units span the screen's height at scale 1, so a pixel is
-- 768 / the physical height, over the effective scale. The hairline a
-- frame of Postbox's own draws, so it is one pixel at any UI scale (at
-- EllesmereUI's pixel-perfect scale that is one unit). As the EllesmereUI
-- skin measures its border's pixel; 1 where nothing is known.
function Theme.OnePixel(frame)
  local scale = frame and type(frame.GetEffectiveScale) == "function" and frame:GetEffectiveScale()
  if type(scale) ~= "number" or scale <= 0 then return 1 end
  local height
  if type(GetPhysicalScreenSize) == "function" then
    local _, h = GetPhysicalScreenSize()
    height = h
  end
  if type(height) == "number" and height > 0 then return 768 / height / scale end
  return 1 / scale
end

local function Bounds(opts)
  opts = type(opts) == "table" and opts or nil
  local padding  = (opts and tonumber(opts.padding))  or M.buttonPadding
  local minWidth = (opts and tonumber(opts.minWidth)) or M.buttonMinWidth
  local maxWidth = opts and tonumber(opts.maxWidth) or nil
  return padding, minWidth, maxWidth, opts
end

local function Clamp(width, minWidth, maxWidth)
  width = max(width, minWidth)
  if maxWidth then width = min(width, maxWidth) end
  return floor(width + 0.5)
end

-- Sizes one control from its own rendered caption. Applies opts.height too when
-- one is given, so a row can be made even in one call.
function Theme.SizeToText(widget, opts)
  if not widget or type(widget.SetWidth) ~= "function" then return 0 end
  local padding, minWidth, maxWidth, options = Bounds(opts)
  local width = Clamp(Theme.TextWidth(widget) + padding, minWidth, maxWidth)
  widget:SetWidth(width)
  local height = options and tonumber(options.height)
  if height and type(widget.SetHeight) == "function" then widget:SetHeight(height) end
  return width
end

-- Sizes a row of related controls to their LONGEST member and gives them all
-- that width, so the row stays visually even. Returns the per-control width and
-- the row's total including gaps.
function Theme.SizeRow(widgets, opts)
  if type(widgets) ~= "table" or #widgets == 0 then return 0, 0 end
  local padding, minWidth, maxWidth, options = Bounds(opts)
  local gap = (options and tonumber(options.gap)) or M.gap

  local longest = 0
  for i = 1, #widgets do
    longest = max(longest, Theme.TextWidth(widgets[i]))
  end

  local per = Clamp(longest + padding, minWidth, maxWidth)
  local height = options and tonumber(options.height)
  for i = 1, #widgets do
    local widget = widgets[i]
    if widget and type(widget.SetWidth) == "function" then
      widget:SetWidth(per)
      if height and type(widget.SetHeight) == "function" then widget:SetHeight(height) end
    end
  end

  return per, per * #widgets + gap * (#widgets - 1)
end

-- Column edges derived from the usable width, so the last column lands exactly
-- on the container edge. Flooring one column width instead discards up to a
-- pixel per column and the right-hand margin visibly shifts as the window
-- resizes. `out` is reused when supplied, so a resize handler allocates nothing.
function Theme.ColumnEdges(available, count, gap, out)
  count = floor(tonumber(count) or 0)
  out = type(out) == "table" and out or {}
  for i = #out, count + 1, -1 do out[i] = nil end
  if count < 1 then return out end

  available = tonumber(available) or 0
  gap = tonumber(gap) or M.gap

  local span = available - gap * (count - 1)
  if span < count then span = count end

  for i = 1, count do
    local left  = floor(span * (i - 1) / count + 0.5) + gap * (i - 1)
    local right = floor(span * i / count + 0.5) + gap * (i - 1)
    local column = out[i]
    if type(column) ~= "table" then column = {}; out[i] = column end
    column.left, column.right, column.width = left, right, right - left
  end

  return out
end

-- The full fit rule, in the order the spec requires:
--   1. measure, and size the row to its longest member;
--   2. if the row does not fit, reduce padding to the declared minimum;
--   3. if it still does not fit, wrap the row onto more lines;
--   4. only if opts.truncate is set, and only then, narrow the controls and
--      report that their captions must be truncated with a tooltip.
-- Never clips.
--
-- Returns perWidth, lines, truncated.
function Theme.LayoutRow(widgets, available, opts)
  if type(widgets) ~= "table" or #widgets == 0 then return 0, 0, false end
  local count = #widgets
  local padding, minWidth, maxWidth, options = Bounds(opts)
  local gap        = (options and tonumber(options.gap)) or M.gap
  local minPadding = (options and tonumber(options.minPadding)) or M.buttonPaddingMin
  local maxLines   = (options and tonumber(options.maxLines)) or count
  available = tonumber(available) or 0

  local longest = 0
  for i = 1, count do
    longest = max(longest, Theme.TextWidth(widgets[i]))
  end

  local function fits(width, perLine)
    return width * perLine + gap * (perLine - 1) <= available
  end

  local per = Clamp(longest + padding, minWidth, maxWidth)
  local lines, perLine = 1, count
  local truncated = false

  if not fits(per, perLine) then
    per = Clamp(longest + minPadding, minWidth, maxWidth)
  end

  while not fits(per, perLine) and lines < maxLines do
    lines = lines + 1
    perLine = ceil(count / lines)
  end

  if not fits(per, perLine) then
    if options and options.truncate then
      local room = floor((available - gap * (perLine - 1)) / perLine)
      per = max(room, (options and tonumber(options.floorWidth)) or M.tileMinWidth)
      truncated = true
    end
    -- Without opts.truncate the row keeps its measured width and overflows its
    -- container. That is deliberate: an overflowing row is visible and gets
    -- fixed, a silently clipped caption is not.
  end

  local height = options and tonumber(options.height)
  for i = 1, count do
    local widget = widgets[i]
    if widget and type(widget.SetWidth) == "function" then
      widget:SetWidth(per)
      if height and type(widget.SetHeight) == "function" then widget:SetHeight(height) end
    end
  end

  return per, lines, truncated
end

-- Sets text on a font string constrained to `width`, and records the full text
-- on `owner.__pbOverflowText` when it did not fit (nil when it did). The owner's
-- own OnEnter then calls Theme.AddOverflowLine -- this helper deliberately does
-- not install scripts, because every widget that needs it already has its own
-- OnEnter and silently replacing it is how tooltips go missing.
--
-- Returns true when the caption was truncated.
--
-- A list refresh fits the same captions into the same columns over and over,
-- and measuring one is a text layout. So each font string remembers what the
-- last fit left on it (`__pbFit`, one small table, rewritten in place) and a
-- call that would change nothing answers from that instead. "Nothing" is read
-- off the string itself, never assumed: the text it shows, the width it
-- reports (so another SetWidth is noticed), its font file, size and flags (so
-- a host font, a skin's re-font or a font object's change is), and its
-- effective scale, which moves a rendered width by a hair. A caption that
-- measured nothing at all is never remembered: that is a font still loading,
-- not an answer.
--
-- The font is kept as one key per file, size and flags, handed out here, so
-- the memo holds a single reference for it; Theme.ForgetFits hands out new
-- keys, which is every memo forgotten at once, for the moments the host UI
-- says its looks changed.
local fontKeys = {}

local function FontKey(fontString)
  local path, size, flags = fontString:GetFont()
  if path == nil then path = false end
  if size == nil then size = false end
  if flags == nil then flags = false end
  local bySize = fontKeys[path]
  if not bySize then bySize = {}; fontKeys[path] = bySize end
  local byFlags = bySize[size]
  if not byFlags then byFlags = {}; bySize[size] = byFlags end
  local key = byFlags[flags]
  if not key then key = {}; byFlags[flags] = key end
  return key
end

function Theme.ForgetFits()
  fontKeys = {}
end

function Theme.FitText(fontString, width, text, owner)
  if not fontString or type(fontString.SetText) ~= "function" then return false end
  text = tostring(text or "")
  width = tonumber(width) or 0

  local memo = fontString.__pbFit
  if memo and memo[1] == text and memo[2] == width
      and fontString:GetText() == text
      and (width <= 0 or fontString:GetWidth() == memo[4])
      and fontString:GetEffectiveScale() == memo[6]
      and FontKey(fontString) == memo[5] then
    local truncated = memo[3]
    if owner then owner.__pbOverflowText = truncated and text or nil end
    return truncated
  end

  fontString:SetText(text)
  if type(fontString.SetWordWrap) == "function" then fontString:SetWordWrap(false) end

  if width > 0 and type(fontString.SetWidth) == "function" then
    fontString:SetWidth(width)
  end

  local measured = width > 0 and Theme.TextWidth(fontString) or 0
  local truncated = width > 0 and measured > width
  if owner then owner.__pbOverflowText = truncated and text or nil end

  if not memo and type(fontString.GetText) == "function" and type(fontString.GetFont) == "function"
      and type(fontString.GetWidth) == "function" and type(fontString.GetEffectiveScale) == "function" then
    -- text, width, truncated, reported width, font key, scale: six slots made
    -- once, so filling them never grows the table.
    memo = { false, 0, false, false, false, false }
    fontString.__pbFit = memo
  end
  if memo then
    if width > 0 and measured <= 0 and text ~= "" then
      memo[1] = false
    else
      memo[1], memo[2], memo[3] = text, width, truncated
      memo[4] = width > 0 and fontString:GetWidth() or false
      memo[5], memo[6] = FontKey(fontString), fontString:GetEffectiveScale()
    end
  end
  return truncated
end

-- Adds the recorded overflow text to the tooltip. No-op when nothing was cut.
function Theme.AddOverflowLine(owner, tooltip)
  local text = owner and owner.__pbOverflowText
  if not text then return false end
  tooltip = tooltip or GameTooltip
  if not tooltip or type(tooltip.AddLine) ~= "function" then return false end
  tooltip:AddLine(text, 1, 1, 1, true)
  return true
end

-------------------------------------------------------------
-- 5b. Tooltips
--
-- One format for every Postbox tooltip: a title; a description where a
-- control's name needs one; the facts, each a muted label and a bright
-- value, in a fixed order; one blank line; the gestures, muted and a size
-- smaller than the facts, one to a line (TipHint). A fact that is not true
-- is left out, and one the row already shows in full is not said again.
--
-- The tooltip is the game's GameTooltip, which stays dark under every look
-- (the Postbox style leaves it dark in Light mode; a host UI skins it dark),
-- so its colours are the dark palette's, fixed: a palette switch never
-- reaches a tooltip line. BASE holds them as written.
--
-- A hover makes no table. A label's muted prefix is made once and kept, as
-- are a hint text's pieces; the lines themselves are the only strings a
-- hover makes.
-------------------------------------------------------------

local TIP_MUTED = 0.7
Theme.TIP_MUTED = TIP_MUTED
local tipTone = { muted = "b3b3b3" }
for _, token in ipairs({ "positive", "negative", "warning", "info" }) do
  tipTone[token] = ToHex(BASE[token])
end
-- label -> "|cffb3b3b3label|r", one per label (a dozen at most).
local tipLabels = {}
-- Whether the tooltip being built has had its blank line before the hints.
local tipHinted = false

-- The hints' type and the lines that wear it.
--
-- A hint says how to use Postbox's gestures, not anything about the mail,
-- so it is a size under the tooltip's own text: the tooltip's face, flags
-- and shadow, five sixths of its size (the game's own 12 to 10), on a font
-- of Postbox's own made from GameTooltipText as it is now -- a host UI's
-- re-font included -- so every tooltip and every look gets the same hint
-- type and the same step down from its facts.
--
-- The game's tooltip keeps a font set on one of its lines for whatever is
-- shown on that line next, Postbox's or not, so each line given the hint
-- font is put back as it was: when the tooltip hides (a frame of Postbox's
-- own on the tooltip hears it: no hook on the tooltip itself), and at the
-- next TipBegin. The lines changed are from..to; `was` keeps each one's
-- font as found, `lines` each line's font string, both by line number and
-- as long as the longest tooltip that has had a hint.
--
-- The house form joins a tooltip's gestures with " · " in every locale
-- ("Right-click: ... · Shift-click: ..."); each is put on a line of its
-- own here, so every locale's strings stay as they are. The pieces of a
-- text are cut once and kept (`parts`); the cache is emptied when it holds
-- more texts than any session's hovers name (a name in "Log in on %s" makes
-- one text per character).
local tipHint = {
  SEP = " \194\183 ",
  RATIO = 5 / 6,
  MIN = 8,
  font = false,          -- the font object, made at the first hint
  path = false, size = false, flags = false,   -- what it was made from
  from = 0, to = 0,      -- the lines wearing it now (0: none)
  was = {}, lines = {},
  parts = {}, count = 0, LIMIT = 200,
  watch = false,
  -- A mail row's tooltip (Theme.TipRow): its widest line so far, measured
  -- on Postbox's own font string while `measure` is on, for the side it
  -- stands on (Theme.TipRowShow). INSET: the tooltip's own room either
  -- side of its words.
  measure = false, wide = 0, INSET = 24,
  -- A letter's words under a mail's facts (Theme.TipWords): each line at
  -- most this many times the tooltip's text size wide (240 at 12).
  WORDS_EM = 20,
}
Theme._tipHint = tipHint

-- The hint font, made again from GameTooltipText only when that has moved.
local function HintFont()
  local base = _G.GameTooltipText
  if not (base and type(base.GetFont) == "function" and type(CreateFont) == "function") then return nil end
  local font = tipHint.font
  if not font then
    font = CreateFont("PostboxTooltipHintFont")
    tipHint.font = font
  end
  local path, size, flags = base:GetFont()
  if path ~= tipHint.path or size ~= tipHint.size or flags ~= tipHint.flags then
    tipHint.path, tipHint.size, tipHint.flags = path, size, flags
    if path and size then
      font:SetFont(path, math.max(tipHint.MIN, math.floor(size * tipHint.RATIO + 0.5)), flags or "")
    end
    if type(base.GetShadowOffset) == "function" and type(font.SetShadowOffset) == "function" then
      font:SetShadowOffset(base:GetShadowOffset())
      font:SetShadowColor(base:GetShadowColor())
    end
  end
  return font
end

-- Lines set further from (or closer to) the line above them than the game
-- spaces its lines (Theme.TipNote's `gap`, Theme.TipRoom): up to MAX lines
-- a tooltip, each one and the line it stands under kept here in a slot
-- made once, and the room they added at the tooltip's foot, so all are put
-- back with the hint fonts. `n`: the slots in use.
--
-- Nothing here reads the game's tooltip back. The game stands each line's
-- top-left on the bottom-left of the line before it, SPACE units down, and
-- that is all a line is moved from and put back to. Its getters (GetPoint,
-- GetPadding, a line's size) can answer in secret values once anything the
-- shared tooltip has shown was secret, and a secret cannot be compared or
-- added to; Postbox's own plain numbers can always be written.
local tipGap = { n = 0, MAX = 4, pad = 0, SPACE = 2,
  secret = type(issecretvalue) == "function" and issecretvalue or nil }
for i = 1, tipGap.MAX do
  tipGap[i] = { fs = false, rel = false }
end
Theme._tipGap = tipGap

local function RestoreGap()
  for i = tipGap.n, 1, -1 do
    local slot = tipGap[i]
    local fs = slot.fs
    if fs then
      fs:SetPoint("TOPLEFT", slot.rel, "BOTTOMLEFT", 0, -tipGap.SPACE)
      slot.fs, slot.rel = false, false
    end
  end
  tipGap.n = 0
  -- The game clears the padding as the tooltip hides; a tooltip begun
  -- again while shown still carries the room these lines added. Only
  -- Postbox's padding is ever there then: a Postbox tooltip has no
  -- embedded item to pad for.
  if tipGap.pad > 0 then
    tipGap.pad = 0
    if type(GameTooltip.ClearPadding) == "function" then
      GameTooltip:ClearPadding()
    elseif type(GameTooltip.SetPadding) == "function" then
      GameTooltip:SetPadding(0, 0, 0, 0)
    end
  end
end

-- Puts every line the hint font was set on back to its own font.
local function RestoreHintLines()
  RestoreGap()
  local from, to = tipHint.from, tipHint.to
  if to == 0 then return end
  tipHint.from, tipHint.to = 0, 0
  local lines, was = tipHint.lines, tipHint.was
  for i = from, to do
    local fs, font = lines[i], was[i]
    if fs and font then fs:SetFontObject(font) end
    was[i] = false
  end
end
Theme.RestoreTipHints = RestoreHintLines

-- n -> the tooltip's nth left-hand font string, found once.
local function TipLineString(n)
  local fs = tipHint.lines[n]
  if fs == nil then
    fs = _G["GameTooltipTextLeft" .. n] or false
    tipHint.lines[n] = fs
  end
  return fs or nil
end

-- text -> its gestures, cut at the house separator; kept per text.
local function HintParts(text)
  local parts = tipHint.parts[text]
  if parts then return parts end
  if tipHint.count >= tipHint.LIMIT then
    tipHint.parts = {}
    tipHint.count = 0
  end
  parts = {}
  local sep, pos = tipHint.SEP, 1
  while true do
    local s, e = string.find(text, sep, pos, true)
    if not s then break end
    if s > pos then parts[#parts + 1] = string.sub(text, pos, s - 1) end
    pos = e + 1
  end
  if pos <= #text then parts[#parts + 1] = string.sub(text, pos) end
  tipHint.parts[text] = parts
  tipHint.count = tipHint.count + 1
  return parts
end
Theme._HintParts = HintParts

-- What the tooltip is lent (hint fonts, a footnote's gap) is put back when
-- it hides, whoever hides it.
local function WatchTip()
  local watch = tipHint.watch
  if not watch then
    watch = CreateFrame("Frame", nil, GameTooltip)
    watch:SetScript("OnHide", RestoreHintLines)
    tipHint.watch = watch
  end
  watch:Show()
end

-- One gesture on a line of its own, muted, in the hint font.
local AddFontLine
local function AddHintLine(text)
  AddFontLine(text, HintFont(), TIP_MUTED, true)
end

-- text in `font` on a line of its own, in grey `v` (its own colour codes
-- over it), wrapped or not; the line's own font put back as the hint
-- lines' are (RestoreHintLines).
function AddFontLine(text, font, v, wrap)
  GameTooltip:AddLine(text, v, v, v, wrap and true or false)
  local n = type(GameTooltip.NumLines) == "function" and GameTooltip:NumLines() or 0
  if tipGap.secret and tipGap.secret(n) then return end
  local fs = type(n) == "number" and n > 0 and TipLineString(n) or nil
  if not (font and fs) then return end
  -- Only a named font is kept and put back (NamedFont): a line another addon
  -- gave a face of its own answers its own font instance, which is never set
  -- back on it. Such a line keeps the face it has and takes no hint font.
  local own
  if type(fs.GetFontObject) == "function" then own = NamedFont(fs:GetFontObject()) else own = _G.GameTooltipText end
  if not own then return end
  if not tipHint.was[n] then tipHint.was[n] = own end
  fs:SetFontObject(font)
  if tipHint.to == 0 or n < tipHint.from then tipHint.from = n end
  if n > tipHint.to then tipHint.to = n end
  WatchTip()
end

-- The tooltip's last line set `room` units under the line above it (its
-- top that far under that line's bottom, as the game stands its lines
-- SPACE under), and the tooltip as much taller as that is more than SPACE.
-- Nothing for SPACE itself, for a line already moved, past MAX lines, or
-- for a line count the game answers in secret.
local function GapLastLine(room)
  local slots = tipGap.n
  if slots >= tipGap.MAX then return end
  local n = type(GameTooltip.NumLines) == "function" and GameTooltip:NumLines() or 0
  if tipGap.secret and tipGap.secret(n) then return end
  if type(n) ~= "number" or n < 2 then return end
  local fs, above = TipLineString(n), TipLineString(n - 1)
  if not (fs and above and type(fs.SetPoint) == "function") then return end
  for i = 1, slots do
    if tipGap[i].fs == fs then return end
  end
  local extra = room - tipGap.SPACE
  if extra == 0 then return end
  slots = slots + 1
  tipGap.n = slots
  local slot = tipGap[slots]
  slot.fs, slot.rel = fs, above
  fs:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -room)
  -- The game sizes a tooltip by its lines, not by where they stand: the
  -- room a line is moved down by is added at the foot, as Postbox's own
  -- padding: a Postbox tooltip pads for nothing else.
  if extra > 0 and type(GameTooltip.SetPadding) == "function" then
    tipGap.pad = tipGap.pad + extra
    GameTooltip:SetPadding(0, tipGap.pad, 0, 0)
  end
  WatchTip()
end

-- owner [, anchor] -> GameTooltip, owned and cleared: the start of every
-- Postbox tooltip, and what lets TipHint put its blank line in once.
function Theme.TipBegin(owner, anchor)
  tipHinted = false
  tipHint.measure = false
  RestoreHintLines()
  GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
  GameTooltip:ClearLines()
  return GameTooltip
end

-- A pooled list's rows are bound again under a pointer that has not moved
-- (a mail taken, the list scrolled): the frame under it is the same, so
-- the game fires no OnEnter, and a tooltip one of them owns would go on
-- describing what the row showed before. Each such list marks its rows
-- and their hover children with `__pbTipRow` (the row) and calls this
-- once its pass is done, with the frame its rows stand in. The tooltip
-- owned by one of them is built again by the owner's own OnEnter, from
-- what the row shows now; on a row or child no longer shown, its own
-- OnLeave hides it and puts the row's light out. Always built again while
-- owned, not only when the row's mail changed: what a mail holds changes
-- under the tooltip too (a take of one item of several), and the hide and
-- the build fall in one frame, so nothing flickers. A tooltip anything
-- else owns is never touched; while none shows this is one test.
function Theme.TipFollow(list)
  if not GameTooltip:IsShown() then return end
  local owner = GameTooltip.GetOwner and GameTooltip:GetOwner()
  local row = owner and owner.__pbTipRow
  if not row or row:GetParent() ~= list then return end
  -- Counted by the frame probe during a probed run (Postbox.lua, "The frame
  -- probe"): a tooltip built again is every tooltip addon's work again.
  local pf = ns.Perf
  if pf and pf.Pace then pf.Pace("tip") end
  if owner:IsVisible() then
    -- Hidden first: an OnEnter that finds nothing to say returns before
    -- it begins a tooltip, and must leave none behind.
    GameTooltip:Hide()
    local enter = owner:GetScript("OnEnter")
    if enter then enter(owner) end
  else
    local leave = owner:GetScript("OnLeave")
    if leave then leave(owner) end
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
  end
end

-- The title: white, wrapped, unless a colour is given (a name, an item).
function Theme.TipTitle(text, r, g, b)
  GameTooltip:SetText(text or "", r or 1, g or 1, b or 1, 1, true)
  if tipHint.measure then Theme.TipWiden(text, "head") end
end

-- A bright wrapped line: what a control does, where its name does not say.
function Theme.TipLine(text)
  if text and text ~= "" then
    GameTooltip:AddLine(text, 1, 1, 1, true)
    if tipHint.measure then Theme.TipWiden(text) end
  end
end

-- A mail row's tooltip, begun: owned by `owner` with no anchor of the
-- game's, every line measured as it is added (Theme.TipWiden), so that
-- Theme.TipRowShow can stand it where it fits. Ends with TipRowShow, never
-- a bare Show.
function Theme.TipRow(owner)
  Theme.TipBegin(owner, "ANCHOR_NONE")
  tipHint.measure, tipHint.wide = true, 0
  return GameTooltip
end

-- text[, kind[, right]] -> while a row's tooltip is measured, its widest
-- line takes this one's width: `text` in `kind`'s type (Theme.TipTextWidth),
-- and `right`, the right half of a double line, beside it.
function Theme.TipWiden(text, kind, right)
  if not (tipHint.measure and text) then return end
  local w = Theme.TipTextWidth(text, kind)
  if right then w = w + 16 + Theme.TipTextWidth(right, kind) end
  if w > tipHint.wide then tipHint.wide = w end
end

-- owner -> a mail row's tooltip shown where a row's has always stood, its
-- bottom left on the row's top right (the game's ANCHOR_RIGHT, set by
-- hand); on the other side, its bottom right on the row's top left (the
-- mirror, ANCHOR_LEFT), only where the screen has no room right of the row
-- for the tooltip's widest line and more room on its left. The room is
-- told from Postbox's own frames and from the lines measured on Postbox's
-- own font string, never from the game's tooltip (MailMemory's
-- MM.PlateTipShow reads the same). Placed once per hover.
function Theme.TipRowShow(owner)
  local tip = GameTooltip
  local wide = tipHint.wide
  tipHint.measure = false
  tip:ClearAllPoints()
  local left, right = owner:GetLeft(), owner:GetRight()
  local flip = false
  if wide > 0 and left and right then
    local oscale = owner:GetEffectiveScale() or 1
    local ts = tip:GetEffectiveScale()
    if type(issecretvalue) == "function" and issecretvalue(ts) then ts = nil end
    ts = ts or UIParent:GetEffectiveScale() or 1
    local screen = (UIParent:GetRight() or 0) * (UIParent:GetEffectiveScale() or 1)
    local need = (wide + tipHint.INSET) * ts
    local roomR, roomL = screen - right * oscale, left * oscale
    flip = need > roomR and roomL > roomR
  end
  if flip then
    tip:SetPoint("BOTTOMRIGHT", owner, "TOPLEFT", 0, 0)
  else
    tip:SetPoint("BOTTOMLEFT", owner, "TOPRIGHT", 0, 0)
  end
  tip:Show()
  return flip
end

-- text, n -> what a letter said, under a mail's facts: the blank line,
-- then its first `n` lines, muted, each at most WORDS_EM times the
-- tooltip's text size wide (measured on Postbox's own font string), a
-- line of the letter's own starting a new one; cut at a word (inside one
-- only where a single word is wider than the line, as Chinese has none),
-- never inside a character, and ending in "..." where words were left.
-- The hints after it get a blank line of their own. History's tooltip
-- shows the whole letter, wrapped; this is the Mail tab's and Mail
-- Memory's. Strings only, made on hover.
function Theme.TipWords(text, n)
  if type(text) ~= "string" or text == "" then return end
  local W, find, sub, byte = Theme.TipTextWidth, string.find, string.sub, string.byte
  local base = _G.GameTooltipText
  local size = base and type(base.GetFont) == "function" and select(2, base:GetFont()) or nil
  local room = (tonumber(size) or 12) * tipHint.WORDS_EM
  local dots = "\226\128\166"
  local len, pos = #text, 1
  local v = TIP_MUTED
  local said = false
  for line = 1, n do
    pos = find(text, "%S", pos)
    if not pos then break end
    local nl = find(text, "\n", pos, true)
    local stop = (nl or (len + 1)) - 1
    while stop > pos and (byte(text, stop) or 0) <= 32 do stop = stop - 1 end
    local last = line == n
    local full = W(sub(text, pos, stop))
    -- Words left after this line: the rest of its own line of the letter,
    -- or, on the last line, any after it.
    local tail = full > room or (last and find(text, "%S", stop + 1) ~= nil)
    local fit = (last and tail) and (room - W(dots)) or room
    local cut, nextPos = stop, stop + 1
    local cutAt = false
    local sp = (full > fit) and find(text, " ", pos + 1, true) or nil
    if sp and sp <= stop then
      -- At a word: from the last space inside the share of the line's
      -- bytes its width allows, on while the next word fits, back while
      -- this one does not, so a line costs a probe or two.
      local guess = pos + math.floor((stop - pos + 1) * fit / full)
      local at, s = sp, sp
      while s and s <= stop and s <= guess + 1 do
        at = s
        s = find(text, " ", s + 1, true)
      end
      if W(sub(text, pos, at - 1)) <= fit then
        cutAt = at
        while true do
          local nxt = find(text, " ", cutAt + 1, true)
          if not nxt or nxt > stop or W(sub(text, pos, nxt - 1)) > fit then break end
          cutAt = nxt
        end
      else
        while true do
          local prev, s2 = nil, sp
          while s2 and s2 < at do
            prev = s2
            s2 = find(text, " ", s2 + 1, true)
          end
          if not prev then break end
          at = prev
          if W(sub(text, pos, at - 1)) <= fit then
            cutAt = at
            break
          end
        end
      end
    end
    if cutAt then
      cut, nextPos = cutAt - 1, cutAt + 1
      while cut > pos and (byte(text, cut) or 0) <= 32 do cut = cut - 1 end
    elseif full > fit then
      -- No space to cut at (a word wider than the line, or Chinese): the
      -- longest start that fits, ending on a whole character.
      local good, lo, hi = pos - 1, pos, stop
      while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local e = mid
        while e >= lo and (byte(text, e + 1) or 0) >= 0x80 and (byte(text, e + 1) or 0) < 0xC0 do e = e - 1 end
        local forward = e < lo
        if forward then
          e = mid
          while (byte(text, e + 1) or 0) >= 0x80 and (byte(text, e + 1) or 0) < 0xC0 do e = e + 1 end
        end
        if W(sub(text, pos, e)) <= fit then
          good, lo = e, e + 1
        elseif forward then
          break
        else
          hi = e - 1
        end
      end
      if good < pos then
        good = pos
        while (byte(text, good + 1) or 0) >= 0x80 and (byte(text, good + 1) or 0) < 0xC0 do good = good + 1 end
      end
      cut, nextPos = good, good + 1
    end
    local words = sub(text, pos, cut)
    if last and tail then words = words .. dots end
    if not said then
      Theme.TipBlank()
      said = true
    end
    GameTooltip:AddLine(words, v, v, v, false)
    if tipHint.measure then Theme.TipWiden(words) end
    pos = nextPos
  end
  -- The hints that follow stand under a blank line of their own.
  if said then tipHinted = false end
end

-- token, text -> the text in a fixed tone: "positive" (gold arriving),
-- "negative" (a price paid), "warning" (C.O.D., short time, stuck),
-- "info", or "muted".
function Theme.TipTone(token, text)
  local hex = tipTone[token]
  if not hex then return tostring(text or "") end
  return "|cff" .. hex .. tostring(text or "") .. "|r"
end

-- label, value -> one fact: the label muted, as its locale key writes it
-- (with its own colon and space), the value bright.
function Theme.TipFact(label, value)
  if not value or value == "" then return end
  local prefix = tipLabels[label]
  if not prefix then
    prefix = "|cff" .. tipTone.muted .. tostring(label or "") .. "|r"
    tipLabels[label] = prefix
  end
  local line = prefix .. value
  GameTooltip:AddLine(line, 1, 1, 1, true)
  if tipHint.measure then Theme.TipWiden(line) end
end

-- The blank line between what a thing is and what can be done with it,
-- once per tooltip.
function Theme.TipBlank()
  if tipHinted then return end
  tipHinted = true
  GameTooltip:AddLine(" ")
end

-- The hints, after the blank line: each gesture of `text` (the house form
-- joins them with " · ") on a line of its own, muted, in the hint font.
function Theme.TipHint(text)
  if not text or text == "" then return end
  Theme.TipBlank()
  local parts = HintParts(text)
  for i = 1, #parts do
    AddHintLine(parts[i])
    if tipHint.measure then Theme.TipWiden(parts[i], "hint") end
  end
end

-- A footnote under a tooltip's facts: one muted wrapped line in the hint
-- font, a step under the facts, with no blank line before it and not cut
-- at the gestures' separator (the options' 7-day tooltips' "count from
-- Postbox 2.0" lines). `gap`, in units: that much further from the line
-- above than the game spaces its lines (negative: closer); 0 or nil, as
-- the game spaces them.
-- One line in the tooltip's title type (GameTooltipHeaderText), white and
-- not wrapped, as large as the item's name above it: the one bag's
-- return sum (BagView 7). Put back with the hint lines.
function Theme.TipHead(text)
  if not text or text == "" then return end
  AddFontLine(text, _G.GameTooltipHeaderText, 1, false)
end

-- A line in the hint type, in the warning tone, set in a little, not
-- wrapped (the caller has already cut it where it may be cut): what else
-- goes with the one bag's return under a sender (BagView 7).
function Theme.TipPlus(text)
  if not text or text == "" then return end
  AddFontLine("  " .. Theme.TipTone("warning", text), HintFont(), 1, false)
end

-- text, kind -> its width in a tooltip's type ("head" the title's, "hint"
-- the hints', "box" the game's question box's, else the body's), measured
-- on a hidden font string of Postbox's own, never read off the game's
-- tooltip: for cutting a line only where it may be cut. 0 where it cannot
-- be measured.
local tipMeasure = { fs = false, font = false }
function Theme.TipTextWidth(text, kind)
  local font = (kind == "head" and _G.GameTooltipHeaderText) or (kind == "hint" and HintFont())
    or (kind == "box" and _G.GameFontHighlight) or _G.GameTooltipText
  if not font or type(CreateFrame) ~= "function" then return 0 end
  local fs = tipMeasure.fs
  if not fs then
    local holder = CreateFrame("Frame", nil, UIParent)
    holder:Hide()
    fs = holder:CreateFontString(nil, "ARTWORK")
    tipMeasure.fs = fs
  end
  if tipMeasure.font ~= font then
    fs:SetFontObject(font)
    tipMeasure.font = font
  end
  fs:SetText(text or "")
  local width = fs:GetStringWidth()
  if type(issecretvalue) == "function" and issecretvalue(width) then return 0 end
  return (type(width) == "number" and width > 0) and width or 0
end

function Theme.TipNote(text, gap)
  if not text or text == "" then return end
  AddHintLine(text)
  if tipHint.measure then Theme.TipWiden(text, "hint") end
  gap = tonumber(gap)
  if gap and gap ~= 0 then GapLastLine(tipGap.SPACE + gap) end
end

-- The line just added set `room` units under the line above it, the
-- tooltip as much taller as that is more than the game's own spacing; put
-- back when the tooltip hides or the next begins, as a footnote's gap is.
function Theme.TipRoom(room)
  room = tonumber(room)
  if room then GapLastLine(room) end
end

-------------------------------------------------------------
-- 6. Surfaces
--
-- There is one card / popup / list surface and one band. Every route to a
-- themed container goes through one of the four entry points below, and each of
-- them sets `__postboxPanel` before delegating -- which is what makes it
-- impossible to build a themed surface a host-UI skin cannot find.
--
-- Consumers of the card surface: the mail list container, the mail detail view,
-- the type-ahead suggestion popup, the contact picker, every input wrap, and
-- the shared select control's list panel (which reads MenuColors, recoloured in
-- section 2). They were three different backgrounds and two different border
-- colours; they are now one.
--
-- Item slots are NOT panels and must not be tagged. See Theme.ApplySlot.
-------------------------------------------------------------

-- The addon's own white tile, not Interface\Buttons\WHITE8x8: structural
-- fills must survive a UI pack's loose-file texture overrides (see
-- Lib/UI/Theme.lua).
local WHITE = "Interface\\AddOns\\Postbox\\Media\\white8x8.tga"

-- A 1px border, as the design calls for. The foundation layer's default is the
-- tooltip nine-slice, whose 12px textured brown edge is a second border colour
-- that no palette token describes.
local SURFACE_BACKDROP = {
  bgFile   = WHITE,
  edgeFile = WHITE,
  edgeSize = 1,
  insets   = { left = 1, right = 1, top = 1, bottom = 1 },
}

local SLOT_BACKDROP = {
  -- No bgFile: the native empty-slot art underneath is the look.
  edgeFile = WHITE,
  edgeSize = 1,
}

local function PaintSurface(frame, variant, tag)
  if not frame then return end

  -- Set before delegating, so a delegation that fails still leaves the frame
  -- findable by both skins. A newly tagged frame is news to the skins' walk.
  if frame.__postboxPanel ~= tag then skinGen = skinGen + 1 end
  frame.__postboxPanel = tag
  if track then track.surface[frame] = variant end

  if Helpers and Helpers.ApplyThemedBackdrop then
    Helpers.ApplyThemedBackdrop(frame, SharedTheme, variant, false, SURFACE_BACKDROP)
  end

  -- The foundation layer creates the grain in its own warm-stone tint, which is
  -- the window shell's identity rather than a panel interior's. Re-tint it to
  -- the palette. Cheap and idempotent; both skins zero this texture anyway.
  local grain = frame.pbSurfaceTexture
  if grain and type(grain.SetVertexColor) == "function" then
    local tint = C.surfaceGrain
    grain:SetVertexColor(tint[1], tint[2], tint[3], tint[4])
  end
end
-- For the palette repaint above (Theme.RepaintTracked), which stands earlier.
Theme._PaintSurface = PaintSurface

-------------------------------------------------------------
-- THE POPUP OPACITY FLOOR
--
-- A popup covers the window it belongs to. Everything underneath it -- a scroll
-- bar, a row of text, the field it was opened from -- is content the reader has
-- already been given, and a popup that lets it through is asking them to read
-- two things in the same rectangle.
--
-- On a stock UI the card surface is opaque and that is the end of it. Under a
-- host-UI skin it is not: EllesmereUI paints our panels with its own primitive
-- at the user's background opacity, so the contact picker and the type-ahead
-- list came out as see-through as the window -- which is the addon's own rule
-- ("a control must stay legible at any window opacity") broken by the surface
-- that needs it most.
--
-- The fix is a floor rather than an override, and it is laid down from OUR side:
-- a plain fill at the very bottom of the popup's own draw order, below anything
-- a skin adds. Whatever the skin then paints on top composites over an opaque
-- ground, so the popup is at least POPUP_FLOOR_ALPHA opaque no matter what the
-- user's opacity setting is, and the skin still owns everything visible.
--
-- Not an alpha override on the skin's art: that is the skin's to set, it moves
-- with the user's slider, and fighting it would put us in a loop with the host's
-- own refresh passes.
--
-- WHICH SURFACES. A card that FLOATS -- toplevel, or raised out of its parent's
-- strata -- is a popup by construction, and all three of Postbox's are built
-- that way before they are painted. Detected here rather than declared at each
-- call site because one of them is Lib/UI/Dropdown.lua, which resolves
-- `ns.Theme.ApplyCard` by name from the foundation layer and cannot be expected
-- to know what the addon considers a popup. Cards that do NOT float -- the mail
-- detail view, every input wrap -- are part of the window's own surface and keep
-- following the user's opacity, which is what that setting is for.
-------------------------------------------------------------

local POPUP_FLOOR_ALPHA = 0.95

local STRATA_RANK = {
  BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4,
  DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8,
}

-- A frame's layer, or nil where it has none to read: on WoW Forever
-- GetFrameStrata can answer a secret value, which can't be looked up.
local function StrataOf(frame)
  if type(frame.GetFrameStrata) ~= "function" then return nil end
  local strata = frame:GetFrameStrata()
  if type(issecretvalue) == "function" and issecretvalue(strata) then return nil end
  return strata
end
Theme.StrataOf = StrataOf

-- A frame's level, or nil where it has none to read, as StrataOf: a secret
-- level can't be added to.
function Theme.LevelOf(frame)
  if type(frame.GetFrameLevel) ~= "function" then return nil end
  local level = frame:GetFrameLevel()
  if type(issecretvalue) == "function" and issecretvalue(level) then return nil end
  return tonumber(level)
end

-- A popup's own layer, kept: the Send tab's name list and type-ahead, a
-- dropdown's list. Each was given FULLSCREEN_DIALOG once, when it was made,
-- but a strata set on its window later (UI.YieldToDialog steps the mail
-- window to HIGH under the game's question and back to DIALOG) is handed by
-- the client to every child whose strata is not fixed. The list then sat on
-- the window's own layer, where the frame levels drew the Subject and body
-- boxes over it until a /reload (GitHub issue 6). So the layer is fixed
-- where the client can fix it, and a window's strata no longer reaches it;
-- and it is set again on every show, which holds on a client without the
-- fix and puts the popup's own rows back on its layer with it. Postbox's
-- own frames only, no read of a strata (secret on Forever), safe in combat.
function Theme.KeepPopupLayer(frame)
  local fixed = frame.SetFixedFrameStrata
  if fixed then fixed(frame, false) end
  frame:SetFrameStrata("FULLSCREEN_DIALOG")
  if fixed then fixed(frame, true) end
end

-- Once, where the popup is made, in place of its SetFrameStrata.
function Theme.HoldPopupLayer(frame)
  Theme.KeepPopupLayer(frame)
  if type(frame.HookScript) == "function" then
    frame:HookScript("OnShow", Theme.KeepPopupLayer)
  end
end

local function Floats(frame)
  if type(frame.IsToplevel) == "function" and frame:IsToplevel() then return true end

  local parent = type(frame.GetParent) == "function" and frame:GetParent() or nil
  if not parent then return false end
  local mine, theirs = StrataOf(frame), StrataOf(parent)
  if not mine or not theirs then return false end

  return (STRATA_RANK[mine] or 0) > (STRATA_RANK[theirs] or 0)
end

-- The host's own window fill where there is one, so the floor is the colour the
-- skin would have used and not a Postbox grey showing through its panel art.
-- Re-resolved on every paint: EllesmereUI's baseline moves on a profile switch.
local function PopupFloorColor()
  local skin = ns.Skin
  if skin and type(skin.GetHostBaseline) == "function" then
    local ok, r, g, b = pcall(skin.GetHostBaseline)
    if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" then
      return r, g, b
    end
  end
  local fill = C.surface
  return fill[1], fill[2], fill[3]
end

local function PaintPopupFloor(frame)
  local art = frame and frame.__pbPopupFloor
  if not art then return end
  local r, g, b = PopupFloorColor()
  art:SetColorTexture(r, g, b, POPUP_FLOOR_ALPHA)
  -- Region alpha and colour alpha MULTIPLY, so the colour above is only half of
  -- it: anything that has faded this region would otherwise survive a repaint.
  art:SetAlpha(1)
end

-- THE FLOOR LIVES ON A HOLDER OF ITS OWN, one frame level below the popup, and
-- that is not tidiness -- it is the only way it survives.
--
-- A host skin's first act on one of our panels is to fade every TEXTURE REGION
-- the frame owns to alpha 0, so that its own art is the only thing drawn
-- (Core/Skin_EllesmereUI.lua, ShimFadeRegions). A floor created directly on the
-- popup is one of those regions, and the sweep runs on the first refresh after
-- the popup exists -- which, for the contact picker, is while it is open.
-- Re-asserting on the next OnShow would leave the first open of each popup
-- without a floor, every session.
--
-- A region of a CHILD frame is not a region of the popup, so the sweep never
-- reaches it; a child one level below its parent draws beneath everything the
-- parent and the skin put on the parent. Mouse is left disabled, so the holder
-- is not in the way of anything.
local function PinPopupOpacity(frame)
  if type(frame.CreateTexture) ~= "function" then return end

  if not frame.__pbPopupFloor then
    local level = tonumber((frame.GetFrameLevel and frame:GetFrameLevel())) or 1
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetAllPoints(frame)
    holder:SetFrameLevel(max(0, level - 1))
    -- The `__pb` name keeps the pair out of EllesmereUI's host-art sweep in the
    -- other direction too, should a popup ever be registered as a window of its
    -- own (Core/Skin_EllesmereUI.lua, CollectOwn).
    frame.__pbPopupFloorHolder = holder

    local art = holder:CreateTexture(nil, "BACKGROUND", nil, -8)
    art:SetAllPoints(holder)
    frame.__pbPopupFloor = art

    -- Re-resolved every time the popup opens: by then a skin that arrived after
    -- the popup was built has run, and a profile switch has landed.
    if type(frame.HookScript) == "function" then
      frame:HookScript("OnShow", PaintPopupFloor)
    end
  end

  PaintPopupFloor(frame)
end

-- The list interior: the mail list container and the recipient manager's list.
function Theme.ApplyList(frame)
  PaintSurface(frame, "list", "list")
end

-- Every other card and popup: the detail view, the type-ahead popup, the
-- contact picker, the shared dropdown's list.
--
-- `__pbPopupAlways` is a caller's declaration that the card IS a popup no
-- matter what the strata comparison says. The dropdown list needs it: inside
-- the options panel -- itself at FULLSCREEN_DIALOG -- the list cannot outrank
-- its parent, so Floats() misses the one popup that opens over rows of text.
function Theme.ApplyCard(frame)
  PaintSurface(frame, "card", "card")
  if frame and (frame.__pbPopupAlways or Floats(frame)) then PinPopupOpacity(frame) end
end

-- A static popup opens at DIALOG strata, so one asked for from a window at
-- FULLSCREEN_DIALOG -- the options panel, the groups window, the recipient
-- manager -- opens BEHIND it. Pass it what StaticPopup_Show returned: it is
-- lifted to that strata for as long as it is up, and put back when it hides:
-- the popup frames are pooled, and one left lifted would carry the next
-- addon's or the game's own question over every window. The put-back is an
-- OnHide on Postbox's own definition of the dialog (every key Postbox shows
-- starts POSTBOX_), which Blizzard's popup code calls on hide -- no hook. What
-- the frame was lifted from sits in Postbox's own weak table. Methods only:
-- nothing is written onto Blizzard's frame.
do
  local liftedFrom = setmetatable({}, { __mode = "k" })

  local function DropLift(dialog)
    local strata = dialog and liftedFrom[dialog]
    if not strata then return end
    liftedFrom[dialog] = nil
    if dialog.SetFrameStrata then dialog:SetFrameStrata(strata) end
  end

  function Theme.LiftPopup(dialog)
    if not (dialog and dialog.SetFrameStrata) then return dialog end
    local which = dialog.which
    local defs = StaticPopupDialogs
    local info = type(which) == "string" and which:find("^POSTBOX_") and type(defs) == "table" and defs[which] or nil
    if type(info) == "table" then
      if info.OnHide == nil then info.OnHide = DropLift end
      if info.OnHide == DropLift and not liftedFrom[dialog] then
        liftedFrom[dialog] = StrataOf(dialog) or "DIALOG"
      end
    end
    dialog:SetFrameStrata("FULLSCREEN_DIALOG")
    dialog:Raise()
    return dialog
  end
end

-- The totals banner, and nothing else. A divider, not a panel; the skins treat
-- `band` differently, with no inset.
function Theme.ApplyBand(frame)
  PaintSurface(frame, "controls", "band")
end

-- An input is a card that wraps an edit box. Passing the inner box tags it too,
-- so the pair can never be half-tagged.
function Theme.StyleInput(frame, editBox)
  if not frame then return end
  Theme.ApplyCard(frame)
  if not frame.__postboxInputWrap then skinGen = skinGen + 1 end
  frame.__postboxInputWrap = true
  if editBox then editBox.__postboxNoEditSkin = true end
end

-- Item slots get the card *border* and nothing else: no fill, no grain, no
-- panel tag. The previous build laid down the native slot art, shaded it, and
-- then applied a full-alpha card surface above both, so the art was dead
-- pixels; both skins zeroed that texture, which is why it was never seen.
function Theme.ApplySlot(slot)
  if not slot or type(slot.SetBackdrop) ~= "function" then return end

  if not slot.__pbSlotSurface then
    slot.__pbSlotSurface = true
    slot:SetBackdrop(SLOT_BACKDROP)
  end

  if type(slot.SetBackdropColor) == "function" then
    local fill = C.slotFill
    slot:SetBackdropColor(fill[1], fill[2], fill[3], fill[4])
  end
  if type(slot.SetBackdropBorderColor) == "function" then
    local edge = C.slotBorder
    slot:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4])
  end
end

-- An item's quality on its slot, as a bag shows it (his f111 picks): green
-- (Uncommon) and up only; white and gray items, and a quality not known
-- yet, keep ApplySlot's edge. In the Blizzard look a slot wears the game's
-- own item frame (Interface\Common\WhiteIconFrame, what the game's bags and
-- its mailbox frame an item with) tinted in the bag colors; the Postbox look
-- and the host UIs' looks draw a thin edge in the item-name colors, as
-- EllesmereUI's and ElvUI's bags do: four strips of the slot's own, OVER
-- the icon's outermost unit (an icon that fills its slot covers the slot's
-- backdrop edge, which stays ApplySlot's), under the crafting mark and the
-- count (on a frame a level above) and the warning triangle (OVERLAY 2).
-- A row's item icon wears the edge in every look, the Blizzard look's too
-- (his N04 pick, "Thin line": the game's frame came out thin and uneven on
-- a row's small icon), on the icon's own rect (Theme.IconQuality); on a
-- light row ground (the Blizzard look's paper) a color too light to read
-- on it takes its ON_LIGHT stand-in. Never the game's item-button code
-- (SetItemButtonQuality reaches into overlays meant for its buttons).
-- `NAME` and `BAG` hold each quality's r, g, b and the gray a grayed slot
-- wears (its luminance); they are the fallbacks until Theme.SlotQualityRead
-- fills them in place from the game once, at the first slot painted.
-- Nothing here is a chunk local: Theme.lua sits near Lua's 200.
Theme.SlotQ = {
  MIN = 2, MAX = 8,
  -- A held-back slot's color dims as its icon does; a grayed one at the
  -- one bag's gray (BagView's GRAY_A).
  DIM_A = 0.6, GRAY_A = 0.55,
  FRAME = "Interface\\Common\\WhiteIconFrame",
  -- The edge's strips: over ARTWORK (the icon, a row's own dark edge at
  -- ARTWORK 7), under a tile's warning triangle. The game's frame on a
  -- slot stands at ARTWORK 1 over the icon.
  EDGE_LAYER = "OVERLAY", EDGE_SUB = -1,
  -- Every owner that wears the edge (weak keys), for a window put on a new
  -- scale (Theme.QualityRefit).
  owners = setmetatable({}, { __mode = "k" }),
  -- Art a row's icon wears that is not an item's, whatever item a record
  -- names: the unknown item's question mark, and the letter and coin the
  -- rows fall back to. Such an icon wears no border.
  NOT_ITEM = {
    [134400] = true, ["Interface\\Icons\\INV_Misc_QuestionMark"] = true,
    ["Interface\\Icons\\INV_Letter_02"] = true, ["Interface\\Icons\\INV_Misc_Coin_01"] = true,
  },
  NAME = {
    [2] = { 0.118, 1.000, 0.000 }, [3] = { 0.000, 0.439, 0.867 }, [4] = { 0.639, 0.208, 0.933 },
    [5] = { 1.000, 0.502, 0.000 }, [6] = { 0.902, 0.800, 0.502 }, [7] = { 0.000, 0.800, 1.000 },
    [8] = { 0.000, 0.800, 1.000 },
  },
  BAG = {
    [2] = { 0.082, 0.702, 0.000 }, [3] = { 0.000, 0.569, 0.949 }, [4] = { 0.784, 0.271, 0.980 },
    [5] = { 1.000, 0.502, 0.000 }, [6] = { 0.902, 0.800, 0.502 }, [7] = { 0.000, 0.800, 1.000 },
    [8] = { 0.000, 0.800, 1.000 },
  },
  -- A row's edge on a light row ground (Theme._rowInks.light: the
  -- Blizzard look's paper), where the item-name color is too light to
  -- read: uncommon's green at 0.52 (#0e8500, the card he picked), as dark
  -- as rare's and epic's lines (2.1:1 on the paper's median, where the
  -- bright green is 1.7:1, lighter than the paper's brighter grain). Every
  -- other quality keeps its item-name color there. r, g, b and the gray.
  ON_LIGHT = {
    [2] = { 0.055, 0.522, 0.000, 0.299 * 0.055 + 0.587 * 0.522 },
  },
  read = false,
  -- A sale's gold coin (his f122 N01 pick and note, "half way between faint
  -- and full"): a quality of its own the rows pass for the coin of a sold
  -- auction's gold. Outside MIN..MAX, so SlotQualityRead leaves it.
  COIN = 100,
}

-- The sale coin's edge: the game's gold (1, 0.82, 0) at alpha 0.78, one
-- unit thick like a rarity edge, in every look (the Blizzard look's frame is
-- the same white frame tinted gold, at the same alpha). The 4th place is its
-- gray (luminance), the 5th the alpha every state's own is multiplied by;
-- an item quality's entry has no 5th, so its paint is as it was.
Theme.SlotQ.COIN_EDGE = { 1.000, 0.820, 0.000, 0.299 + 0.587 * 0.820, 0.78 }
Theme.SlotQ.NAME[Theme.SlotQ.COIN] = Theme.SlotQ.COIN_EDGE
Theme.SlotQ.BAG[Theme.SlotQ.COIN] = Theme.SlotQ.COIN_EDGE
Theme.SlotQ.COIN_ART = "Interface\\Icons\\INV_Misc_Coin_01"

-- kind, icon -> Theme.SlotQ.COIN where a row of a sold auction's gold
-- shows the coin, else nil.
function Theme.SaleCoinQuality(kind, icon)
  if kind == "sold" and icon == Theme.SlotQ.COIN_ART then return Theme.SlotQ.COIN end
  return nil
end

-- One color into its entry, where all three are plain numbers; then the
-- entry's gray.
function Theme.SlotQualitySet(entry, r, g, b)
  if type(r) == "number" and type(g) == "number" and type(b) == "number"
    and not (type(issecretvalue) == "function" and (issecretvalue(r) or issecretvalue(g) or issecretvalue(b))) then
    entry[1], entry[2], entry[3] = r, g, b
  end
  entry[4] = 0.299 * entry[1] + 0.587 * entry[2] + 0.114 * entry[3]
end

-- The game's colors, read once a session into the tables above: the item-
-- name colors (C_Item.GetItemQualityColor), and the bag colors with the
-- player's color overrides where the client has them
-- (ColorManager.GetColorDataForBagItemQuality), else BAG_ITEM_QUALITY_COLORS.
-- Whatever a client lacks keeps the constant.
function Theme.SlotQualityRead()
  local Q = Theme.SlotQ
  Q.read = true
  local nameOf = C_Item and C_Item.GetItemQualityColor
  local manager = _G.ColorManager
  local bagOf = type(manager) == "table" and manager.GetColorDataForBagItemQuality or nil
  local bagTable = _G.BAG_ITEM_QUALITY_COLORS
  for q = Q.MIN, Q.MAX do
    local r, g, b
    if type(nameOf) == "function" then
      local ok, r0, g0, b0 = pcall(nameOf, q)
      if ok then r, g, b = r0, g0, b0 end
    end
    Theme.SlotQualitySet(Q.NAME[q], r, g, b)
    r, g, b = nil, nil, nil
    local data
    if type(bagOf) == "function" then
      local ok, d = pcall(bagOf, q)
      if ok and type(d) == "table" then data = (type(d.color) == "table" and d.color) or d end
    end
    if not (data and type(data.r) == "number") and type(bagTable) == "table" then data = bagTable[q] end
    if type(data) == "table" then r, g, b = data.r, data.g, data.b end
    Theme.SlotQualitySet(Q.BAG[q], r, g, b)
  end
end

-- owner, edge, scale -> the edge's strips as thick as one unit at that
-- scale, in whole screen pixels and never less than one (Theme.OnePixel):
-- sharp at any UI scale. Asked again only when the owner's scale moved.
function Theme.QualityEdgeSize(owner, edge, scale)
  edge.scale = scale
  local px = Theme.OnePixel(owner)
  local n = floor(1 / px + 0.5)
  if n < 1 then n = 1 end
  local t = n * px
  edge[1]:SetHeight(t)
  edge[2]:SetHeight(t)
  edge[3]:SetWidth(t)
  edge[4]:SetWidth(t)
end

-- owner, rect, scale -> `rect` (the icon or the slot the edge runs round)
-- on a whole number of screen pixels each way: the size its layout gave it
-- (kept as __pbQW / __pbQH, taken again whenever the layout sets another)
-- to the nearest whole pixel, one at least. Its edges then all stand the
-- same fraction of a pixel off the grid, and so do the strips' edges along
-- them, which are whole pixels thick: however the client rounds an edge,
-- icon and strips round the same way, as one box, and each side of the
-- edge is the same number of pixels, on every row whatever its place. The
-- icon moves by less than a pixel at each edge. A compare when nothing
-- moved; nothing is allocated.
function Theme.QualityFit(owner, rect, scale)
  local w, h = rect:GetWidth(), rect:GetHeight()
  if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then return end
  local fw, fh = rect.__pbQFitW, rect.__pbQFitH
  local ours = fw ~= nil and math.abs(w - fw) < 0.001 and math.abs(h - fh) < 0.001
  if ours and rect.__pbQFitS == scale then return end
  if not ours then rect.__pbQW, rect.__pbQH = w, h end
  local px = Theme.OnePixel(owner)
  local W = max(1, floor(rect.__pbQW / px + 0.5)) * px
  local H = max(1, floor(rect.__pbQH / px + 0.5)) * px
  rect.__pbQFitW, rect.__pbQFitH, rect.__pbQFitS = W, H, scale
  if math.abs(W - w) > 0.0001 or math.abs(H - h) > 0.0001 then rect:SetSize(W, H) end
end

-- Every edged owner on the scale it draws at now: the strips' thickness and
-- the box (Theme.QualityFit), where the scale moved. Called with the pixel
-- glyphs' refit (Theme.RefitGlyphs: a window shown or put on a new scale,
-- the UI scale or the screen changed), so a list painted before its window
-- was rescaled does not keep the old scale's strips, a unit thick in the
-- old pixels, until its next bind.
function Theme.QualityRefit()
  local Q = Theme.SlotQ
  for owner in pairs(Q.owners) do
    local edge, rect = owner.pbQEdge, owner.pbQRect
    if edge and rect and owner.pbQ and owner.pbQLook ~= "frame" then
      local scale = owner:GetEffectiveScale()
      if scale ~= edge.scale then Theme.QualityEdgeSize(owner, edge, scale) end
      Theme.QualityFit(owner, rect, scale)
    end
  end
end

-- owner, rect -> the edge's four strips, the owner's own textures, along
-- the inside of `rect`'s sides (top, bottom, left, right), so they follow
-- its size and place with no work per paint. Made once an owner, at its
-- first colored paint in a look that draws the edge.
function Theme.QualityEdgeMake(owner, rect)
  local Q = Theme.SlotQ
  local edge = { scale = false }
  for i = 1, 4 do
    edge[i] = owner:CreateTexture(nil, Q.EDGE_LAYER, nil, Q.EDGE_SUB)
  end
  edge[1]:SetPoint("TOPLEFT", rect, "TOPLEFT", 0, 0)
  edge[1]:SetPoint("TOPRIGHT", rect, "TOPRIGHT", 0, 0)
  edge[2]:SetPoint("BOTTOMLEFT", rect, "BOTTOMLEFT", 0, 0)
  edge[2]:SetPoint("BOTTOMRIGHT", rect, "BOTTOMRIGHT", 0, 0)
  edge[3]:SetPoint("TOPLEFT", rect, "TOPLEFT", 0, 0)
  edge[3]:SetPoint("BOTTOMLEFT", rect, "BOTTOMLEFT", 0, 0)
  edge[4]:SetPoint("TOPRIGHT", rect, "TOPRIGHT", 0, 0)
  edge[4]:SetPoint("BOTTOMRIGHT", rect, "BOTTOMRIGHT", 0, 0)
  owner.pbQEdge, owner.pbQRect = edge, rect
  Q.owners[owner] = true
  Theme.QualityEdgeSize(owner, edge, owner:GetEffectiveScale())
  return edge
end

-- owner, rect, frameAt, onRow, quality, state -> the quality border as it
-- should read, on `owner`'s own textures: the edge along `rect`'s inside,
-- or on a slot (`onRow` false) in the Blizzard look the game's frame over
-- `frameAt`. A row (`onRow`) wears the edge in every look; on a light row
-- ground (Theme._rowInks.light, which only the Blizzard look publishes) in
-- a quality's ON_LIGHT color where it has one. `state`: 0 as it is, 1 held
-- back (dimmed with its icon), 2 grayed (the color's luminance), 3 an
-- emptied place (none). Only a change is painted (pbQ, pbQState, pbQLook:
-- the frame, the light ground or neither; and the edge's thickness when the
-- owner's scale moved), and an owner never colored is never touched: with
-- every item white nothing is made or set. No table, closure or string per
-- paint.
function Theme.QualityPaint(owner, rect, frameAt, onRow, quality, state)
  local Q = Theme.SlotQ
  local q = quality
  if type(q) ~= "number" or (type(issecretvalue) == "function" and issecretvalue(q)) or state == 3
    or not Q.NAME[q] then
    q = false
  end
  local old = owner.pbQ
  if not q and not old then return end
  local native = Theme.NativeLook()
  -- What else the paint follows: the game's frame (a slot in the Blizzard
  -- look), a light row ground, or neither (the edge in the item-name
  -- colors). A row that made a frame before never shows it again.
  local look = false
  if not onRow then
    look = native and "frame" or false
  elseif native then
    local inks = Theme._rowInks
    look = (inks and inks.light) and "light" or false
  end
  local framed = look == "frame"
  local edge = owner.pbQEdge
  if q and edge and not framed then
    local scale = owner:GetEffectiveScale()
    if scale ~= edge.scale then Theme.QualityEdgeSize(owner, edge, scale) end
    -- The box on whole pixels, again where its layout or scale moved it.
    Theme.QualityFit(owner, rect, scale)
  end
  if q == old and owner.pbQState == state and owner.pbQLook == look then return end
  owner.pbQ, owner.pbQState, owner.pbQLook = q, state, look
  if not Q.read then Theme.SlotQualityRead() end
  local frame = owner.pbQFrame
  if q and framed and not frame then
    frame = owner:CreateTexture(nil, "ARTWORK", nil, 1)
    frame:SetAllPoints(frameAt)
    frame:SetTexture(Q.FRAME)
    owner.pbQFrame = frame
  end
  if q and not framed and not edge then
    edge = Theme.QualityEdgeMake(owner, rect)
    Theme.QualityFit(owner, rect, edge.scale)
  end
  local c = q and ((framed and Q.BAG[q]) or (look == "light" and Q.ON_LIGHT[q]) or Q.NAME[q])
  local a = (state == 1 and Q.DIM_A) or (state == 2 and Q.GRAY_A) or 1
  local r, g, b
  if c and c[5] then a = a * c[5] end
  if c then
    if state == 2 then r, g, b = c[4], c[4], c[4] else r, g, b = c[1], c[2], c[3] end
  end
  if frame then
    if q and framed then
      frame:SetVertexColor(r, g, b)
      frame:SetAlpha(a)
      frame:Show()
    else
      frame:Hide()
    end
  end
  if edge then
    local on = q and not framed
    for i = 1, 4 do
      if on then
        edge[i]:SetColorTexture(r, g, b, a)
        edge[i]:Show()
      else
        edge[i]:Hide()
      end
    end
  end
end

-- slot, quality, state -> an item slot's quality border (QualityPaint):
-- the edge round the slot's own rect, over the icon that fills it (a Send
-- slot's icon is inset; its edge is then the slot's outer one, as before),
-- the game's frame over the icon. The slot's backdrop edge stays
-- ApplySlot's: the strips cover it.
function Theme.SlotQuality(slot, quality, state)
  return Theme.QualityPaint(slot, slot, slot.Icon or slot, false, quality, state)
end

-- owner, icon, quality, state -> the border on an icon texture of a row
-- (the Mail tab's, History's and Mail Memory's): the edge round the inside
-- of the icon, over the row's own dark edge, in every look. `owner` keeps
-- the record; nil quality clears it.
function Theme.IconQuality(owner, icon, quality, state)
  return Theme.QualityPaint(owner, icon, icon, true, quality, state)
end

-- Kept because it is the name the previous build used, but routed through the
-- tagging entry points so it can no longer produce an untagged themed surface.
-- New code calls ApplyList / ApplyCard / ApplyBand directly. This overrides the
-- untagged re-export BindAddon installs.
function Theme.ApplyBackdropTheme(frame, variant)
  if variant == "list" then return Theme.ApplyList(frame) end
  if variant == "band" or variant == "controls" then return Theme.ApplyBand(frame) end
  return Theme.ApplyCard(frame)
end

-------------------------------------------------------------
-- 7. Control plates
--
-- Window tabs, the segments of a switch, and the recipient category tiles are
-- one control drawn three ways. This is that control.
--
-- WHY WE DRAW IT. Not built from PanelTabButtonTemplate: that template's
-- artwork is a Left/Middle/Right assembly whose Middle has a fixed XML width
-- and whose Right anchors to it, so only PanelTemplates_TabResize stretches it.
-- A bare SetWidth widens the clickable frame to ~250px while the art stays
-- ~115px and the centred label lands off the end of its own graphic. Both
-- host-UI skins destroy that art and draw their own, so the defect only ever
-- showed on a stock UI, where nobody was looking. A plate is correct at any
-- width and in any locale, keeps the selected tab clickable (Blizzard's helper
-- disables it, which is why the ElvUI skin has to re-enable it and re-centre
-- its shifted label), and leaves both skins with less to undo.
--
-- ONE RECIPE, THREE VARIANTS. One plate recipe for everything was nearly right
-- and wrong in one specific way: it fixed the HEIGHT as well as the look, and a
-- 22px window tab, a 22px switch segment and a 22px tile in a dense bar are not
-- the same control. The variants differ in exactly three things -- height,
-- whether they carry a selected underline, and which text role their caption
-- takes -- and share the fill/ring/bevel ladder, which is the part that has to
-- be identical for them to read as one family.
--
--   "tab"      a window tab. The heaviest: tallest, underlined when selected.
--   "segment"  one member of a segmented switch. Underlined when selected.
--   "tile"     a flat tile in a dense bar. Shortest, no underline -- five of
--              them side by side with underlines is a fence, not a control --
--              and it supports a `flagged` state for a tile whose glyph alone
--              is too small to carry a fact (the favourites star).
--
-- THE SKIN CONTRACT, unchanged. `Text` is the button's registered font string
-- (SetFontString), so SetText/GetText drive it and both skins find it to mirror.
-- `__activeBg` is the selected wash under the name both skins reach for.
-- `isSelected` is the state they read. A skin may install
-- `__setSelectedOverride`, after which it owns the entire visual: the first
-- call through SetPlateSelected retires our art for good, so the two can never
-- draw on top of each other. Every texture the plate owns -- including the
-- bevel added here -- goes into `__pbPlateArt`, which is the single list
-- HidePlateArt walks, so a new decoration can never be one a skin cannot
-- retire.
-------------------------------------------------------------

local function PaintTexture(texture, color)
  if not texture then return end
  texture:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
end

-- A variant may also carry `tokens` (Theme.SetVariantTokens): every plate of
-- it without tokens of its own then paints from those, not the palette.
local PLATE_VARIANTS = {
  tab     = { height = M.tabHeight,     role = "tab",     underline = true },
  segment = { height = M.segmentHeight, role = "segment", underline = true },
  tile    = { height = M.tileHeight,    role = "segment", underline = false },
}

Theme.PlateVariants = PLATE_VARIANTS

-- The tokens a plate paints from in place of the palette's: its own
-- (Theme.SetPlateTokens), else its variant's (Theme.SetVariantTokens), else
-- nil. A plate painted from tokens stands on the window tabs' grounds ("tab",
-- "tabSelected"), which the style works out from the tabs' tokens: a style
-- gives a variant the tabs' tokens, or none.
function Theme.PlateTokens(plate)
  local own = plate.__pbTokens
  if own then return own end
  local spec = plate.__pbVariant
  return spec and spec.tokens or nil
end

-- The ground a plate's caption stands on, selected or not, as PaintPlate
-- inks it: for a text beside a plate that wears its caption's colour.
function Theme.PlateGround(plate, selected)
  if plate and Theme.PlateTokens(plate) then return selected and "tabSelected" or "tab" end
  return selected and "plateSelected" or "plate"
end

-- Repaints a plate from its own state. A no-op once a skin has taken it over
-- (HidePlateArt drops __pbPlateArt), so hover scripts still attached to a
-- skinned plate can never repaint underneath it.
--
-- Every accent here comes from Theme.GetAccentTone or from an accent-named
-- token through Theme.FillColor -- never from the palette constant -- so one
-- control cannot end up on the brand gold while its neighbour follows the host
-- UI's accent.
local function PaintPlate(plate)
  if not plate or not plate.__pbPlateArt then return end

  local selected = plate.isSelected and true or false
  local hovered  = plate.__pbHover and true or false
  local flagged  = plate.__pbFlagged and true or false
  -- A plate given tokens of its own (Theme.SetPlateTokens: the Postbox style's
  -- window tabs) or of its variant (Theme.SetVariantTokens: its segments, in
  -- Dark) paints from those; every other plate from the palette.
  local own = Theme.PlateTokens(plate)
  local T = own or C

  local fill = T.plateIdle
  if selected then fill = T.plateSelected
  elseif hovered then fill = T.plateHover
  elseif flagged then fill = T.plateFlagged end
  PaintTexture(plate._fill, fill)

  -- The ring: one white at three alphas, plus the single exception.
  --
  -- Selection is signalled by WEIGHT (0.20 -> 0.35 -> 0.55) and not by hue,
  -- because the ring is on screen four to eight times at once and a hue on it
  -- is a hue on the whole window. The exception is the favourites flag, which
  -- is the one ring here that states a fact rather than a state -- and being
  -- the only coloured ring is precisely what lets it be noticed.
  --
  -- Selected is tested first, so an open tile that also has favourites shows
  -- the selected ring: "this is the filter the list is under" is the more
  -- urgent of the two, and the count beside the star says the rest.
  if selected then
    PaintTexture(plate._edge, T.plateEdgeSelected)
  elseif flagged then
    -- Through FillColor, so the flag ring follows a host UI's accent.
    Theme.FillColor(plate._edge, "accentEdge")
  elseif hovered then
    PaintTexture(plate._edge, T.plateEdgeHover)
  else
    PaintTexture(plate._edge, T.plateEdge)
  end

  local activeBg = plate.__activeBg
  if activeBg then
    if selected then
      local r, g, b = Theme.GetAccentTone("base")
      activeBg:SetColorTexture(r, g, b, T.accentWash[4])
    end
    activeBg:SetShown(selected)
  end

  local underline = plate._accent
  if underline then
    if selected then
      -- A mark: the accent's mark tone, 3:1 on the selected plate.
      local r, g, b = Theme.GetAccentTone("mark")
      underline:SetColorTexture(r, g, b, 1)
    end
    underline:SetShown(selected)
  end

  -- Tokens change with the style's Mode, and a variant's come and go with
  -- it, as the palette does under a look that changes it live (one that
  -- derives its inks): the lit top edge and the client's wash under the
  -- pointer are painted with the rest, from whichever is in force, so a
  -- change of Mode leaves neither as the other Mode drew it.
  if own or Grounds.on then
    if T.plateBevel then PaintTexture(plate._bevel, T.plateBevel) end
    if T.plateHighlight then PaintTexture(plate.__pbHighlight, T.plateHighlight) end
  end

  -- A plate whose caption is a glyph (Theme.SetPlateGlyph: History, the
  -- sort). On a selected plate it is that plate's caption in glyph form, so
  -- it wears what a selected caption's words wear: the accent's bright tone,
  -- whole, never the idle grey beside a lit caption (History's clock joined
  -- to Received and Sent). Unselected, under tokens that name a caption for
  -- the pointer the glyph is painted as their caption is -- the idle
  -- caption's colour, the pointer's while it is on the plate; otherwise,
  -- and again once those tokens are lifted or the plate is let go, it wears
  -- its own paint.
  local glyph = plate.__pbGlyph
  if glyph then
    local point = own and own.captionHoverToken
    if selected then
      plate.__pbGlyphLit = true
      glyph:SetAlpha(1)
      Theme.SetColor(glyph, "accentBright")
    elseif point then
      plate.__pbGlyphLit = true
      glyph:SetAlpha(1)
      Theme.SetColor(glyph, (hovered and not selected) and point or own.captionToken or "plateCaption")
    elseif plate.__pbGlyphLit then
      plate.__pbGlyphLit = nil
      plate.__pbGlyphPaint(glyph)
    end
  end

  if plate.Text then
    -- Its halo as its object has it now, taken again where the halo moved
    -- or a SetText may have put another object on it (section 3b), and that
    -- object the button's own, so whatever the button puts back on its
    -- label is it (the house's other buttons, which carry their state
    -- fonts, never lost their halo); then its colour, last.
    local want = Theme.KeepHalo(plate.Text, "text")
    if want and plate.GetNormalFontObject and plate:GetNormalFontObject() ~= want then
      plate:SetNormalFontObject(want)
    end
    -- On its own fill: a window tab's (tokens, its own or its variant's) or
    -- a plate's. A tile with nothing behind it keeps its dimmed caption
    -- through every repaint (Theme.DimEmptyTile's rule). Tokens that name a
    -- caption for the pointer (captionHoverToken) brighten an unselected
    -- caption under it; the selected one is the accent's either way.
    local ground
    if own then ground = selected and "tabSelected" or "tab"
    else ground = selected and "plateSelected" or "plate" end
    -- A plate whose feature is off (`__pbDim`: the options' Minimap tab
    -- while the icon is off) keeps its caption grey in every state; its
    -- fill, ring and wash still say hover and selection.
    local token = T.captionToken or "plateCaption"
    if plate.__pbDim then token = "textDisabled"
    elseif selected then token = "accentBright"
    elseif Theme.EmptyTile(plate) then token = "textDisabled"
    elseif hovered and T.captionHoverToken then token = T.captionHoverToken end
    Theme.SetColor(plate.Text, token, ground)
  end

  -- Its glyph's halo, after the caption's font is settled above.
  if glyph then Theme.PaintGlyphHalo(plate) end
end

Theme.RepaintPlate = PaintPlate

-- A caption glyph's halo: the glyph is its plate's caption in glyph form, so
-- it is drawn as the caption's letters are -- with their drop shadow, or
-- their outline, or plain. Read from the font object the plate's caption
-- wears (the copy in the host's face, which carries the halo: section 3b),
-- never from the string. The look decides through that font: the Postbox
-- style's Text outline in Dark (Shadow, Outline or None), plain in Light,
-- whose copies have neither; a host's face as it publishes it (EllesmereUI's
-- shadow switch, an outlining face); otherwise the game font's own shadow.
--   * a drop shadow (no outline; a shadow colour with alpha, an offset): one
--     copy of the glyph behind it, at the font's offset, in its shadow colour;
--   * an outline: the client strokes letters with black on every side, which
--     a texture cannot do of itself. The nearest honest equivalent is four
--     black copies behind the glyph a screen pixel left, right, up and down,
--     which put a one-pixel black edge round every stroke as the thin
--     outline does (its outer corners a little softer than a stroked one's);
--   * neither: nothing shows.
-- The copies are made the first time a plate needs them (one for a shadow,
-- four for an outline, the first shared), the same art at the same size,
-- just under the glyph in its own layer, and kept; afterwards a paint sets
-- colours and offsets. Each offset is a whole number of screen pixels (at
-- least one) so a copy, snapped as the glyph is, never lands between pixels
-- and blurs its 2-texel art. Painted with its plate (PaintPlate) and when the
-- fonts are dressed again (Theme.RelayoutText), never per frame.
do
  local OUT_X = { -1, 1, 0, 0 }
  local OUT_Y = { 0, 0, 1, -1 }
  local floor, abs = math.floor, math.abs

  -- The font the plate's caption wears: the named one Postbox gave it, else
  -- the one it is seen wearing, else the button's normal font; its copy in
  -- the host's face where one was made.
  local function CaptionFont(plate)
    local fs = plate.Text
    local object = fs and (fs.__pbFont or (type(fs.GetFontObject) == "function" and NamedFont(fs:GetFontObject())))
    if not object and type(plate.GetNormalFontObject) == "function" then
      object = NamedFont(plate:GetNormalFontObject())
    end
    if object and HF.copies[object] then object = HF.copies[object] end
    return object
  end

  -- `units` as a whole number of screen pixels, at least one, in units.
  local function Whole(units, px)
    if units == 0 then return 0 end
    local n = floor(abs(units) / px + 0.5)
    if n < 1 then n = 1 end
    return (units < 0 and -n or n) * px
  end

  local function Copy(plate, glyph, i)
    local list = plate.__pbGlyphHalo
    if not list then
      list = {}
      plate.__pbGlyphHalo = list
    end
    local tex = list[i]
    if tex then return tex end
    local layer, sub
    if type(glyph.GetDrawLayer) == "function" then layer, sub = glyph:GetDrawLayer() end
    sub = (tonumber(sub) or 0) - 1
    if sub < -8 then sub = -8 end
    tex = plate:CreateTexture(nil, layer or "OVERLAY", nil, sub)
    local g = glyph.__pbSpec
    if g then
      -- A pixel glyph's copy is sampled as the glyph is, now and whenever
      -- a new scale changes its filter (Theme.Glyph's PX.Filter).
      if glyph.__pbPixel then
        glyph.__pbHalo = list
        tex:SetTexture(g.file, "CLAMP", "CLAMP", glyph.__pbFilter or "LINEAR")
      elseif g.wrap then
        tex:SetTexture(g.file, g.wrap, g.wrap)
      else
        tex:SetTexture(g.file)
      end
      tex:SetTexCoord(g.l, g.r, g.t, g.b)
    else
      tex:SetTexture(glyph:GetTexture())
    end
    if tex.SetSnapToPixelGrid then tex:SetSnapToPixelGrid(true) end
    if tex.SetTexelSnappingBias then tex:SetTexelSnappingBias(0) end
    tex:Hide()
    list[i] = tex
    return tex
  end

  -- On the glyph's own corners, so it keeps the glyph's size (a pixel
  -- glyph's is measured again when the scale moves) and its place.
  local function Place(tex, glyph, x, y)
    if tex.__pbX == x and tex.__pbY == y then return end
    tex.__pbX, tex.__pbY = x, y
    tex:ClearAllPoints()
    tex:SetPoint("TOPLEFT", glyph, "TOPLEFT", x, y)
    tex:SetPoint("BOTTOMRIGHT", glyph, "BOTTOMRIGHT", x, y)
  end

  -- -> "shadow", "outline" or nil: what the plate's glyph is drawn with now.
  function Theme.PaintGlyphHalo(plate)
    local glyph = plate and plate.__pbGlyph
    if not glyph then return nil end
    local kind, x, y, r, g, b, a
    local font = CaptionFont(plate)
    if font and type(font.GetFont) == "function" then
      local _, _, flags = font:GetFont()
      if type(flags) == "string" and flags:find("OUTLINE", 1, true) then
        kind, r, g, b, a = "outline", 0, 0, 0, 1
      elseif type(font.GetShadowOffset) == "function" and type(font.GetShadowColor) == "function" then
        x, y = font:GetShadowOffset()
        r, g, b, a = font:GetShadowColor()
        a = a or 1
        if type(x) == "number" and type(y) == "number" and type(r) == "number"
           and (x ~= 0 or y ~= 0) and a > 0 then
          kind = "shadow"
        end
      end
    end
    local list = plate.__pbGlyphHalo
    local want = (kind == "outline" and 4) or (kind == "shadow" and 1) or 0
    if want > 0 then
      local shown = glyph:IsShown()
      a = a * (glyph:GetAlpha() or 1)
      local px = Theme.OnePixel(plate)
      for i = 1, want do
        local tex = Copy(plate, glyph, i)
        if kind == "outline" then
          Place(tex, glyph, OUT_X[i] * px, OUT_Y[i] * px)
        else
          Place(tex, glyph, Whole(x, px), Whole(y, px))
        end
        tex:SetVertexColor(r, g, b, a)
        tex:SetShown(shown)
      end
      list = plate.__pbGlyphHalo
    end
    if list then
      for i = want + 1, #list do list[i]:Hide() end
    end
    plate.__pbGlyphHaloKind = kind
    return kind
  end
end

-- Gives one plate tokens of its own in place of the palette's: a table with
-- the palette's plate keys (plateIdle, plateHover, plateSelected, plateFlagged,
-- plateEdge, plateEdgeHover, plateEdgeSelected, plateBevel, plateHighlight,
-- accentWash) and, optionally, `captionToken`, the palette token its idle
-- caption takes, and `captionHoverToken`, the one it takes pointed at. nil
-- hands the plate back to the palette. The Postbox style draws its window
-- tabs this way; nothing else asks.
function Theme.SetPlateTokens(plate, tokens)
  if not plate then return end
  plate.__pbTokens = tokens
  local T = tokens or C
  if plate.__pbPlateArt then
    PaintTexture(plate._bevel, T.plateBevel)
    PaintTexture(plate.__pbHighlight, T.plateHighlight)
  end
  PaintPlate(plate)
end

-- Gives every plate of `variant` (a PLATE_VARIANTS key) that has no tokens of
-- its own the tokens `tokens`, the keys SetPlateTokens takes; nil hands them
-- back to the palette. Each plate takes them at its next paint: the caller
-- sweeps its windows (Theme.RepaintPlates), as a change of Mode does. The
-- Postbox style gives its segments the window tabs' tokens in Dark.
function Theme.SetVariantTokens(variant, tokens)
  local spec = PLATE_VARIANTS[variant]
  if spec then spec.tokens = tokens end
end

-- The tokens a style gave `variant`, or nil (the palette's plates): for a
-- control drawn as that variant's plate without being one (the arrange
-- mode's lit Done key).
function Theme.VariantTokens(variant)
  local spec = PLATE_VARIANTS[variant]
  return spec and spec.tokens or nil
end

-- Names a plate's glyph as its caption -- an icon in place of words: the
-- Mail tab's History, the sort -- with `paint(glyph)`, its own colour, which
-- it wears now. Under tokens that name a caption for the pointer the plate
-- paints the glyph as it does a caption (PaintPlate); otherwise it keeps its
-- own. `paint` is made once, with the plate.
function Theme.SetPlateGlyph(plate, glyph, paint)
  if not (plate and glyph and paint) then return end
  plate.__pbGlyph, plate.__pbGlyphPaint = glyph, paint
  paint(glyph)
  PaintPlate(plate)
end

local function HidePlateArt(plate)
  local art = plate.__pbPlateArt
  if not art then return end
  plate.__pbPlateArt = nil
  for i = 1, #art do art[i]:SetAlpha(0) end
end

-- A plate's SetText under a look that derives its inks: the button's own,
-- then the plate painted again. The client's Button:SetText puts an object
-- back on the label it was given (SetTabText's note), and with it a halo and
-- a colour that are not the caption's; painted at once, a caption set by any
-- caller -- the Mail tab's counts, the options' tabs -- shows its own halo
-- and ink, not those until the next hover.
local function PlateSetText(plate, text)
  HF.buttonSetText(plate, text)
  if plate.__pbPlateArt then PaintPlate(plate) end
end

-- Builds one plate. `variant` is a key of PLATE_VARIANTS; `name` is optional and
-- is only wanted where something has to find the frame globally (the window
-- tabs, which the skins address by name).
function Theme.CreatePlate(parent, variant, name)
  local spec = PLATE_VARIANTS[variant] or PLATE_VARIANTS.segment

  local plate = CreateFrame("Button", name, parent)
  plate:SetHeight(spec.height)
  plate.isSelected = false

  local edge = plate:CreateTexture(nil, "BACKGROUND", nil, -1)
  edge:SetAllPoints()

  local fill = plate:CreateTexture(nil, "BACKGROUND", nil, 0)
  fill:SetPoint("TOPLEFT", plate, "TOPLEFT", 1, -1)
  fill:SetPoint("BOTTOMRIGHT", plate, "BOTTOMRIGHT", -1, 1)

  -- The selected-state wash. Called __activeBg because that is the name both
  -- skins reach for when they hide our selection visual.
  local activeBg = plate:CreateTexture(nil, "ARTWORK", nil, -1)
  activeBg:SetPoint("TOPLEFT", plate, "TOPLEFT", 1, -1)
  activeBg:SetPoint("BOTTOMRIGHT", plate, "BOTTOMRIGHT", -1, 1)
  activeBg:Hide()

  -- The lit top edge. One texture, one tenth of an alpha, and it is the whole
  -- difference between a rectangle of colour and something that looks pressable.
  local bevel = plate:CreateTexture(nil, "ARTWORK", nil, 1)
  bevel:SetHeight(1)
  bevel:SetPoint("TOPLEFT", plate, "TOPLEFT", 1, -1)
  bevel:SetPoint("TOPRIGHT", plate, "TOPRIGHT", -1, -1)
  PaintTexture(bevel, C.plateBevel)

  local art = { edge, fill, activeBg, bevel }

  local underline
  if spec.underline then
    underline = plate:CreateTexture(nil, "ARTWORK", nil, 0)
    underline:SetHeight(2)
    underline:SetPoint("BOTTOMLEFT", plate, "BOTTOMLEFT", 1, 1)
    underline:SetPoint("BOTTOMRIGHT", plate, "BOTTOMRIGHT", -1, 1)
    underline:Hide()
    art[#art + 1] = underline
  end

  local highlight = plate:CreateTexture(nil, "HIGHLIGHT")
  highlight:SetPoint("TOPLEFT", plate, "TOPLEFT", 1, -1)
  highlight:SetPoint("BOTTOMRIGHT", plate, "BOTTOMRIGHT", -1, 1)
  PaintTexture(highlight, C.plateHighlight)
  art[#art + 1] = highlight

  -- Centred and deliberately unconstrained: a font string with no width can
  -- never clip, so a long deDE/ruRU label is safe however narrow the window
  -- gets. SetFontString registers it as the button's own label, which is what
  -- SetText/GetText drive and what both skins look for when they mirror it.
  local role = spec.role
  local font = (TEXT_ROLES[role] or TEXT_ROLES.segment).font
  local label = plate:CreateFontString(nil, "OVERLAY", font)
  -- In a host UI's face where one is published; the template's object is
  -- the answer otherwise, and nothing is set.
  local base = _G[font]
  local face = base and Theme.HostFont(base)
  if face and face ~= base then label:SetFontObject(face) end
  label:SetPoint("CENTER", plate, "CENTER", 0, 0)
  label:SetWordWrap(false)
  plate:SetFontString(label)
  -- Its copy is the button's normal font, so the label wears it (a button
  -- with none leaves its label on no font object at SetFontString and at
  -- each SetText: section 3b). Under a look that derives its inks the
  -- paint below does this.
  if not Grounds.on and face and face ~= base and plate.SetNormalFontObject then
    plate:SetNormalFontObject(face)
  end
  plate.Text = label
  plate.__pbTextRole = role
  -- Under a look that derives its inks, its SetText paints it again
  -- (PlateSetText); every other look keeps the button's own. And the label
  -- keeps the named font it was given (`__pbFont`): the button, which has
  -- no normal font yet, has just left it on none (SetFontString), so the
  -- paint below has it take that font again, and the button wears it as its
  -- normal font from then on (Theme.KeepHalo).
  if Grounds.on then
    if not HF.buttonSetText then HF.buttonSetText = plate.SetText end
    plate.SetText = PlateSetText
    label.__pbFont = NamedFont(face or base)
  end

  plate._edge, plate._fill, plate._accent = edge, fill, underline
  -- Its variant, whose tokens it paints from where a style gives them
  -- (Theme.SetVariantTokens).
  plate.__pbVariant = spec
  -- The same texture under the name the hand-rolled category bars gave it, so
  -- adopting this factory is a deletion rather than a rewrite.
  plate._bg = fill
  plate._bevel = bevel
  plate.__pbHighlight = highlight
  plate.__activeBg = activeBg
  plate.__pbPlateArt = art

  -- An owner that needs its own OnEnter/OnLeave -- a tooltip, usually -- must
  -- HookScript rather than SetScript, or call Theme.SetPlateHover from its own
  -- handler. SetScript replaces these and the plate then never repaints on
  -- hover again, silently.
  plate:SetScript("OnEnter", function(self) Theme.SetPlateHover(self, true) end)
  plate:SetScript("OnLeave", function(self) Theme.SetPlateHover(self, false) end)

  PaintPlate(plate)
  return plate
end

function Theme.SetPlateHover(plate, hovered)
  if not plate then return end
  plate.__pbHover = hovered and true or false
  -- A skin that owns the plate's whole look (__setSelectedOverride) and
  -- draws its own pointed-at state names it here; no other look sets it.
  local hover = plate.__pbHoverOverride
  if hover then return hover(plate, plate.__pbHover) end
  PaintPlate(plate)
end

function Theme.SetPlateSelected(plate, selected)
  if not plate then return end
  selected = selected and true or false
  plate.isSelected = selected

  -- A host-UI skin can install its own selection visual. When it has, it owns
  -- the whole look: retire our plate art and run nothing else here, or the two
  -- fight over the control on every switch.
  local override = plate.__setSelectedOverride
  if override then
    HidePlateArt(plate)
    override(plate, selected)
    return
  end

  PaintPlate(plate)
end

-- Re-applies the caption's font role and repaints. Call after a theme or locale
-- change; the plate remembers which role it was built with.
function Theme.StylePlate(plate)
  if not plate or not plate.Text then return end
  Theme.ApplyTextRole(plate.Text, plate.__pbTextRole or "segment")
  PaintPlate(plate)
end

-------------------------------------------------------------
-- Atlas probing
--
-- Atlases are preferred over texture paths wherever one exists: they are cut
-- from the modern high-resolution sheets and stay crisp at the sizes these
-- windows use, where the legacy standalone .blp files visibly soften.
--
-- They are PROBED, never assumed. SetAtlas with an unknown name does not error
-- -- it clears the texture and leaves an empty square, which would be a silent,
-- client-version-dependent hole in the UI. Neither the names nor their
-- availability on a given client can be checked from outside the game, so every
-- lookup is probed here and every caller carries a fallback.
--
-- This lives in the theme because the alternative is what the addon actually
-- had: four separate probes across four files, one of them (the Send tab's)
-- missing the `GetAtlasInfo` fallback the other three carried. Two windows
-- drawing the same star from differently-capable probes is precisely the
-- divergence the shared `starEmpty` tint was extracted to prevent.
-------------------------------------------------------------

local atlasKnown = {}

function Theme.AtlasExists(name)
  if type(name) ~= "string" or name == "" then return false end
  local cached = atlasKnown[name]
  if cached ~= nil then return cached end

  local getter = (C_Texture and C_Texture.GetAtlasInfo) or GetAtlasInfo
  local found = false
  if type(getter) == "function" then
    local ok, info = pcall(getter, name)
    found = (ok and info ~= nil) and true or false
  end
  atlasKnown[name] = found
  return found
end

-- First name in `candidates` the client actually has, or nil. Order is the
-- preference order, so two screens sharing a candidate list land on the same
-- art instead of one of them quietly falling back a step further than the other.
function Theme.FirstAtlas(candidates)
  if type(candidates) ~= "table" then return nil end
  for i = 1, #candidates do
    if Theme.AtlasExists(candidates[i]) then return candidates[i] end
  end
  return nil
end

-- Candidate lists shared by more than one screen. A list used in exactly one
-- place belongs in that file; these are here because two screens showing
-- different art for the same fact is a bug that only appears on the clients
-- where the first choice is missing.
Theme.AtlasSets = {
  -- The refusal marker: "this could not be collected".
  warning = { "services-icon-warning", "Ping_Chat_Warning" },
}

-------------------------------------------------------------
-- Glyphs
--
-- Small white marks from Postbox's own textures (Media/glyph-*.tga and
-- Media/hatch.tga), made from the design mockups' own drawings by
-- .dev/tools/gen-glyphs.py. The table below is the one that tool prints: a
-- change on either side is made on both.
--
-- They are Postbox's own for the reason white8x8 is (see SURFACE_TEXTURE in
-- Lib/UI/Theme.lua): white art, tinted entirely in code, standing in for no
-- Blizzard art a UI pack could restyle. The colour is the caller's, from this
-- file: a chrome token at rest, textPrimary when pointed at, GetAccent when
-- lit.
--
-- One size for the small family: every glyph on a 24-unit plate, a field's
-- button, an options button or a title bar (cog, layout, history,
-- sort-list, search, people, eye, and the three tools' small masters) is
-- drawn from its 12-unit master at 12 units, pixel for pixel, centred on
-- whole pixels in its box. Their designs: .dev/design/icons-r8/gen_icons_r8.py
-- (Set 1, "Solid"); their masters, drawn from those designs' geometry with
-- coverage anti-aliasing, and the self-test:
-- .dev/design/icons-r11/gen_icons_r11.py (`--ship` writes the Media files and
-- the table lines, `--selftest --media Media` proves them).
--
-- Theme.GLYPHS: name -> { file, w, h, l, r, t, b [, pad] [, wrap] }. w and h
-- are the texture's size in UI units at the mockup's size; l, r, t, b crop
-- the file to the art. `pad` (the keylined marks) is the keyline's overhang
-- on every side, already inside w and h: the mark itself is w - 2 pad by
-- h - 2 pad. `wrap` is "REPEAT" on the tiling hatch.
--
-- Theme.Glyph(parent, name, size, layer) returns a new Texture on `parent`
-- showing the glyph `size` UI units tall (the mark's own height, not counting
-- a keyline; nil keeps the mockup's size), its width following the glyph's
-- aspect, or nil for an unknown name. Anchor it by CENTER: a keylined glyph
-- overhangs its box evenly. It is white: tint it with SetVertexColor or
-- Theme.SetColor (not Theme.FillColor, whose SetColorTexture replaces the
-- art). Nothing is allocated but the texture. Give it a button or
-- an art-holder child as its parent, never a frame tagged __postboxPanel:
-- EllesmereUI's repaint fades the textures such a frame owns itself.
--
--   stretch-left / -mid / -right  the Subject heading's double arrow in three
--     slices: the heads at the ends, the middle anchored between them (its
--     two-point anchoring sets its width).
--   hatch  a tile: size the texture, then SetTexCoord(0, width / 8, 0,
--     height / 8). It is already set with REPEAT wrapping.
--   resize  the windows' resize corner, two diagonals pointing into the
--     bottom-right; Lib/UI/Window.lua sits it in its grip's corner.
--   arrow-back  the arrange mode's inspector: on a card, back to its
--     overview, where the overview has its cross.
--   dot-shadow  a soft disc two units wider than a mail row's read mark on
--     every side, tinted black at a low alpha under it (CollectTab's
--     RV.ShadeDot).
--   hourglass  a mail's time left.
--   history  a clock with a counter-clockwise arrow round it: History (the
--     Mail tab's History button, the Send tab's Sent clock, History's age
--     heading). 12 units square.
--   cog  the options cog on the title bars (MailboxUI's BuildOptionsButton,
--     Theme.PaintCog) in every style that dresses the windows; the
--     Blizzard look keeps the game's own gear.
--   expiry-back / expiry-bin  the expiry marks (the return-mark mockup): a
--     curved arrow, the mail goes back to its sender; a bin, the server
--     deletes it. Keylined like the layout marks: they are drawn inline in
--     a row's time text (CollectTab's RV.FateMark), where no font shadow
--     reaches a texture. Each canvas is 32 texels square with clear texels
--     right of the art, which the inline escape takes in as the gap before
--     the digits.
--   layout-mini  the layout mark drawn again seven units square, the eye's
--     own height, with no keyline, for a caption on a button's plate: the
--     options' Arrange, beside Test's eye.
--   check, check-circle, letter-open, tray  the bar over finished mail's
--     icons (Options, Mail, Bar icon; CollectTab's RV.BarText): the check
--     mark, a check knocked out of a disc, an open letter, an empty tray.
--     Drawn on whole pixels and shown at their own size, so each is crisp
--     at one pixel per unit.
--   tray-28  Phosphor's tray at 28 units: the options' summary card when no
--     mail is waiting (OptionsPanel's Dash), in muted chrome.
--   cap  a quarter of a disc 13 units in radius: the island's round ends
--     (the bar over finished mail in the Island look, Core/DividerNotch.lua),
--     four to a capsule, mirrored by their coordinates, each a ring as wide
--     as the end and its fill a unit inside it.
--   sort-list, sort-list-turned  the sort cell (CollectTab's
--     RV.NewSortButton, MailMemory's MM.NewSortButton): Phosphor's sort
--     mark, three bars and an arrow up for an ascending order (the
--     smallest first), the turned one for a descending order (Theme.SetGlyphArt swaps
--     them on the one texture). The turned one is the same master with only
--     its arrow turned: the long bar's pixels as they are, the arrow's
--     pixels mirrored top to bottom in its own rows (its head at the foot),
--     the two short bars on their rows with their lengths swapped, so the
--     shorter is always the one beside the head. 16 units square. The
--     arrow's shaft runs from texel row 6 to 21 in both (2026-12-05: its
--     tail was a texel shorter, and at one pixel a unit the turned one's
--     tail was a 37% pixel on the top row, so its top read a row under the
--     pouch's beside it); the two still mirror each other exactly.
--   memory, groups, recipients  the three tools (Mail Memory, Character
--     Groups, Manage Recipients): an envelope with a clock, three busts,
--     an address book. All three are Phosphor's, 16 (the title bars, the
--     Recipient field) and 30 (the options tiles); memory is composed from
--     its envelope-simple and clock, the clock a badge over the envelope's
--     lower right corner with a moat cut round it. Theme.Glyph takes the
--     large master from `large.from` units up, so ask for the small size
--     or 30 to see each one pixel for pixel. Accent-tinted where
--     Theme.TintAccentGlyph keeps one in the icon tone.
--   pin  a push-pin, 14 units, an outline: the Send tab's pin inside the
--     Recipient box (SendTab's ST.Pin), grey, and in the accent while the
--     box holds this character's pinned name. Drawn after Phosphor's
--     push-pin in its bold construction (round 23's drawing) and fitted by
--     icons-r13's rules: the quarter-unit offset with the most ink in
--     whole pixels.
--   groups-10, recipients-10  the busts and the address book again, 10
--     units tall: the options' Character Groups and Manage Recipients
--     buttons only, beside their 13-unit captions, with Arrange's layout
--     mark (10 tall too). recipients-10 is the 12 simplified; groups-10 is
--     Phosphor's users-three bold drawn 10 tall, its outline widened back
--     to the set's 1.5-unit stroke, moved sideways a quarter unit at a time
--     for the most ink in whole pixels (.dev/design/round26-build/
--     gen_groups10.py). Their ink reaches the art's edges, so each is
--     cropped with the clear unit the canvas has round it (16 by 12 and 12
--     by 12, the ink 14 by 10 and 10 by 10 a unit in): a quad whose edges
--     stand a fraction of a pixel off the grid (the quarter pixel PX.Put
--     adds, a client that does not snap) then loses only clear texels at
--     its edges, never the outer busts' or the spine's last column.
--   search  a magnifier, 16 units: the options' search box.
--   eye, eye-off  an almond with a ring round its pupil, 12 by 8, and the
--     same eye with a one-unit slash from top left to bottom right and a
--     unit of clear moat either side of it: a thing shown and a thing
--     hidden (the arrange mode's switches and chips, its cards and pegs,
--     Character Groups' hidden buttons).
--   eye-16, eye-off-16  Phosphor's bold eye and eye-slash, outlines at 16
--     units: Manage Recipients' hide / show mark on each row, a name shown
--     and a name hidden. Fitted by icons-r13's generator.
--   lock-16, lock-12  Phosphor's bold lock-simple, outlines at 16 and 12
--     units: the Mail tab's answer to a click where nothing can be taken
--     (BagView's BV.NoTake), white over a one-bag tile (16) or a row's icon
--     (12). Fitted by icons-r13's rules at each size.
--   people, people-on  one figure, 12 units, and one with another behind
--     it, 14: the search box's every-character toggle (Theme.CreateSearchBox),
--     the pair while it is on. The two share a centre; Theme.SetGlyphArt
--     sizes the texture for each.
--   history-16, reset-16  History's clock and the reset arrow at 16 (the
--     Mail tab's History key, the Send tab's Sent clock; the options'
--     Reset to defaults); history and reset stay for the places that draw
--     them small (the arrange mode's column heads, the sort menus' Reset).
--   history-cell, recipients-cell  the History clock and the address book
--     re-fitted smaller in the same 16 units (ink 11 by 11, the sort
--     mark's rows): the Mail tab's History key and the Send tab's Manage
--     Recipients key, seated by their ink in a 24-unit cell.
--   bug  the options' Report a bug, 16 units.
--   history-16, bug and reset-16 are GitHub's Octicons (history, bug,
--   undo; MIT, Media/LICENSE-Octicons.txt), each scaled to the size of the
--   Phosphor drawing it replaced on the same centre (Octicons fill their box
--   edge to edge), so they sit with the rest. Every other 16-unit master
--   here, the people figures' 12 and 14, groups' and recipients' 30s are drawn
--   from Phosphor Icons' bold set (MIT, Media/LICENSE-Phosphor.txt), but the
--   magnifier, which is Postbox's own. All are fitted to the pixel grid.
--   Their masters and self-test: .dev/design/icons-r13/gen_icons_r13.py.
--   link, link-broken  a chain link, two capsules, 15 by 8 units, and the
--     same link open with two ticks at the break: the Window tab's line
--     naming the host UI the look comes from, broken while it is overridden
--     (OptionsPanel's Ctx.window; the round6 mockup's LINK and LINKX). One
--     of the small family (`px`), its cut ends on whole units.
--   link-10  Phosphor's bold link, its whole box 10 units square (the ink
--     10 by 8): the options' buttons that open another tab (Options >
--     General's Minimap marker, OptionsPanel's Rows.Button), in the
--     caption's ink. Fitted by
--     icons-r13's rules, a quarter unit right for the most ink in whole
--     pixels, Phosphor's stroke kept (.dev/design/pointer-build/
--     gen_link10.py).
--   sliders  three bars with a knob on each, 16 units: Options > Minimap's
--     adjust button at the end of each kind of mail's row (OptionsMinimap's
--     Kinds), in the caption's ink. Drawn from the f120 M14 card's drawing:
--     each bar 1.5 units on a unit's centre, rounded, each knob 4 units
--     across, coverage anti-aliased on the set's 2-texel grid.
--   The tiles' 30-unit art and its self-test:
--     .dev/design/tile-icons/gen_tile_glyphs.py.
--   `ink`, where given: the columns the art's ink covers, { first, past
--     last } in units of `w` (read off the master's alpha), for a caller
--     that places the ink itself rather than the box (the options' button
--     icons, OptionsPanel's Rows.IconInk).
--   `ink1`, `ink2`, where given: the ink's box { left, top, right, bottom }
--     in units from the glyph's top-left, as drawn at one pixel a unit
--     (`ink1`: whole units, the units whose 2 x 2 texels average 40% or
--     more) and at two or more (`ink2`: half units, the texels at 40% or
--     more). Measured from the masters' alpha (s42-glyphs' measure.py); a
--     master redrawn is measured again. Theme.SeatGlyph places by them.
--     `downPx`, where given: whole screen pixels Theme.SeatGlyph sets the
--     glyph under its ink's centred place (the search box's figures).
--   `subPx`, where given: a part of a screen pixel Theme.SeatGlyph sets the
--     glyph lower after it has chosen the glyph's whole pixel, so the glyph
--     is left between two pixels and the client blends each row of its art
--     half into the next: soft (the seat's notes). A `downPx` of a half
--     would not do it: it is added before the rounding, so it lands on one
--     whole pixel or the next, depending on where the window stands. Only
--     the one-bag pouch asks for it, as a trial.
--
-- Sharpness. The art is 2 texels per UI unit. A texel snapping bias above 0
-- "sharpens": the renderer picks a texel instead of blending texels (the API
-- documentation's words; Blizzard's own NineSliceUtil.DisableSharpening sets
-- the bias to 0 and the snap off, so a texture's default sharpens). On 2x art
-- that throws half the anti-aliasing away. So the bias is 0 while the quad
-- still snaps to the pixel grid. Both setters are nil-guarded. The small
-- family's masters (`px`) start on an even texel and are drawn at a whole
-- number of screen pixels a unit, with the filter that number needs (see PX
-- by Theme.Glyph, which also says why the old canvases blurred).
--
-- A new file under Media/ is found only after a full client restart.
-------------------------------------------------------------

do
  local MEDIA = "Interface\\AddOns\\Postbox\\Media\\"

  Theme.GLYPHS = {
    cog = { file = MEDIA .. "glyph-cog.tga", w = 12, h = 12, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.8125, px = true },
    layout = { file = MEDIA .. "glyph-layout.tga", w = 12, h = 12, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.8125, px = true,
      ink = { 0, 11 } },
    check = { file = MEDIA .. "glyph-check.tga", w = 8, h = 8, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125 },
    eye = { file = MEDIA .. "glyph-eye.tga", w = 12, h = 8, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.5625, px = true },
    ["eye-off"] = { file = MEDIA .. "glyph-eye-off.tga", w = 12, h = 8, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.5625, px = true },
    slot = { file = MEDIA .. "glyph-slot.tga", w = 12, h = 11, l = 0.03125, r = 0.78125, t = 0.03125, b = 0.71875 },
    ["arrow-left"] = { file = MEDIA .. "glyph-arrow-left.tga", w = 6, h = 8, l = 0.0625, r = 0.8125, t = 0.03125, b = 0.53125 },
    ["arrow-right"] = { file = MEDIA .. "glyph-arrow-right.tga", w = 6, h = 8, l = 0.0625, r = 0.8125, t = 0.03125, b = 0.53125 },
    ["arrow-up"] = { file = MEDIA .. "glyph-arrow-up.tga", w = 8, h = 6, l = 0.03125, r = 0.53125, t = 0.0625, b = 0.8125 },
    ["arrow-down"] = { file = MEDIA .. "glyph-arrow-down.tga", w = 8, h = 6, l = 0.03125, r = 0.53125, t = 0.0625, b = 0.8125 },
    ["stretch-left"] = { file = MEDIA .. "glyph-stretch.tga", w = 4, h = 7, l = 0.015625, r = 0.140625, t = 0.0625, b = 0.9375 },
    ["stretch-mid"] = { file = MEDIA .. "glyph-stretch.tga", w = 2, h = 7, l = 0.234375, r = 0.296875, t = 0.0625, b = 0.9375 },
    ["stretch-right"] = { file = MEDIA .. "glyph-stretch.tga", w = 4, h = 7, l = 0.390625, r = 0.515625, t = 0.0625, b = 0.9375 },
    sort = { file = MEDIA .. "glyph-sort.tga", w = 9, h = 6, l = 0.03125, r = 0.59375, t = 0.0625, b = 0.8125 },
    -- The search box's figures, seated by their ink (`ink1` / `ink2`,
    -- Theme.SeatGlyph) on the marks' middle line, and `downPx` 1: a screen
    -- pixel under it, both figures (seen in the game, 2026-12-05: centred,
    -- they read a pixel high beside the sort mark and the pouch). A size
    -- step under the marks (12 and 14, 2026-12-06), so with that pixel both
    -- figures' feet stand on the sort mark's foot row, at one pixel a unit
    -- and at two, the two figures 9 pixels tall at one and 18 at two. The
    -- one figure's feet end on a whole unit, as the pair's do (2026-12-07:
    -- they ran into a tenth row, drawn at a third under the sort mark's
    -- foot row, so the figure read a pixel taller and lower than the pair).
    people = { file = MEDIA .. "glyph-people-12.tga", w = 12, h = 12, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.8125, px = true,
      ink1 = { 2, 1, 11, 10 }, ink2 = { 1.5, 1, 11.5, 10 }, downPx = 1 },
    ["people-on"] = { file = MEDIA .. "glyph-people-on-14.tga", w = 14, h = 14, l = 0.0625, r = 0.9375, t = 0.0625, b = 0.9375, px = true,
      ink1 = { 0, 3, 14, 12 }, ink2 = { 0, 3, 14, 12 }, downPx = 1 },
    chevron = { file = MEDIA .. "glyph-chevron.tga", w = 10, h = 14, l = 0.03125, r = 0.65625, t = 0.03125, b = 0.90625 },
    reset = { file = MEDIA .. "glyph-reset.tga", w = 12, h = 12, l = 0.03125, r = 0.78125, t = 0.03125, b = 0.78125 },
    ["reset-16"] = { file = MEDIA .. "glyph-reset-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    caret = { file = MEDIA .. "glyph-caret.tga", w = 8, h = 6, l = 0.03125, r = 0.53125, t = 0.0625, b = 0.8125 },
    bug = { file = MEDIA .. "glyph-bug-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    resize = { file = MEDIA .. "glyph-resize.tga", w = 11, h = 11, l = 0.03125, r = 0.71875, t = 0.03125, b = 0.71875 },
    ["arrow-back"] = { file = MEDIA .. "glyph-arrow-back.tga", w = 10, h = 9, l = 0.03125, r = 0.65625, t = 0.03125, b = 0.59375 },
    ["dot-shadow"] = { file = MEDIA .. "glyph-dot-shadow.tga", w = 11, h = 11, l = 0.03125, r = 0.71875, t = 0.03125, b = 0.71875 },
    hourglass = { file = MEDIA .. "glyph-hourglass.tga", w = 11, h = 11, l = 0.03125, r = 0.71875, t = 0.03125, b = 0.71875 },
    history = { file = MEDIA .. "glyph-history.tga", w = 12, h = 12, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.8125, px = true },
    ["history-16"] = { file = MEDIA .. "glyph-history-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    -- The Mail tab's History clock in its 24-unit cell: the same Octicon
    -- fitted at longer side 11 (icons-r13's fit_oct), so its ink stands on
    -- the sort mark's 11 rows with the sort mark's air round it (f191 G01,
    -- 2026-12-12). The Sent clock keeps "history-16".
    ["history-cell"] = { file = MEDIA .. "glyph-history-cell-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      ink1 = { 3, 2, 14, 13 }, ink2 = { 3, 2, 14, 13 } },
    ["expiry-back"] = { file = MEDIA .. "glyph-expiry-back.tga", w = 11, h = 11, l = 0.03125, r = 0.71875, t = 0.03125, b = 0.71875, pad = 1 },
    ["expiry-bin"] = { file = MEDIA .. "glyph-expiry-bin.tga", w = 11, h = 11, l = 0.03125, r = 0.71875, t = 0.03125, b = 0.71875, pad = 1 },
    ["expiry-back-clean"] = { file = MEDIA .. "glyph-expiry-back-clean.tga", w = 9, h = 9, l = 0.03125, r = 0.59375, t = 0.03125, b = 0.59375 },
    ["expiry-bin-clean"] = { file = MEDIA .. "glyph-expiry-bin-clean.tga", w = 9, h = 9, l = 0.03125, r = 0.59375, t = 0.03125, b = 0.59375 },
    ["layout-mini"] = { file = MEDIA .. "glyph-layout-mini.tga", w = 7, h = 7, l = 0.0625, r = 0.9375, t = 0.0625, b = 0.9375 },
    ["check-circle"] = { file = MEDIA .. "glyph-check-circle.tga", w = 9, h = 9, l = 0.03125, r = 0.59375, t = 0.03125, b = 0.59375 },
    ["letter-open"] = { file = MEDIA .. "glyph-letter-open.tga", w = 10, h = 9, l = 0.03125, r = 0.65625, t = 0.03125, b = 0.59375 },
    tray = { file = MEDIA .. "glyph-tray.tga", w = 11, h = 7, l = 0.03125, r = 0.71875, t = 0.0625, b = 0.9375 },
    ["tray-28"] = { file = MEDIA .. "glyph-tray-28.tga", w = 28, h = 28, l = 0.03125, r = 0.90625, t = 0.03125, b = 0.90625, px = true },
    cap = { file = MEDIA .. "glyph-cap.tga", w = 13, h = 13, l = 0.03125, r = 0.84375, t = 0.03125, b = 0.84375 },
    -- The sort cells' mark (CollectTab's RV.NewSortButton, MailMemory's
    -- MM.NewSortButton), seated by its ink (Theme.SeatGlyph). The two arts
    -- have the same ink box, so a turn of the order moves nothing.
    ["sort-list"] = { file = MEDIA .. "glyph-sort-list-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      ink1 = { 3, 2, 15, 13 }, ink2 = { 2.5, 2, 15, 12.5 } },
    ["sort-list-turned"] = { file = MEDIA .. "glyph-sort-list-turned-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      ink1 = { 3, 2, 15, 13 }, ink2 = { 2.5, 2, 15, 12.5 } },
    memory = { file = MEDIA .. "glyph-memory-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      large = { from = 21, file = MEDIA .. "glyph-memory-large.tga", w = 30, h = 30, l = 0.03125, r = 0.96875, t = 0.03125, b = 0.96875, px = true } },
    groups = { file = MEDIA .. "glyph-groups-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      large = { from = 21, file = MEDIA .. "glyph-groups-large.tga", w = 30, h = 30, l = 0.03125, r = 0.96875, t = 0.03125, b = 0.96875, px = true } },
    recipients = { file = MEDIA .. "glyph-recipients-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      large = { from = 21, file = MEDIA .. "glyph-recipients-large.tga", w = 30, h = 30, l = 0.03125, r = 0.96875, t = 0.03125, b = 0.96875, px = true } },
    -- The Send tab's Manage Recipients key in its 24-unit cell: the same
    -- Phosphor address book scaled to longer side 12 inside the 16 (ink
    -- 11 by 11), fitted as fit_ph fits it at 16, so it has the sort mark's
    -- air round it (f191 G01, 2026-12-12). The Recipient Manager's title and
    -- the options' button keep "recipients".
    ["recipients-cell"] = { file = MEDIA .. "glyph-recipients-cell-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      ink1 = { 2, 3, 13, 14 }, ink2 = { 1.5, 2.5, 13, 14.5 } },
    pin = { file = MEDIA .. "glyph-pin-12.tga", w = 12, h = 12, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.8125, px = true },
    note = { file = MEDIA .. "glyph-note-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    x = { file = MEDIA .. "glyph-x-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    ["eye-16"] = { file = MEDIA .. "glyph-eye-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    ["eye-off-16"] = { file = MEDIA .. "glyph-eye-off-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    ["lock-16"] = { file = MEDIA .. "glyph-lock-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
    ["lock-12"] = { file = MEDIA .. "glyph-lock-12.tga", w = 12, h = 12, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.8125, px = true },
    -- The one bag's letters' line (Phosphor bold's envelope-simple, fitted
    -- to the grid at 12 as the lock is).
    ["envelope-12"] = { file = MEDIA .. "glyph-envelope-12.tga", w = 12, h = 12, l = 0.0625, r = 0.8125, t = 0.0625, b = 0.8125, px = true },
    -- The one-bag button's pouch (the Mail tab's top row, after the sort),
    -- drawn in Phosphor bold's hand into the sort mark's rows (2 to 12),
    -- seated by its ink as the sort mark is, and `subPx` 0.5: half a screen
    -- pixel under it. Its ink box is the mark's, but its top row is the
    -- pouch's full mouth where the mark's is an arrow's one-pixel tip, so
    -- on the same rows it read a pixel high beside the mark (seen in the
    -- game, 2026-12-08, the Postbox, EllesmereUI and Blizzard looks), and a
    -- whole pixel down (`downPx` 1) read a pixel low. Half a pixel is a
    -- trial, to be seen in the game (2026-12-08) before the art is redrawn:
    -- it costs sharpness, every row of the pouch blended half into the
    -- next, so its edges are soft where the mark's are crisp.
    pouch = { file = MEDIA .. "glyph-pouch-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true,
      ink1 = { 3, 2, 13, 13 }, ink2 = { 3.5, 2, 13, 12.5 }, subPx = 0.5 },
    ["groups-10"] = { file = MEDIA .. "glyph-groups-10.tga", w = 16, h = 12, l = 0, r = 1, t = 0, b = 0.75, px = true,
      ink = { 1, 15 } },
    ["recipients-10"] = { file = MEDIA .. "glyph-recipients-10.tga", w = 12, h = 12, l = 0, r = 0.75, t = 0, b = 0.75, px = true,
      ink = { 1, 11 } },
    ["search-14"] = { file = MEDIA .. "glyph-search-14.tga", w = 14, h = 14, l = 0.0625, r = 0.9375, t = 0.0625, b = 0.9375, px = true },
    link = { file = MEDIA .. "glyph-link.tga", w = 15, h = 8, l = 0.03125, r = 0.5, t = 0.0625, b = 0.5625, px = true },
    ["link-broken"] = { file = MEDIA .. "glyph-link-broken.tga", w = 15, h = 8, l = 0.03125, r = 0.5, t = 0.0625, b = 0.5625, px = true },
    ["link-10"] = { file = MEDIA .. "glyph-link-10.tga", w = 10, h = 10, l = 0.0625, r = 0.6875, t = 0.0625, b = 0.6875, px = true,
      ink = { 0, 10 } },
    hatch = { file = MEDIA .. "hatch.tga", w = 8, h = 8, l = 0, r = 1, t = 0, b = 1, wrap = "REPEAT" },
    -- Options > Minimap's adjust button on each kind's row.
    sliders = { file = MEDIA .. "glyph-sliders-16.tga", w = 16, h = 16, l = 0.03125, r = 0.53125, t = 0.03125, b = 0.53125, px = true },
  }

  local GLYPHS = Theme.GLYPHS

  -- The small family's masters (`px` in the table, drawn from their
  -- geometry by .dev/design/icons-r11/gen_icons_r11.py --ship), asked for
  -- at their own size, are drawn as a hinted font draws its letters:
  -- straight strokes full strength on whole pixels, curves and diagonals
  -- anti-aliased for the size they are drawn at.
  --   * Each master is 2 texels a unit, its texels the exact coverage of the
  --     glyph's shapes, every straight edge on a whole unit, and the art
  --     starts at texel 2, an even texel. The client builds each texture's
  --     mip chain from the canvas's corner, so its level 1 is the 2 x 2
  --     average of texels (0,1), (2,3) ..., and at one pixel a unit a
  --     pixel's centre falls on the middle of one such block: a bilinear
  --     sample there, or level 1, is the mean of that block's four texels,
  --     which is the pixel's own coverage. So a straight stroke, two texels
  --     on even ones, stays whole and full, and a curve comes out with the
  --     anti-aliasing worked out for twelve pixels. (With the art at texel 1
  --     every block held half of one unit and half of the next, and every
  --     edge came out a [1 2 1] / 4 blur.)
  --   * The filter follows the pixels a unit (PX.Filter): at one, "LINEAR",
  --     the box above; at two or more, "NEAREST", each texel a block of
  --     whole pixels, texel for texel at two (a blend there could only
  --     soften the master's own edges).
  --   * A whole number of screen pixels a unit: at one pixel a unit
  --     (EllesmereUI's pixel-perfect scale, a Window scale of 100%) that is
  --     the glyph's own size in units. Where a unit is not a whole number of
  --     pixels (a Window scale of 90% or 110%, another UI scale, a window
  --     shrunk to fit the screen) the glyph is drawn at the nearest whole
  --     number of pixels a unit (one at least), its master sampled as at
  --     that whole number, so it stays crisp and may stand a pixel or two
  --     larger or smaller than its size in units says. Measured again only
  --     when the scale can have moved: a window of Postbox's own shown or
  --     put on a new scale (Theme.ApplyFrameTheme, Theme.RescaleWindows,
  --     Theme.FitToScreen), and the client's UI_SCALE_CHANGED and
  --     DISPLAY_SIZE_CHANGED. Each glyph compares one number and returns
  --     when nothing moved.
  --   * Its anchor carries a quarter of a screen pixel right and down. The
  --     glyph snaps to the pixel grid (SetSnapToPixelGrid); a glyph centred
  --     in a box whose spare room is odd stands on half a pixel, where
  --     rounding can send its two edges different ways and draw it a pixel
  --     short or long. A quarter pixel more decides every such tie the same
  --     way for both edges, and leaves a glyph on whole pixels where it was.
  --     SetPoint on the texture does this itself, so its callers anchor it
  --     as any other texture. Asked for at another size, a glyph of the
  --     family is drawn as any other (the arrange mode's six-unit peg eye).
  -- boxes: Theme.PixelBox's regions (weak keys).
  local PX = { list = setmetatable({}, { __mode = "k" }), BIAS = 0.25,
    boxes = setmetatable({}, { __mode = "k" }) }

  -- The screen's height in pixels, read once and again after the client
  -- says the screen or the UI scale changed.
  function PX.Screen()
    local h = PX.H
    if not h then
      h = 768
      if type(GetPhysicalScreenSize) == "function" then
        local _, ph = GetPhysicalScreenSize()
        if type(ph) == "number" and ph > 0 then h = ph end
      end
      PX.H = h
    end
    return h
  end

  -- How many screen pixels a unit is where `tex` draws (Theme.OnePixel's
  -- rule, inverted).
  function PX.Of(tex)
    local parent = tex:GetParent()
    local s = parent and type(parent.GetEffectiveScale) == "function" and parent:GetEffectiveScale()
    if type(s) ~= "number" or s <= 0 then return 1 end
    return s * PX.Screen() / 768
  end

  -- Its anchor as given, a quarter pixel right and down.
  function PX.Put(tex)
    local b = PX.BIAS / (tex.__pbPx or 1)
    PX.Raw(tex, tex.__pbAt, tex.__pbRel or tex:GetParent(), tex.__pbRelAt or tex.__pbAt,
      (tex.__pbAx or 0) + b, (tex.__pbAy or 0) - b)
  end

  -- The texture's own SetPoint: (point), (point, x, y), (point, relativeTo
  -- [, relativePoint [, x, y]]).
  function PX.SetPoint(tex, point, a, b, c, d)
    if type(a) == "number" then a, b, c, d = nil, nil, a, b end
    tex.__pbAt, tex.__pbRel, tex.__pbRelAt, tex.__pbAx, tex.__pbAy = point, a, b, c, d
    PX.Put(tex)
  end

  -- How far down, in screen pixels, PX.Put sets `tex` from its anchor (0
  -- for a glyph not of the small family): a caller that places a glyph's
  -- top on a pixel it has worked out takes it back (Rows.IconTop).
  function Theme.GlyphBias(tex)
    return (tex and tex.__pbPixel) and PX.BIAS or 0
  end

  -- Sized for the scale it draws at; nothing when that has not moved.
  function PX.Fit(tex)
    local p = PX.Of(tex)
    if tex.__pbPx == p then return end
    tex.__pbPx = p
    local g = tex.__pbSpec
    local n = math.floor(p + 0.5)
    if n < 1 then n = 1 end
    -- Exactly n pixels a unit, near one as well (the game's UI scale 0.71
    -- on a 1080-line screen is 0.9984 pixels a unit, where a 16-unit glyph
    -- left at 16 units is 15.97 pixels and no edge of it is on the grid);
    -- only float dust is let be.
    local k = n / p
    if math.abs(k - 1) < 1e-6 then k = 1 end
    tex:SetSize(g.w * k, g.h * k)
    if tex.__pbAt then PX.Put(tex) end
    PX.Filter(tex, n == 1 and "LINEAR" or "NEAREST")
    -- What is sized from it follows (a title glyph's holder: TITLE.Fitted).
    if tex.__pbFitted then tex.__pbFitted(tex) end
  end

  -- The glyph and its halo copies (Theme.PaintGlyphHalo) sampled with
  -- `filter`; nothing when they already are. The art and its crop set again
  -- with it, as SetTexture takes the filter only with the file.
  function PX.Filter(tex, filter)
    if tex.__pbFilter == filter then return end
    tex.__pbFilter = filter
    local g = tex.__pbSpec
    tex:SetTexture(g.file, "CLAMP", "CLAMP", filter)
    tex:SetTexCoord(g.l, g.r, g.t, g.b)
    local halo = tex.__pbHalo
    if halo then
      for i = 1, #halo do
        halo[i]:SetTexture(g.file, "CLAMP", "CLAMP", filter)
        halo[i]:SetTexCoord(g.l, g.r, g.t, g.b)
      end
    end
  end

  -- Every pixel glyph measured against the scale it draws at now.
  function Theme.RefitGlyphs()
    for tex in pairs(PX.list) do PX.Fit(tex) end
    for box in pairs(PX.boxes) do PX.FitBox(box) end
    -- And the rarity edges, on the same changes of scale.
    Theme.QualityRefit()
    -- The seated glyphs on the pixels their cells stand on now (a window
    -- shown where it was not before; Theme.SeatGlyph).
    Theme.ReseatGlyphs()
  end

  -- Theme.PixelBox(region, w, h): `region` (a button of the game's art the
  -- look keeps, such as the Blizzard look's close button) w by h units, each
  -- way to the nearest whole screen pixel at the scale it draws at, one at
  -- least, and again whenever that scale moves (Theme.RefitGlyphs), so its
  -- art's edges stand on the pixel grid together. Its anchor is the
  -- caller's. Nothing is allocated after the first call.
  function Theme.PixelBox(region, w, h)
    if not (region and type(region.SetSize) == "function") then return end
    region.__pbBoxW, region.__pbBoxH, region.__pbBoxS = w, h, nil
    PX.boxes[region] = true
    PX.FitBox(region)
  end

  function PX.FitBox(region)
    local s = type(region.GetEffectiveScale) == "function" and region:GetEffectiveScale() or 1
    if region.__pbBoxS == s then return end
    region.__pbBoxS = s
    local px = Theme.OnePixel(region)
    region:SetSize(max(1, floor(region.__pbBoxW / px + 0.5)) * px, max(1, floor(region.__pbBoxH / px + 0.5)) * px)
  end

  function PX.Forget()
    PX.H = nil
    Theme.RefitGlyphs()
  end

  -- Its art and filter are set by its first PX.Fit.
  function PX.Adopt(tex)
    if not PX.Raw then PX.Raw = tex.SetPoint end
    tex.SetPoint = PX.SetPoint
    tex.__pbPixel = true
    PX.list[tex] = true
    if not PX.watch and type(CreateFrame) == "function" then
      local w = CreateFrame("Frame")
      w:RegisterEvent("UI_SCALE_CHANGED")
      w:RegisterEvent("DISPLAY_SIZE_CHANGED")
      w:SetScript("OnEvent", PX.Forget)
      PX.watch = w
    end
  end

  function Theme.Glyph(parent, name, size, layer)
    local g = GLYPHS[name]
    if not g or not parent or type(parent.CreateTexture) ~= "function" then return nil end
    -- A glyph drawn twice, each master for its size: the large one from
    -- `large.from` units up.
    local big = g.large
    if big and (tonumber(size) or g.h) >= big.from then g = big end
    local tex = parent:CreateTexture(nil, layer or "ARTWORK")
    size = tonumber(size)
    local pixel = g.px and (not size or size == g.h)
    if pixel then
      PX.Adopt(tex)
    elseif g.wrap then
      tex:SetTexture(g.file, g.wrap, g.wrap)
    else
      tex:SetTexture(g.file)
    end
    tex:SetTexCoord(g.l, g.r, g.t, g.b)
    local k = 1
    if size and size > 0 then k = size / (g.h - 2 * (g.pad or 0)) end
    tex:SetSize(g.w * k, g.h * k)
    if tex.SetSnapToPixelGrid then tex:SetSnapToPixelGrid(true) end
    if tex.SetTexelSnappingBias then tex:SetTexelSnappingBias(0) end
    -- The art it was made from, for a turn of it (Theme.TurnGlyph).
    tex.__pbSpec = g
    if pixel then PX.Fit(tex) end
    return tex
  end

  -- A glyph made by Theme.Glyph shows the art of `name` instead: the two
  -- masters must be the same kind (the sort cell's pair, the every-character
  -- toggle's pair). Its anchor and tint stay; the file and its crop are
  -- set, and nothing at all when it already shows that art. A pixel glyph
  -- (`px`) whose new master is another size is sized for it, as Theme.Glyph
  -- sizes one, on the same anchor (the toggle's 14-unit figure and 16-unit
  -- pair, centred, so the centre holds); any other keeps its size. Nothing
  -- is allocated.
  function Theme.SetGlyphArt(tex, name)
    local g = GLYPHS[name]
    if not (tex and g) or tex.__pbSpec == g then return end
    local was = tex.__pbSpec
    tex.__pbSpec = g
    if tex.__pbPixel and was and (was.w ~= g.w or was.h ~= g.h) then
      -- PX.Fit measures again from nothing: the size, the anchor's quarter
      -- pixel and the filter with the art.
      tex.__pbPx, tex.__pbFilter = nil, nil
      PX.Fit(tex)
    elseif tex.__pbPixel then
      -- PX.Filter sets the art with the filter it is drawn with now.
      local filter = tex.__pbFilter or "LINEAR"
      tex.__pbFilter = nil
      PX.Filter(tex, filter)
      -- A seated glyph by its new art's ink (PX.Fit does it on the branch
      -- above).
      if tex.__pbSeat then Theme.SeatGlyph(tex) end
    else
      tex:SetTexture(g.file)
      tex:SetTexCoord(g.l, g.r, g.t, g.b)
    end
  end

  -- Theme.SeatGlyph(tex, cell): a glyph of the small family (`px`, drawn at
  -- its master's size) anchored by CENTER on `cell` so that its ink stands
  -- in the middle of the cell's inner box, on whole screen pixels: the
  -- search bar's three marks (the every-character figure, the sort, the
  -- one-bag pouch), Mail Memory's sort, the title bars' cog and arrange key
  -- (MailboxUI's BuildOptionsButton, Arrange's key), the Mail tab's History
  -- clock, and the Send tab's Sent clock, Manage Recipients key and pin.
  -- One rule for all of them:
  --   * The ink is taken in the glyph's own pixels at the whole number of
  --     pixels a unit it is drawn at (PX.Fit): `ink1` at one, `ink2` beyond,
  --     its edges out to whole pixels. A glyph with no ink box is taken by
  --     its texture (by its `ink` columns across, where given): placed as
  --     a glyph anchored by its middle was. Its middle's distance from the
  --     texture's middle, in pixels, is turned into units at the scale it
  --     draws at, so it is the same pixels at every scale.
  --   * The inner box is the cell less what a look draws inside its edges.
  --     Every look draws the same on opposite sides (a one-unit divider or
  --     edge, a rim top and foot alike), but for the Blizzard look's cell at
  --     a field's outer end, whose rim is wider than the divider at its
  --     left: the look names that as `cell.__pbInDX`, units the inner box's
  --     middle stands right of the cell's (Skin_Blizzard's PaintSeg), and
  --     `cell.__pbInDY` up (the Sent clock on the red button's face,
  --     Skin_Blizzard's CentreGlyph). A key seated in its first
  --     `cell.__pbSeatW` units is anchored by its left edge (the arrange
  --     key, which widens into Done with its mark put away).
  --   * The glyph stands a whole number of screen pixels from the cell's
  --     middle, the whole number nearest that place, and PX.Put's quarter
  --     pixel right and down is taken back exactly. The seat decides the
  --     pixel itself: the client draws a glyph where it is put (its texel
  --     snapping bias is 0, Theme.Glyph), so a glyph left between two
  --     pixels for the client to round is drawn between them, every row of
  --     its art blended half into the next (seen in the game, 2026-12-06:
  --     every mark of the search bar half a pixel low and soft, its bars a
  --     grey row over a white one). On a cell whose middle is on the pixel
  --     grid, as a field's 24-unit cells are at one pixel a unit, the glyph
  --     is on whole pixels, texel for texel. The one exception asked for:
  --     a glyph's `subPx` (Theme.GLYPHS), set under its whole pixel after
  --     the rounding, left between two on purpose and soft that way.
  --     Where the room left over is an odd number of pixels, the odd pixel
  --     goes under the mark and before it: it sits high (as the figure's
  --     head beside the sort mark's top was judged in the game) and to the
  --     right.
  --   * The cell is taken where it stands on the screen (PX.Rect: its own
  --     rect, a frame of Postbox's own), not only where its middle would be
  --     on a scale of whole pixels a unit. Where a unit is not a whole
  --     number of pixels (the game's own UI scale, 1.2 pixels a unit on a
  --     1440-line screen, where EllesmereUI's is exactly one), a cell's
  --     edges and middle fall between pixels, wherever the window stands.
  --     A look draws the cell's edges on the pixels nearest them, so the
  --     glyph is centred between those two drawn edges, and its own edges
  --     are put on whole screen pixels by the seat, the one rounding, the
  --     tie up and right as above: nothing is left between two pixels for
  --     the client to round a second time (seen in the game, 2026-12-06,
  --     at 1.2 pixels a unit: the sort mark and the pouch two pixels nearer
  --     the top of the bar than its foot, the pouch two nearer the rim than
  --     the divider, where the room allowed them even). Where the cell's
  --     edges are on whole pixels already (EllesmereUI's scale, a window on
  --     the grid) this is the rule above, pixel for pixel. Where the cell
  --     has no rect yet (not laid out) its middle is taken to be on the
  --     grid, as before, and it is seated again on the next of the moments
  --     below.
  -- Seated again whenever the art or the scale moves (Theme.SetGlyphArt,
  -- PX.Fit through `__pbFitted`), when a window of Postbox's own is shown
  -- (Theme.RefitGlyphs), let go after a drag or a resize (Lib/UI/Window's
  -- Helpers, through Theme.ReseatGlyphs), when a search box's cells are
  -- taken in or out (its search.SetJoined), when a style seats the cog on
  -- its title strip (MailboxUI's UI.SeatCog), when the Sent clock is
  -- joined or parted (SendTab's PlaceSentClock) and when the History plate
  -- moves along its row outside a collect run (CollectTab's
  -- RV.HistoryMoved), and set only when the place moved. (A search box stands by its right end, where its cells are, so
  -- a box sized by its row does not move them.) Never per frame, and never
  -- on a list refresh or a collect run. Nothing is allocated. `cell` is
  -- given once; nil re-seats.
  -- seats: every glyph seated so far (weak keys), for Theme.ReseatGlyphs.
  PX.seats = setmetatable({}, { __mode = "k" })

  -- A number from a frame of Postbox's own, or nil where it is not a plain
  -- number (not laid out; a secret value, never compared or computed with).
  function PX.Num(v)
    if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
    if type(v) ~= "number" or v ~= v then return nil end
    return v
  end

  -- `region`'s rect in screen pixels from the screen's bottom left: left,
  -- right, bottom, top; nil where it has none yet.
  function PX.Rect(region)
    if type(region.GetRect) ~= "function" or type(region.GetEffectiveScale) ~= "function" then return nil end
    local l, b, w, h = region:GetRect()
    l, b, w, h = PX.Num(l), PX.Num(b), PX.Num(w), PX.Num(h)
    local s = PX.Num(region:GetEffectiveScale())
    if not (l and b and w and h and s) or s <= 0 then return nil end
    local k = s * PX.Screen() / 768
    return l * k, (l + w) * k, b * k, (b + h) * k
  end

  function Theme.SeatGlyph(tex, cell)
    if not tex then return end
    if cell then
      tex.__pbSeat = cell
      tex.__pbFitted = Theme.SeatGlyph
      PX.seats[tex] = true
    end
    cell = tex.__pbSeat
    if not cell then return end
    local g = tex.__pbSpec
    local dx, dy = cell.__pbInDX or 0, cell.__pbInDY or 0
    local sw = cell.__pbSeatW
    local p = tex.__pbPx
    if tex.__pbPixel and g and p and p > 0 then
      local n = floor(p + 0.5)
      if n < 1 then n = 1 end
      local w, h = g.w * n, g.h * n
      -- The ink's edges in the glyph's pixels, its middle from the
      -- texture's middle (right and down). A glyph without an ink box is
      -- seated by its texture (its `ink` columns across, where given), as
      -- a glyph anchored by its middle stood.
      local l, t, r, b
      if g.ink1 then
        local ink = (n == 1 or not g.ink2) and g.ink1 or g.ink2
        local m = (ink == g.ink1) and 1 or n
        local k = (ink == g.ink1) and n or 1
        l, t = floor(ink[1] * m) * k, floor(ink[2] * m) * k
        r, b = ceil(ink[3] * m) * k, ceil(ink[4] * m) * k
      else
        local ink = g.ink
        l, r = (ink and ink[1] or 0) * n, (ink and ink[2] or g.w) * n
        t, b = 0, h
      end
      local L, R, B, T = PX.Rect(cell)
      -- A key seated in its first `__pbSeatW` units (the arrange key,
      -- which widens to the right into Done): that part's right edge.
      if L and sw then R = L + sw * p end
      -- Up and down, a cell smaller than the row it stands in (the search
      -- box's 14-unit figure button) is seated by the row's edges, the
      -- ones drawn (`__pbSeatRow`, the box): so the figure and the marks
      -- beside it round the same way, their feet on one row.
      local rowB, rowT = B, T
      local row = cell.__pbSeatRow
      if L and row then
        local _, _, b2, t2 = PX.Rect(row)
        if b2 then rowB, rowT = b2, t2 end
      end
      if L then
        -- The glyph's left edge and top on whole screen pixels: its ink's
        -- middle on the middle of the cell's edges as drawn (each on its
        -- nearest pixel), the look's inner-box lean with it, `downPx`
        -- under it, to the nearest whole pixel, a tie up and right; then
        -- `subPx` under that pixel, left between two (the pouch's trial).
        -- Then the anchor from the cell's true middle, and PX.Put's
        -- quarter pixel taken back.
        local x = floor((floor(L + 0.5) + floor(R + 0.5)) / 2 + dx * p - (l + r) / 2 + 0.5)
        local y = floor((floor(rowB + 0.5) + floor(rowT + 0.5)) / 2 + dy * p + (t + b) / 2 - (g.downPx or 0) + 0.5) - (g.subPx or 0)
        dx = (x + w / 2 - (L + R) / 2 - PX.BIAS) / p
        dy = (y - h / 2 - (B + T) / 2 + PX.BIAS) / p
      else
        -- Its true place in pixels right and up of the cell's middle (the
        -- look's inner-box lean with it; `downPx`, whole screen pixels the
        -- glyph stands under that place, the figures'), to the nearest
        -- whole pixel, a tie up and right, `subPx` under that; then
        -- PX.Put's quarter pixel taken back.
        local x = floor(dx * p - ((l + r) / 2 - w / 2) + 0.5)
        local y = floor((t + b) / 2 - h / 2 + dy * p - (g.downPx or 0) + 0.5) - (g.subPx or 0)
        dx = (x - PX.BIAS) / p
        dy = (y + PX.BIAS) / p
      end
    end
    if tex.__pbSeatX == dx and tex.__pbSeatY == dy and tex.__pbSeatOn == cell then return end
    tex.__pbSeatX, tex.__pbSeatY, tex.__pbSeatOn = dx, dy, cell
    tex:ClearAllPoints()
    if sw then
      tex:SetPoint("CENTER", cell, "LEFT", sw / 2 + dx, dy)
    else
      tex:SetPoint("CENTER", cell, "CENTER", dx, dy)
    end
  end

  -- Every seated glyph seated again where its cell stands now (a window
  -- shown, let go after a drag or a resize, a search box's cells moved):
  -- a handful of glyphs, each set only where its place moved.
  function Theme.ReseatGlyphs()
    for tex in pairs(PX.seats) do Theme.SeatGlyph(tex) end
  end

  -- A glyph in the accent's icon tone (Theme.GetAccentTone "icon"), kept
  -- in it: tinted now, and again by every
  -- Theme.RepaintAccentIcons -- an accent moved, the host's looks, the
  -- palette or the strip under it. Weak-keyed, so a texture let go is
  -- forgotten; nothing is made per paint.
  local accentGlyphs = setmetatable({}, { __mode = "k" })

  -- Taken into the accent's keeping, a glyph leaves the palette's: a token or
  -- grey it wore before (a tile's disabled grey) is forgotten, so a palette
  -- repaint (Theme.RepaintTracked) never paints it back over the accent.
  function Theme.TintAccentGlyph(tex)
    if not tex then return end
    accentGlyphs[tex] = true
    if track then track.tint[tex] = nil; track.grey[tex] = nil end
    tex:SetVertexColor(Theme.GetAccentTone("icon"))
  end

  function Theme.RepaintAccentGlyphs()
    local r, g, b = Theme.GetAccentTone("icon")
    for tex in pairs(accentGlyphs) do tex:SetVertexColor(r, g, b) end
  end

  -- A glyph no longer kept in the accent (a tile whose list is off wears
  -- the disabled grey): forgotten here, so a repaint leaves it as it was set.
  function Theme.ReleaseAccentGlyph(tex)
    if tex then accentGlyphs[tex] = nil end
  end

  -- A window's glyph on its title bar (Mail Memory, Character Groups,
  -- Manage Recipients: `memory`, `groups`, `recipients`), its small
  -- master left of the title, the two laid out as the house lays a title
  -- out: centred where the look centred the title, as one group, the title
  -- moved right by half a 12-unit glyph and its gap and the glyph standing
  -- that gap before the title's first letter. It wears the title's own ink,
  -- whatever the look gave it (white, the Light ink, the game's gold),
  -- taken again whenever the title is given a colour; chrome, never the
  -- accent. On a child frame of the window over its bar, so no skin's pass
  -- over the window's own textures (ElvUI's strip, EllesmereUI's fade)
  -- reaches it, and it takes no mouse: the bar still drags the window.
  --
  -- It gives way, never the title: measured whenever the title's words,
  -- face or the window's width move (and on each open), the group must
  -- stand clear, by TITLE.CLEAR, of everything else on the bar -- the cog
  -- and the arrange key (lit Done included) on the left, the close button
  -- on the right, any other control a window puts there -- and the title
  -- must not be cut short; where it cannot, the glyph hides and the title
  -- stands alone where the look put it. Nothing is made after the first
  -- call, and nothing runs but on those changes.
  -- The glyph at its own master's size (memory, groups and recipients all
  -- 16 units square) and 6 before the first letter. The title moves right by
  -- half of a 12-unit glyph and its gap, 9 units, whichever glyph it wears,
  -- so the words stand where they always stood: the pair is centred for a
  -- 12, and a 16 reaches its 4 units further out, not into the gap.
  local TITLE = { GAP = 6, CLEAR = 8, SIZE = 12, pts = {} }

  -- The title's anchors, as the look set them, moved right by `shift`
  -- (the shift it carries already taken off first: frame.__pbTitleShift).
  function TITLE.Shift(frame, title, shift)
    local was = frame.__pbTitleShift or 0
    if was == shift then return end
    local pts, n = TITLE.pts, title:GetNumPoints()
    for i = 1, n do
      local p, rel, rp, x, y = title:GetPoint(i)
      local k = 5 * (i - 1)
      pts[k + 1], pts[k + 2], pts[k + 3], pts[k + 4], pts[k + 5] = p, rel or frame, rp or p, x or 0, y or 0
    end
    title:ClearAllPoints()
    for i = 1, n do
      local k = 5 * (i - 1)
      title:SetPoint(pts[k + 1], pts[k + 2], pts[k + 3], pts[k + 4] - was + shift, pts[k + 5])
    end
    for i = 1, 5 * n do pts[i] = nil end
    frame.__pbTitleShift = shift
  end

  -- What stands on the bar beside the title: of the window's shown child
  -- frames whose height spans the title's middle and which are narrower
  -- than half the window (a shell, an inset or a strip spans it), the
  -- rightmost edge of those wholly left of `centre` and the leftmost of
  -- those wholly right of it, in units from the window's left.
  function TITLE.Claims(frame, holder, fl, fw, centre, y, ...)
    local left, right = 0, fw
    for i = 1, select("#", ...) do
      local c = select(i, ...)
      if c ~= holder and c:IsShown() then
        local l, r, t, b = c:GetLeft(), c:GetRight(), c:GetTop(), c:GetBottom()
        if l and r and t and b and t >= y and b <= y and (r - l) < fw / 2 then
          l, r = l - fl, r - fl
          if r <= centre and r > left then left = r end
          if l >= centre and l < right then right = l end
        end
      end
    end
    return left, right
  end

  -- -> whether the glyph shows.
  function Theme.LayoutTitleGlyph(frame)
    local holder = frame and frame.__pbTitleGlyph
    local title = frame and frame.TitleText
    if not (holder and title) then return false end
    -- The holder as large as its glyph is now: PX.Fit sizes the glyph again
    -- when the scale it draws at moves.
    local gw, gh = holder.glyph:GetSize()
    if gw ~= holder:GetWidth() or gh ~= holder:GetHeight() then holder:SetSize(gw, gh) end
    local gap = TITLE.GAP
    local shift = floor((TITLE.SIZE + gap) / 2 + 0.5)
    local was = frame.__pbTitleShift or 0
    local w = Theme.TextWidth(title)
    local box = title:GetWidth() or 0
    local fl, fw = frame:GetLeft(), frame:GetWidth() or 0
    local tl, tr, tt, tb = title:GetLeft(), title:GetRight(), title:GetTop(), title:GetBottom()
    local fits = w > 0 and fl ~= nil and tl ~= nil and tt ~= nil
    -- A title cut short already has no room to give.
    if fits and box > 0 and w > box + 0.5 then fits = false end
    local left = (title.GetJustifyH and title:GetJustifyH() == "LEFT") and true or false
    if fits then
      -- Where the look centred it: its middle now, less the shift it carries.
      local centre = (tl + tr) / 2 - was - fl
      local y = (tt + tb) / 2
      local lo, hi = TITLE.Claims(frame, holder, fl, fw, centre, y, frame:GetChildren())
      local first = left and (tl - was - fl) or (centre - w / 2)
      if left then
        fits = first - gap - gw >= lo + TITLE.CLEAR and first + w <= hi - TITLE.CLEAR
        shift = 0
      else
        -- The words from centre + shift - w / 2, the glyph and its gap
        -- before them.
        local from = centre + shift - w / 2
        fits = from - gap - gw >= lo + TITLE.CLEAR and from + w <= hi - TITLE.CLEAR
      end
    end
    if not fits then
      TITLE.Shift(frame, title, 0)
      holder:Hide()
      return false
    end
    TITLE.Shift(frame, title, shift)
    -- Its right edge the gap before the first letter, on a whole pixel, and
    -- its top on a whole unit under the window's: level with the title's
    -- middle, or half a unit under it where that middle is on half a unit
    -- (a title centred on the Postbox style's 25-unit strip).
    local px = Theme.OnePixel(holder)
    local dy = 0
    local ft = frame:GetTop()
    if ft then
      local off = ft - (tt + tb) / 2 - holder:GetHeight() / 2
      dy = off - floor(off + 0.5)
    end
    holder:ClearAllPoints()
    if left then
      holder:SetPoint("RIGHT", title, "LEFT", -floor(gap / px + 0.5) * px, dy)
    else
      holder:SetPoint("RIGHT", title, "CENTER", -floor((w / 2 + gap) / px + 0.5) * px, dy)
    end
    holder:Show()
    return true
  end

  -- The title was given a colour: the glyph takes it.
  function TITLE.Ink(title)
    local holder = title.__pbTitleGlyph
    if not holder then return end
    local r, g, b, a = title:GetTextColor()
    if type(r) == "number" then holder.glyph:SetVertexColor(r, g, b, a or 1) end
  end

  -- The title's words or face moved: laid out again, and its ink taken (a
  -- font object carries a colour).
  function TITLE.Moved(title)
    local holder = title.__pbTitleGlyph
    if not holder then return end
    Theme.LayoutTitleGlyph(holder:GetParent())
    TITLE.Ink(title)
  end

  function TITLE.Relay(self) Theme.LayoutTitleGlyph(self) end

  -- The glyph was sized for a new scale (PX.Fit): a shown window lays it
  -- out again; a hidden one does on its next show.
  function TITLE.Fitted(glyph)
    local frame = glyph:GetParent():GetParent()
    if frame and frame:IsShown() then Theme.LayoutTitleGlyph(frame) end
  end

  -- `frame`'s title bar takes the glyph `name` (a Theme.GLYPHS key), at
  -- its own master's size. Once per window, after its look and the bar's
  -- other controls are in place. -> the holder, or nil.
  function Theme.TitleGlyph(frame, name)
    local title = frame and frame.TitleText
    if not (title and GLYPHS[name]) or frame.__pbTitleGlyph then return frame and frame.__pbTitleGlyph end
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetFrameLevel(frame:GetFrameLevel() + 20)
    local glyph = Theme.Glyph(holder, name, GLYPHS[name].h, "OVERLAY")
    if not glyph then return nil end
    glyph:SetPoint("CENTER")
    holder:SetSize(glyph:GetSize())
    holder.glyph = glyph
    glyph.__pbFitted = TITLE.Fitted
    holder:Hide()
    frame.__pbTitleGlyph, title.__pbTitleGlyph = holder, holder
    if type(hooksecurefunc) == "function" then
      hooksecurefunc(title, "SetTextColor", TITLE.Ink)
      hooksecurefunc(title, "SetText", TITLE.Moved)
      hooksecurefunc(title, "SetFont", TITLE.Moved)
      hooksecurefunc(title, "SetFontObject", TITLE.Moved)
    end
    frame:HookScript("OnShow", TITLE.Relay)
    frame:HookScript("OnSizeChanged", TITLE.Relay)
    -- The arrange key widens into Done while a window arranges.
    local key = frame.ArrangeButton
    if key and type(key.HookScript) == "function" then
      key:HookScript("OnSizeChanged", function() Theme.LayoutTitleGlyph(frame) end)
    end
    TITLE.Moved(title)
    return holder
  end

  -- A glyph that turns half round and back: the caret of a button whose
  -- menu opens under it (the options' Reset to defaults) points down while
  -- the menu is open and back up once it closes. A short eased turn, an
  -- AnimationGroup's Rotation, as the addon's other motion is: nothing runs
  -- between turns, and nothing is made after the first. Opening turns it
  -- clockwise, closing back the other way. Each turn starts from the
  -- glyph as it shows -- its art drawn the way up it was left (the
  -- texture's coordinates, top and bottom swapped for down) -- and its end
  -- draws the art the new way up as the rotation lets go, so it rests with
  -- no transform held. A glyph out of sight turns at once, and so does one
  -- given `now` (a glyph set the way it rests as it is made: drawn so, no
  -- turn seen).
  local TURN = { TIME = 0.15 }

  -- The art drawn the way the glyph now points.
  function TURN.Draw(tex)
    local g = tex.__pbSpec
    if tex.__pbDown then
      tex:SetTexCoord(g.l, g.r, g.b, g.t)
    else
      tex:SetTexCoord(g.l, g.r, g.t, g.b)
    end
  end

  -- The turn ended.
  function TURN.Landed(group)
    TURN.Draw(group.__pbTex)
  end

  function TURN.Group(tex, degrees)
    local group = tex:CreateAnimationGroup()
    local spin = group:CreateAnimation("Rotation")
    spin:SetDegrees(degrees)
    spin:SetDuration(TURN.TIME)
    spin:SetSmoothing("IN_OUT")
    if spin.SetOrigin then spin:SetOrigin("CENTER", 0, 0) end
    group.__pbTex = tex
    group:SetScript("OnFinished", TURN.Landed)
    return group
  end

  -- tex (from Theme.Glyph), down -> the glyph turned to point down (true)
  -- or back the way its art is drawn; `now`, landed at once, unseen.
  function Theme.TurnGlyph(tex, down, now)
    local g = tex and tex.__pbSpec
    if not g or type(tex.CreateAnimationGroup) ~= "function" then return end
    down = down and true or false
    if (tex.__pbDown or false) == down then return end
    -- A turn under way is cut short at its end, and the new one starts
    -- from there.
    local turn = tex.__pbTurn
    if turn then
      turn.down:Stop()
      turn.up:Stop()
    end
    if now or not tex:IsVisible() then
      -- Landed at once; the turn's animations are made only for a turn
      -- that is seen.
      tex.__pbDown = down
      TURN.Draw(tex)
      return
    end
    if not turn then
      -- Clockwise to point down (SetDegrees turns counter-clockwise).
      turn = { down = TURN.Group(tex, -180), up = TURN.Group(tex, 180) }
      tex.__pbTurn = turn
    end
    -- The way it points now, as drawn art.
    TURN.Draw(tex)
    tex.__pbDown = down
    if down then turn.down:Play() else turn.up:Play() end
  end
end

-------------------------------------------------------------
-- The favourite star
--
-- The auction house's pair when the client has it: a filled gold star for on, a
-- hollow outline for off, so the two states differ in SHAPE first and colour
-- second -- which survives both a dim host UI and a colour-blind eye. The
-- legacy `FavoritesIcon` is one star only, so there the off state falls back to
-- colour.
--
-- Neither state is ever faded. "Not a favourite" and "no favourites yet" are
-- ordinary states of a working control, and a greyed-out icon cannot be told
-- apart from a disabled one, a half-loaded one, or a bug.
--
-- Both recipient surfaces draw it -- the Send tab's contact bar and the
-- recipient manager -- and they must agree, so the art, the probe and the tint
-- are all settled here rather than in either window.
-------------------------------------------------------------

local STAR_ATLAS   = { on = "auctionhouse-icon-favorite", off = "auctionhouse-icon-favorite-off" }
local STAR_TEXTURE = "Interface\\Common\\FavoritesIcon"
local STAR_EMPTY_TINT = ns.Core.UI.Theme.IconTints.starEmpty

local starAtlas, starProbed

local function StarAtlas()
  if not starProbed then
    starProbed = true
    -- Both or neither: an atlas star paired with the legacy outline would be
    -- two unrelated shapes in the same slot.
    if Theme.AtlasExists(STAR_ATLAS.on) and Theme.AtlasExists(STAR_ATLAS.off) then
      starAtlas = STAR_ATLAS
    end
  end
  return starAtlas
end

-- Owns the star's art AND its colour, because on this control the two states
-- are artwork rather than tint.
function Theme.SetStarArt(texture, filled)
  if not texture then return end
  filled = filled and true or false

  local atlas = StarAtlas()
  texture:SetDesaturated(false)
  texture:SetAlpha(1)

  if atlas then
    texture:SetAtlas(filled and atlas.on or atlas.off, false)
    if filled then
      texture:SetVertexColor(1, 1, 1, 1)
    else
      -- A cool near-white outline: unmistakably "not set" without reading as
      -- another shade of gold.
      -- On a light palette, its twin for paper (Theme.InkFor).
      local r, g, b = Theme.InkFor(STAR_EMPTY_TINT[1], STAR_EMPTY_TINT[2], STAR_EMPTY_TINT[3])
      texture:SetVertexColor(r, g, b, 1)
    end
    return
  end

  -- One star to work with, so the empty state falls back to colour: colourless
  -- but at full opacity. Fading it is what made it disappear.
  texture:SetTexture(STAR_TEXTURE)
  if filled then
    texture:SetVertexColor(1, 1, 1, 1)
  else
    texture:SetDesaturated(true)
    local r, g, b = Theme.InkFor(STAR_EMPTY_TINT[1], STAR_EMPTY_TINT[2], STAR_EMPTY_TINT[3])
    texture:SetVertexColor(r, g, b, 1)
  end
end

-- The unlit star shown as a control under the pointer, in every list that
-- offers one (Manage Recipients, the Send tab's picker and type-ahead). The
-- game's unlit star is a dark grey (80 of 255) that a vertex colour can only
-- darken, so on a hovered row's lighter wash it all but vanished: drawn
-- instead as a fill MASKED by that art, it is the art's shape in one solid
-- colour at full strength. Two colours: the cool near-white the unlit star
-- is meant to wear (STAR_EMPTY_TINT) while the pointer is on its row, and a
-- light gold (#FFDE73, the lit star's family a step lighter) while it is on
-- the star itself, what a click would make it. Theme.InkFor makes each
-- right for a light palette.
Theme.STAR_HOVER = { 1.00, 0.87, 0.45 }

-- parent, size, layer -> the outline texture, made once with its row and
-- hidden (the caller places it where the star's art stands), or nil where
-- the client has no masks or no such art: Theme.PaintStarOutline then tints
-- the art itself.
function Theme.StarOutline(parent, size, layer)
  if type(parent.CreateMaskTexture) ~= "function" or not Theme.AtlasExists(STAR_ATLAS.off) then return nil end
  local outline = parent:CreateTexture(nil, layer or "ARTWORK", nil, 1)
  outline:SetSize(size, size)
  outline:Hide()
  local mask = parent:CreateMaskTexture()
  if not pcall(mask.SetAtlas, mask, STAR_ATLAS.off, false) then return nil end
  mask:SetAllPoints(outline)
  outline:AddMaskTexture(mask)
  return outline
end

-- icon, outline (or nil), gold -> the unlit star shown: the outline in the
-- near-white, or in the gold with `gold`, the art put away under it; without
-- an outline the art itself takes the colour. In Light the star without the
-- gold is the unlit art itself (Theme.SetStarArt), the near-black Manage
-- Recipients' stars wear at rest: the paper's twin of the near-white is
-- already that dark, so it needs no outline to read. Nothing is made.
function Theme.PaintStarOutline(icon, outline, gold)
  Theme.SetStarArt(icon, false)
  if lightPalette and not gold then
    if outline then outline:Hide() end
    icon:Show()
    return
  end
  local tint = gold and Theme.STAR_HOVER or STAR_EMPTY_TINT
  local r, g, b = Theme.InkFor(tint[1], tint[2], tint[3])
  if outline then
    outline:SetColorTexture(r, g, b, 1)
    outline:Show()
    icon:Hide()
  else
    icon:SetVertexColor(r, g, b, 1)
    icon:Show()
  end
end

-------------------------------------------------------------
-- Tile state
--
-- The category bars in the Send tab and the recipient manager are the same
-- control with different data behind them. What they share is the ORDER, which
-- is not arbitrary and which both files previously spelled out separately:
--
--   flagged, then selected -- SetPlateSelected is the one that honours a host
--   skin's __setSelectedOverride, and once that fires the skin owns the whole
--   visual, so nothing of ours may run after it;
--
--   the caption tint last of all, over the top of everything the factory just
--   painted, because it is the one fact the factory cannot know.
--
-- What they do NOT share is which tile counts as flagged or empty; that is data,
-- and each bar works it out from its own state before calling in.
-------------------------------------------------------------

-- One repaint, not two: the flag is recorded directly and SetPlateSelected does
-- the painting. That keeps the order honest -- the flag is already set when the
-- paint happens, and the call that may hand the whole visual to a host skin is
-- still the last thing to run -- while dropping the redundant intermediate
-- repaint both bars used to make on every tile.
function Theme.SetTileState(plate, selected, flagged)
  if not plate then return end
  plate.__pbFlagged = flagged and true or false
  Theme.SetPlateSelected(plate, selected)
end

-- Darkens a tile's caption, unconditionally -- the caller owns the predicate,
-- because "empty" means something different in each bar.
--
-- There is deliberately no undo. Every repaint re-applies the caption's normal
-- tone, so restoring is the factory's job; this is what has to run again AFTER
-- each repaint, which is why both bars call it from OnEnter and OnLeave as well
-- as from their style pass.
function Theme.DimCaption(plate)
  if plate and plate.Text then Theme.SetColor(plate.Text, "textDisabled") end
end

-- The empty-category rule both tile bars share, the Send tab's and Manage
-- Recipients': a tile whose category has nothing behind it has its caption
-- dimmed, unless it is the one whose list is open. The Send tab's star is
-- exempt (_isStar): its empty state is its own artwork, a hollow outline.
-- The plate's own paint (PaintPlate) asks this, so the dim survives every
-- repaint -- a hover, a selection, the sweep after a change of look -- in
-- every look; the bars still call DimEmptyTile after theirs, which repaints
-- nothing new.
function Theme.EmptyTile(tile)
  return (tile and tile._empty and not tile._active and not tile._isStar) and true or false
end

function Theme.DimEmptyTile(tile)
  if Theme.EmptyTile(tile) then Theme.DimCaption(tile) end
end

-- The count beside a tile's glyph. nil means "show no number at all", which is
-- the empty state: a bare "0" would be one more thing to read where the hollow
-- star has already said it.
Theme.CountCap = 99

function Theme.CountBadgeText(count)
  if not count or count <= 0 then return nil end
  if count > Theme.CountCap then return Theme.CountCap .. "+" end
  return tostring(count)
end

-- Window tabs. The names are kept because Core/MailboxUI.lua and both skin
-- files call them; each is the plate entry point above at the "tab" variant.
function Theme.CreateTab(name, parent)
  return Theme.CreatePlate(parent, "tab", name)
end

Theme.StyleTab = Theme.StylePlate

-- Postbox's own listeners for a window tab's selection -- a creative style's
-- lamp or seal (Core/Style_Goblin.lua, Style_Letters.lua) -- each called with
-- the tab and its state once the tab is painted. Registered by the style the
-- session wears; none at all for every other look.
local tabSelectedCallbacks = {}

function Theme.OnTabSelected(fn)
  if type(fn) == "function" then tabSelectedCallbacks[#tabSelectedCallbacks + 1] = fn end
end

function Theme.SetTabSelected(tab, selected)
  Theme.SetPlateSelected(tab, selected)
  for i = 1, #tabSelectedCallbacks do tabSelectedCallbacks[i](tab, selected) end
end

-- Dynamic tab captions (the Mail tab's inbox counts) go through here, never
-- through a bare Button:SetText. SetText re-applies the button's font-object
-- colour to its fontstring, which undoes what every skin backend did to that
-- label: EllesmereUI's engine and the compat shim hide it (alpha-0) behind a
-- mirror of their own -- SetText resurrects it UNDER the mirror and both
-- render -- and ElvUI recolours it in place -- SetText snaps it back to the
-- role colour. Re-running the selection pass hands the label straight back
-- to whoever owns it: the skin override re-skins (and the EllesmereUI
-- override re-hides), the house path repaints.
function Theme.SetTabText(tab, text)
  if not tab then return end
  if tab:GetText() == text then return end
  tab:SetText(text)
  Theme.SetPlateSelected(tab, tab.isSelected)
end

function Theme.ApplyTabBarBg(tabBar)
  if SharedTheme and SharedTheme.ApplyTabBarBackground then
    SharedTheme.ApplyTabBarBackground(tabBar)
  end
end

-------------------------------------------------------------
-- 8. Mail rows
--
-- Texture-based via the foundation layer's RowStyling, not backdrop-based.
--
-- `position` is the row's DISPLAYED position, not its inbox index: the list is
-- filtered by view mode, so striping by inbox index shows three identically
-- shaded rows in a row in the read view.
--
-- The state fields are still written because the hover handlers repaint through
-- RowStyling.Apply(row) -- the state form -- and would otherwise have nothing
-- to read. The paint itself goes through the direct form, which is what makes
-- this cheap enough to call on every re-bind of a pooled row.
-------------------------------------------------------------
function Theme.StyleMailRow(row, position, hovered)
  if not row then return end

  if not row._bg then
    row._bg = row:CreateTexture(nil, "BACKGROUND")
    row._bg:SetAllPoints()
  end
  row.bg = row._bg

  row._rowIndex = tonumber(position) or 0
  row._hovered = hovered and true or false

  if RowStyling and RowStyling.Apply then
    RowStyling.Apply(row, row._rowIndex, row._hovered)
  end
end

-- THE MAIL ROWS' OWN GROUND. A look may lay a ground of its own under the
-- mail rows (the Blizzard style's Row texture: the game's letter paper),
-- which the rest of its window does not stand on. Its rows' texts then take
-- inks of their own. The rows' code passes Theme.ROW as the ground of every
-- text it paints or writes (Theme.SetColor, Colorize, InkHex, Ink,
-- InkOnLight): nil in every other look -- the call it always made, at no
-- cost -- and "row" while a look's row inks are in force, when those five
-- answer the look's ink for the token (and the palette's for any other).
-- They do so as wrappers put in place here and taken away again, so a look
-- without row inks runs exactly the functions it always ran.
--   inks.Ink(token)   -> { r, g, b, a, hex = "rrggbb" }, or nil for the
--                        palette's own
--   inks.RGB(r, g, b) -> a colour that is no token (a class colour) on it
--   inks.light        -> dark ink on a light ground (text drawn clean)
-- Set by the look when its setting is resolved, never per paint. The look
-- that lays the ground also publishes Theme.RowGround(row, position), which
-- the mail binders call where it is there (nil otherwise).
Theme._rowInks = nil
Theme.ROW = nil
function Theme.SetRowInks(inks)
  Theme._rowInks = inks
  Theme.ROW = inks and "row" or nil
  local base = Theme._rowBase
  if inks and not base then
    base = { SetColor = Theme.SetColor, Colorize = Theme.Colorize, InkHex = Theme.InkHex, Ink = Theme.Ink,
      InkOnLight = Theme.InkOnLight }
    Theme._rowBase = base
    local function RowInk(token)
      local rows = Theme._rowInks
      return rows and rows.Ink(token) or nil
    end
    -- Kept off the accent's registry, so no accent repaint reaches it.
    function Theme.SetColor(region, token, ground)
      if ground ~= "row" then return base.SetColor(region, token, ground) end
      local e = RowInk(token)
      if not (e and region) then return base.SetColor(region, token, nil) end
      lifted[region] = nil
      if track then track.tint[region] = nil; track.grey[region] = nil end
      if type(region.SetTextColor) == "function" then
        accentTexts[region] = nil
        region:SetTextColor(e[1], e[2], e[3], e[4])
      elseif type(region.SetVertexColor) == "function" then
        region:SetVertexColor(e[1], e[2], e[3], e[4])
      end
    end
    function Theme.Colorize(token, text, ground)
      if ground ~= "row" then return base.Colorize(token, text, ground) end
      local e = RowInk(token)
      if not e then return base.Colorize(token, text, nil) end
      return "|cff" .. e.hex .. tostring(text or "") .. "|r"
    end
    function Theme.InkHex(token, ground)
      if ground ~= "row" then return base.InkHex(token, ground) end
      local e = RowInk(token)
      if not e then return base.InkHex(token, nil) end
      return e.hex
    end
    function Theme.Ink(token, ground)
      if ground ~= "row" then return base.Ink(token, ground) end
      local e = RowInk(token)
      if not e then return base.Ink(token, nil) end
      return e[1], e[2], e[3], e[4]
    end
    function Theme.InkOnLight(token, ground)
      if ground ~= "row" then return base.InkOnLight(token, ground) end
      local rows = Theme._rowInks
      return (rows and rows.light) and true or false
    end
  elseif not inks and base then
    Theme.SetColor, Theme.Colorize, Theme.InkHex, Theme.Ink, Theme.InkOnLight =
      base.SetColor, base.Colorize, base.InkHex, base.Ink, base.InkOnLight
    Theme._rowBase = nil
  end
end

-------------------------------------------------------------
-- 8a. A search box's clear button
--
-- A small × at the box's right end, there only while the box holds text: a
-- click empties it. Both windows' search boxes carry one; the caller places
-- it (left of the every-character toggle, where there is one).
-------------------------------------------------------------

local CLEAR_ATLASES = { "uitools-icon-close", "transmog-icon-remove" }

function Theme.AddClearButton(wrap, box)
  local btn = CreateFrame("Button", nil, wrap)
  btn:SetSize(12, 12)
  local atlas = Theme.FirstAtlas(CLEAR_ATLASES)
  if atlas then
    btn.Glyph = btn:CreateTexture(nil, "ARTWORK")
    btn.Glyph:SetAtlas(atlas, false)
    btn.Glyph:SetSize(9, 9)
    btn.Glyph:SetPoint("CENTER")
  else
    btn.Glyph = Theme.CreateText(btn, "value")
    btn.Glyph:SetPoint("CENTER")
    btn.Glyph:SetText("\195\151")
  end
  Theme.SetColor(btn.Glyph, "textSecondary")
  btn:SetScript("OnEnter", function(self) Theme.SetColor(self.Glyph, "textPrimary") end)
  btn:SetScript("OnLeave", function(self) Theme.SetColor(self.Glyph, "textSecondary") end)
  btn:SetScript("OnClick", function()
    box:SetText("")
    box:ClearFocus()
  end)
  btn:Hide()
  box:HookScript("OnTextChanged", function(self)
    btn:SetShown((self:GetText() or "") ~= "")
  end)
  return btn
end

-------------------------------------------------------------
-- 8a'. The search box
--
-- One construction for both windows' search boxes, the Mail tab's and Mail
-- Memory's, which had drifted apart as two copies (the text's inset, and
-- whether the placeholder moved with the text). The box and its placeholder,
-- the every-character toggle inside its right end, and the clear button left
-- of that. The caller anchors `search.Wrap` and says what a keystroke and a
-- toggle click do:
--   opts.onTextChanged(text)  after the placeholder has followed the text
--   opts.onToggle()           the toggle was clicked; its tooltip follows
--   opts.toggleTip(tooltip)   fills the toggle's tooltip for the current state
-- search.Place(withToggle) shows the toggle or not, and moves the clear button
-- and the text's right edge to suit; search.PaintToggle(on) is its tint.
-------------------------------------------------------------

local SEARCH_TEXT_INSET = 8
-- The every-character toggle's room from its cell's right end (the wrap's,
-- or a joined last cell's divider): six units, so the figures have air
-- before the edge. The clear button and the text stand 16 further in.
local SEARCH_TOGGLE_IN = 6

function Theme.CreateSearchBox(parent, width, height, placeholderText, opts)
  opts = opts or {}
  local search = {}

  local wrap = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  wrap:SetSize(width, height)
  Theme.StyleInput(wrap)
  -- Both host skins act on this tag; the inner box is left to the wrap.
  wrap.__postboxInputWrap = true

  local box = CreateFrame("EditBox", nil, wrap)
  box:SetAutoFocus(false)
  local font = Theme.FontObject and Theme.FontObject("bodySmall")
  if font then Theme.SetBoxFont(box, font) end
  Theme.SetColor(box, "textPrimary")
  box:SetPoint("TOPLEFT", wrap, "TOPLEFT", SEARCH_TEXT_INSET, -2)
  box.__postboxNoEditSkin = true
  -- A sender is at most a name and a realm; a subject at most 64.
  box:SetMaxLetters(64)

  local placeholder = Theme.CreateText(wrap, "placeholder")
  placeholder:SetPoint("TOPLEFT", wrap, "TOPLEFT", SEARCH_TEXT_INSET, -2)
  placeholder:SetJustifyH("LEFT")
  placeholder:SetJustifyV("MIDDLE")
  placeholder:SetText(placeholderText or "")

  wrap:SetScript("OnMouseDown", function() box:SetFocus() end)
  -- The house's one rule for Escape in a search box: with words in it the
  -- first press empties it and the second lets the keyboard go; an empty
  -- box lets go at once. Every search box takes it from here unless it sets
  -- its own (the Mail tab's, Mail Memory's and Manage Recipients' do, to
  -- the same rule), so the Character Groups' box agrees with them.
  box:SetScript("OnEscapePressed", function(self)
    if (self:GetText() or "") ~= "" then
      self:SetText("")
    else
      self:ClearFocus()
    end
  end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  box:SetScript("OnTextChanged", function(self)
    local text = self:GetText() or ""
    placeholder:SetShown(text == "")
    if opts.onTextChanged then opts.onTextChanged(text) end
  end)

  -- Every character's box, or the one on screen: one figure at rest, and
  -- one with another behind it in the accent while it is on -- where the
  -- picker beside the box wears one character's crest. The figures are the
  -- people pair's masters at their own sizes, centred on the 14-unit
  -- button: the one figure at 12, the pair at 14 (a size step under the
  -- marks beside them); the button is the hit area. It stands SEARCH_TOGGLE_IN from its cell's
  -- right end. White art, so the tint below is the whole colour, with
  -- nothing to desaturate.
  local all = CreateFrame("Button", nil, wrap)
  all:SetSize(14, 14)
  all:SetPoint("RIGHT", wrap, "RIGHT", -SEARCH_TOGGLE_IN, 0)
  all.icon = Theme.Glyph(all, "people", nil, "ARTWORK") or all:CreateTexture(nil, "ARTWORK")
  -- Its ink in the middle of the button, on the bar's middle line, as the
  -- sort's and the pouch's are in their cells (Theme.SeatGlyph): up and
  -- down by the box's own edges, as theirs are.
  all.__pbSeatRow = wrap
  Theme.SeatGlyph(all.icon, all)
  local function Tip(self)
    if not opts.toggleTip then return end
    Theme.TipBegin(self, "ANCHOR_TOPRIGHT")
    opts.toggleTip(GameTooltip)
    GameTooltip:Show()
  end
  all:SetScript("OnClick", function(self)
    if opts.onToggle then opts.onToggle() end
    -- The tooltip says what the next click does: it follows the click.
    if GameTooltip:IsOwned(self) then Tip(self) end
  end)
  all:SetScript("OnEnter", Tip)
  all:SetScript("OnLeave", function() GameTooltip:Hide() end)
  all:Hide()

  local clear = Theme.AddClearButton(wrap, box)

  -- On is the accent as text: the figures are a glyph at text size, and the
  -- text tone (4.5:1 on the selected plate, and on the sheet in a light
  -- palette) always reads stronger than off's ink at 0.45 -- which a raw
  -- accent (white on a light field) or the mark tone (a dark accent on a
  -- dark one) does not.
  function search.PaintToggle(on)
    local art = on and "people-on" or "people"
    -- Seated by the new figure's ink as it takes it (Theme.SeatGlyph).
    Theme.SetGlyphArt(all.icon, art)
    if on and Theme.GetAccentTone then
      all.icon:SetVertexColor(Theme.GetAccentTone("text"))
      all.icon:SetAlpha(1)
    else
      all.icon:SetVertexColor(Theme.InkFor(1, 1, 1))
      all.icon:SetAlpha(0.45)
    end
  end

  -- The clear button stands left of the toggle, or at the end without one,
  -- and the text (and its placeholder) stops short of both. All of it stands
  -- in the search's own cell: left of a joined last cell (search.Join), the
  -- wrap's right end otherwise.
  function search.Place(withToggle)
    search.toggled = withToggle and true or false
    all:SetShown(search.toggled)
    local endW = search.endW
    all:ClearAllPoints()
    all:SetPoint("RIGHT", wrap, "RIGHT", -SEARCH_TOGGLE_IN - endW, 0)
    local clearAt = withToggle and SEARCH_TOGGLE_IN + 16 or 4
    clear:ClearAllPoints()
    clear:SetPoint("RIGHT", wrap, "RIGHT", -clearAt - endW, 0)
    local inset = clearAt + 14
    box:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -inset - endW, 2)
    placeholder:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -inset - 2 - endW, 2)
    -- What the box takes either side of its placeholder, for a row that
    -- narrows the box and must leave the placeholder whole: the search's
    -- own cell's, a joined last cell not counted. A look that sets the
    -- text further in (the Blizzard style's magnifier) names its lead.
    wrap.__pbTextChrome = (wrap.__pbTextLead or SEARCH_TEXT_INSET) + inset + 2
  end

  -- search.Join(cell): a square plate (the sort) as the search's last cell,
  -- one plate in one ring, as History's clock is joined to Received and
  -- Sent: on the wrap at its right end, the wrap's height, its own ring put
  -- away for the wrap's (whatever a look paints the wrap with), and before
  -- it a single divider a unit wide, which is its first column -- the one
  -- its fill leaves -- and the search's last. The search's own cell is the
  -- wrap less `search.endW` (the cell less the shared column); the caller
  -- sizes the wrap. The cell keeps its own hover, selected look and clicks.
  -- search.SetJoined(on) takes the cell in or out of the ring (out, it is
  -- hidden and the search has the wrap to itself); search.PaintJoin() paints
  -- the divider in the wrap's ring, read where a look gives it one (the
  -- backdrop's edge), else the cell's plate ring at rest, as a joined
  -- ring's dividers are drawn. Made once; nothing per paint.
  function search.Join(cell)
    if not cell or search.cell then return end
    search.cell = cell
    Theme.JoinCell(wrap, cell)
    search.SetJoined(true)
  end

  function search.SetJoined(on)
    local cell = search.cell
    if not cell then return end
    on = on and true or false
    cell:SetShown(on)
    -- `endExtra`: the room of a cell joined after this one (the Mail tab's
    -- bag switch after its sort), which the search's own cell ends before too.
    search.endW = on and (max(0, (cell:GetWidth() or 0) - 1) + (search.endExtra or 0)) or 0
    search.Place(search.toggled)
    if on then search.PaintJoin() end
    -- A cell in or out moves the cells beside it (Theme.SeatGlyph).
    Theme.ReseatGlyphs()
  end

  function search.PaintJoin()
    Theme.PaintJoin(search.cell)
  end

  search.Wrap, search.Box, search.Placeholder = wrap, box, placeholder
  search.All, search.Clear = all, clear
  -- For a skin's walk, which meets the wrap: the search it belongs to.
  wrap.__pbSearch = search
  search.endW = 0
  search.PaintToggle(false)
  search.Place(false)
  return search
end

-- A plate joined to a field as its last cell (search.Join above; the Send
-- tab's Manage Recipients key on the To field): on `wrap` at its right
-- end, the wrap's height, its own ring put away for the wrap's, and a
-- divider a unit wide as its first column, painted by Theme.PaintJoin --
-- now, and each time the cell comes on screen, since a look may paint the
-- wrap's ring after the cell was built. The caller sets the cell's width.
-- `first`: the cell is the wrap's FIRST cell instead (the Send tab's Sent
-- clock on Send mail, a push button): at the wrap's left end, its divider
-- its last column, raised over the wrap and left on the parent its owner
-- gave it (a button's skins walk the button's children; the clock is its
-- panel's SentClock). The wrap is then a push button as wide as the pair,
-- so whatever a look draws round a button is one rim round both, and its
-- face is the rest of it: Theme.FitJoinFace keeps the caption centred there
-- and the button's own hover off the cell.
function Theme.JoinCell(wrap, cell, first)
  if not (wrap and cell) or cell.__pbDivider then return end
  local side = first and "LEFT" or "RIGHT"
  if first then
    cell:SetFrameLevel((wrap:GetFrameLevel() or 0) + 5)
  else
    cell:SetParent(wrap)
  end
  cell:ClearAllPoints()
  cell:SetPoint("TOP" .. side, wrap, "TOP" .. side, 0, 0)
  cell:SetPoint("BOTTOM" .. side, wrap, "BOTTOM" .. side, 0, 0)
  if cell._edge then cell._edge:Hide() end
  local line = cell:CreateTexture(nil, "BACKGROUND", nil, -1)
  line:SetWidth(1)
  side = first and "RIGHT" or "LEFT"
  line:SetPoint("TOP" .. side, cell, "TOP" .. side, 0, 0)
  line:SetPoint("BOTTOM" .. side, cell, "BOTTOM" .. side, 0, 0)
  cell.__pbDivider, cell.__pbJoinWrap = line, wrap
  cell:HookScript("OnShow", Theme.PaintJoin)
  if not first then
    -- The wrap's last cells in the order they were joined, which is the
    -- order they stand in from left to right: each joins at the right end,
    -- and the one before moves a cell in (the Mail tab's bag switch after
    -- its sort). Theme.JoinedNext / JoinedPrev read it.
    local cells = wrap.__pbJoinCells
    if not cells then
      cells = {}
      wrap.__pbJoinCells = cells
    end
    cells[#cells + 1] = cell
  end
  if first then
    wrap.__pbLeadCell = cell
    cell:HookScript("OnHide", Theme.PaintJoin)
    -- A look dresses the button after this: its face is fitted again the
    -- first time the pointer finds it after a look added regions.
    wrap:HookScript("OnEnter", Theme.FitJoinFace)
  end
end

-- The shown cell joined after `cell` on its wrap, or nil where `cell` is
-- the wrap's last shown cell: the cell that stands at the wrap's outer end.
-- Only the outer end is rounded where a look rounds a cell's end; a cell
-- with another after it is square at both sides, the two parted by the
-- one-unit divider alone, as the search and its first cell are. Nothing is
-- made.
function Theme.JoinedNext(cell)
  local wrap = cell and cell.__pbJoinWrap
  local cells = wrap and wrap.__pbJoinCells
  if not cells then return nil end
  local seen = false
  for i = 1, #cells do
    local c = cells[i]
    if c == cell then
      seen = true
    elseif seen and c:IsShown() then
      return c
    end
  end
  return nil
end

-- The shown cell joined before `cell` on its wrap (whose divider is the
-- column the two share), or nil where the search's own cell is before it.
function Theme.JoinedPrev(cell)
  local wrap = cell and cell.__pbJoinWrap
  local cells = wrap and wrap.__pbJoinCells
  if not cells then return nil end
  local prev
  for i = 1, #cells do
    local c = cells[i]
    if c == cell then return prev end
    if c:IsShown() then prev = c end
  end
  return nil
end

-- A button with a first cell (Theme.JoinCell's `first`): its face is the
-- button less the cell (less the column they share), or the whole button
-- while the cell is hidden. The caption is centred on the face, and every
-- texture a look lays on the button's HIGHLIGHT layer (its hover wash:
-- the Postbox style's, EllesmereUI's) starts at the face, so the pointer
-- on the button lights only the button's own part; the cell has its own.
-- Each texture's own left offset is kept. Refitted only when the cell is
-- shown or hidden or the button's regions changed; nothing is made.
function Theme.FitJoinFace(wrap)
  local cell = wrap and wrap.__pbLeadCell
  if not cell then return end
  -- `__pbLeadOff`: its owner stood the cell apart for now (the Send tab's
  -- clock under no style), and the face is the whole button.
  local lead = (cell:IsShown() and not wrap.__pbLeadOff) and math.max(0, (cell:GetWidth() or 0) - 1) or 0
  -- Never fitted and the face the whole button: left as it was built.
  if lead == 0 and wrap.__pbFaceLead == nil then return end
  local n = select("#", wrap:GetRegions())
  if wrap.__pbFaceLead == lead and wrap.__pbFaceN == n then return end
  wrap.__pbFaceLead, wrap.__pbFaceN = lead, n
  local label = type(wrap.GetFontString) == "function" and wrap:GetFontString() or nil
  if label then
    label:ClearAllPoints()
    label:SetPoint("CENTER", wrap, "CENTER", lead / 2, 0)
  end
  for i = 1, n do
    local region = select(i, wrap:GetRegions())
    if region ~= label and region.GetDrawLayer and region:GetDrawLayer() == "HIGHLIGHT"
        and region.IsObjectType and region:IsObjectType("Texture") then
      local x0 = region.__pbFaceX0
      if x0 == nil then
        local point, rel, _, x = region:GetPoint(1)
        x0 = (point == "TOPLEFT" and (rel == nil or rel == wrap) and tonumber(x)) or 0
        region.__pbFaceX0 = x0
      end
      region:ClearAllPoints()
      region:SetPoint("TOPLEFT", wrap, "TOPLEFT", lead + x0, 0)
      region:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", 0, 0)
    end
  end
end

-- THE CLOSE X, mirroring the cog. A window's close X stands as the
-- mailbox window's cog does at the other end of its title bar: the X's ink
-- as far in from the window's right edge as the cog's ink is from its left
-- (the cog's 18-unit box 5 in, its 12-unit glyph centred on it: 8), and the
-- X's middle level with the cog's. One rule for every window, the ones
-- without a cog too, in every style that dresses the windows; each look
-- says where its own bar puts the cog's middle (`y`, under `ref`'s top),
-- how wide its X's ink is (`ink`) and how far its X stands off the close
-- button's centre (`dx`: EllesmereUI draws its X 2 units left of it). The
-- button keeps its size, so its click area is what it was.
--   INK: the game's uitools-icon-close drawn at 14 is 8 units of ink.
Theme.CLOSE = { GAP = 5 + (18 - 12) / 2, INK = 8 }

function Theme.SeatClose(button, ref, y, ink, dx)
  if not (button and ref) then return end
  ink = tonumber(ink) or Theme.CLOSE.INK
  button:ClearAllPoints()
  button:SetPoint("CENTER", ref, "TOPRIGHT", -(Theme.CLOSE.GAP + ink / 2) - (tonumber(dx) or 0), y or 0)
end

-- A joined cell's divider in its wrap's ring, read where a look gives it
-- one (the backdrop's edge), else the cell's plate ring at rest, as a
-- joined ring's dividers are drawn. Nothing is made.
function Theme.PaintJoin(cell)
  local line = cell and cell.__pbDivider
  local wrap = cell and cell.__pbJoinWrap
  if not (line and wrap) then return end
  -- A first cell: the button's face with it (shown or hidden).
  if wrap.__pbLeadCell == cell then Theme.FitJoinFace(wrap) end
  local r, g, b, a
  if type(wrap.GetBackdropBorderColor) == "function" then r, g, b, a = wrap:GetBackdropBorderColor() end
  if type(r) ~= "number" then
    local c = (Theme.PlateTokens(cell) or C).plateEdge
    if not c then return end
    r, g, b, a = c[1], c[2], c[3], c[4]
  end
  line:SetColorTexture(r, g, b, a or 1)
end

-------------------------------------------------------------
-- 8b. The hint
--
-- A few short lines, centred, on a small card of its own in the hint font,
-- the tooltips' footnotes' (HintFont: the tooltip's text at 5/6), with
-- tight padding (f117 Z01, "smaller"): for a control whose gestures want
-- saying but not a full tooltip's weight (the resize grips: "Drag: resize"
-- over "Right-click: reset"). It opens just under the cursor, where the eye
-- already is, and its ground is a shade lighter than a popup's -- a note,
-- not a window. Untagged, so no host skin repaints it: it is the one
-- surface that is Postbox's own everywhere. One frame for the whole addon.
-------------------------------------------------------------

local HINT_PAD_X, HINT_PAD_Y, HINT_GAP = 5, 3, 1
local HINT_BACKDROP = {
  bgFile = WHITE, edgeFile = WHITE, edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

-- `anchor`, optional: { point, relativeTo, relativePoint, x, y } to stand the
-- card somewhere of its own rather than under the cursor -- the arrange
-- mode's how-to, under the strip it explains.
function Theme.ShowHint(owner, lines, anchor)
  if not owner or type(lines) ~= "table" then return end
  if type(anchor) ~= "table" then anchor = nil end
  -- Never while a mouse button is held: a resize drag moves the grip under
  -- the cursor, and each time it slid back under it the hint reopened
  -- mid-drag.
  if not anchor and type(IsMouseButtonDown) == "function"
    and (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) then
    return
  end
  local hint = Theme._hint
  if not hint then
    hint = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    hint:SetFrameStrata("TOOLTIP")
    hint:SetClampedToScreen(true)
    hint:EnableMouse(false)
    hint:SetBackdrop(HINT_BACKDROP)
    hint:SetBackdropColor(0.05, 0.05, 0.06, 0.82)
    hint:SetBackdropBorderColor(1, 1, 1, 0.14)
    hint.lines = {}
    Theme._hint = hint
  end
  -- Measured, then laid out in a box that is exactly the text's size plus
  -- the same padding on every side: each line spans the box's inner width
  -- and centres in it, and the height is the lines' own, not a guessed
  -- pitch that left more room under the text than over it.
  local width, lineH = 0, 0
  -- The hint font as the tooltip's text is now (a named font object of
  -- Postbox's own, made once); the small font where there is none.
  local font = HintFont()
  for i = 1, #lines do
    local fs = hint.lines[i]
    if not fs then
      fs = Theme.CreateText(hint, "bodySmall")
      fs:SetJustifyH("CENTER")
      fs:SetJustifyV("MIDDLE")
      fs:SetWordWrap(false)
      hint.lines[i] = fs
    end
    if font and fs:GetFontObject() ~= font then fs:SetFontObject(font) end
    -- The card is dark on every palette, so its text is the dark palette's
    -- ink and shadow on every palette too: a light palette's dark ink and
    -- white shadow (Letters, Daylight, Light mode) would stand on the card at
    -- barely 1.2:1. Off the palette's repaint (SetTextRGB), which would put
    -- the light ink back.
    local ink, sh = BASE.textPrimary, BASE.textShadow
    Theme.SetTextRGB(fs, ink[1], ink[2], ink[3], 1)
    if type(fs.SetShadowColor) == "function" then fs:SetShadowColor(sh[1], sh[2], sh[3], sh[4] or 1) end
    -- One anchor while measuring: a width left from the last layout would
    -- cap what the string reports.
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", hint, "TOPLEFT", 0, 0)
    fs:SetText(lines[i])
    fs:Show()
    width = math.max(width, fs:GetStringWidth() or 0)
    lineH = math.max(lineH, fs:GetStringHeight() or 0)
  end
  for i = #lines + 1, #hint.lines do hint.lines[i]:Hide() end
  width, lineH = math.ceil(width), math.ceil(lineH)
  for i = 1, #lines do
    local fs = hint.lines[i]
    local top = HINT_PAD_Y + (i - 1) * (lineH + HINT_GAP)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", hint, "TOPLEFT", HINT_PAD_X, -top)
    fs:SetPoint("TOPRIGHT", hint, "TOPRIGHT", -HINT_PAD_X, -top)
    fs:SetHeight(lineH)
  end
  hint:SetSize(width + 2 * HINT_PAD_X, #lines * lineH + (#lines - 1) * HINT_GAP + 2 * HINT_PAD_Y)
  hint:ClearAllPoints()
  -- Whose it is, for Theme.HintShownFor.
  hint.owner = owner
  if anchor then
    hint:SetPoint(anchor[1], anchor[2], anchor[3], anchor[4] or 0, anchor[5] or 0)
    hint:Show()
    return
  end
  -- Under the cursor, clear of its pointer; clamped, so a grip at the
  -- screen's foot puts it wherever it still fits.
  local x, y = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  if type(scale) ~= "number" or scale <= 0 then scale = 1 end
  hint:SetPoint("TOP", UIParent, "BOTTOMLEFT", (x or 0) / scale, (y or 0) / scale - 22)
  hint:Show()
end

function Theme.HideHint()
  if Theme._hint then Theme._hint:Hide() end
end

-- Whether the hint stands now for `owner` (the grips ask, so a hint their
-- own gesture just put up is not drawn over: "Saved: W × H").
function Theme.HintShownFor(owner)
  local hint = Theme._hint
  return hint ~= nil and owner ~= nil and hint.owner == owner and hint:IsShown() and true or false
end

-------------------------------------------------------------
-- 9. The slim scroll bar
--
-- Every list in the addon scrolls through UIPanelScrollFrameTemplate, whose
-- bar is the classic three-piece slider: sixteen pixels wide, two arrow
-- buttons, a track, and anchored six pixels OUTSIDE the frame it scrolls.
-- Every skin then spent code hiding all of that and left a four-pixel
-- thumb floating in a sixteen-pixel gutter, off-centre -- the "big empty
-- track" a modern eye reads as wasted space.
--
-- This keeps the template's bar for what it is good at -- the bookkeeping
-- between the scroll frame and a slider's value, which the template's own
-- handlers do -- but takes it off screen, and draws a bar of its own in the
-- gutter: six pixels wide, a faint track, a thumb sized to the content, and
-- a chevron at each end that steps about a row. The two sliders are kept
-- equal, so the wheel, a drag on the thumb, a click on the track and a
-- chevron press all move the same number. Hidden while the content fits.
--
-- Both host skins and the Postbox style identify the template's bar by the
-- flags set here and leave it alone; nothing in their tree walks acts on a
-- plain Slider, so this bar is painted here and nowhere else.
-------------------------------------------------------------

local SLIM_W     = 6
local SLIM_PAD   = 4     -- in from the container's edge
local CHEVRON_H  = 10    -- each end button; the chevron is drawn inside it
local THUMB_MIN  = 20
local SLIM_STEP  = 24    -- one chevron press, in pixels: about one row

-- Two short bars at forty-five degrees meeting at the centre: a chevron
-- drawn from the addon's white tile, crisp at any scale, no art to ship.
local function Chevron(parent, up)
  local btn = CreateFrame("Button", nil, parent)
  btn:SetSize(SLIM_W + 6, CHEVRON_H)
  local bars = {}
  for i = 1, 2 do
    local bar = btn:CreateTexture(nil, "ARTWORK")
    bar:SetTexture(WHITE)
    bar:SetSize(6, 1.2)
    local side = (i == 1) and -1 or 1
    bar:SetPoint("CENTER", btn, "CENTER", side * 2, 0)
    -- The left bar rises to the right for an up chevron; mirrored for down.
    -- SetRotation turns counter-clockwise, so rising to the right is the
    -- positive angle.
    bar:SetRotation(-side * (up and 0.785 or -0.785))
    bar:SetAlpha(0.35)
    -- The chrome ink, where a palette can change (a light one draws it dark).
    if track then Theme.TintChrome(bar, 1) end
    bars[i] = bar
  end
  btn:SetScript("OnEnter", function() bars[1]:SetAlpha(0.8) bars[2]:SetAlpha(0.8) end)
  btn:SetScript("OnLeave", function() bars[1]:SetAlpha(0.35) bars[2]:SetAlpha(0.35) end)
  return btn
end

-- scroll: a UIPanelScrollFrameTemplate frame. container: the frame whose
-- right edge the bar sits inside (the card or list area, not the scroll
-- frame, which stops a gutter short of it). padTop/padBottom: how far in
-- from the container's top and bottom the bar's span starts; the
-- container's own padding by default.
function Theme.SlimScrollBar(scroll, container, padTop, padBottom)
  if not scroll or not container then return nil end
  local name = scroll.GetName and scroll:GetName()
  local stock = scroll.ScrollBar or (name and _G[name .. "ScrollBar"])
  if not stock then return nil end
  padTop = padTop or SLIM_PAD
  padBottom = padBottom or padTop

  -- The template's bar: kept, because the scroll frame's own handlers write
  -- the range and the value into it, but unseen and untouchable. Parked off
  -- the container's edge rather than hidden, because the template's range
  -- handler shows it again whenever there is something to scroll.
  stock:SetAlpha(0)
  stock:EnableMouse(false)
  for _, key in ipairs({ "ScrollUpButton", "ScrollDownButton", "Back", "Forward" }) do
    local b = stock[key]
    if b and b.EnableMouse then b:EnableMouse(false) end
  end
  stock:ClearAllPoints()
  stock:SetPoint("TOPLEFT", container, "TOPRIGHT", 40, 0)
  stock:SetPoint("BOTTOMLEFT", container, "BOTTOMRIGHT", 40, 0)
  -- The flags each skin checks before touching a scroll bar.
  stock.__pbEuiPinned, stock.__pbEuiSkinned = true, true
  stock.__pbModernBar, stock.__postboxSkinned = true, true

  local bar = CreateFrame("Slider", nil, container)
  bar:SetOrientation("VERTICAL")
  bar:SetWidth(SLIM_W)
  bar:SetPoint("TOPRIGHT", container, "TOPRIGHT", -SLIM_PAD, -(padTop + CHEVRON_H))
  bar:SetPoint("BOTTOMRIGHT", container, "BOTTOMRIGHT", -SLIM_PAD, padBottom + CHEVRON_H)
  bar:SetFrameLevel(scroll:GetFrameLevel() + 2)
  if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(false) end
  bar:SetValueStep(1)

  bar.Track = bar:CreateTexture(nil, "BACKGROUND")
  bar.Track:SetAllPoints()
  Theme.FillChrome(bar.Track, 0.06)

  bar:SetThumbTexture(WHITE)
  local thumb = bar:GetThumbTexture()
  Theme.FillChrome(thumb, 0.30)
  thumb:SetSize(SLIM_W, THUMB_MIN)

  bar.Up = Chevron(container, true)
  bar.Up:SetPoint("BOTTOM", bar, "TOP", 0, 0)
  bar.Down = Chevron(container, false)
  bar.Down:SetPoint("TOP", bar, "BOTTOM", 0, 0)

  -- The thumb's length says how much of the content is on screen: the bar's
  -- own height against the same height plus what is hidden below it.
  local function FitThumb()
    local height = bar:GetHeight() or 0
    local _, range = bar:GetMinMaxValues()
    if height <= 0 then return end
    local size = height
    if (range or 0) > 0 then size = height * height / (height + range) end
    thumb:SetHeight(math.max(THUMB_MIN, math.min(height, size)))
  end

  -- `scroll.__pbGutter(scrolling)`, where an owner sets one, moves the scroll
  -- frame's right edge: the rows run to the container's edge while nothing
  -- scrolls, and stop short of the bar only while it is there.
  local function SetShown(on)
    bar:SetShown(on)
    bar.Up:SetShown(on)
    bar.Down:SetShown(on)
    if type(scroll.__pbGutter) == "function" then scroll.__pbGutter(on and true or false) end
  end

  -- Two sliders, one number. The guard stops each write from echoing back
  -- through the other's handler.
  local syncing = false
  bar:SetScript("OnValueChanged", function(_, value)
    if syncing then return end
    syncing = true
    scroll:SetVerticalScroll(value)
    syncing = false
  end)
  stock:HookScript("OnValueChanged", function(_, value)
    if syncing then return end
    syncing = true
    bar:SetValue(value)
    syncing = false
  end)
  stock:HookScript("OnMinMaxChanged", function(_, low, high)
    bar:SetMinMaxValues(low, high)
    SetShown((high or 0) > 0)
    FitThumb()
  end)
  bar:SetScript("OnSizeChanged", FitThumb)

  local function Step(delta)
    local low, high = bar:GetMinMaxValues()
    bar:SetValue(math.max(low, math.min(high, bar:GetValue() + delta)))
  end
  bar.Up:SetScript("OnClick", function() Step(-SLIM_STEP) end)
  bar.Down:SetScript("OnClick", function() Step(SLIM_STEP) end)

  -- The thumb brightens under the cursor, like every other control's hover.
  bar:SetScript("OnEnter", function() Theme.FillChrome(thumb, 0.55) end)
  bar:SetScript("OnLeave", function() Theme.FillChrome(thumb, 0.30) end)

  -- Whatever the template has already decided before this bar existed.
  local low, high = stock:GetMinMaxValues()
  bar:SetMinMaxValues(low or 0, high or 0)
  bar:SetValue(stock:GetValue() or 0)
  SetShown((high or 0) > 0)
  FitThumb()

  scroll.SlimBar = bar
  return bar
end

-------------------------------------------------------------
-- 10. Window scale
--
-- Every Postbox window (the mail window, Mail Memory, the options panel, the
-- groups and recipients windows, the bug report) is painted by
-- ApplyFrameTheme right after it is made, before any saved place is put back,
-- so that is where each one takes the player's window scale
-- (MailboxUI.GetWindowScale, in every style) and is remembered for a later
-- change. At 100% nothing is set at all.
--
-- A change keeps each window where it stands: one anchored to the screen has
-- its corner put back at the same place on it (a scale re-reads its anchor's
-- offsets in the new units); one anchored to another frame -- the mail window
-- in its panel slot, the options panel beside it -- keeps that anchor, which
-- is already in the right place.
--
-- A window that must fit the screen (Theme.FitToScreen: the options panel,
-- whose tallest tab is some 730 units) is held to the scale at which the
-- tallest it has stood this session fits the screen's height, when the
-- player's scale would put its foot below the screen's. Only that case
-- changes; a window that fits keeps the player's scale exactly.
-------------------------------------------------------------
do
  local windows = setmetatable({}, { __mode = "k" })
  -- frame -> the tallest it has stood this session, for a window fitted to
  -- the screen.
  local fitted = setmetatable({}, { __mode = "k" })
  -- Screen units kept clear, top and bottom together.
  local FIT_MARGIN = 16
  local paintFrame = Theme.ApplyFrameTheme

  local function WindowScale()
    local UI = ns.MailboxUI
    local s = UI and type(UI.GetWindowScale) == "function" and tonumber((UI.GetWindowScale())) or 1
    if not s or s <= 0 then s = 1 end
    return s
  end

  -- The scale `frame` wears at the player's scale `s`.
  local function ScaleFor(frame, s)
    local tallest = fitted[frame]
    if not tallest or tallest <= 0 then return s end
    local screen = UIParent and UIParent:GetHeight()
    if type(screen) ~= "number" or screen <= FIT_MARGIN then return s end
    local most = (screen - FIT_MARGIN) / tallest
    if most < s then return most end
    return s
  end

  -- A scale as the client hands it back is not always the number it was
  -- given: a difference this small is the same scale.
  local function Differs(a, b)
    return math.abs((a or 1) - (b or 1)) > 0.0005
  end

  -- On scale `s`, keeping the window where it stands.
  local function Rescale(frame, s)
    local before = frame:GetEffectiveScale() or 1
    local left, top = frame:GetLeft(), frame:GetTop()
    local _, relative = frame:GetPoint(1)
    frame:SetScale(s)
    if left and top and (relative == nil or relative == UIParent) then
      local k = before / (frame:GetEffectiveScale() or 1)
      frame:ClearAllPoints()
      frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * k, top * k)
    end
  end

  function Theme.ApplyFrameTheme(frame)
    if paintFrame then paintFrame(frame) end
    if not frame then return end
    -- Its text in the game's fonts as they are when it opens (a host's
    -- re-font since: Theme.CheckHostFonts). A frame of Postbox's own.
    if not windows[frame] and type(frame.HookScript) == "function" then
      frame:HookScript("OnShow", Theme.CheckHostFonts)
      -- The pixel glyphs on the scale it opens at (Theme.Glyph).
      if Theme.RefitGlyphs then frame:HookScript("OnShow", Theme.RefitGlyphs) end
    end
    windows[frame] = true
    local s = ScaleFor(frame, WindowScale())
    if s ~= 1 and type(frame.SetScale) == "function" then frame:SetScale(s) end
  end

  -- `frame` never stands taller than the screen: called when its height may
  -- have grown (and on each open, when the screen may have changed). The
  -- tallest height is kept, so switching between its taller and shorter
  -- pages does not change its size back and forth.
  function Theme.FitToScreen(frame)
    if not frame or type(frame.GetHeight) ~= "function" or not windows[frame] then return end
    local h = frame:GetHeight() or 0
    if h > (fitted[frame] or 0) then fitted[frame] = h end
    local s = ScaleFor(frame, WindowScale())
    if Differs(frame:GetScale(), s) then
      Rescale(frame, s)
      if Theme.RefitGlyphs then Theme.RefitGlyphs() end
    end
  end

  -- Every Postbox window built so far (the ones made through ApplyFrameTheme):
  -- for a host skin that claims after some were built.
  function Theme.ForEachWindow(fn)
    for frame in pairs(windows) do
      if frame then pcall(fn, frame) end
    end
  end

  -- Puts every window on the current scale, keeping it where it stands.
  -- Returns how many windows it moved to a new scale.
  function Theme.RescaleWindows()
    local player = WindowScale()
    local moved = 0
    for frame in pairs(windows) do
      local s = frame and ScaleFor(frame, player)
      if frame and Differs(frame:GetScale(), s) then
        moved = moved + 1
        Rescale(frame, s)
      end
    end
    if moved > 0 and Theme.RefitGlyphs then Theme.RefitGlyphs() end
    return moved
  end
end

-------------------------------------------------------------
-- 11. A colour of the player's own: the game's colour picker
--
-- ColorPickerFrame:SetupColorPickerAndShow, the client's own call for this
-- (addons and Blizzard's settings alike use it); no field of the picker is
-- written here and none of its code is hooked. It opens at the options
-- panel's strata, so it is not behind the panel, and returns to its own when
-- it closes. Dragging applies the colour live, coalesced to once a frame;
-- Cancel (or a click elsewhere, which the picker treats as one) puts back
-- what was there. Every Custom colour opens it: the Postbox style's accent,
-- background and border (Skin_Postbox, Skin.PickColor), and the minimap
-- icon's Glow color (MinimapButton, MB.PickGlowColor), in any style.
-------------------------------------------------------------
do
  local picking

  local function PickerApply()
    local job = picking
    if not job then return end
    job.queued = false
    local picker = _G.ColorPickerFrame
    if job.r then job.set(job.r, job.g, job.b) end
    if picker and not picker:IsShown() then
      if job.strata and picker.SetFrameStrata then picker:SetFrameStrata(job.strata) end
      picking = nil
    end
  end

  local function PickerQueue()
    local job = picking
    if not job or job.queued then return end
    job.queued = true
    if C_Timer and type(C_Timer.After) == "function" then C_Timer.After(0, PickerApply) else PickerApply() end
  end

  -- Whether the client has the picker call this needs.
  function Theme.CanPickColor()
    local picker = _G.ColorPickerFrame
    return type(picker) == "table" and type(picker.SetupColorPickerAndShow) == "function"
  end

  -- Opens the picker on r, g, b. set(r, g, b) runs with each colour picked,
  -- at most once a frame, and once at the start with r, g, b themselves, so
  -- the choice is saved as Custom at once; restore() runs on Cancel. Answers
  -- whether the picker opened.
  function Theme.PickColor(r, g, b, set, restore)
    if not Theme.CanPickColor() then return false end
    local picker = _G.ColorPickerFrame
    local job = { set = set, strata = StrataOf(picker) }
    picking = job
    local ok = pcall(picker.SetupColorPickerAndShow, picker, {
      r = r, g = g, b = b, hasOpacity = false,
      swatchFunc = function()
        if picking ~= job then return end
        local pr, pg, pb = picker:GetColorRGB()
        if type(pr) == "number" then job.r, job.g, job.b = pr, pg, pb end
        PickerQueue()
      end,
      cancelFunc = function()
        if picking ~= job then return end
        job.r = nil
        restore()
        if job.strata and picker.SetFrameStrata then picker:SetFrameStrata(job.strata) end
        picking = nil
      end,
    })
    if not ok then
      picking = nil
      return false
    end
    if picker.SetFrameStrata then picker:SetFrameStrata("FULLSCREEN_DIALOG") end
    if picker.Raise then picker:Raise() end
    -- Saved as Custom at once, so the options show it; the first swatch call
    -- (a drag, or OK) writes the colour.
    job.r, job.g, job.b = r, g, b
    PickerQueue()
    return true
  end
end
