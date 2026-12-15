# Three projects, one design

Everything SCOPED now lives in three projects. They share one design guide (ink and paper,
the four playstyles, the orange ball, one court and one play file) but do different jobs.

| Project | Where | What it holds |
| --- | --- | --- |
| **SCOPED Vision** (iPhone) | this Xcode project, target `Scoreboard App` | Record live, hoop tracking, film upload and review, stats, players, the SCOPED Cloud account. Share extension and the record-screen control come with it. Same product as the website. |
| **Bench Tools** (iPhone, iPad, Watch) | this Xcode project, target `Bench Tools` | Scoreboard and the iPad big board, the Apple Watch remote, practice planner, drill library, play creator. Works without an account. |
| **SCOPED game and Play Creator** (web) | the `play-creator` repo | The SCOPED coaching game, Playmaker PvP, Coach Monkle's tutorial, Court Lab and the web play creator. Bench Tools opens this play creator until a native one is built. |

The Unity demo (`scoped-demo` repo) is left as it is. Deleting it is your call.

## What changed in this Xcode project

- **Two app targets.** `Scoreboard App` is now shown as **SCOPED Vision** (same bundle id
  `com.scoped.myapp`, so it stays the App Store app). The new `Bench Tools` target has bundle id
  `com.scoped.bench` and its own icon set, entitlements and Info.plist in `Bench Tools/`.
- **The Apple Watch app moved to Bench Tools**, since it is a scoreboard remote
  (`com.scoped.bench.watchkitapp`).
- **Folders.** Scoreboard and practice files moved into `Scoreboard App/Bench/`. The SCOPED Vision
  entry point and its new tabs are in `Scoreboard App/Vision/`. Tracking code stays in
  `Scoreboard App/Tracking/` (the parity tools point there). Nothing was deleted.
- **New tabs from the design guide.**
  - SCOPED Vision: Home, Games, Record, Teams, You. All black. Record opens straight away, with no black
    loading screen; the camera warms up after the tap.
  - Bench Tools: Home, Practice, Score, Library, You. Home and Library are white paper; Score is black
    because it is live. On an iPad set to the big board, it shows the scoreboard the players see.
- **Design tokens.** `Shared/ScopedDesign.swift` holds the guide as code: ink, paper, court, the four
  playstyle colors and their text tints, 14 pt corners, 52 pt buttons, 44 pt touch targets, the three
  fonts, and shared parts (code label, LIVE tag, player disc, button, card). `Theme` in
  `Shared/ScopedTheme.swift` now reads from it, so older screens pick up ink, the orange ball and the
  playstyle colors without being rewritten.
- **Design guide version 4.** Brighter ball orange `#E8731F` (never as text on paper), element chips in
  place of pennant tags, and a minutes-by-element bar.
- **Fonts (version 4).** Drop `GreatVibes-Regular.ttf`, `BarlowCondensed-Bold.ttf`, `Inter-Regular.ttf` and
  `JetBrainsMono-Regular.ttf` into `Shared/Fonts/` and they switch on by themselves. Until then iOS fonts
  stand in: Snell Roundhand for the script and the condensed system font for scores.

## What works better now

- **Bench Home** runs practice: Start practice, then Now and Next with a Next drill button and End, plus the
  live score and a ticking clock. Each card opens its tab.
- **Elements on drills.** Press and hold a drill in the practice plan or the library to mark it Fire, Water,
  Earth or Air. The plan header and Home show minutes by element. Older saved drills open with no element.
- **Library** is searchable, filters by element, and a tap loads that drill on the practice clock.
- **Box score.** Pull the ring above the scoreboard down (or tap it) for a box score in scoreboard
  digits: points by quarter, free throws, 2s and 3s made, the side stat, timeouts left, lead changes,
  ties, biggest leads and the current run. "Show on big screen" puts it on the iPad display too. It
  counts from now on: older saved games open with empty quarters.
- **SCOPED Vision Record** has a second button to record a game playing in another app (Hudl, YouTube).

## Still shared, on purpose for now

Both app targets still compile everything in `Scoreboard App/`, because the scoreboard and the tracking
code call into each other (for example `GameStore` uses tracking types, the scoreboard screen has a
Track Game button, and Vision's old Team tab opens the scoreboard). Each app only *shows* its own tabs.

## Next untangling steps (one at a time, build after each)

1. Done: Bench Tools hides the Track Game button, the camera stats card, the camera coach card and the
   Camera Goal menu. The Bench target sets `BENCH_TOOLS`, read through `AppFlavor` in `Shared/AppFlavor.swift`,
   and no longer asks for the camera.
2. Done: Bench Tools no longer compiles `Scoreboard App/Tracking/` or `Scoreboard App/Vision/`.
   The font helpers moved to `Shared/ScopedFonts.swift`, the camera and account parts are behind
   `#if !BENCH_TOOLS`, the old combined root screens moved to `Vision/LegacyRoots.swift`, and each app has
   its own Siri shortcuts (scoreboard ones in `Bench/ScopedIntents.swift`, Record Screen in
   `Vision/VisionIntents.swift`).
3. Half done: SCOPED Vision still compiles `Scoreboard App/Bench/`, because the camera sends made shots to
   the scoreboard (`TrackingHub` calls `GameStore`). Next: pass made shots through a small shared protocol
   so Vision can drop the Bench folder.
4. Move the shared court, players, lines and play file into one Swift package that both apps and
   the watch use, matching the play file in the `play-creator` repo.
5. Build the native play creator in Bench Tools from that package, then retire the web view.
6. Done on `design-v6` (see Design v6 below); bundle Inter and JetBrains Mono next.

## Design v6 (branch `design-v6`)

Both apps now follow the Version 6 (Dec 15) design guide and its consistency pass.

- **Tokens** (`Shared/ScopedDesign.swift`): v6 ink and paper colors, element colors for ink and paper,
  ball orange only for live, recording and makes. Accent: Bench Tools and the watch are fire; Vision is
  ball orange. Corners 4/8/14, buttons 44, main button 52, score pads 56. Type is Inter
  (800 titles, scores, clocks; 700 stats; 500 text) and JetBrains Mono for small labels, snapped to the
  11 to 56 scale. Until the fonts are bundled, the system font stands in.
- **Removed:** script, condensed and seven-segment fonts (`SevenSegment.ttf` is in `_to_delete/`),
  grain, glow shadows, old hex colors, odd corner sizes.
- **New parts** (`Shared/ScopedComponents.swift`): `SDMark`, `SDHeader`, `SDIconButton`,
  `SDButtonStyle` (main, second, live, end), `SDMainButton`, `.sdMainButton {}`, `SDListRow`.
- **One layout:** each tab has the SCOPED header (mark, mono label, 28 pt title, at most two icon
  buttons), its content, and one main button above the tabs.
  - Bench Tools: Home (main button runs the practice), Practice (Start practice or Next drill; End is
    in the Now bar), Score (Start/Stop clock; Undo and a More menu in the header, with Next Period,
    Set Clock, Message, Horn, Possession, Scoreboard Connection and New Game), Library (Open play
    creator; New drill in the header), You (Connect scoreboard), and the watch.
  - Vision: Home (Import film; the cloud status is in the header label; recording moved to the Record
    tab), Games (Replay and Stats switch with a header icon), Record (live Record the court button; the
    screen-recording tile with its Stop button sits under it), Teams, You (Edit rules and flags).

**Untested:** nothing here has been built. There was no Xcode, no `swiftc`, no simulator and no
parity check (PARITY.md and `parity_check.py` live on the Mac). Please build both schemes and the watch,
run the parity check, and look at every tab before merging. Things to watch:
- Root screens hide the navigation bar; the old Team tab route to the scoreboard has no back button.
- Fixed type sizes: Dynamic Type no longer scales the text.
- Play group colors (`ActionCategory`, `SVLens`) still match the website's `js/cats.js`.
- The Controls widget and the share extension don't compile `Shared/`, so their colors are unchanged.

## Matches the website (Dec 15)

The coach web app now lives only at app.scopedsports.com, with the same tabs as SCOPED Vision (Home,
Games, Record, Teams, You), and its bench pages are gone. So:
- **SCOPED Vision** has Share watch link on Games and Record, like the web app's main button there. A live
  link plays from the coach's own computer, so the sheet says to make it at app.scopedsports.com on the
  computer, sends the scopedsports.com/watch page, and opens the coach web app. You gained an
  "On the web" section, and Privacy now opens scopedsports.com/privacy (terms and support stay on SCOPED
  Cloud for now).
- **Bench Tools** stays the manual scoreboard app (scoreboard, iPad board, watch, practice, drills, play
  creator). The web app no longer has any of these.
- All web addresses are in `Shared/ScopedLinks.swift`. No old addresses (scoped-vision.vercel.app,
  cloud.scoped.app) are left in the apps.
- `split-projects` and `design-v6` now point at the same commit, so either one builds everything.

## To try it

1. In Xcode, open the `split-projects` branch (the same commit as `design-v6`).
2. Pick the **Bench Tools** scheme and run it on your iPhone; then pick **Scoreboard App** for SCOPED Vision.
3. If Xcode asks about signing for `com.scoped.bench`, let automatic signing register it.
4. Run the parity check from `CLAUDE.md` before merging.
