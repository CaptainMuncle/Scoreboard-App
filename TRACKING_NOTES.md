# SCOPED Vision tracking: handoff notes for the Xcode agent

Everything new lives in `Scoreboard App/Tracking/`. The project uses folder-synchronized groups, so the files are already in the app target. **Build, then fix any compile errors** (this code was written outside Xcode and has not been compiled yet).

## Things to do in Xcode
1. **Capability:** Signing & Capabilities → add **Sign in with Apple** to the iOS app target.
2. **Build** for an iPad or iPhone. Fix any errors you hit. Common ones:
   - The project uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Types that run off the main thread are marked `nonisolated`: `OnDeviceDetector`, `OnDeviceShotTracker`, `OnDeviceSession.Engine`, `SegmentWriter`, `Homography`, `Keychain`. If the compiler complains about isolation, fix it by adding or removing `nonisolated` / `@MainActor`. Don't move the detection work onto the main thread.
   - `OnDevice/ScopedDetector.mlpackage` is a YOLO11n Core ML model (640 input, raw output `[1,84,8400]`, no NMS). Xcode generates a `ScopedDetector` class from it, but the code loads it by URL (`Bundle.main.url(forResource: "ScopedDetector", withExtension: "mlmodelc")`), so a name clash doesn't matter. If the model can't be found, the app falls back to Vision's human detector and turns off ball tracking.
3. **Placeholder:** `AppSettings.cloudURL` defaults to `https://cloud.scoped.app`. Change it to the real hosted server address once one exists.
4. Don't add the Python server (`scoped-vision-server.zip`) to the app target. It runs on a computer or a cloud server.

## What changed
| Area | Files |
|---|---|
| Auto quality | `Quality/QualityTier.swift`, `Quality/QualityGovernor.swift`, `SegmentWriter.swift` (tier per segment), `CameraController.swift` (`setNextSegment`, dropped-frame count) |
| Accounts / cloud | `Account/AccountManager.swift` (Sign in with Apple, delete account), `Account/Keychain.swift`, `AppSettings.swift` (`serverMode`, `cloudURL`, `cloudToken` in Keychain, `qualityMode`, `processingMode`, `maxTierName`, `hasServer`) |
| On-device tracking | `OnDevice/*`: YOLO decode, wrists, jersey colour, live make/miss counting, detections sent as JSON to `POST /api/sessions/{id}/detections` |
| Court setup on the iPad | `Court/CourtCalibration.swift`, `Court/CourtSetupView.swift` (tap landmarks, rims; saved and sent with `PUT /calibration`) |
| Server API | `ServerClient.swift` (Bearer token in cloud mode, segment upload returns a quality recommendation, `quality`, `putCalibration`, `postDetections`, `signInWithApple`, `me`, `deleteAccount`) |
| Uploads | `UploadQueue.swift` (tier / probe headers, upload speed, offline games re-attached when a server appears, stops on 402 "plan limit") |
| Game flow | `GameModel.swift`: **Start works with no server.** It records and tracks on the device, then uploads once a server is reachable. |
| UI | `TrackingCameraView.swift` (quality chip, Set up court, on-device makes panel), `TrackingSettingsView.swift` (Cloud vs My computer, Auto/Manual quality with advanced options, processing mode), `TrackingHub.swift` (creates `AccountManager`, passes `quality` / `onDevice` / `account` environment objects) |

## Processing modes (`settings.processingMode`)
- `both` (default): video goes to the server for full stats, and makes/misses are counted live on the device.
- `server`: video only.
- `device`: only tracking data is sent (tiny uploads). Full stats still need a server for possession and play types.

## Auto quality, in short
The first clip of a game is recorded at **high** (1080p60) as a test. The server compares it at lower resolutions, bitrates and frame rates and replies with the cheapest tier that still finds every player and the ball. It retests every 5 minutes. The phone also steps down by itself for heat, low battery, dropped frames, a growing upload backlog or slow upload speed (keeping 25% headroom). It waits 60 s before stepping back up. Manual mode uses exactly the user's settings. The plan caps the top tier (free → 1080p30, pro → 1080p60, team → 4K60).
