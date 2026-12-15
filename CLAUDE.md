# SCOPED iOS app

- This project builds **two apps** (see `SPLIT.md`): target `Scoreboard App` is **SCOPED Vision**
  (recording, tracking, film, stats, account) and target `Bench Tools` is the scoreboard, practice
  planner, drill library and play creator, with the Apple Watch app. Put new Vision screens in
  `Scoreboard App/Vision/` or `Scoreboard App/Tracking/`, new Bench screens in `Bench Tools/` or
  `Scoreboard App/Bench/`.
- Both apps follow the shared design guide through `Shared/ScopedDesign.swift` (`SD`): black for live,
  games and film; white paper for planning; four playstyle colors; shots are orange; no pixel art.
  Use `SD` parts for new screens and redesign each screen you move, don't copy the old look.

- The website (`~/Documents/scoped-vision-server/website`, live at https://scoped-vision.vercel.app) is the
  same product as this app: same tabs, screens, numbers and look, same server API.
- Read **~/Documents/scoped-vision-server/PARITY.md** before changing a screen, a stat, a setting or a server
  call. A feature isn't done until it's on both, or a **todo** row in PARITY.md says what's missing.
- Stats math must match `website/js/stats.js` and `website/js/lens.js` (SVLens.swift has the same results).
- Before finishing: build in Xcode, then run
  `python3 ~/Documents/scoped-vision-server/tools/parity_check.py "/Users/andrewlamb/Documents/Scoreboard App"`.
- Never delete files: move them to `_to_delete/`.
