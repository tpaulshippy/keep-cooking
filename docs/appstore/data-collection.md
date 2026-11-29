# Keep Cooking — App Store Connect Privacy Answers (v1.0)

> Fill these answers into App Store Connect → App Privacy. Derived from
> `apps/ios/Config/PrivacyInfo.xcprivacy` (`NSPrivacyTracking=false`, empty
> `NSPrivacyCollectedDataTypes`), `api/README.md` ("PII is never logged"),
> and `docs/e2e-v1.md` (E2E scope). When in doubt the answers below err toward
> disclosure; adjust only with evidence.

## Tracking

- **Do you or your third-party partners collect data for tracking purposes?**
  **No.**
  - No IDFA, no `AppTrackingTransparency`, no ads, no analytics SDKs, no data
    brokers, no cross-app/cross-site tracking. Privacy manifest declares
    `NSPrivacyTracking=false` with zero tracking domains.

## Data collection summary (nutrition label)

Apple's question is whether data is **collected** (transmitted off-device in a
way that you or a third party can access). Purely on-device processing that
never leaves the device is not collected.

| Data type (Apple taxonomy) | Collected? | Purpose / notes |
|---|---|---|
| User Content — customer support / recipes, meal plans, lists, pantry, OCR text you save | **Yes — operator-hosted sync only** | App Functionality. E2E path (`/v2/sync`): ciphertext + routing metadata only; operator cannot read content. Legacy plaintext pipes + pre-E2E setup: plaintext visible to backend operator (Cloudflare D1). Disclose as collected because the operator *can* access the legacy path. Not linked to identity (no accounts; keyed to random device IDs / opaque household hashes). Not used for tracking. |
| Photos or Videos (recipe photos) | **Yes — E2E sync only** | App Functionality. Saved recipe photos travel inside the encrypted recipe envelope (`PUT /v2/sync/:hash` ciphertext); the server sees only routing metadata. R2 (`keep-cooking-photos`) is fetch-only in v1 (`GET /photos/sign` mints HMAC-signed URLs < 15 min TTL, `GET /photos/dl` serves bytes) — there is no photo upload route. Not linked to identity; not for tracking. |
| Identifiers — Device ID (`x-device-id` UUID) + device public key | **Yes** | App Functionality (auth + RBAC: owner/member/viewer, revocation). Random per-install UUID, not IDFV-shared for ads; never sold. Not for tracking. |
| Diagnostics — crash data | **No** | No crash-reporting SDK ships. |
| Usage Data — product interaction / analytics | **No** | No analytics SDK; access logs keep method + path + status + ms only. |
| Contacts, Location, Health, Financial, Browsing, Search History | **No** | Not accessed. |
| Voice (microphone) / speech transcripts | **No** (not collected by us) | Processed on-device + Apple speech services (on-device first, Apple-server fallback). Audio/transcripts are never sent to Keep Cooking servers. Declare only if Connect treats Apple-server fallback as third-party collection — TODO confirm current Connect guidance; the app itself collects nothing. |

## Purposes (for each "Yes" above)

- **App Functionality** only. No advertising, no marketing, no analytics, no
  product personalization beyond the user's own library.

## Linked to user / tracking

- **Linked to the user:** No (no accounts, no identity graph; device IDs are
  random per install and household hashes are opaque).
- **Used for tracking:** No.

## Data retention / deletion (mirrors privacy policy)

- E2E blobs persist as `deleted:true` tombstones after per-item delete — the
  stored ciphertext row is retained; only the household wipe
  (`DELETE /v2/sync/:hash`) removes stored rows. Recipe deletes are DB
  soft-deletes
  (tombstoned through sync); **no server route deletes R2 photo bytes today
  — removed recipes' R2 objects persist until manually removed** (no
  versioning, lifecycle, or object-lock rules are configured in
  `api/wrangler.toml`). Signed photo URLs expire in < 15 min
  (`MAX_SIGNED_URL_TTL_SECONDS = 900`, default 600 in `api/src/photos.ts`).
  No custom retention or versioning is configured anywhere: Cloudflare
  operational logs rotate and D1/R2 backups are kept per Cloudflare
  defaults. Self-revoke (`POST
  /v2/devices/{id}/revoke`) ends a device's access. Uninstalling removes the
  on-device library, but the Keychain sync code persists until explicitly
  reset/removed (uninstall runs no cleanup code).

## TODO before submission

1. Confirm Connect's current treatment of (a) legacy plaintext sync path,
   (b) Apple-server speech fallback — adjust the two flagged rows if needed.
2. Screenshot the final label answers into `docs/appstore/` for the record.
