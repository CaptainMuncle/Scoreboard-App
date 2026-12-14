# SCOPED vision: film overlays, coach reviews, imports, app flow

Reference for the brand, the film overlay, the automatic review and the app's flow. Written December 2026.

## 1. What the broadcasts draw (and what SCOPED now draws)

| On TV | Who makes it | SCOPED |
| --- | --- | --- |
| Ring on the floor under a player, glowing, in perspective | Vizrt Viz Libero / Viz Arena (NBA teams, e.g. Trail Blazers), Ross Piero | **Done.** A ring under every player in team colours; the picked player in LED orange (`FilmOverlay.swift`) |
| Player's path behind them, and where they go next | Libero "player trails", Second Spectrum "CourtVision" | **Done.** The Play Creator move styles (cut solid, dribble dots, pass wave, screen T) laid on the real floor |
| Freeze frame, then an arrow draws in: "he should be here" | Every halftime breakdown (TNT, ESPN, NBC) | **Done.** The review freezes at the key moment and the better path grows in green |
| Red dashed ring: "the problem" | Same | **Done.** Mistakes get a red dashed ring and a label in front of the player |
| Labels like "OPEN SHOOTER", "HELP" | Same | **Done.** Small pill tags, broadcast-style |
| Shaded areas (open lane, help line, the gap) | Libero region tools | Next: draw the help line and the gap at the shot (both are already in the model) |
| Spotlight: everything darker except one player | Libero | Next |
| 3D fly-through replays | Amazon Prime 360 (2026–27 season) | Not for now (needs many cameras) |

How it works: the court setup gives a court → picture mapping; with a moving camera it's one per moment
(server `projection.py`, app `FilmProjection`). Everything is drawn in court feet, so the same drawing
code serves the court replay, the live film and the exported video.

## 2. How film channels tell a story (template for the review and for YouTube)

Thinking Basketball ("film study plus stats"), BBallBreakdown (a coach drawing on the film), Half Court Hoops (coach's cut):

1. **Hook:** the number or the claim in one line ("4/5 from the field", "No help from the weak side, 4 times").
2. **Proof:** the clip at normal speed.
3. **Freeze:** stop at the decision. Ring the player.
4. **Draw:** the right play grows in. One idea per freeze.
5. **Replay:** run it again with the drawing up.
6. **Takeaway:** one sentence a player can remember ("Two passes away, sink to the help line").

The automatic review video follows this:
- title card
- for each item: the stat card ("Hook"), then up to 2 clips, each a proof, a freeze with the drawing, and the replay with the drawing up
- a takeaway caption during the freeze
- the SCOPED watermark and end card

Look: black cards, condensed bold type, green for "keep doing", red for "fix", LED orange for the brand.
Same as the app.

**For the YouTube and social channel:** the channel list didn't come through in the message. Send it and
the formats can be matched (length, pacing, thumbnail style, captions). The exported review is already 16:9.
A 9:16 version for Reels, TikTok and Shorts is a small change: the same frames, cropped around the ringed player.

## 3. What the other apps do

| App | Their flow | What to take | What we do better |
| --- | --- | --- | --- |
| Hudl (+ Assist) | Fixed gym camera uploads by itself; people tag the film for you (12–24 h, paid on top of a $400–1,600/yr plan) | "Film just shows up"; the library is organised by game | Stats in minutes, not a day; the review tells you what to fix and draws it; free |
| Veo | $1,300 camera plus a subscription; auto-follow film; analytics are add-ons | One-tap download/share of the whole game | Works with film you already have, from any source |
| BallerCam | iPhone in a 180° case; livestream; someone logs stats live on a second phone | Phone-only hardware | No second person logging: tracking is automatic |
| HomeCourt | Point the phone, shoot, get a shot chart and live feedback (individual workouts) | Instant, playful feedback; drills | Full 5-on-5 games, team play, decisions off the ball |
| Hoops Geek | Play designer, practice plans, team management | Clean play drawing | Our drawings are on the real film, from the real game |

## 4. Proposed app flow (simplest version)

What SCOPED is for: **game film in → what to fix, shown on the film → share it with the team.**

**Now:**
- Tabs: Film, Replay, Stats, Players, Team.
- Each game has pages: Summary, Review, Shots, Box, Plays, Replay.
- Replay, Stats and Players show up both as tabs and inside a game.

**Proposed:** three tabs.

1. **Games**
   - The list, with one big **Add game** button. It covers a link, Photos, Files, recording now, and the "Where's my film?" guide.
   - A game that's still working shows its live progress.
2. **Game**: the game you opened, paging sideways.
   - **Review** first: 3 to keep, up to 5 to fix, Watch and Share.
   - **Film**: the whole game with rings and paths; tap a player to follow them.
   - **Stats**: box score with the shot chart on top.
   - **Plays**: every possession, tap to watch.
   - The court Replay becomes a switch inside Film ("Film / Court"), so it's not a separate place.
3. **Team**
   - Players (season view per player, each with their own review)
   - Practice plans
   - Scoreboard
   - Settings

**What goes away:**
- The separate Replay, Stats and Players tabs: they repeat what's in a game.
- The Summary page: its numbers move into the Review header.

**Priorities:**
1. Import → Review.
2. Film overlay.
3. Share video.
4. Stats.
5. Everything else.

This is a bigger move (tabs are shared with the scoreboard side and with the website, see PARITY.md),
so it's waiting on the owner's go-ahead.

## Sources

- Viz Libero (telestration, player markers, arrows): https://www.vizrt.com/products/viz-libero/
- Viz Arena (graphics on the court): https://www.vizrt.com/products/viz-arena/
- NBA producer on Libero/Arena: https://www.thebroadcastbridge.com/content/entry/21311/how-data-driven-sports-graphics-drive-audience-engagement
- Prime 360 (Amazon NBA): https://www.geekwire.com/2026/amazons-nba-coverage-adds-prime-360-ai-replays-that-fly-the-camera-through-the-action/
- NBA on Prime features: https://press.amazonmgmstudios.com/us/en/press-release/prime-sports-introduces-new-suite-of-interactive-f
- Camera comparison (Hudl, Veo, BallerCam; vendor-written): https://traceup.com/academy/trace-vs-veo-vs-hudl-vs-pixellot-vs-ballercam-which-basketball-camera-is-best
- Tracking apps compared: https://highlightfactory.app/blog/basketball-tracking-apps-compared
- HomeCourt: https://apps.apple.com/us/app/homecourt-basketball-training/id1258520424
- The Hoops Geek: https://app.thehoopsgeek.com/
- Thinking Basketball: https://en.wikipedia.org/wiki/Thinking_Basketball
- How Thinking Basketball videos are made: https://thef5.substack.com/i/165761103/a-refreshing-q-and-a-with-mike-de-la-rosa-video-producer-for-thinking-basketball
