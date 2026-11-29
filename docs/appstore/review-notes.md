# Keep Cooking — App Review Notes (v1.0)

> For the App Store reviewer. All backend behavior verified against
> `api/README.md`, `docs/e2e-v1.md`, `apps/ios/project.yml`, and
> `apps/ios/Config/*`. Test base URL: `https://keepcooking.app/api`.

## 1. No login — first run

- No accounts, no passwords, no onboarding gate. The app opens directly to
  the recipe library with **15 bundled seed recipes** (copied from
  `packages/contracts/seed/*.json` into the app bundle) so offline launch,
  search, cook mode, and plan→list flows work with zero network.
- Kill + relaunch persists (offline-first store; see `docs/demos/offline-launch.mp4`).
- There is **no demo account** because there is no account system. Auth is
  per-device Ed25519 signing keys (see §5).

## 2. How to exercise the core flows (5 min)

1. **Offline seeds:** launch with Wi-Fi off — 15 recipes load. Search
   "salmon", open one, enter Cook mode, scale servings, cross off an
   ingredient, start a step timer.
2. **Clip:** in Safari open any recipe URL → Share → **Keep Cooking Share**
   → save. The extension passes the URL/text through the App Group
   (`group.com.smidgen.share`); the host app drains it and calls
   `POST /api/clip`. Works with pasted text and TikTok/Instagram captions too.
3. **OCR scan:** Recipes → Scan → photograph any printed page (or pick from
   the photo library) → on-device Vision OCR → editable title/ingredients/
   steps preview → Save. Nothing leaves the device except the saved recipe.
4. **Plan → list:** Plan → add 2–3 seeded recipes to this week → Add week to
   list → one aisle-sorted grocery list → check items off → open the same
   recipe in Cook mode (see `docs/demos/plan-to-list.mp4`).
5. **Sync (2 devices):** Settings → Server (default
   `https://keepcooking.app/api`) → Test (`GET /health` → 200) → Settings →
   End-to-end encryption → create household → Show invite → on device B paste
   the invite bundle to join → Sync now. Compare `kid` / 8-char hash prefix on
   both devices. See `docs/demos/` + `apps/ios/SYNC_TEST.md` for the
   2-device convergence proof.

## 3. E2E invite flow (reviewer script)

- Device A: Settings → End-to-end encryption → Show invite bundle
  (`{"v":"2","householdId","syncCode","kid","hash","endpointHint"}` shown as
  QR + manual copy).
- Device B: paste bundle → the app validates `v=="2"`, recomputed
  `kid == kid(syncCode)`, and `householdHash` match **before** storing
  anything, then stores the sync code in the Keychain only
  (`smidgen.e2ee.<hashPrefix8>`). The `endpointHint` is staged as a
  suggestion and adopted only after the user taps "Test & use this server"
  AND `GET <hint>/health` returns 200.
- Out-of-band check: both devices display the same `kid` / hash prefix —
  compare them to confirm no tampering.

## 4. Camera / OCR test steps

- `NSCameraUsageDescription`: "Take a photo of a cookbook page to scan its
  text." `NSPhotoLibraryUsageDescription`: "Pick a photo of a cookbook page
  to scan its text." Any printed page works; typed or handwritten.
- OCR runs fully on-device (Apple Vision, `.accurate`). Denying camera/photo
  access only disables scan/pick — everything else works.

## 5. Microphone / speech — why needed (cook mode)

- `NSMicrophoneUsageDescription`: "Listen for hands-free cook commands while
  the recipe is on screen." `NSSpeechRecognitionUsageDescription`:
  "Recognize cook commands like Next step on-device."
- Continuous listening (`SFSpeechRecognizer` + `AVAudioEngine`, on-device
  first with Apple-server fallback) is active **only** in Cook mode, only
  while the recipe is frontmost, only after explicit enable
  (`cook.listeningEnabled`, default off) + permission grant. Commands: next /
  previous / repeat / go to step / read ingredients / amounts / cross off /
  scale / add to list / start timer / stop. Every reply is shown AND spoken
  (Paprika parity). Denying mic/speech only disables voice — tap controls
  remain.
- Siri/App Intents ("Next step with Keep Cooking", etc.) are **one-shot**,
  not continuous listening: they write `cook.pendingCommand` to shared
  defaults and open the app, which consumes it. No background recording.

## 6. Encryption attestation

- The v2 sync payload (`PUT/GET /v2/sync/:hash`) is AES-GCM-256 with per-envelope
  12-byte nonces, HKDF-SHA256 data keys, Ed25519 device signatures on writes —
  i.e. standard, publicly documented algorithms over HTTPS. No proprietary
  crypto. `ITSAppUsesNonExemptEncryption = false` (`apps/ios/Config/Info-App.plist`).
  TODO: re-confirm with counsel if any crypto code changes before submission.
- Zero-knowledge scope (see `docs/e2e-v1.md`): only the v2 envelope path is
  E2E. Legacy plaintext pipes (`/sync/pull`, `/sync/push`) and R2 photo bytes
  (signed URLs) are operator-visible — normal E2E setup never routes recipe
  content through the legacy pipes, and this is disclosed in the privacy
  policy. Reviewers can run the blindness acceptance (`docs/e2e-v1.md` §Blindness
  acceptance: grep a scratch backend dump for recipe plaintext → expect zero
  matches).

## 7. IDFA / tracking

- No IDFA. No `AppTrackingTransparency` prompt. No ads, no analytics SDK, no
  crash SDK, no fingerprinting. `PrivacyInfo.xcprivacy`: `NSPrivacyTracking =
  false`, no tracking domains, no collected data types. Required-reason APIs:
  UserDefaults `CA92.1`, file timestamps `C617.1` only.

## 8. Sign-in / gating (first-claim bootstrap)

- There is no username/password or Sign in with Apple: the device signing key
  IS the credential (generated on-device, enrolled via open
  `POST /v2/devices {deviceId, publicKey}` → 201/200).
- Reads (`GET`/`HEAD`/`OPTIONS`), `GET /health`, `GET /openapi.json`, and
  enrollment stay open. Every other write must carry `x-device-id/ts/sig`
  (5-min skew window). First verified writer on an empty household becomes
  **owner**; later devices stay **viewer** (mutations → 403) until an owner
  grants member/owner. Client in-app enroll/revoke UI is deferred —
  enrollment is automatic on launch (API-side).
- Nothing the reviewer needs to configure: install → launch → all reads and
  local flows work; writes to the bundled backend enroll automatically.

## 9. Test URLs and backend

- Production API: `https://keepcooking.app/api` (single-serve `/api` mount;
  old root-path URLs 404). Health: `GET https://keepcooking.app/api/health`.
  OpenAPI: `GET https://keepcooking.app/api/openapi.json` (byte-equals
  `packages/contracts/openapi.yaml`).
- Review build default (`SMIDGEN_API_BASE_URL` in `project.yml`):
  `https://keepcooking.app/api`. Reviewer-reachable, no VPN, no test harness.
- Contact for follow-ups: write to support@keepcooking.app
  (fallback: `https://github.com/tpaulshippy/keep-cooking/issues`).

## 10. Content / UGC position

- All user content (scanned pages, recipes, photos, lists) is private to the
  user's device/household. There is no public feed, no cross-household
  discovery, no stranger messaging — so no moderation/reporting/blocking
  surface exists. Household sharing is invite-code-only; cookbook sharing and
  exports are explicit owner-gated actions.
