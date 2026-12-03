# Keep Cooking — Submission Checklist (v1.0)

> Portal + build steps in order. Bundle/prefix values from
> `apps/ios/project.yml` + `apps/ios/scripts/asc.py`. Remaining unchecked
> items require Apple Developer portal access.

## 0. Pre-reqs (one time)

- [ ] Apple Developer Program membership active; verify `DEVELOPMENT_TEAM`
  in `apps/ios/project.yml` is `KRF39C6NC9` (matches the portal Team ID).
- [ ] Install ASC helper deps: `pip install PyJWT`; set `ASC_KEY_ID`,
  `ASC_ISSUER_ID`, `ASC_KEY_PATH` (see `apps/ios/scripts/asc.py` header).
- [ ] Decide: keep legacy `org.smidgen.app` prefix (no re-provisioning) vs
  rename to `app.keepcooking.*` (clean but re-provision everything). Current
  docs assume **keep**.
- [ ] Resolve `watch/WatchViews.swift` suite-name comment
  (`group.com.smidgen.shared`) vs the single-group decision
  (`group.com.smidgen.share` in `project.yml` + entitlements) — code must
  match the registered group before submission.

## 1. App Store Connect record

- [ ] `python3 apps/ios/scripts/asc.py apps` → confirm no existing
  `org.smidgen.app` record collision.
- [ ] `asc.py create-app` (name "Keep Cooking Recipes", SKU `keep-cooking`,
  primary locale en-US) — or create in the web UI with identical values.
  (Store name is the longer form; binary/display name stays "Keep Cooking".
  `asc.py` still defaults to the short name — pass the full store name.)
- [ ] Fill listing.md fields: name "Keep Cooking Recipes", subtitle,
  description, keywords (≤ 100 chars), support
  (`https://keepcooking.app/support`) / marketing (GitHub) / privacy
  (`https://keepcooking.app/privacy`) URLs
  (confirm all resolve without login).

## 2. Bundle IDs + capabilities (upload set = app + widgets + share ONLY)

- [ ] `asc.py create-bundle-id org.smidgen.app "Keep Cooking"`; repeat for
  `org.smidgen.app.widgets`, `org.smidgen.app.share`.
- [ ] Enable **App Groups** capability on all three IDs; create group
  `group.com.smidgen.share`; assign to all three.
- [ ] Watch (`org.smidgen.app.watch`) is a standalone watchOS app, **out of
  the upload set** — pair at distribution time, do not attach to this version.
- [ ] Capabilities double-check: no Push, no Sign in with Apple, no iCloud;
  Siri/Shortcuts ships in-app (no separate App Intent extension target).

## 3. Signing

- [ ] `asc.py create-cert <csr>` (Distribution) + `asc.py create-profile
  <bundle-id-id> <cert-id>` per upload target — or use automatic signing in
  Xcode Cloud (project uses `CODE_SIGN_STYLE: Automatic`).
- [ ] Verify `ExportOptions.plist` method `app-store`, team, and the three
  upload bundle IDs match the portal.

## 4. TestFlight build

- [x] Content rights declared `DOES_NOT_USE_THIRD_PARTY_CONTENT`
  (owner decision 2026-12-01; replaces "counsel pending" for v1.0).
- [x] Age rating answered via API (all None/No + sharedLocation/dating false)
  → `FOUR_PLUS` (Brazil `L`).
- [x] `usesIdfa=false` set on v1.0 version.
- [x] **Build attach blocked — RESOLVED 2026-12-01.** Build 95 (`30772c6d-…`, from merged PR #70;
  supersedes 94) uploaded with corrected audience
  (`APP_STORE_ELIGIBLE`) and attached to v1.0 — since updated to build 98
  (latest eligible; includes PR #70 + #72 fixes and the seed-description
  refresh). Add for Review is
  enabled in Connect. Builds ≤93 remain `INTERNAL_ONLY` (unusable for
  submission — do not select).
- [x] **v1.0 approved; 1.0.1 train opened 2026-12-03.** Build 99 uploaded to
  the 1.0 train was rejected (ITMS-90186 closed train + ITMS-90062 version
  must exceed 1.0). `MARKETING_VERSION` bumped `1.0` → `1.0.1` in
  `project.yml` / `project.pbxproj` / `archive-testflight.sh` default.
  Next upload targets the 1.0.1 train (`BUILD_NUMBER=100`
  `apps/ios/scripts/archive-testflight.sh`, or Xcode Cloud which stamps
  `$CI_BUILD_NUMBER`).
  Root cause was Xcode Cloud workflow "Default" (`E6F80D73-…`, product
  Smidgen) Archive action `buildDistributionAudience: INTERNAL_ONLY`
  (fixed in workflow UI before the 94 build).
- [x] Re-captured 03 + 06 from fixed UI (build 95 era sim captures:
  "1 item" banner, single cook title, 9:41, dark) + resized mediums;
  both slots reordered to story `01→02b→02c→03→04→06` in Connect.
- [ ] `apps/ios/scripts/archive-testflight.sh` (scheme `KeepCooking`,
  project `Smidgen.xcodeproj`) → upload; `ci_pre_xcodebuild.sh` stamps
  `CFBundleVersion` from `$CI_BUILD_NUMBER` — never re-upload a build number.
  (Fallback for future builds — Build 95 is already attached; use this when
  a new build number is needed.)
- [ ] Confirm iOS 17.0+ install on iPhone + iPad; smoke the review-notes
  §2 script (offline seeds, clip, OCR, plan→list, 2-device E2E).

## 5. Store assets

- [ ] Screenshots: verify staged sets under `apps/ios/screenshots/` — six
  6.9"-class frames at 1320×2868 (`01`, `02b`, `02c`, `03`, `04`, `06`;
  `02a` superseded by `02b`/`02c` per story; `06` cook-mode frame exists),
  six 6.5" downscales at 1242×2688 in `6.5in/`, + iPad 13"
  `05-ipad-recipes-split.png` at 2064×2752 (Universal app:
  `TARGETED_DEVICE_FAMILY 1,2` → iPad shots required). Story order
  `01 → 02b → 02c → 03 → 04 → 06`.
  (App Preview video: skipped for 1.0.)
- [ ] Age rating: answers recorded in listing.md (`FOUR_PLUS` via API
  2026-12-01); re-run the questionnaire only if the content answers change.
- [ ] App Privacy: enter data-collection.md answers; screenshot the label.
- [ ] Export compliance: `ITSAppUsesNonExemptEncryption=false` is set — answer
  accordingly (standard HTTPS + AES-GCM/Ed25519 only); re-confirm if crypto
  changed. TODO counsel check.
- [ ] Content rights: confirm cookbook-scan position (listing.md) with
  counsel before answering.
- [ ] Pricing: Free, no IAP; availability: all territories (or record
  restrictions). Release: manual, phased off.

## 6. Submit

- [ ] Privacy policy live at `https://keepcooking.app/privacy` (+ linked in Settings, no login); support page live at `https://keepcooking.app/support`.
- [ ] Paste review-notes.md into Review Notes; attach reviewer contact.
- [ ] Submit for review; on approval verify store page, then release manually.
