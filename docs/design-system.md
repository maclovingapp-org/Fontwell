# Fontwell design system: Soft

Owner decision, 11 November 2026: Fontwell draws its own interface instead of Liquid Glass and
system materials, in a soft, card-based look, while staying a native Mac app (SwiftUI and AppKit,
real menus, keyboard, VoiceOver, Light/Dark, Increase Contrast). The approved mockup is
<https://claude.ai/artifact/LeCsj7TeMGrqUjK1tEtKGo>. Code: `Fontwell/Views/Components/DesignSystem.swift`
(tokens and components), `Theme.swift` (roles, pastels, cards, chips), `Glyphs.swift` (icons).

## Where it comes from

A pastel task-management dashboard (white and pastel cards, mixed-weight headlines, round icon
buttons, a floating pill tab bar), a Swiss "Audio Lessons" layout (big numbers, grey second lines),
and a restaurant UI kit (sage/beige/lilac cards, label | count rows with a thin rule, steppers).

## Colour: from the app icon (owner decision, 11 November 2026)

The palette comes from Fontwell's icon: a navy "g" on cream paper, a pale blue x-height line and a
coral baseline. Tokens live in `DesignSystem.swift` (`NSColor.fontwell…`) and `Palette` in `Theme.swift`.

| Role | Light | Dark ("navy night") |
|---|---|---|
| Window (`paper`) | light parchment #F9F6F1 | deep navy #0B0E1E |
| Cards (`surface`) | light cream #FCF9F5 | navy #141832 |
| Ink (`ink`, text, icons, primary pills) | navy #1B2148 | cream #F3EBDD |
| Secondary text (`ink2`, `ink3`) | #4A4F72, #5B5F80 | #CEC8D6, #BDBED6 |
| Selected (`coral`): the selected card's ring, the current place, active chips, the selected collection or Settings tab, the attention badge | #C24A3A, cream text on it (`onCoral`) | soft coral #DC8A7E, navy text on it |
| Filled controls (`primary`, `onPrimary`): primary pills, switches, segments, checkboxes | navy #1B2148, cream text | periwinkle #9FAAE8, navy text |
| Counts and alerts (`coralText`): Fraunces numbers, family counts | #A8392D | #FFAB9C |
| Focus (`guide`): focus rings, hovered card outline | #4C70B8 | #8FA9E0 |
| Hover (`hover`): a pale wash of the guide blue | #A9C1EC at 38% | #7F9BD6 at 28% |

Card pastels are warmed to sit on cream (apricot, guide blue, butter, lilac, mint, baseline coral,
aqua, sage, peach, periwinkle), softened and then lightened 30% more, and never grey; Dark Mode uses jewel tones built on the navy (rose, blue,
slate, plum, pine, berry, teal, violet, indigo, periwinkle), never brown or olive. The window is always solid (no translucency). Google Fonts uses the same
pastel cards as All Fonts (Adobe Fonts already does), with a Download pill in the footer.
Cards have no arrow button: double-click, ⌘Y or the context menu shows a font's details, and a
click anywhere on an Overview card opens it.

**Contrast (WCAG AA).** Every text colour is at least 4.5:1 and every control, ring and status
dot at least 3:1, measured against the window, the cards, the fields and every card pastel (with
the cream chip wash on top) in both modes. Re-measure when you change a colour.

## Liquid Glass chrome (owner decision, 21 November 2026)

The Bands layout below stays, but its chrome follows the Macloving window profile in real
Liquid Glass (mockup <https://claude.ai/artifact/E7KYxWauYauGiNi2UJz4Bq>). Where this section and
anything below disagree, this section wins. Code: `GlassChrome.swift` (`GlassChromeMetrics`,
`.glassWindowContainer()`, `.stripGroup()`, `.chromeGlass(in:tint:)`).

- **Window:** the frame (`Palette.frame`, the system window background) with a 28 pt strip for
  the window buttons and 12 pt margins; the content in an opaque container (`Palette.container`,
  white or #1E1E1E) with 16 pt corners. Main window and details window.
- **Bands are rounded and stacked** (owner, 21 Nov 2026): 12 pt continuous corners, 4 pt in
  from the container's sides, and no gap: each band is drawn 32 pt over the bottom of the band
  above (`GlassChromeMetrics.bandOverlap`), like a deep stack of cards. Closed bands are 20 pt
  taller to make up for it, and open bands have room for the whole overlap. Each band has a glass
  edge (`StackedBandBackground`: a thin specular highlight along its top curve and a soft
  shadow onto the band above); colours stay solid so samples stay crisp. The shadow is a short
  gradient above the band's top edge, never a blurred `.shadow`: a blur per band took 66% of CPU
  in the scroll benchmark (`BandScrollPerformanceTests`), and the gradient cut a scroll step from
  465 to 75 ms offscreen. The open band lifts
  with a deeper shadow. Font lists, Google Fonts, the details window's styles and the Overview.
  The first band still runs up under the floating strip.
- **Edge to edge (owner, 22 Nov 2026):** no frame around the container; the bands fill the
  window to its corners. The window buttons float on the left of the top strip, centred on its
  36 pt controls (`WindowButtonsPlacement`), and the strip starts 84 pt in to leave them room.
- **No side inset (owner, 25 Nov 2026):** bands run from window edge to window edge in every
  stack. The window buttons sit as far from the left edge as from the top (centre 32 pt in), so
  the strip starts 100 pt in. An open band's buttons stay above the next band's 32 pt overlap.
  Google Fonts' categories, sort, Downloaded and Sync are in the strip (`GoogleStripChips`,
  `GoogleStripControls`) and the strip floats over its bands. The Overview has one background
  per band (no faint edge under the strip) and its category colours run under the next band.
  Icon Fonts: the collections are stacked bands in their own colours, the selected one lifted
  with an ink rule; the collection's name sits on its band; glyphs are rounded tiles with an
  accent selection; the inspector is a glass panel.
- **Parallax (owner, 22 Nov 2026):** in every band stack the sample text lags its band by 3% of
  the band's distance from the middle of the view, up to 10 pt (the outline letter 4.5%, up to
  12 pt), so the type seems to sit deeper than the card. `bandParallax` runs in the render pass
  (`visualEffect`), so scrolling never redraws a band; Reduce Motion turns it off.
- **Band redraws:** each band is a cheap `FontBandRow`, which reads the stores (activation,
  stars, catalog), around an equatable `FontBand` that redraws only when its own values change.
  Starring a font redraws its band alone (was every visible band, 7 in the test), and moving
  the selection redraws the two bands it touches (was 6). Keep store reads out of `FontBand`'s
  body: put them in the row, or in a small child view such as `BandActions`.
- **Top strip:** 14 pt from the container's edges, 36 pt high. A pill alone is a glass capsule
  (`StripPillStyle`, accent-tinted when on); related pills share one glass capsule
  (`.stripGroup()`: category chips; sample, size, sort and Filters; Add and Activity; the
  details tabs), where the selected one is an accent capsule 3 pt in from the edge (30 pt).
- **Bottom bar:** a native `safeAreaBar(edge: .bottom)`, 14 pt from the edges, so the
  bands scroll under it and the system draws its own scroll-edge effect. The places share a
  48 pt glass capsule with the current place in the accent (40 pt); Collections is a 48 pt
  glass capsule; search is a 48 pt glass circle. The scrubber is a 44 pt glass capsule above
  them, its cursor in the accent. Don't add an explicit `.scrollEdgeEffectStyle(.soft, …)`:
  offscreen rendering (the render tests) draws it as a white veil over the whole page.
- **Colour:** `Palette.primary` is the system accent with white on it: prominent buttons,
  switches, segments and checkboxes. At most one prominent action per screen.
- **Fonts for other scripts (21 Dec 2026):** a font made for a script other than Latin (Bangla, Arabic,
  Japanese and so on, `PreviewScript`) previews in that script everywhere. Its band shows the
  sample large, the name below it in the interface font, and a letter of the script as the outline
  (`BandSpecimen`). Built-in samples change script; text the user typed doesn't.
- **Type:** interface text (`.fw…`) is the system font, SF. Font names and samples stay in the
  font itself; category chips stay in their example fonts; codes stay in Geist Mono.
- **Readable over text** (owner, 21 Nov 2026): the chrome is plain regular glass
  (`GlassChromeMetrics.barGlass`), which keeps its own legibility; a neutral tint made it look
  like a flat white fill. A soft fade of the container colour (`ScrollEdgeFade`) sits under the
  floating top strip, and the bottom bar uses the system's scroll-edge effect.
- **Native controls (owner, 21 Nov 2026).** The 12 Nov "nothing looks native" rule is replaced:
  - `FWMenu` (and so `FWPicker`'s old menus) opens a real `NSMenu` below its button
    (`FWNativeMenu`): check marks, SF Symbol images, submenus, section headers, red destructive
    items and shortcuts.
  - `.fwPopover` is `.popover`; `.fwSheet` is `.sheet` (`FWSheetCard` no longer draws a card);
    `.fwDialog` is `.alert`; `FWOverlayCenter.alert` is an `NSAlert` sheet, with the safe action
    as the default button and Cancel on Esc.
  - `IndexSwitchStyle`, `IndexCheckboxStyle`, `IndexSegmented`, `FWRadioGroup`, `FWPicker`,
    `IndexSlider`, `FWDatePicker` and `FWColorWell` wrap the native switch, check box, segmented
    control, radio group, pop-up button, slider, date field and colour well. `.fwField` looks
    like a native text field.
  - `.fwHelp` is `.help`. `ThinScroller` is no longer installed: scroll bars are the system's.
  - `IndexGlyph` draws the SF Symbol of the same name (`IndexGlyph.symbolAliases` maps the three
    old names that aren't symbols); Fontwell's own drawing is only a fallback.
  - Floating panels (`.indexPanel`: filters, activity, toasts, drag images), Go to and the
    search band are regular glass. The details window's bottom bar is a `safeAreaBar` with the
    weight ruler and the style's facts on glass capsules.
  - Settings is a native `TabView` (tabs in the toolbar) with `.formStyle(.grouped)` pages;
    `SettingsSection` is a `Section` and `SettingsRow` a `LabeledContent`.
- Nothing inside `.glassWindowContainer()` may use `.ignoresSafeArea()`: the container ignores
  the title bar itself, and a second one pulled the content 28 pt up under the window buttons.

## Bands: the current design (owner decision, 12 November 2026)

Fontwell's window follows the "01 Bands" concepts in
<https://claude.ai/artifact/UXjiedzsNDiifZGT7AtQh7>. Where this section and the older Soft rules
below disagree, this section wins. View › Show Fonts As › Cards still shows the pastel card grid.

**Colour and type**
- A neutral grey window (`paper` #EFEFED, #171717 at night), off-white panels (`surface`), and
  near-black ink (#111111, cream #F3EFE6 at night). Selection is ink: a black pill, a black band.
  Focus rings are blue (`guide`).
- Band colours are random (owner decision, 14 Nov 2026; it replaces "colour means category"):
  every font band takes one of ten colours, blue, sky, aqua, mint, olive, yellow, peach, coral,
  pink or lilac, never grey or taupe (`NSColor.fontwellBandColourTones`, `Palette.band(_:)`).
  The colour comes from the family's name (`Palette.bandColourIndex`), so a font has the same
  colour on every launch, in every list, in Google Fonts, as the Overview's font of the day and
  in its details window. It says nothing about the category, which stays in words in the band's
  right column. Two neighbours never look the same (`Palette.bandTones(names:)`): a band whose
  colour matches the band above moves to the next colour, and styles of one family in a row
  (Show Every Style) keep the family's colour and switch to its second tone. Ink on every tone
  passes WCAG AA in both modes (`BandColourTests` measures it); secondary ink doesn't, so band
  text is always full ink and hierarchy is weight.
- Category colours (sans blue, serif olive, display yellow, script pink, mono taupe, slab peach,
  everything else grey; `Palette.band(for:alternate:)`, `NSColor.fontwellBand`) are only for
  charts of what the library is made of: the Overview's make-up band, and the colour well's
  swatches. Category chips have no colour dots.
- **The green mark in the status pill** (owner decision, 14 Nov 2026) is the only colour in the
  window that means something: a font that is on shows it inside its ink pill
  (`Palette.successOnInk`). It always sits on the pill's own ink, never straight on a band, so it
  reads the same on every band colour, olive and mint included.
- Interface type is Inter Tight (bundled variable font, SIL OFL; `.fw(…)`, `.fw(size:)` for big
  numbers). Geist Mono stays for codes. Font names and samples are always set in the font itself.

**Controls** (owner, 12 Nov 2026): nothing inside Fontwell looks native. Every control is drawn by
Fontwell (`Controls.swift`, `DesignSystem.swift`; the Debug `componentSnapshots` command writes
the gallery in Light and Dark). Only the menu bar, right-click menus and the Open and Save panels
stay macOS's.
- **Switch** (`IndexSwitchStyle`, the default toggle style): 34 × 20; off is an outlined paper
  track with an ink knob, on is a solid ink track with a paper knob. Check boxes
  (`IndexCheckboxStyle`) for checklists, `FWRadioGroup` for short exclusive lists,
  `IndexSegmented` for two to four side-by-side options.
- **Slider** (`IndexSlider`): a 3 pt ink rail filled to a paper knob with an ink outline; the
  value in a small pill beside it.
- **Text fields** (`.fwField`): a paper pill with a hairline; a 2 pt ink outline while focused.
- **Menus** (`FWMenu`, `FWPicker`): a paper card of 28 pt rows; the highlighted row is ink with
  paper text; check marks on the left, shortcuts in Geist Mono on the right; arrows, Return,
  Escape and type-to-select; submenus open inline.
- **Dialogs** (`.fwDialog`, `fwOverlays.alert`): a card over the dimmed window; Return confirms,
  Escape cancels; destructive actions are a solid red pill (`FWDestructiveButtonStyle`).
- **Sheets** (`.fwSheet`, `FWSheetCard`): a large card over the dimmed window, no macOS frame;
  footer buttons on the right; sheet views close with `@Environment(\.fwDismiss)`.
- **Popovers** (`.fwPopover`): a paper card below the control (above when there is no room).
- **Lists** (`.fwRow`, `FWList`): full-width rows with hairlines; the selected row is ink.
- **Progress** (`FWProgressStyle`, the default): a 3 pt ink bar, or a turning ink arc.
- **Tooltips** (`.fwHelp`, never `.help`): a small ink capsule; a trailing "(⌘L)" shows as a key.
- **Date and colour** (`FWDatePicker`, `FWColorWell`): a calendar with Today, 7 and 30 days ago;
  band-colour swatches and a hex field.

**Scroll bars** (owner, 12 Nov 2026): every scroll view in the app, Settings and panels included,
uses `ThinScroller`: a 3 pt rounded ink line with no track, inset 3 pt from the edge. It shows
while scrolling, fades out when you stop, and widens to 6 pt under the pointer so it can be
dragged. It always overlays the content, whatever System Settings › Appearance › Show scroll
bars says.

**The window**
- **Top strip** (44 pt, `BandsTopStrip`), beside the window buttons and over the first band, with
  no bar of its own. Every control in it is a solid paper pill with a hairline (`StripPillStyle`;
  ink when on), so it stays readable over any band and the text scrolling under it (owner, 12 Nov
  2026: see-through pills were unreadable). It holds the category chips,
  each with its name set in an example of the category and no colour dot (`Font.category`:
  Sans in Inter Tight, Serif in Fraunces, Display in Bricolage Grotesque, Script in Caveat, Mono
  in Geist Mono), the place's title and facts (click it for Go to), the page's own controls, the
  sample menu, the size, sort, Filters, Add and Activity. The details window's strip uses the
  same pills. The strip floats like this over the font lists and the Overview (owner, 14 Nov
  2026): the first band's colour runs up under it to the window's top edge, 44 pt above the
  band's own height, and the other bands scroll beneath the pills. Google Fonts, Icon Fonts,
  Smart Filters and Go to start with their own controls, so there the strip sits on a paper bar
  (`BandsChromeMetrics.stripHasBar`).
- **Bands** (`FontBandsView`): one per family (or style with Show Every Style), edge to edge, in
  the family's own band colour, the name large in the font and the sample below. Closed bands show the sample's top edge; the open
  band (the selected one) shows it in full, with Activate, Until Quit and the star. The right
  column (from 760 pt) has category, styles, the status pill and source; from 1080 pt the
  family's first letter is drawn as an outline. Fixed heights per
  band size (`BandMetrics`), so rows are never measured. Bands have their own size (default 72).
- **Status pill** (`StatusPill`, `FontStatusPill`, `FontStatus`; owner decision, 14 Nov 2026): a
  font's state, 24 pt high, the same in bands, cards, the list and the details window. On is a
  solid ink pill with bold text and a green mark; everything else is an empty outlined pill
  with medium text. Each state has its own mark and word, so it never depends on colour: Active
  (dot), Active until quit (dot in a ring), 2 of 4 active (half dot, when only some styles are
  on), Installed and System (lock, in the pill's text colour: on, but not Fontwell's to turn
  off), Off (ring), Name conflict (triangle), Missing (question mark), Preview only (eye). A
  click turns the family or style on or off (it activates while anything is off, otherwise
  deactivates); System, Installed, Missing and Preview only are plain status. In the details
  window the pill is status only, because the Activate pills and the switches sit beside it.
  On an ink surface (a selected list row) the pill swaps to paper (`onInk`).
- **Bottom bar** (`BandsBottomBar`, on every page of the main window; owner request, 12 Nov
  2026): the places as one row of large labels (`PlacePillStyle`; the current one an ink pill;
  they step down from 20 to 16 to 13 pt to fit), Collections (opens Go to; shows the
  collection's name when one is open) and the black search circle (on pages without search it
  searches All Fonts). Font pages in bands add the A to Z scrubber above it (drag or click to
  jump; letters only when sorted by name), with the position (25 / 387) and a small play button
  (Space; the next band every 2 s) at its end.
- **Search** (⌘F or the circle, `SearchBand`): the top band becomes a large search field; matches
  are marked in ink in the band names; Esc closes it and clears the search.
- **Go to** (⌘L or the title, `GoToView`): every place as a band, the current one in ink, with
  ⌘1 to ⌘9; the collections (libraries, folders, tags, smart filters, App Sets) in the column
  beside them, with their menus and drop targets. The floating places bar is gone.
- **Overview**: bands for the library's size, its make-up (one band split into the category
  colours, each at least 84 pt wide; click a colour), styles active now, styles added in 30
  days, anything needing attention, a font of the day (in that font's band colour) and styles
  by weight. The first band's white reaches the top of the window behind the floating strip.
- **Google Fonts**: bands per family in its own band colour (the same one it has in the
  library), Download on the open band; its category, sort and Downloaded choices as strip
  pills, without colour dots. **Icon Fonts**: collections as bands on the
  left (the open one in ink), glyphs in a ruled grid.
- **Font details**: the strip holds the tabs (Styles, Specimen, Glyphs, Features, Info), the
  family, the star and the family's Activate. Styles shows each style as a band in the family's
  band colour, lighter for lighter weights, with its own switch (or the shared one for a variable
  font). Along the bottom: the weight ruler (click a weight to open the closest style), then the
  open style's name, weight, file and position, Show in Finder, Copy Name and the black CSS circle.

**Motion**: the open band grows with a 0.26 s snappy spring and the stack moves with it; Reduce
Motion turns it off. Hover darkens a band slightly.

### Motion tokens (21 November 2026)

Every app-authored animation uses a token from `Fontwell/Views/Components/Motion.swift`, never a
bare `withAnimation {}` or a hand-picked spring. The house feel is the `.snappy` spring: brisk,
no visible bounce, and it retargets from where it is when a second click interrupts it.

| Token | Value | Used for |
|---|---|---|
| `hover` | easeOut 0.12 s | hover fills and band shading (press shows at once on mouse-down) |
| `select` | snappy 0.28 s | a selection sliding between segments |
| `panel` | snappy 0.24 s | search band, Go to, Filters/Activity panels, glass groups growing |
| `sheet` | snappy 0.22 s | the remaining in-window overlays, onboarding pages |
| `band` | snappy 0.26 s | a band opening as another closes |
| `scroll` / `scrub` | snappy 0.2 s | scrolling a band into view; the scrubber marker and counter |
| `reveal` | snappy 0.18 s | disclosure groups, the expanded grid row, card hover lift |
| `toggle` | snappy 0.22 s | a switch's knob |

- **Sliding selection:** in a group of strip segments (category chips, places, the details tabs)
  the one accent capsule slides to the new segment
  (`.slidingSelection(in:value:)` + `matchedGeometryEffect`). It is off while more than one
  segment can be on (Option-click categories).
- **Glass:** glass is never faded with `.opacity`. A glass group that gains or loses a control
  (Activity beside "+", the style menu in the details strip) changes size inside one
  `GlassEffectContainer` under the `panel` animation, so the system re-derives the material each
  frame. Glass that appears on its own (the search band, Go to, the Filters/Activity panel, the
  scrubber, the toast) sits in a `GlassEffectContainer` that stays in the tree and uses
  `.glassEffectTransition(.materialize)`: it resolves out of the backdrop instead of fading.
  Filters and Activity share one glass surface, so switching crossfades the content inside it.
- **Bands:** the open band's lift (its deeper shadow) and the stack's reflow run on `band`; band
  hover shading on `hover`.
- **Symbols:** the search circle swaps magnifier and close with the native
  `.contentTransition(.symbolEffect(.replace))`, which the system tones down for Reduce Motion.
- Native controls (menus, popovers, sheets, alerts, segmented pickers, switches in forms) keep
  the system's own motion; nothing is added on top.
- **Gestures:** the scrubber marker follows the pointer 1:1 while dragging (no animation); play
  and the arrow keys animate it.
- **Reduce Motion:** `Motion.gated(_:reduceMotion:)` swaps travel for a 0.15 s crossfade
  (`Motion.reduced`) or for nothing; slides and offsets become fades. Colour-only motion (hover)
  and fades stay.

**Settings, sheets and onboarding** still use the Soft components, in the Bands colours and type:
no serif numbers, no pastel cards, and neutral dots in the Settings list (colour stays for
font bands). Onboarding's sample bands use five of the band colours. Settings › Go To holds the collection order and hidden places that Go to uses.

## Rules

| Thing | Rule |
|---|---|
| Window | Parchment (`Palette.paper`), deep navy in Dark Mode. Never translucent (`.paperWindowBackground()`). |
| Cards | Cream (`Palette.surface`) or a pastel, `Ink.cardRadius` (24 pt) corners, no outlines, no hard shadows. Floating things (`.indexPanel()`: the collections card, filters, activity, toasts) get a soft shadow. |
| Colour | A pastel per font category, used for font cards, the details header and category chips: serif beige, sans sky, display lilac, script pink, mono mint, slab peach, others mist (`Palette.pastel(for:)`, `Palette.dot(for:)`). Dark Mode uses deep muted versions. Status: green, orange, red, always with a word. A font's own state is always the status pill (see Bands). |
| Type | Geist for the interface (`.fw(size, weight)`, sizes 11/12/13/15/18/22/30/40). Headlines mix weights: light, semibold, and a softer navy second half. Fraunces (`.fwSerif(size, italic:)`) for big numbers and the emphasised word ("You have *195* fonts active"). Geist Mono (`.fwCode`) only for shortcuts and codes. Sentence case everywhere; no uppercase labels. Font previews always use the font itself. |
| Controls | Pills: the primary action is a navy pill (cream in Dark Mode), one per screen; secondary buttons are parchment pills; selected chips are coral; focus rings are guide blue; icon buttons are round; segmented controls are pill tracks; fields are pills; switches are rounded. `IndexButtonStyle`, `IndexIconButtonStyle`, `IndexSegmented`, `IndexSwitchStyle`, `IndexCheckboxStyle`, `IndexSlider`, `.indexField()`, `ChipButtonStyle` (with a category dot), `KeyHint`. |
| Icons | Fontwell's own (`IndexGlyph`), drawn on a 16 pt grid with round ends and soft corners. Never SF Symbols. Add a drawing to `Glyphs.drawing(for:)` for any new name. |
| Navigation | A floating pill bar at the bottom (`PlacesBar`): Overview, All Fonts, System, Active, Starred, Recents, Google, Adobe, Icons. The current place is a coral pill with its name. The round button beside it (⌘L) opens the collections card (libraries, folders, tags, smart filters, App Sets), which slides in from the left. |
| Header | One cream header card per page: title with its family count in coral Fraunces, a line of facts, search, the page's actions and its primary pill; font pages add a second row with category chips and preview tools. |
| Preview controls | On the header's second row: a named switch, Sentence · Alphabet · Capitals · Your text (which opens a field), and one "Size 36 pt" pill that opens the slider and common sizes. Empty text means the Sentence. Every sample and saved text is in View › Preview Sample. |
| Font details | A specimen sheet: a cream header card (name in the font, tags, one line of facts, star, Activate and Until quit), the styles down the left (each set in itself, with its own switch; the current one on the pastel with a coral ring), and tabs Specimen · Glyphs · Features · Info. The Specimen is editable text on the family's pastel with size, leading, alignment and colours above it and a waterfall of sizes below. Narrow windows swap the styles list for a style menu. |
| Overview | The first tab: summary cards from real data only (active fonts, until-quit fonts, library size, recently used, collections, anything needing attention), then statistics (what the library is made of by category, styles by weight, styles added in 30 days with an 8-week sparkline) and a font of the day with Try until quit and Show. The page scrolls when the window is short. |
| Facts | `FactTable`: label (secondary navy) and value rows with thin rules. |

## What stays system-drawn

macOS draws these itself: menus and context menus, alerts and confirmation dialogs, Open/Save
panels, tooltips, the window's traffic-light buttons, scroll bars, the colour and date pickers,
the list view's table header and selection highlight, and the icons on the shared onboarding pages
(MaclovingKit's template takes SF Symbol names only). The macOS 27 SDK ignores
`UIDesignRequiresCompatibility`, so there is no switch to turn the system look off.

## Accessibility

Custom controls keep native roles and labels (buttons, toggles with On/Off values, adjustable
sliders), work with the keyboard, and show state by shape (fill, ring, dot plus word) as well as
colour. Tokens have Increase Contrast variants. The status pill is a button with the state as its
label and "Activates the font" or "Deactivates the font" as its hint; inside a band, card or list
row (one VoiceOver element each) the state is part of the row's label and Activate and Deactivate
are the row's actions.
