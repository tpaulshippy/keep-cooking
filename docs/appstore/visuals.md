# App Store visuals readiness — Keep Cooking (iOS)

Date: 2026-11-29 · Lane C · Source: `apps/ios/` as committed.
No Swift changed in this pass. Verified with `ls` + `cat` of `Contents.json`
files and `sips`/`file` on PNGs (outputs below are real, not assumed).

## 1. App icon — status: present set validated, archive check pending

Catalog: `App/Assets.xcassets/AppIcon.appiconset/` — `Contents.json` lists
12 images (iphone 20/29/40/60, ipad 76/83.5, ios-marketing 1024), all files
present, all pixel sizes correct (checked with `sips` — see table below).

| Contents.json entry | File | Expected px | Actual px | OK |
|---|---|---|---|---|
| iphone 20x20 @2x | Icon-20@2x.png | 40×40 | 40×40 | ✅ |
| iphone 20x20 @3x | Icon-20@3x.png | 60×60 | 60×60 | ✅ |
| iphone 29x29 @2x | Icon-29@2x.png | 58×58 | 58×58 | ✅ |
| iphone 29x29 @3x | Icon-29@3x.png | 87×87 | 87×87 | ✅ |
| iphone 40x40 @2x | Icon-40@2x.png | 80×80 | 80×80 | ✅ |
| iphone 40x40 @3x | Icon-40@3x.png | 120×120 | 120×120 | ✅ |
| iphone 60x60 @2x | Icon-60@2x.png | 120×120 | 120×120 | ✅ |
| iphone 60x60 @3x | Icon-60@3x.png | 180×180 | 180×180 | ✅ |
| ipad 76x76 @1x | Icon-76.png | 76×76 | 76×76 | ✅ |
| ipad 76x76 @2x | Icon-76@2x.png | 152×152 | 152×152 | ✅ |
| ipad 83.5x83.5 @2x | Icon-83.5@2x.png | 167×167 | 167×167 | ✅ |
| ios-marketing 1024x1024 @1x | Icon-1024.png | 1024×1024 | 1024×1024 | ✅ |

- **1024 marketing icon:** 1024×1024, RGB (no alpha channel — PIL reports
  mode `RGB`, no `A` band). App Store requires no transparency: **pass**.
- **Missing PNGs: none added in this pass — and none invented.** The 12
  listed images are the validated present set. Note: `Contents.json` has
  no iPad 20x20 / 29x29 / 40x40-point variants; modern Xcode auto-generates
  those slots from the present sizes at archive time, but that has NOT been
  verified here — validate in an archive (Organizer → validate) before
  calling the icon set complete.
- **Covers the classic sizes** the brief asked about: 1024 (marketing),
  180 (60pt @3x), 167 (83.5 @2x iPad Pro), 152 (76 @2x iPad) — all present.
- Branded `AccentColor` asset added (ember `#C2410C` / dark `#EA580C`,
  from the app icon): selection, chips, and fallbacks now tint on-brand.
  No iOS 18 dark / tinted / clear icon variants yet — the icon renders
  the same in all modes today. Add tinted variants later for polish, not
  for approval.

## 2. Launch screen — status: OK (default, no custom screen)

- `Config/Info-App.plist` contains `<key>UILaunchScreen</key><dict/>`
  (empty dict = system default launch screen, no storyboard), mirrored in
  `project.yml` KeepCooking `info.properties` (`UILaunchScreen: {}`) so
  `xcodegen generate` cannot drop it.
- There is no `LaunchScreen.storyboard` and no custom splash view — first
  paint is `AdaptiveShell`, which shows the empty library with a
  **Load demo recipes** button (opt-in; nothing auto-loads).
  No blocking spinner, no network wait.
- Nothing to fix for review. If we ever want branded launch, add
  `UILaunchScreen` background-color + image keys — not required now.

## 3. Screenshot sizes required (2026) vs what we have

App Store Connect (2026) screenshot slots that apply to us:

| Slot | Required size | We have | Gap |
|---|---|---|---|
| iPhone 6.9" (16 Pro Max class) | 1320×2868 or 1290×2796 | 6 PNGs at **1320×2868** ✅ | none — this is our primary set |
| iPhone 6.5" (11 Pro Max / XS Max class) | 1242×2688 or 1284×2778 portrait | ✅ done 2026-11-29 — `6.5in/` downscales of the 6 6.9" frames at **1242×2688** (verified with `sips`) | re-capture only if text looks soft |
| iPad Pro 13" | 2064×2752 or 2048×2732 portrait | `05-ipad-recipes-split.png` at **2064×2752** ✅ | none for the slot; add 1–2 more iPad frames if time |
| Apple Watch (only if watch is a separate listed product) | 45mm 396×484 / 49mm 410×502 | none (no `watch/screenshots/` dir yet) | only needed if we distribute the watch app with its own listing; otherwise skip |

Current `apps/ios/screenshots/` (8 files, all real device captures):

| File | Size | Shows |
|---|---|---|
| `01-offline-launch-recipes.png` | 1320×2868 | Recipes list, seeded **with food photos + ember tint** (re-captured 2026-11-30) |
| `02a-ingest-pasted-text.png` | 1320×2868 | Paste-text ingest entry |
| `02b-ingest-review.png` | 1320×2868 | Ingest review / parse preview |
| `02c-ingest-saved.png` | 1320×2868 | Saved-confirmation |
| `03-plan-to-list-confirm.png` | 1320×2868 | Add-week-to-list confirm |
| `04-lists-weekly-shop.png` | 1320×2868 | Weekly shop aisle-sorted list |
| `05-ipad-recipes-split.png` | 2064×2752 | iPad split view (recipes) |
| `06-cook-mode.png` | 1320×2868 | **NEW 2026-11-30:** cook-mode step pager (fills the missing story frame) |

Done 2026-11-29: the 6.5" slot is filled with batch `sips -z 2688 1242`
downscales of the 6.9" frames in `apps/ios/screenshots/6.5in/` (same
basenames, verified 1242×2688, originals untouched; 7 files as of the
2026-11-30 brand lane). Note: 1320×2868 and
1242×2688 have slightly different ratios, so `sips -z` stretches rather
than preserving aspect — documented here as a slight resize, not a
same-aspect downscale; re-capture natively if text looks soft. iPad slot is
already covered by `05`; one extra iPad frame (Plan week or Cook mode)
would strengthen the listing but isn't a blocker.
Updated 2026-11-30 (brand lane): `01` re-captured with seed food photos +
ember tint; new `06-cook-mode.png` fills the missing cook-mode story frame
(the checklist item below is now done); `6.5in/` downscales regenerated for
both. Remaining frames (02a–04) predate the seed-photo/brand change — layout
is unchanged, re-capture is a nice-to-have, not a blocker.

## 4. Recommended screenshot story — 5 frames

Order for the product page (uses existing captures 1:1 where possible):

1. **Library, full of real food** — `01-offline-launch-recipes.png`.
   Caption idea: "Your recipes, offline from first launch."
   (Captured pre-opt-in: fresh installs now start empty with a
   **Load demo recipes** button that loads this same seeded library.)
2. **Ingest: paste → review → saved** — `02a` + `02b` + `02c` (pick two;
   review + saved tell the story fastest). Caption: "Paste text, check the
   parse, save — no account, no waiting."
3. **Cook mode** — `06-cook-mode.png` (captured 2026-11-30).
   Caption: "Big-text steps, timers, hands-free."
4. **Plan week → Add to list** — `03-plan-to-list-confirm.png`.
   Caption: "Plan the week, build the list in one tap."
5. **Lists that survive airplane mode** — `04-lists-weekly-shop.png`.
   Caption: "Aisle-sorted, checkable, synced when you're back."

iPad second slot (optional but cheap): keep `05-ipad-recipes-split.png`
as the iPad lead; add Plan-week split if time.

## 5. Preview video — reuse `docs/demos/*.mp4`

Three real-app recordings exist (XCUITest-driven on iPhone 16 Pro sim,
iOS 26.5 — see `docs/demos/NOTES.md` for the honest 18.5 deviation note):

| File | Length | Size | Story beat |
|---|---|---|---|
| `offline-launch.mp4` | ~11s | 0.4 MB | Fresh install → 15 seeded recipes with photos (dark, ember), kill + relaunch persists (recorded pre-opt-in; fresh installs now start empty with a Load demo recipes button) |
| `ingest-save.mp4` | ~34s | 1.6 MB | Scan/OCR path: type → Parse → Save, fully local (dark, ember) |
| `plan-to-list.mp4` | ~37s | 1.7 MB | Plan week → Add week to list → aisle-sorted list → check-off → Cook (dark, ember) |

Reuse plan: `ingest-save` is the strongest 30-second preview (visible
transformation, happy ending). Trimmed 2026-11-29 (re-cut 2026-11-30 from the refreshed capture) to
`docs/demos/ingest-save-preview-30s.mp4` (**29.13s**, H.264/yuv420p,
moov-before-mdat faststart, stream-copy from the original — original
`ingest-save.mp4` kept untouched). Upload the `-preview-30s` file to the
preview slot; keep `offline-launch` as backup. All three are H.264/yuv420p + faststart
already, so they upload as-is. The recordings show the photo-rich final
seeds (real ingredients, ember tint, dark mode) — no stub content on screen.

## 6. Dark mode / tint — status: OK

- No `UIUserInterfaceStyle` override anywhere — app follows the system.
- Views use system colors (`.systemBackground`, `.secondarySystemBackground`,
  `.separator`, `Color.accentColor`); `MenusPaprikaViews` has explicit
  `colorScheme == .dark` branches (black cards-on-black in dark mode).
- Branded `AccentColor` asset (`App/Assets.xcassets/AccentColor.colorset`):
  ember `#C2410C` light / `#EA580C` dark (3.4:1 white-text contrast on fills), drawn from the app icon —
  tint is now the brand, consistent with Android + web + marketing.
  Views use `Color.accentColor` / `Color("AccentColor")`; the recipe hero
  fallback is an ember gradient. Consistent in both modes; no forced-light screens.
- Pre-submit check: run through the 5 story frames once in dark mode
  (simulator toggle) and confirm the ingest review + cook pager stay
  legible — no code change expected, just eyeball it.

## 7. iPad layout — status: OK

- `TARGETED_DEVICE_FAMILY: '1,2'` on app, widgets, share, and tests
  targets in `project.yml` — universal binary, iPhone + iPad.
- `UIRequiresFullScreen: true` in `Info-App.plist` (no split-screen
  multitasking surprises during review), mirrored in `project.yml`
  KeepCooking `info.properties` so `xcodegen generate` keeps it.
- `KeepCookingApp.swift`: `AdaptiveShell` routes `.pad` / `.regular`
  size class to `PadSplitView` (`NavigationSplitView`: sidebar + content
  + detail), phones get the drawer shell. Covered by `05` screenshot.
- Pre-submit: rotate one iPad screenshot to landscape too if Connect
  complains about orientation coverage; portrait alone is accepted.

## 8. Widgets + watch visuals — status: documented, captures pending

- **Widgets:** `Widgets/PREVIEW_NOTES.md` specifies 2 widgets × 2 sizes
  (Today's Plan + List Progress, small + medium, preview data
  Blueberry Pancakes / Weeknight Miso Salmon, Weekly shop 7/12).
  `apps/ios/Widgets/screenshots/` exists but is **empty** — capture from
  Xcode canvas on iPhone + iPad 13" sims (creating the directory first if a
  fresh checkout lacks it) before listing widget support.
  Empty states already read "No meals planned" / "No active lists".
- **Watch:** `watch/PREVIEW_NOTES.md` specifies Steps / Timers / Lists
  captures on 45mm + 49mm with the demo `NowCookingPayload`. No
  `watch/screenshots/` directory yet — create only if the watch app
  ships as its own reviewed product; otherwise the phone listing
  doesn't need watch frames.
- Neither blocks the 1.0 phone+iPad submission; both are listed here so
  the gaps don't surprise anyone at 1.1.

## 9. Missing-icon list (exact pixel sizes)

**None invented — the 12 present PNGs match their `Contents.json` sizes
exactly** (see table in §1). iPad 20/29/40-point variants are absent from
`Contents.json`; archive validation pending before calling the set complete.

## 10. Pre-submit checklist (visuals only)

- [x] 1024 marketing icon, no alpha
- [x] All iphone/ipad icon PNGs present at exact sizes
- [x] 6.9" iPhone screenshots (7 frames, 1320×2868)
- [x] iPad 13" screenshot (2064×2752)
- [x] 6.5" iPhone set (7 frames, 1242×2688 — `sips -z 2688 1242` downscales in `apps/ios/screenshots/6.5in/`, same basenames; originals untouched)
- [x] Cook-mode portrait frame — captured 2026-11-30 as `apps/ios/screenshots/06-cook-mode.png` (1320x2868 + `6.5in/` downscale) via a temporary XCUITest screenshot run (first seeded recipe > Directions > Start Cooking; temp test removed after capture)
- [x] Dark-mode eyeball pass, list/detail/cook — done 2026-11-30 (brand lane): those three frames captured in dark mode (`docs/brand/shots/dark-*.png`), all legible, ember tint intact. Ingest-review + plan/list dark frames remain unverified (see follow-ups).
- [x] Preview video: `ingest-save-preview-30s.mp4` (29.13s ≤ 30s, faststart) — window of `ingest-save.mp4` ending on the saved confirmation, `-c copy -movflags +faststart`; verified with `ffprobe`
- [ ] TestFlight upload + Connect screenshot assignment — MANUAL (no certs/sim here): `xcodebuild -exportArchive` / Xcode Organizer upload, then assign 6.9" + 6.5" + iPad sets and the 30s preview in App Store Connect
- [ ] (1.1, non-blocking) Widget canvas captures; watch captures if listed
