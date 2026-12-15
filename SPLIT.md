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
6. Restyle the remaining old screens with `SD` parts (practice table on paper, scoreboard in ink).

## To try it

1. In Xcode, open the `split-projects` branch.
2. Pick the **Bench Tools** scheme and run it on your iPhone; then pick **Scoreboard App** for SCOPED Vision.
3. If Xcode asks about signing for `com.scoped.bench`, let automatic signing register it.
4. Run the parity check from `CLAUDE.md` before merging.
