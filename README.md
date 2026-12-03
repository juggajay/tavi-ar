# Tavi AR

A small MIT iPhone app for placing a timber frame on real floor points. Requires iOS 17 and an AR-capable iPhone. No account or third-party packages.

Open a model from Tavi, walk to corner A, aim the cross at the floor near your feet, and tap **Mark A** when it is green. Repeat for B. The frame appears at its original size. Check C if offered: its miss is measured against the two-point placement, then all three points improve the fit. **Lock** keeps touches from moving the frame. **Adjust** enables 10 mm moves and 0.1° turns around the marked points' centre. Along follows the model's X axis; across follows Z. **Done** disables these controls again.

While locked, switch pieces on or off, re-align, or save a camera photo with the frame to Photos. Mesh-capable phones also offer “Real objects hide frame”. That switch starts off. The built-in **Try the sample** frame needs no server. Both phone orientations work; controls scroll on smaller screens. Long-press **Tavi AR** for the last 200 diagnostic events.

Expect centimetres over several metres, with worse results on plain floors, in glare, or with poor tracking. The phone can drift. A small two-point fit error does not prove the corners are right. Check the third point, inspect other corners, and re-align when needed. This is a visual aid, not a measuring instrument. Save a photo only after checking the frame's position.

## Open from Tavi

Tavi opens `taviar://open?manifest=<percent-encoded HTTPS URL>`. For example, in the web app:

```js
window.location.href = 'taviar://open?manifest=' + encodeURIComponent(manifestURL);
```

GET the manifest URL to return this JSON (unknown fields are ignored):

```json
{
  "version": 1,
  "title": "Four walls on a 6000 x 4000 base",
  "model_url": "model.usdz",
  "log_url": "log",
  "units": "m",
  "points": [
    { "id": "A", "label": "First corner (orange cross)", "at": [0, 0, 0] },
    { "id": "B", "label": "Along the long edge", "at": [6, 0, 0] },
    { "id": "C", "label": "Opposite corner", "at": [6, 0, -4] },
    { "id": "D", "label": "Along the short edge", "at": [0, 0, -4] }
  ],
  "outline": [[0,0,0], [6,0,0], [6,0,-4], [0,0,-4]],
  "pieces": [
    { "name": "Wall W1", "entities": ["1/stud-0", "1/plate-b"] },
    { "name": "Wall W2", "entities": ["2/stud-0"] }
  ]
}
```

`version`, `title`, `model_url`, `units`, and at least two uniquely named `points` are required. Version must be 1, units must be `m`, and every position must contain three finite numbers. Points are in the USDZ's own space, metres, Y up, at floor level. A and B should be far apart; put C off that edge. The app uses the first two points and optionally the third; extra points still appear on the plan. The solver itself accepts 2–8 pairs.

`log_url`, `outline`, and `pieces` are optional. Model and log URLs may be absolute or relative to the final manifest URL. All addresses, including redirects, must use HTTPS, except `http://localhost` and `http://127.0.0.1` for tests. Use a certificate trusted by the phone for a private host. Short-lived keys can be in paths or queries; addresses are held in memory for the current session, never written to preferences or diagnostics. Downloads use a temporary UUID-named cache file, removed after loading. A fresh link replaces the current frame.

Piece names refer to entities anywhere in the loaded hierarchy. A name matches either exactly or after replacing every character outside `[A-Za-z0-9_]` with `_`. Hiding a parent hides its children. Overlapping groups stay hidden until every group that hides them is switched on. Keep exporter names unique after sanitising. No scale change is applied.

When `log_url` is present, events are POSTed best-effort as JSON:

```json
{"at":"2026-01-01T00:00:00Z","event":"solve_result","detail":{"yaw_radians":"0.3","rms_metres":"0.018"}}
```

Events cover opening, model downloads (HTTP status), loading (entity count), marked points (local AR world coordinates), solving, lock, re-align, camera errors, interruptions, and tracking changes. They contain no URLs, keys, photos, personal data, or geographic location. Each POST has a short timeout and one attempt, with no retry. Details are strings. Nothing is persisted by the logger.

## Alignment and tests

`Packages/AlignKit` uses only Swift and Foundation and runs on Linux. The solver centres both sets, fits yaw from horizontal cross/dot sums, and subtracts the rotated model centroid from the world centroid for translation (including mean height difference). It returns per-point distances and their RMS. Gravity supplies up; scale stays at 1. Any pair below 0.3 m is refused, as is a pair whose lengths differ by more than `max(5% of model distance, 0.15 m)`. The error names the pair and its difference. A third point's displayed miss is measured **before** refitting; overall fit error is measured **after** refitting. Nudging is manual and does not recompute these measurements.

```sh
swift test --package-path Packages/AlignKit
node --test Tests/server.test.mjs
```

The dependency-free Node 18+ server double generates a 3 m × 2 m USDZ, serves its manifest, and prints diagnostic POSTs. For a simulator on the same computer:

```sh
node Tools/tavi-double.mjs --host 127.0.0.1 --port 8000
xcrun simctl openurl booted 'taviar://open?manifest=http%3A%2F%2F127.0.0.1%3A8000%2Fmanifest.json'
```

A simulator can exercise downloads but needs a real phone for floor tracking. For a phone, supply an existing trusted TLS certificate and key and your private hostname:

```sh
node Tools/tavi-double.mjs --host 0.0.0.0 --port 8443 --cert cert.pem --key key.pem --origin https://tavi.local:8443
```

Open `https://tavi.local:8443/` on the phone and tap **Open in Tavi AR**. Localhost on the phone refers to the phone itself.

## Build

On a Mac with Xcode (Swift 5.9 or later):

```sh
brew install xcodegen
xcodegen generate
open TaviAR.xcodeproj
```

The bundle ID default is set once in `project.yml`; change it there for your own app. Select your signing team in Xcode for a device build. Build number defaults to 1 and CI overrides `TAVI_BUILD_NUMBER` with its run number. Version is 0.1.0. The generated project and Info.plist are ignored. No Xcode project is checked in.

`test.yml` runs the tests above on Ubuntu and macOS for pushes and pull requests. `ios-build.yml` builds on pushes, selects the newest installed stable Xcode, installs XcodeGen, generates the project, and runs:

```sh
bash .github/scripts/select-xcode.sh
brew install xcodegen
xcodegen generate
set -euo pipefail
mkdir -p build
xcodebuild -project TaviAR.xcodeproj -scheme TaviAR -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData TAVI_BUILD_NUMBER="$GITHUB_RUN_NUMBER" \
  CODE_SIGNING_ALLOWED=NO build 2>&1 | tee build/ios-build.log
```

Failure logs are uploaded as workflow artifacts. This first version was authored on Windows without Swift or Xcode; Swift tests and iOS compilation have to be checked by CI. Phone testing is needed for AR, occlusion, Photos, and private-network permissions.

## TestFlight setup

`testflight.yml` runs only when started manually. It checks all secrets in its first step and fails with the missing names before doing any work. The five repository secrets are mapped together in the job's `env`:

| Secret | Source |
| --- | --- |
| `ASC_KEY_ID` | App Store Connect → Users and Access → Integrations → App Store Connect API: key ID for a team API key with Admin access for automatic signing. |
| `ASC_ISSUER_ID` | Issuer ID shown beside those team API keys. |
| `ASC_PRIVATE_KEY_BASE64` | Base64 of the downloaded `.p8` private key for that API key. Download it when creating the key; the download is offered once. On a Mac: `base64 -i AuthKey.p8` (paste the output as one line). |
| `APPLE_TEAM_ID` | Team ID in the developer account's Membership details. |
| `APP_BUNDLE_ID` | Your explicit App ID registered under Certificates, Identifiers & Profiles → Identifiers, also used by the app record in App Store Connect. |

Create that app record first, enable the API key's access to signing resources, and accept current developer agreements. The workflow uses automatic signing and Xcode's API-key authentication to obtain signing assets. Its export plist uses `method: app-store-connect` and `destination: upload`; export uploads the archive directly. Build numbers come from this workflow's increasing run number; keep them above any builds uploaded elsewhere. Processing in App Store Connect still follows the upload.

After Xcode selection, key decoding, export plist creation, and project generation, the signing commands are:

```sh
set -euo pipefail
mkdir -p build
xcodebuild -project TaviAR.xcodeproj -scheme TaviAR -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/TaviAR.xcarchive \
  -allowProvisioningUpdates -authenticationKeyPath "$RUNNER_TEMP/AuthKey.p8" \
  -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="$APP_BUNDLE_ID" \
  CODE_SIGN_STYLE=Automatic TAVI_BUILD_NUMBER="$GITHUB_RUN_NUMBER" \
  archive 2>&1 | tee build/archive.log
xcodebuild -exportArchive -archivePath build/TaviAR.xcarchive \
  -exportOptionsPlist ExportOptions.plist -exportPath build/export \
  -allowProvisioningUpdates -authenticationKeyPath "$RUNNER_TEMP/AuthKey.p8" \
  -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  2>&1 | tee build/upload.log
```

The temporary signing key is removed even on failure. Signing logs are uploaded on failure. TestFlight needs the secrets and account setup above; it has not been exercised here.

## Licence

MIT. Copyright © 2026 The Tavi contributors. See [LICENSE](LICENSE).
