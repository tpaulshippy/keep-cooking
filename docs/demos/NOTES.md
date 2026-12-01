# PASS 2 — Screen recordings of the real Keep Cooking app

Three MP4s of the REAL running app (no mockups), driven deterministically by
XCUITest while `simctl recordVideo` captures the simulator.

Recorded 2026-11-30 (dark-mode refresh): iPhone 16 Pro Max simulator
`Shot-16PM-69`, **iOS 26.5** (`0255F807-08F3-4D48-AA2D-4CD2A4A93CD0`),
**dark mode**, 1320×2868, H.264/yuv420p + faststart. Fresh `xcodebuild test`
runs of `DemoFlowsUITests/testOfflineLaunch`, `testIngestSave`,
`testPlanToList` (all passed). Only `apps/ios/**` (one test-infra fix,
below) + `docs/demos/**` + `docs/appstore/visuals.md` touched.

## Device & OS

- Simulator device for recordings: **KeepCooking26** (created for this pass),
  iPhone 16 Pro, **iOS 26.5** (`D54DE10D-E9FD-4E87-87C5-CCA9AF0BFB67`).
- Build destination (per brief): `platform=iOS Simulator,OS=18.5,name=iPhone 16 Pro`
  — `xcodebuild … -scheme KeepCooking build` → **exit 0**.
- Host: Xcode 27.2 (27B52), xcodegen 2.48.0, macOS 25G342.

### Why not 18.5 for the recording (honest deviation)

The app **builds** for 18.5 but **does not install** on any iOS 18.x simulator:
`installd` rejects the SDK-27-built widget appex —
`com.apple.widgetkit … does not correspond to a known extension point`.
Reproduced on two 18.5 devices (iPhone 16 Pro `A1836DF7…` and iPhone 16 Pro
Max `18946963…`). The full bundle (app + share + widgets extensions) installs
and launches cleanly on iOS 26.5, so all three videos were recorded there.
Genuine project fixes committed along the way (needed on every runtime):

- `Config/Info-Share.plist`: added missing `NSExtension`
  (`com.apple.share-services` + URL/text activation rule) and
  `CFBundleDisplayName` — without these, install fails everywhere.
- `Config/Info-Widgets.plist`: added `NSExtension` (`com.apple.widgetkit`)
  + `CFBundleDisplayName` (same reason).

## Driving decision

**XCUITest, not scripted taps.** New `KeepCookingUITests` target
(`type: bundle.ui-testing`, in `project.yml`, generated via
`xcodegen generate — no hand-edited pbxproj`) with
`apps/ios/UITests/DemoFlowsUITests.swift`: three tests, one per video, with
~1s pauses at key beats so the MP4 is watchable. Accessibility identifiers
added in `apps/ios/App/DemoFlows.swift` (+ 4 `ocr-*` ids in OCRScanView).
To record: start `simctl io recordVideo` in the background, run the single
test, then `kill -INT <simctl-pid>` (SIGINT finalizes the file; plain `kill`
leaves a 0-byte mp4 + `.sb-*` temp).

## Exact commands (2026-11-30 refresh; all exit 0 unless noted)

```sh
# recording device already exists: Shot-16PM-69, iPhone 16 Pro Max, iOS 26.5
UDID=0255F807-08F3-4D48-AA2D-4CD2A4A93CD0
xcrun simctl boot $UDID
xcrun simctl ui $UDID appearance dark

# video 1 (fresh install first; -f overwrites; kill -INT finalizes —
# plain kill leaves a 0-byte mp4)
xcrun simctl uninstall $UDID org.smidgen.app
xcrun simctl io $UDID recordVideo -f docs/demos/offline-launch.mp4 &
xcodebuild test -project apps/ios/Smidgen.xcodeproj -scheme KeepCookingTests \
  -destination "platform=iOS Simulator,id=$UDID" \
  -only-testing:KeepCookingUITests/DemoFlowsUITests/testOfflineLaunch  # passed
kill -INT <recordVideo pid>

# videos 2, 3 — same pattern with testIngestSave / testPlanToList (both passed)

# trim dead air only (springboard/install/teardown), CFR-normalize the
# variable-frame-rate sim capture, H.264/yuv420p + faststart:
ffmpeg -ss <start> -to <end> -i IN.mp4 -fps_mode cfr -r 30 \
  -c:v libx264 -crf 23 -preset medium -pix_fmt yuv420p \
  -c:a aac -movflags +faststart OUT.mp4
# cuts used: offline-launch [12.5,18.5]+[25.2,27.2]; ingest-save [9,40.5];
# plan-to-list [2,39]. Preview: window of ingest-save ending on the saved
# confirmation, ≤29.2s.
```

Unit suite (touched files it compiles): `xcodebuild test -scheme KeepCookingTests
-destination 'platform=iOS Simulator,name=KeepCooking26'` → **all passed**.

## What each video shows (2026-11-30 refresh, dark mode)

| File | Dur / size | Beats |
|---|---|---|
| `offline-launch.mp4` | 10.7s / 0.4MB | Fresh install → drawer-shell Recipes lists 15 seeded recipes with food photos (ember tint, dark mode); kill + relaunch → list persists (SwiftData offline-first). Springboard/install dead air trimmed (see below). |
| `ingest-save.mp4` | 33.8s / 1.6MB | + → Scan cookbook (OCR) → type “Cream of Mushroom / 8 oz mushrooms / 2 cups cream / Simmer 20 minutes.” → **Parse text** → editable preview → **Save recipe** → green “Saved …” confirmation. Fully local. Springboard head trimmed. |
| `ingest-save-preview-30s.mp4` | 29.1s / 1.5MB | Window ending on the saved confirmation (≤30s App Store preview slot), H.264/yuv420p + faststart. |
| `plan-to-list.mp4` | 37.0s / 1.7MB | Drawer → Plan week (seeded dinners) → **Add week to list** → “Added N items” → Shopping: aisle-sorted Weekly shop (PRODUCE/BAKERY/MEAT/DAIRY…) → check-off → recipe detail → Directions → **Start Cooking** → cook-mode step pager + Next. Springboard head/tail trimmed. |

Trims are dead-air only (springboard, install transitions, test teardown):
no in-app beats are cut or reordered.

## Test-infra fix found while recording

`testPlanToList` failed on `no shoppable item`: the `lists-view`
identifier is set twice (wrapper in `DemoFlows.swift` + inner `List` in
`ShopViews.swift`), so `firstMatch` can land on an element with an empty
subtree — and the row toggles' own identifier does not surface in the live
hierarchy at all. Fixed by removing the redundant outer tag and tapping the
first item's toggle by position relative to its known label, with a
`"13 of 14 left"` assertion proving the tap landed. App behavior unchanged;
the UI was always correct.

## Older notes (pre-brand recordings, kept for method)

## Gaps / stubs (nothing faked)

- **URL/clipboard ingest is a stub without a backend.** `ClipView` /
  `CaptionsImportView` POST to `/clip`, which isn't configured, so they fail
  gracefully offline. The recorded ingest uses the OCR path, which is 100%
  local (paste → `OCR blockadeSplitter` → save into SwiftData). Wired into the
  app via More tab; both dead-end views remain reachable for when the backend
  exists.
- **Seeds are full recipes (2026-11-30 refresh).** Every
  `packages/contracts/seed/recipe-*.json` carries real ingredients, steps, and (in most recipes) timed steps,
  plus a hotlinked food photo (see `seed/ATTRIBUTION.md`), so the week
  aggregation merges 3 planned dinners into a real aisle-sorted list and cook
  mode pages timed steps. The pipeline is honest end to end.
- Pantry/barcode and webcal subscribe are not recorded (stub sheets / no
  Calendar in sim).
- iOS 18.5 recording was impossible (installd/widgetkit, above); 18.5 build
  verified green. The stray `KeepCooking26` simulator is intentional test infra.

## Menus demo (issue 25, no recording yet — simulator steps)

No `menus.mp4` recorded (no macOS host in CI). Manual simulator path covers
the same flow on iOS + Android against Room/SwiftData offline-first:

1. iOS: drawer → **Menus** (also via More → Menus). Android: Plan tab →
   **Reusable menus**. **Create** "Week 1 — High protein" → **Edit** →
   day-count stepper to 7, rename a slot if desired (slot renames update
   that slot's entries) → per-cell recipe picker assigns a recipe +
   servings (iOS shows photo + name, Android shows name) → Save.
   Only entry-backed days/slots persist and sync — trailing empty days
   from the stepper are editor-local until filled.
2. Rename to "Week 1 — HP", **Duplicate** ("Week 1 — HP copy"), delete copy.
3. **Apply to week** with week-start date → skip-filled ON leaves occupied
   day+meal plans intact (reports skipped count); toggle OFF overwrites
   (conflicts tombstoned first, LWW via `updatedAt`).
4. Plan tab day/week/month shows applied entries; **Add week to list**
   aggregates menu-applied recipes into the aisle-sorted grocery list.
5. Offline edit (airplane mode) → reconnect → converges via `SyncEnvelope`
   `entity: "menu"` outbox/LWW path like plans/lists (see
   `MenuPlanningTests` iOS / `MenuPlanningTest` Android for helper-unit
   coverage of day-count, slots, meal mapping, expand, and skip-filled
   filtering; API `menus` CRUD smoke in `api/test/recipes.test.ts`).
6. No contract changes: menu length/slots derive from `entries`
   (`dayOffset`/`meal`), persisted in existing `entriesJSON`/`entriesJson`.
   Custom slot labels are kept on the menu but mapped to a supported plan
   meal (breakfast/lunch/dinner/snack, else dinner) at apply time, since
   plans only allow those four; entries with an empty meal or
   `dayOffset` outside 0–27 are ignored by Apply and reported.

## Backend origin (issue 28)

- Canonical API origin is now `https://keepcooking.app/api` (custom domain
  in front of the same single Worker + D1 + R2 — no new infra). One-time
  prerequisite: a Cloudflare Worker Route `keepcooking.app/api/*` → the
  `keep-cooking-api` Worker (plus DNS for `keepcooking.app`) must exist
  before this base URL works — until then keep using the workers.dev origin
  with the same `/api` prefix (`https://keep-cooking-api.<account>.workers.dev/api`,
  not the bare origin: this Worker serves `/api/…` only, so root paths 404).
- The Worker serves `/api/…` only (no root-path fallback). Old
  `https://keep-cooking-api.<account>.workers.dev` root-path clients 404 —
  expected: pre-launch, single tester, just update the base URL.
- Any demo command that used the workers.dev origin can swap the base URL
  to `https://keepcooking.app/api` with no other change (auth is
  header-signature over the full path, not cookies) — EXCEPT manually
  signed curl commands: the signature canonical string covers the full
  path as sent, so re-derive it from the serialized request URL
  (`METHOD + "\n" + /api/...path+query + "\n" + ts + "\n" + hex(SHA256(body))`).
  Swapping only the host while signing the old root path yields 401.
