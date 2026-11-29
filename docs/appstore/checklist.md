# Keep Cooking — Submission Checklist (v1.0)

> Portal + build steps in order. Bundle/prefix values from
> `apps/ios/project.yml` + `apps/ios/scripts/asc.py`. `YOUR_TEAM_ID` and all
> TODOs require Apple Developer portal access.

## 0. Pre-reqs (one time)

- [ ] Apple Developer Program membership active; record Team ID → replace
  `YOUR_TEAM_ID` (`DEVELOPMENT_TEAM`) in `apps/ios/project.yml`.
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
- [ ] `asc.py create-app` (name "Keep Cooking", SKU `keep-cooking`,
  primary locale en-US) — or create in the web UI with identical values.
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

- [ ] `apps/ios/scripts/archive-testflight.sh` (scheme `KeepCooking`,
  project `Smidgen.xcodeproj`) → upload; `ci_pre_xcodebuild.sh` stamps
  `CFBundleVersion` from `$CI_BUILD_NUMBER` — never re-upload a build number.
- [ ] Confirm iOS 17.0+ install on iPhone + iPad; smoke the review-notes
  §2 script (offline seeds, clip, OCR, plan→list, 2-device E2E).

## 5. Store assets

- [ ] Screenshots: iPhone 6.9" (1290×2796 portrait PNG; Apple scales down)
  + iPad 13" (Universal app: `TARGETED_DEVICE_FAMILY 1,2` → iPad shots
  required). 6-frame shot list TODO once UI frozen; stage under
  `apps/ios/screenshots/`. (App Preview video: skipped for 1.0.)
- [ ] Age rating: run the questionnaire; expected 4+; paste answers into
  listing.md.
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
