# SCOPED iOS app

- The website (`~/Documents/scoped-vision-server/website`, live at https://scoped-vision.vercel.app) is the
  same product as this app: same tabs, screens, numbers and look, same server API.
- Read **~/Documents/scoped-vision-server/PARITY.md** before changing a screen, a stat, a setting or a server
  call. A feature isn't done until it's on both, or a **todo** row in PARITY.md says what's missing.
- Stats math must match `website/js/stats.js` and `website/js/lens.js` (SVLens.swift has the same results).
- Before finishing: build in Xcode, then run
  `python3 ~/Documents/scoped-vision-server/tools/parity_check.py "/Users/andrewlamb/Documents/Scoreboard App"`.
- Never delete files: move them to `_to_delete/`.
