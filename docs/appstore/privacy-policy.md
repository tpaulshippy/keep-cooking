# Keep Cooking — Privacy Policy (v1.0, effective on App Store publication)

> Host this page at the Privacy Policy URL declared in App Store Connect
> (`https://keepcooking.app/privacy`, published as
> `sites/marketing/public/privacy.html`) and link it in-app from
> Settings with no login required. Based on actual repo behavior: `api/README.md`
> (Auth/RBAC, photos), `docs/e2e-v1.md` (E2E scope), `apps/ios/Config/*`
> (permissions, privacy manifest), `apps/web/src/*` (on-device stores).
> Contact email + hosted URL are set below; retention is stated as
> current-config factual language (no custom retention configured).

Keep Cooking ("we", "the app") is a free, open-source recipe box. There are no
accounts, no passwords, no ads, no analytics SDKs, no crash-reporting SDKs,
and no cross-app tracking. Your recipes belong to you.

## Short version

- Your library (recipes, meal plans, grocery lists, pantry, photos) lives on
  your devices and syncs through your household's Cloudflare backend.
- Recipe content synced with end-to-end encryption (E2E) is encrypted on your
  device before upload. We cannot read it.
- We do not sell your data. We do not share it with advertisers or data
  brokers. We do not track you across apps or websites.

## Data we handle

| Data | Where it lives | What we (the operator) can see |
|---|---|---|
| Recipes, ingredients, steps, notes, categories, favorites | On your device (offline-first store); optionally synced as **E2E-encrypted blobs** (`PUT/GET /v2/sync/:hash`, D1 table `sync_blobs_v2`) | Ciphertext + routing metadata only (household hash, key id, timestamps). **No recipe plaintext.** |
| Meal plans, menus, grocery lists, pantry items (incl. optional barcode, location, expiry) | Same as above | Same as above (E2E path) |
| Recipe photos | On your device; optionally uploaded to Cloudflare R2 (`keep-cooking-photos`, variants `original/1024/thumb`), fetched via HMAC-signed URLs valid < 15 minutes | **Photo bytes are operator-visible** (photos are not yet inside the E2E envelope for the R2 route; pass 1 keeps them inline in ciphertext only where noted in `docs/e2e-v1.md`). Do not upload photos you need to keep zero-knowledge until this changes. |
| Legacy plaintext sync (`GET /sync/pull`, `POST /sync/push`) | D1, only if the device syncs before joining E2E (setup-ordering bug class) | Plaintext. The app is designed so normal E2E setup never uses this path (see `docs/e2e-v1.md` §BYO steps). Prefer E2E; avoid syncing private content before creating/joining the household key. |
| Device identity: per-device UUID + Ed25519 public key (+ optional display name) enrolled via `POST /v2/devices`; per-request `x-device-id/ts/sig` | D1 (`devices`, `memberships` tables) | Yes — needed to authorize writes and enforce owner/member/viewer roles. The private signing half never leaves your device. Revoking a device (`POST /v2/devices/{id}/revoke`) removes its write access. |
| Household key metadata: `kid`, `householdHash`, hash prefix, endpoint hint | Your device Keychain (the sync code itself) + `UserDefaults` (non-secret metadata only); server sees only the opaque hash/kid routing columns | Server never receives the sync code. **Lose the code + all joined devices = permanent loss.** There is no recovery path. |
| Voice commands (cook mode) | Microphone audio → Apple speech recognition (on-device first, Apple-server fallback when the on-device model is unavailable) + on-device command parsing | We receive no voice audio and no transcripts. Transcripts stay on-device; only the resulting recipe navigation happens in-app. See "Permissions". |
| OCR text (cookbook scan) | On-device via Apple Vision (`VNRecognizeTextRequest`, `.accurate`) | We receive no image or text except what you choose to save as a recipe (then handled as recipe data above). |
| Clipped URLs | Sent to the API (`POST /clip`) for JSON-LD/reader extraction; clip logging records extraction strategy + source host + confidence only (never the URL query string, caption, or parsed content) | The URL/caption you submit, used only to build your recipe. Never sold or shared. |
| Access/error logs | Cloudflare Worker logs | Method + pathname + status + duration; clip requests also log extraction strategy, source host, and confidence. **PII is never logged** (no recipe titles, ingredients, photo bytes, or keys). |

## What we never collect

- No advertising identifier (IDFA). No App Tracking Transparency prompt — there
  is nothing to opt out of.
- No analytics, no cookies on marketing pages, no crash-reporting SDK.
- No contacts, no location, no HealthKit, no background tracking.
- iOS privacy manifest (`apps/ios/Config/PrivacyInfo.xcprivacy`):
  `NSPrivacyTracking = false`, no tracking domains, **no collected data types**;
  required-reason APIs declared: UserDefaults (`CA92.1`, app/App-Group scoped),
  file timestamps (`C617.1`, user-visible "updated" display).

## Permissions (iOS) and why

- **Camera** ("Take a photo of a cookbook page to scan its text."):
  photograph a recipe page for on-device OCR. Optional.
- **Photo Library** ("Pick a photo of a cookbook page to scan its text."):
  choose an existing page photo for OCR or attach a recipe photo. Optional.
- **Microphone** ("Listen for hands-free cook commands while the recipe is on
  screen."): continuous listening in cook mode only, only while the recipe is
  frontmost and you enabled it. Optional; the app works without it.
- **Speech Recognition** ("Recognize hands-free cook commands such as Next step while Cook mode is on."):
  transcribes cook commands ("next", "repeat", "cross off basil", "start
  timer"). Prefers on-device; falls back to Apple's servers when the on-device
  model is unavailable. Optional.
- **Notifications:** local timer alerts for cook timers you start ("Timer
  started for …"). No push, no remote notifications, no marketing messages.
- **Siri / Shortcuts (App Intents):** one-shot commands ("Next step with Keep
  Cooking") that hand off to the app via the shared App Group
  (`group.com.smidgen.share`). Not continuous listening.
- **Share extension:** receives URLs/text you share from Safari, TikTok,
  Instagram, etc. via the App Group; nothing is collected until you save.

## Hosting and subprocessors

- Backend: Cloudflare Workers + D1 (SQLite) + R2, single Worker + one D1
  database + one R2 bucket (`keep-cooking-photos`), currently at
  `https://keepcooking.app/api`. Cloudflare necessarily processes
  network-level data (IP, TLS) to deliver the service under its own policies.
- BYO backend: you may point the app at your own Cloudflare backend
  (Settings → Server). Then your data never touches our Worker; this policy's
  operator-visible rows apply to whoever operates that backend instead.

## Retention and deletion

- E2E blobs persist until you delete them: per-recipe deletes travel as
  `deleted: true` tombstones via sync; whole-household wipe is
  `DELETE /v2/sync/:hash`. Recipe deletes are database soft-deletes.
- Photos: signed fetch URLs expire in under 15 minutes
  (`MAX_SIGNED_URL_TTL_SECONDS = 900`, default 600 — `api/src/photos.ts`).
  **No server route deletes R2 photo bytes today:** deleting a recipe marks
  its database rows deleted but leaves the `keep-cooking-photos` R2 objects
  in place until manually removed. No versioning, lifecycle-expiry, or
  object-lock rules are configured on the bucket (`api/wrangler.toml`
  declares a single plain `[[r2_buckets]]` binding, nothing else).
- Logs and backups: **no custom retention is configured.** Cloudflare
  operational (Worker) logs rotate per Cloudflare defaults, and D1
  database backups (including ciphertext blobs and routing metadata) are
  retained per Cloudflare defaults. There is no custom log-retention or
  backup-retention setting in this repo to cite — the honest Connect
  answer is "Cloudflare defaults, no custom configuration."
- Uninstalling the app removes the on-device library but does not remove the
  Keychain sync code; it remains until explicitly deleted. Already-synced
  ciphertext remains decryptable by anyone
  who still holds the code until rotated/wiped.
- To delete everything: (1) delete recipes/lists in-app (syncs tombstones),
  (2) wipe the household bucket if self-hosting, (3) revoke devices, (4)
  write to support@keepcooking.app for operator-side confirmation. TODO: publish the
  exact in-app deletion path + response-time SLA before submission.

## Children

Keep Cooking is a general-purpose cooking utility with no age-gated content
(rated 4+). It is not directed at children under 13, and we do not knowingly
collect children's data. Household content is private to the household; there
is no public feed, no stranger contact, and no moderation queue because there
is nothing public to moderate.

## Changes

Material changes will be posted at this URL and, for app-affecting changes,
in the What's New notes. Continued use after the effective date constitutes
acceptance.

## Contact

- Support / privacy requests: write to support@keepcooking.app
  (fallback: repo issues `https://github.com/tpaulshippy/keep-cooking/issues`);
  use the same support address in App Store Connect.
- Open source: MIT — `https://github.com/tpaulshippy/keep-cooking` (inspect
  the sync crypto in `apps/ios/Sync/SyncCrypto.swift`, `apps/web/src/e2e.ts`,
  `api/src/e2e.ts`, and the blindness acceptance in `docs/e2e-v1.md`).

---

### Maintainer TODO (do not publish with these unresolved)

1. Data-deletion request path/SLA (contact email is set: support@keepcooking.app).
2. Hosted URL is set (`https://keepcooking.app/privacy`); confirm Settings links it with no login.
3. Confirm photo E2E status sentence still accurate at submission time.
4. ~~Confirm R2/backup retention numbers with actual Cloudflare settings.~~
   DONE 2026-11-29: stated as factual current-config language (no
   versioning/lifecycle configured in `api/wrangler.toml`; signed URLs
   < 15 min per `api/src/photos.ts`; no server-side R2 delete route;
   logs/backups per Cloudflare defaults). Revisit only if config changes.
