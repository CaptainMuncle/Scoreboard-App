# App Store submission checklist

Version **1.0**, build **4**. Bundle ID `com.scoped.myapp`.

## Links (live on SCOPED Cloud)

| Field in App Store Connect | URL |
| --- | --- |
| Privacy Policy URL | https://captainmuncle--scoped-web.us-east.modal.run/privacy |
| Support URL | https://captainmuncle--scoped-web.us-east.modal.run/support |
| Terms (paste in License Agreement → custom, or leave Apple's standard EULA) | https://captainmuncle--scoped-web.us-east.modal.run/terms |

The pages live in `scoped-vision-server/server/scopedvision/legal.py`. To add a contact email,
add `SCOPED_CONTACT_EMAIL` to the `scoped-secrets` Modal secret and run `bash cloud/deploy.sh`.

## App Privacy (App Store Connect → App Privacy)

"Do you or your third-party partners collect data from this app?" **Yes.**

| Data type | Linked to user | Used for tracking | Purpose |
| --- | --- | --- | --- |
| Contact Info → Name | Yes | No | App Functionality |
| Contact Info → Email Address | Yes | No | App Functionality |
| Identifiers → User ID | Yes | No | App Functionality |
| User Content → Photos or Videos | Yes | No | App Functionality |
| User Content → Other User Content (player names, stats) | Yes | No | App Functionality |
| Usage Data → Product Interaction (minutes tracked) | Yes | No | App Functionality |

Everything else: not collected. No tracking, no ads, no analytics SDKs.
This matches `Scoreboard App/PrivacyInfo.xcprivacy`.

## Other questions

| Question | Answer |
| --- | --- |
| Price | Free. No in-app purchases. |
| Encryption | Standard HTTPS only (already set: `ITSAppUsesNonExemptEncryption = NO`). |
| Age rating | 4+ (no objectionable content; user video is private to the account). |
| Category | Sports |
| Sign-in required? | Only for game tracking. Scoreboard, practice plans and the watch work without it. |
| Account deletion | Team → Settings → Delete account (also in the Games tab settings). |
| Content rights | Users upload their own game film. Terms say only use video you have rights to. |

## Notes for App Review (paste into "Notes")

> Scoreboard is a free basketball scoreboard and game-tracking app for coaches.
> The scoreboard works without an account: open the app on an iPhone and an iPad and they link
> over the local network. Game tracking uses Sign in with Apple; any Apple ID works, and video is
> processed on our cloud servers (SCOPED Cloud). Accounts can be deleted in Team → Settings →
> Delete account. There are no purchases.
> Record screen (Games page, or the SCOPED control in Control Center) uses Apple's screen sharing
> sheet to record a game the coach is watching in another app (for example Hudl), and sends it to
> SCOPED Cloud for stats. Recording only starts after the coach picks the screen in Apple's sheet,
> and the Live Activity shows it's running; it stops from the Stop button or the status bar.

## Before you press Submit

1. In Xcode: Product → Archive, then Distribute → App Store Connect (build 5).
2. Add screenshots: 6.9" iPhone (required) and 13" iPad (the app runs on iPad).
3. Fill the links, App Privacy and notes above.
4. Pick build 5 under the version, then Add for Review → Submit.
