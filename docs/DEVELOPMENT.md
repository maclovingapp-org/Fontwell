# Working on Fontwell

## Contents

- [Requirements](#requirements)
- [Build, run and test](#build-run-and-test)
- [Architecture](#architecture)
- [Where data lives](#where-data-lives)
- [Portable library format](#portable-library-format)
- [Activation: scope and safety rules](#activation-scope-and-safety-rules)
- [Permissions, entitlements and sandboxing](#permissions-entitlements-and-sandboxing)
- [Versions, releases and automatic updates](#versions-releases-and-automatic-updates)
- [Integrations (capability matrix)](#integrations-capability-matrix)
- [Figma plug-in](#figma-plug-in)
- [Google Fonts, Adobe Fonts and icon fonts](#google-fonts-adobe-fonts-and-icon-fonts)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Performance](#performance)
- [Troubleshooting and diagnostics](#troubleshooting-and-diagnostics)
- [Known limitations](#known-limitations)
- [Acknowledgements](#acknowledgements)

---

## Requirements

| | |
|---|---|
| macOS | 26.0 or later (developed and tested on macOS 27) |
| Xcode | 27 (Swift 6.4, Swift 6 language mode, strict concurrency) |
| Architecture | Apple silicon only (arm64; a build phase thins Sparkle to arm64 too) |
| Dependencies | Sparkle (updates) and MaclovingAbout from MaclovingKit (the shared About window). Otherwise only Apple frameworks (SwiftUI, AppKit, Core Text, Core Graphics, SQLite, CryptoKit, Security, ServiceManagement, Compression). |

The interface is Fontwell's own design, not Liquid Glass (see [docs/design-system.md](design-system.md)):
a parchment window with cream and pastel cards in the app icon's colours (navy ink, coral for
selection and counts, guide blue for focus; navy in Dark Mode), pill controls and round icon buttons. A floating
places bar at the bottom switches between Overview, All Fonts, System, Active, Starred, Recents,
Google, Adobe and Icons; the round button beside it (⌘L) opens the collections card with
libraries, folders, tags, smart filters and App Sets. Each page has one header card (title and
count, search, actions, and for font pages the category chips and preview tools). Interface text
is Geist, with Fraunces for big numbers and emphasis (both bundled, loaded straight from the app
bundle and never registered with macOS). Each font category has its own pastel. Menus, context
menus, alerts, Open/Save panels, tooltips and the window buttons are drawn by macOS.

## Build, run and test

Everything goes through one script. Build output always lands in `build/DerivedData`, so you
never have to look for DerivedData.

```bash
./script/build_and_run.sh              # Debug build, quit any running Fontwell, launch the new .app
./script/build_and_run.sh --verify     # …then run automated smoke checks (exits non-zero on failure)
./script/build_and_run.sh --logs       # …then stream Fontwell's unified log
./script/build_and_run.sh --telemetry  # …then stream signposts (launch, index, query timings)
./script/build_and_run.sh --debug      # …then attach LLDB
./script/build_and_run.sh --release    # Release configuration (Hardened Runtime on)
```

The app is always launched as a real `.app` bundle (`open build/DerivedData/Build/Products/Debug/Fontwell.app`),
never as a bare executable.

Tests:

```bash
# Unit + integration tests (Swift Testing, 87 tests)
xcodebuild test -project Fontwell.xcodeproj -scheme Fontwell -configuration Debug \
  -derivedDataPath build/DerivedData -only-testing:FontwellTests

# UI tests (XCUITest, 22 tests). Use a DerivedData folder outside ~/Documents: the UI test
# runner is a separate app, and macOS would otherwise ask it for Documents access.
xcodebuild test -project Fontwell.xcodeproj -scheme Fontwell -configuration Debug \
  -derivedDataPath "$TMPDIR/FontwellUITests" -only-testing:FontwellUITests
```

UI tests need macOS Automation Mode (Xcode offers to enable it the first time). They drive the
app mostly by keyboard (⌘F, Return, arrows, ⌘1/⌘2, ⌘E, ⌥⌘F, ⌥⌘N, ⌘,) and find elements by
accessibility identifier, so they don't depend on pointer position.

Tests never touch real fonts or data. Unit tests run with a temporary support directory and
defaults suite, and generate **disposable, uniquely named copies** of macOS fonts
(`FWTest <run-id> …`) in a private temporary folder. The Core Text activation tests register and
unregister only those copies. UI tests launch an isolated instance
(`FONTWELL_SUPPORT_DIR` / `FONTWELL_DEFAULTS_SUITE`).



## Architecture

```
Fontwell/
  App/            App entry, AppDelegate (open/quit), AppModel (service wiring), paths & settings keys
  Models/         Value types: FontFace/Family/File/Format/Location, ActivationState, Tag, FontSet,
                  AppSet, SmartFilter (nested ALL/ANY rule tree), QuickFilters, PreviewPreset, claims…
  Stores/         @MainActor @Observable state: Catalog, Organization, Activation, Library, Folder,
                  Google/Adobe/Icon, Integration, JobCenter
  Services/
    Metadata/     Core Text inspection, SFNT/OS2/GSUB/GPOS readers (bounds-checked), render cache
    Catalog/      Discovery, incremental indexer (bounded concurrency, streaming batches)
    Search/       Query parser, immutable CatalogSnapshot, QueryEngine (scope/search/filter/sort)
    Activation/   FontRegistrar (Core Text), FontActivationService (claims + journal), App Sets
    Libraries/    Package format, transactional import, duplicate/version planner
    FolderWatching/ FSEvents watcher, security-scoped bookmarks
    CloudSources/ Google Fonts, Adobe Fonts discovery, allow-listed HTTP client
    Integrations/ Adapters, Apple Events runner, document parsers, missing-font resolver, fontwell:// parser
    Icons/        Icon collections, glyph naming, SVG/PDF export
    Persistence/  SQLite wrapper, migration-safe CatalogDatabase
    System/       Global hot keys (Carbon), launch at login (SMAppService), diagnostics export
  Views/          Workspace (sidebar + browser), Sidebar, Components (top bar, theme), Browser (grid, Table list,
                  Google, Icons), Font details window (specimen sheet: styles list, Specimen/Glyphs/Features/Info), Settings, sheets
  Commands/       Menus with @FocusedValue enablement, menu bar extra
  Support/        Logging (privacy-annotated), hashing, atomic files, ZIP reader, DEBUG automation
FontwellTests/    Swift Testing suites + fixtures (font renamer, ZIP writer, fake registrar, mock HTTP)
FontwellUITests/  XCUITest suites
Integrations/FigmaPlugin/  Figma connector plug-in (bundled into the app's Resources)
script/build_and_run.sh
```

State ownership:

- **App-wide services** live in `AppModel` and are injected with `.environment(model)`.
- **Per-window state** (sidebar selection, browser selection, search, filters, results) lives in a
  `WorkspaceState` owned by each window; menus reach it through `@FocusedValue(\.workspace)`.
- **Durable preferences** use `@AppStorage` (keys in `SettingsKey`).
- **Queries** run off the main actor: the catalog publishes an immutable `CatalogSnapshot`; each
  window runs `QueryEngine.run` in a detached, cancellable task keyed on every input
  (`.task(id:)`), so typing never blocks scrolling.
- **Parsing, hashing, scanning, syncing and registration** run in actors or detached tasks with
  bounded concurrency and `autoreleasepool`s. Nothing expensive runs on the main actor.

Identity: a face is identified by its PostScript name + file fingerprint (SHA-256) + face index.
Faces keep a stable UUID when their file changes in place, and tags/favorites/usage are keyed by
`FaceKey` (PostScript name + fingerprint) and migrated automatically when a font is updated.
Different versions of the same font are kept side by side and labeled, never merged.

## Where data lives

| What | Where |
|---|---|
| Index, tags, favorites, smart filters, App Sets | `~/Library/Application Support/Fontwell/Index/catalog.sqlite` |
| Activation journal (crash recovery) | `~/Library/Application Support/Fontwell/ActivationJournal.json` |
| Default location for new libraries | `~/Library/Application Support/Fontwell/Libraries/` |
| Google Fonts catalog, previews and downloads | `~/Library/Application Support/Fontwell/Google Fonts/` |
| Downloaded icon collections | `~/Library/Application Support/Fontwell/Icon Collections/` |
| Preferences | `com.macloving.fontwell` defaults domain |

The index is a **disposable, versioned cache** of metadata only (never font binaries). It is rebuilt
automatically when the extraction format changes, or on demand from Settings › Advanced ›
Rebuild Index. Your organization (tags, favorites, sets, smart filters, App Sets) is kept.

## Portable library format

A library is a package folder named `Name.fontwelllibrary`:

```
Name.fontwelllibrary/
  Library.json                 { format: "app.fontwell.library", schemaVersion: 1, id, name, … }
  Fonts/<Family>/<file>        copied font binaries
  Records/Fonts/<uuid>.json    one record per font file: relative path, SHA-256, faces, tags
  Records/Sets/<uuid>.json     one record per set: name, parent (nesting), portable members
  Trash/<time>-<uuid>/         fonts removed from the library (restorable)
  README.txt
```

- **Conflict-safe by design:** every font and every set is its own small JSON file, so two people
  editing different fonts or sets through a sync service never touch the same file.
- **Sync conflicts are detected, never overwritten.** Conflict copies created by Dropbox
  (`… (Jane's conflicted copy …).json`), iCloud Drive (`… 2.json`), Google Drive/Box
  (`… (1).json`) and others are listed in the conflict resolver, where you keep either version or
  merge them (set members/tags are unioned).
- **Atomic, coordinated writes:** all writes go through `NSFileCoordinator` and atomic
  replacement, so readers and sync clients never see half-written records.
- **Transactional import:** binaries are copied to a hidden staging folder and verified by hash;
  only then are they moved into place and their records written. Cancelling or failing rolls back
  everything the transaction wrote.
- **Portable membership:** set members are `(PostScript name, SHA-256)` references, so a set can
  also include fonts that live outside the library (for example system fonts), and resolves on
  another Mac that has the same font.
- **Read-only fallback:** libraries in read-only locations, or written by a newer schema, open
  read-only; editing controls are disabled with an explanation.
- Status shown in the sidebar and header: up to date, syncing, offline, missing, read-only,
  conflicts, shared via Dropbox / Google Drive / Box / iCloud Drive / network share / external drive.

## Activation: scope and safety rules

Fontwell registers fonts with Core Text at **session scope**
(`CTFontManagerRegisterFontsForURL(…, .session, …)`): they're available to every app in the
current login session and disappear at logout. Fontwell never uses persistent scope, so it never
writes into your permanent font registry, and never copies fonts into `~/Library/Fonts`.

Rules enforced by `FontActivationService` (and covered by tests):

1. **Ownership:** Fontwell only unregisters files it registered itself, recorded in the activation
   journal. System fonts, fonts installed in Fonts folders, Adobe fonts and fonts registered by
   other apps are **never** unregistered, even if their names match.
2. **Reference-counted claims:** each activation has an owner — *manual*, *temporary*, an *App Set*,
   or a *missing-font request* for a document. A font stays active while any owner still needs it,
   so quitting an app, deactivating a set or ending an auto-activation never deactivates a font
   someone else still uses. The result tells you exactly who still holds it.
3. **Temporary activations never outlive Fontwell:** released when Fontwell quits, and — after a
   crash — on the next launch.
4. **Crash recovery:** the journal is written atomically after every change. At launch Fontwell
   reconciles it with Core Text: temporary claims are released, lost registrations for surviving
   claims (for example after logging out) are restored, and missing files are dropped. You're told
   what happened.
5. **Collision detection:** Fontwell won't activate a file if a *different* active file already
   provides the same PostScript name; the batch result explains which font is in the way.
6. **Precise batch results:** activating 40 files reports exactly which succeeded, which were
   skipped (already active, still claimed, web font…) and which failed and why.
7. Web fonts (WOFF/WOFF2) are indexed and previewed but never offered for system activation.

Registration is per file, so activating one face of a TrueType Collection activates the other faces
in that file too.

Quit behaviour is configurable (Settings › Activation): temporary activations are always removed;
manual and auto-activated fonts are removed on quit only if you choose; by default manual
activations are restored the next time Fontwell opens.

## Permissions, entitlements and sandboxing

| Permission | When it's requested | Why |
|---|---|---|
| **Automation** (per app) | Only when you click Allow… for that app (onboarding, Help › Permissions Guide, Settings › Auto Activation) or use Apply Font with it | Read the front document's path and set the font of the current selection. Nothing else is read or changed. |
| **Folder access** | When you add a folder or open a library with a file panel | Stored as security-scoped bookmarks and restored at launch. No System Settings change. |
| **Open at login** (optional) | When you turn it on | `SMAppService.mainApp`; appears in System Settings › General › Login Items & Extensions. |
| Accessibility, Full Disk Access, Screen Recording, Input Monitoring, admin password | **Never requested** | No feature needs them. |
| Network | Google Fonts and icon collection downloads you start, disclosed preview/refresh preferences, and update checks | No prompt. Hosts are allow-listed: `fonts.google.com`, `fonts.googleapis.com`, `fonts.gstatic.com`, `raw.githubusercontent.com`, `cdn.jsdelivr.net`, and `macloving.app` for update checks (Sparkle). |

The first-run walkthrough (and **Help › Permissions Guide**) explains each permission with its
live status: why it's needed, what Fontwell never does with it, one-click **Allow…** buttons
(Fontwell opens the target app in the background when macOS needs it running to ask), and
numbered steps for fixing it in System Settings — including that Fontwell only appears in the
Automation list after it has asked once, and what to do if macOS blocks a shared copy the first
time it's opened (**Privacy & Security › Open Anyway**).

**Entitlements:** `com.apple.security.automation.apple-events` (required for Apple Events under the
Hardened Runtime). Release builds enable the Hardened Runtime.

**Sandboxing — honest tradeoff:** Fontwell is designed for distribution outside the Mac App Store
and is **not sandboxed**, because a sandboxed app cannot:

- register fonts for *other* apps (session-scope registration from a sandbox is limited to the app),
- send Apple Events to arbitrary design apps without per-app temporary exceptions that App Review
  won't grant for a general-purpose tool,
- read Adobe Creative Cloud's synced-font folder or fonts registered from arbitrary locations.

Privileges are kept minimal instead: no Full Disk Access, no Accessibility, user-selected folders
only (via security-scoped bookmarks), allow-listed network hosts, no downloaded code is ever
executed, and every AppleScript receives user values as `argv` (never interpolated into source).

**Code signing:** the app target signs with Apple Development for your team (automatic
signing), so macOS keeps Automation approvals across rebuilds. The first command-line build on a
Mac may need `-allowProvisioningUpdates` so Xcode can fetch the development profile. For
distribution, the Macloving release script signs with Developer ID and notarizes (below).

## Integrations (capability matrix)

Settings › Auto Activation lists every adapter with its capabilities, permission state and an
honest verification status. "Verified" is shown only for code paths exercised against the real
app on a Mac.

| App | Missing fonts | Apply Font | Mechanism | Status |
|---|---|---|---|---|
| **Any saved document** (RTF/RTFD, DOCX, PPTX, XLSX, IDML, Sketch, PDF, SVG, HTML, CSS) | ✓ | — | File › Check Document for Missing Fonts…; also drop a document on the Dock icon | **Verified** |
| TextEdit | ✓ (saved RTF) | — (not scriptable) | Apple Events for the path + RTF font table | Implemented; needs Automation approval to verify |
| Microsoft Word | ✓ (saved .docx) | ✓ (text selection) | Apple Events + DOCX parsing | Implemented |
| Microsoft PowerPoint | ✓ (saved .pptx) | ✓ (text selection) | Apple Events + PPTX parsing | Implemented |
| Microsoft Excel | ✓ (saved .xlsx) | ✓ (selected cells) | Apple Events + XLSX parsing | Implemented |
| Keynote, Pages, Numbers | Manual check | ✓ (selected text boxes/shapes) | Apple Events (`object text` of the selection) | Implemented |
| Pixelmator Pro | ✓ (text layers) | ✓ (selected text layers) | Apple Events | Implemented |
| Figma | ✓ | — | Fontwell Connector plug-in → `fontwell://` link | Fontwell side verified; plug-in must be loaded in Figma |
| Adobe InDesign / InCopy | ✓ (with installed status) | ✓ InDesign | Apple Events `do javascript` (ExtendScript) | Implemented; not installed here |
| Adobe Photoshop / Illustrator | ✓ | ✓ | Apple Events `do javascript` | Implemented; not installed here |
| Sketch | ✓ (saved .sketch) | — | Document parsing | Manual check only |
| Adobe After Effects / Animate | — | — | Needs a CEP/UXP panel or JSFL extension | Connector required |
| Affinity | — | — | No public automation API or readable format | Connector required |
| QuarkXPress, OmniGraffle | — | — | Not implemented without a licensed copy to verify | Manual check only |

Missing-font matching: exact PostScript name first, then exact family + style, then **explicitly
labeled alternatives**, which are never selected automatically. Ambiguous matches (different
binaries/versions) require a choice. Silent Mode activates only unique exact matches and shows the
sheet for anything else. Remembered choices are stored per app/document.

Auto-activation runs when you switch to an enabled app (and when you press the manual-check
shortcut). Only Automation-based adapters with permission granted are used.

## Figma plug-in

See [`Integrations/FigmaPlugin/README.md`](../Integrations/FigmaPlugin/README.md). In short:
**Plugins › Development › Import plugin from manifest…** → choose
`Integrations/FigmaPlugin/manifest.json`. The plug-in scans the file for missing family/style pairs
and opens `fontwell://missing-fonts?…` (no network access, never modifies the document). Fontwell
validates the request (size limit 96 KB, at most 500 fonts, names ≤ 256 characters, no control
characters) and shows the Missing Fonts sheet. Reopen the Figma file after activating.

## Google Fonts, Adobe Fonts and icon fonts

**Google Fonts** — Sync Now downloads the official public catalog metadata (~3 MB) and caches it
for offline use. While you browse, small preview subsets (a few KB) load on demand; turn this off
in Settings › Sources. Families download only when you click Download: files come from
`fonts.gstatic.com` (variable fonts where Google provides them), each file is verified with Core
Text before indexing, and the license file (OFL/Apache) is saved alongside. Refreshing never resets
your tags, sets or favorites.

**Adobe Fonts** — Fontwell reads the fonts Creative Cloud has already synced
(`~/Library/Application Support/Adobe/CoreSync/plugins/livetype/.r`) as a read-only source. It never
signs in, reads credentials or contacts Adobe. Adobe fonts are activated by Creative Cloud, so
Fontwell shows them as installed and disables deactivation with an explanation. If Creative Cloud
isn't installed or font syncing is off, the source explains how to enable it.

**Icon fonts** — Symbol fonts already on your Mac (Zapf Dingbats, Webdings, Wingdings, Bodoni
Ornaments…) appear automatically. Two open-source collections can be downloaded on request, pinned
to exact versions: **Material Symbols Outlined** (Apache 2.0) and **Lucide** (ISC). Glyphs are
searchable by name and code point; drag a glyph into a design app (SVG `public.svg-image`, PDF
vector and the character are offered) or use Copy SVG, Copy Character, Copy Unicode and Export SVG.

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Activate / Activate Temporarily / Deactivate | ⌘R / ⌥⌘R / ⇧⌘R |
| Import Fonts | ⌘I |
| New Library / Open Library / Add Folder | ⌘N / ⌘O / ⌥⌘O |
| New Smart Filter | ⌥⌘N |
| Grid / List | ⌘1 / ⌘2 |
| Show every style (expand families) | ⌘G |
| Edit preview text | ⌘E |
| Larger / smaller / default preview | ⌘+ / ⌘− / ⌘0 |
| Search / Filters | ⌘F / ⌥⌘F |
| Select the first search result | Return in the search field |
| Font details window | Space (or double-click, or ⌘Y) |
| Apply Font to the other app's selection | ⌘↩ |
| Star | ⌘D |
| Remove (context-aware, always confirmed) | ⌘⌫ |
| Float on Top | ⌥⌘T |
| Settings | ⌘, |
| Escape | clears search, then closes filters, then clears selection |

Global shortcuts (Show Fontwell, Check front app for missing fonts) are set in Settings and use the
Carbon hot-key API, which doesn't need Accessibility access.

## Performance

- The window appears immediately from the cached index; installed fonts, folders and libraries
  are then re-scanned incrementally (unchanged files — same size and modification date — are
  skipped). New results stream into the browser in batches.
- Parsing and hashing run with bounded concurrency (up to 8 files at a time), inside autorelease
  pools, and are cancellable. Descriptor parsing is de-duplicated per file.
- Search, filtering and sorting run on an immutable snapshot off the main actor and are cancelled
  by newer input.
- FSEvents changes are coalesced (debounced) and applied incrementally; only changed files or
  directories are re-indexed.

Measured by `PerformanceTests` (Debug build, Apple silicon, synthetic catalogs):

| Catalog | Snapshot build | Full query | Search | Filter + sort |
|---|---|---|---|---|
| 10,000 faces | 0.017 s | 0.022 s | 0.024 s | 0.008 s |
| 50,000 faces | 0.093 s | 0.111 s | 0.130 s | 0.038 s |

Test thresholds are deliberately generous (3 s / 1.5 s for 10k; 12 s / 6 s for 50k) so they catch
algorithmic regressions without being brittle to machine speed. Indexing the ~390 installed font
files of a stock macOS 27 system (746 styles, including SHA-256 hashing) takes a few seconds in the
background on first launch.

## Troubleshooting and diagnostics

- **Settings › Advanced › Export Diagnostics…** writes a JSON report (versions, counts, settings,
  integration states, recent events). Paths are shortened unless you tick *Include full file paths*.
  Nothing is uploaded.
- **Rebuild Index** re-reads every font; organization is kept. **Clear Preview Cache** clears only
  Fontwell's own caches — never macOS or other apps' font caches.
- **A font won't activate:** open the batch result (it lists the reason), or the Activity popover
  in the top bar. Common reasons: another active font already provides the PostScript name, the
  file is on an offline volume, or it's a web font.
- **An app isn't auto-activating:** Settings › Auto Activation › the app › Details › Run
  Diagnostics shows whether it's installed, running, whether Automation is allowed, and whether a
  harmless script call succeeds. *Open Automation Settings* jumps to the right System Settings pane.
- **Folder shows "Permission needed" or "Folder missing":** choose *Locate Folder…* in its menu.
- **Logs:** `./script/build_and_run.sh --logs`, or Console with subsystem `com.macloving.fontwell`.
  Paths are logged as private.

## Known limitations

- **Automation-based adapters need your approval.** macOS asks once per app when you enable it;
  ad-hoc-signed development builds may be asked again after rebuilding. Only document checking,
  the Figma link handler and App Sets were exercised end-to-end during development; the Apple
  Events adapters are implemented and unit-tested but are labeled "not verified on this Mac" until
  you approve Automation and run their diagnostics.
- **Adobe apps, Sketch, QuarkXPress and OmniGraffle weren't installed** on the development Mac, so
  their adapters can't be verified here.
- **Affinity, After Effects and Animate** have no public automation surface Fontwell can use from
  outside the app; they're listed as *Connector required*.
- **iWork files** use a private format, so missing-font detection there is manual (Keynote, Pages
  and Numbers show their own warning); Apply Font works on selected text boxes and shapes.
- **Registration is per file:** activating one face of a collection activates the file's other
  faces.
- **Type 1 fonts:** indexed only if the running macOS can still parse them; otherwise they're
  reported as unsupported, never "imported".
- **Suitcase Fusion vaults:** the migration assistant imports the font files it can find and keeps
  folder structure as sets; tags and other metadata in Suitcase's private database are not read.
- **Launch at login** requires the app to live in a stable location such as `/Applications`
  (SMAppService reports this in Settings if it can't register a build from DerivedData).

## Acknowledgements

Fontwell bundles two third-party font families for its own interface:

- **Geist and Geist Mono** v1.8.2 — © 2024 The Geist Project Authors, SIL Open Font License 1.1 —
  <https://github.com/vercel/geist-font> (licence in `Fontwell/Resources/Fonts/Geist-OFL.txt`)
- **Fraunces** v1.000 — © 2018 The Fraunces Project Authors, SIL Open Font License 1.1 —
  <https://github.com/undercasetype/Fraunces> (licence in `Fontwell/Resources/Fonts/Fraunces-OFL.txt`)

It bundles no third-party code. Icon collections are downloaded only on request,
from their official, version-pinned sources, with their licenses saved alongside:

- **Material Symbols** — © Google LLC, Apache License 2.0 — <https://fonts.google.com/icons>
- **Lucide** — © Lucide Contributors, ISC License (portions © Cole Bemis, MIT) — <https://lucide.dev>

Google Fonts families are licensed under the SIL Open Font License or Apache License; each download
includes its license file. Test fixtures are generated at test time from fonts that ship with macOS
and are never distributed.
