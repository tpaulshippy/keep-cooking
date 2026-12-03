# Keep Cooking — App Review Notes (v1.0)

> For the App Store reviewer. All backend behavior verified against
> `api/README.md`, `docs/e2e-v1.md`, `apps/ios/project.yml`, and
> `apps/ios/Config/*`. Test base URL: `https://keepcooking.app/api`.

## 1. No login — first run

- No accounts, no passwords, no onboarding gate. The app opens directly to
  an empty recipe library with a **Load demo recipes** button — 15 bundled
  seed recipes (copied from `packages/contracts/seed/*.json` into the app
  bundle) load on tap so offline launch, search, cook mode, and plan→list
  flows work with zero network. Nothing auto-loads; fresh installs start
  empty by design.
- Kill + relaunch persists (offline-first store; see `docs/demos/offline-launch.mp4`).
- There is **no demo account** because there is no account system. Auth is
  per-device Ed25519 signing keys (see §8).

## 2. How to exercise the core flows (5 min)

1. **Demo recipes:** launch with Wi-Fi off — tap **Load demo recipes**
   in the empty library (15 bundled recipes, no network needed). Search
   "salmon", open one, enter Cook mode, scale servings, cross off an
   ingredient, start a step timer.
2. **Clip:** in Safari open any recipe URL → Share → **Keep Cooking Share**
   → review the parsed recipe in the extension → Save. The extension calls
   `POST /api/clip` directly; it stages the edited report in the App Group
   (`group.com.smidgen.share`) for the host to save. Plain text without a URL
   — and failed clips — fall back to the host-app queue.
3. **OCR scan:** Recipes → Scan → photograph any printed page (or pick from
   the photo library) → on-device Vision OCR → editable title/ingredients/
   steps preview → Save. Nothing leaves the device except the saved recipe.
4. **Plan → list:** Plan → add 2–3 demo recipes to this week → Add week to
   list → one aisle-sorted grocery list → check items off → open the same
   recipe in Cook mode (see `docs/demos/plan-to-list.mp4`).
5. **Sync (2 devices):** on device A go to Settings → Devices →
   Connect a new device (invite shown as QR + manual copy). On device B go
   to Settings → Devices → paste the code → Join with code. Then Sync now
   compare `kid` / 8-char hash prefix. To point at a test server, use
   Settings → Advanced → Custom server (advanced) → Test
   (`GET /health` → 200). See `docs/demos/` + `apps/ios/SYNC_TEST.md` for the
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

- `NSCameraUsageDescription`: "Scan a cookbook page or barcode to add
  recipes and grocery items." `NSPhotoLibraryUsageDescription`: "Pick a photo
  of a cookbook page to scan its text." Any printed page works; typed or handwritten.
- OCR runs fully on-device (Apple Vision, `.accurate`). Denying camera/photo
  access only disables scan/pick — everything else works.

## 5. Microphone / speech — why needed (cook mode)

- `NSMicrophoneUsageDescription`: "Listen for hands-free cook commands while
  the recipe is on screen." `NSSpeechRecognitionUsageDescription`:
  "Recognize hands-free cook commands such as Next step while Cook mode is on."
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
  enrollment stay open. Every other v1 write must carry `x-device-id/ts/sig`
  (5-min skew window). First verified writer on an empty household becomes
  **owner** for v1 resource mutations; later devices stay **viewer**
  (v1 mutations → 403) until an owner grants member/owner. V2 E2E writes
  (`PUT /v2/sync/:hash`) instead authorize possession of the household key —
  valid device signature plus the opaque household capability, no household
  RBAC — so a joined device holding the E2E key can write E2E blobs.
  Client in-app enroll/revoke UI is deferred — enrollment runs automatically
  before network writes such as sync and clip (API-side).
- Nothing the reviewer needs to configure: install → launch → all reads and
  local flows work; writes to the bundled backend enroll automatically.

## 9. Test URLs and backend

- Production API: `https://keepcooking.app/api` (single-serve `/api` mount;
  old root-path URLs 404). Health: `GET https://keepcooking.app/api/health`.
  OpenAPI: `GET https://keepcooking.app/api/openapi.json` (served from
  `packages/contracts/openapi.json`; semantically equivalent to
  `packages/contracts/openapi.yaml`).
- Review build default (`SMIDGEN_API_BASE_URL` in `project.yml`):
  `https://keepcooking.app/api`. Reviewer-reachable, no VPN, no test harness.
- Contact for follow-ups: write to support@keepcooking.app
  (fallback: `https://github.com/tpaulshippy/keep-cooking/issues`).

## 10. Content / UGC position

- User content (scanned pages, recipes, photos, lists) is private by default
  to the user's device or household. There is no public feed, no
  cross-household discovery, no stranger messaging — so no
  moderation/reporting/blocking surface exists. Household sharing is invite-code-only; cookbook sharing and
  exports are explicit owner-gated actions.
