# Keep Cooking — App Store Listing (en-US, v1.0)

> Source of truth for App Store Connect fields. Based on actual repo behavior
> (README.md, `api/`, `apps/web/src/*`, `apps/ios/project.yml` +
> `apps/ios/Config/*`, `docs/e2e-v1.md`). Items not verifiable in-repo are
> marked TODO. Do not invent features.

## App information

- **App (binary/display) name:** Keep Cooking
- **Store name (App Store Connect):** Keep Cooking Recipes
  (ASC uses the longer name because "Keep Cooking" was taken; binary and
  on-device display name stay "Keep Cooking". See `docs/release/metadata.md`.)
- **SKU:** keep-cooking
- **Primary locale:** en-US
- **Bundle ID:** `org.smidgen.app` (legacy prefix kept intentionally to avoid
  re-provisioning; see `apps/ios/project.yml`)
- **Version:** 1.0 · **Build:** stamped from `CURRENT_PROJECT_VERSION` /
  Xcode Cloud `$CI_BUILD_NUMBER` via `apps/ios/ci_scripts/ci_pre_xcodebuild.sh`
- **Deployment target:** iOS 17.0+, iPhone + iPad (`TARGETED_DEVICE_FAMILY 1,2`)
- **Price:** Free. **No in-app purchases. No subscriptions. No ads.**

## Subtitle (30 chars max)

Recipes from photos & links
(29 chars — verify in Connect; alt: "Scan, save & cook recipes")

## Categories

- Primary: **Food & Drink**
- Secondary: **Lifestyle**

## Keywords (100 chars max, comma-separated)

```
recipes,cookbook,meal plan,grocery list,pantry,cook mode,ocr scan
```

Character count: verify ≤ 100 in Connect before submitting (count above = 72
excluding newlines). No competitor trademarks, no "free" stuffing.

## Support / marketing URLs

- **Support URL:** https://keepcooking.app/support
  (live page: `sites/marketing/public/support.html`; fallback
  `https://github.com/tpaulshippy/keep-cooking/issues`)
- **Marketing URL:** https://github.com/tpaulshippy/keep-cooking
- **Privacy Policy URL:** https://keepcooking.app/privacy
  (hosted text mirrors `docs/appstore/privacy-policy.md`, published as
  `sites/marketing/public/privacy.html`)
- Confirm all three URLs resolve + load without login before submitting.

## Description (≤ 4000 chars)

```
Keep Cooking is your personal recipe box — a fast, offline-first replacement for Paprika.

CLIP ANYTHING
Save recipes from the web, TikTok, Instagram, or YouTube with one tap from Share. Paste text or a link, or photograph a cookbook page and scan its text on-device. Import your Paprika library, including photos.

COOK HANDS-FREE
Cook mode keeps the screen on, reads steps aloud, and listens for voice commands — "next step", "repeat", "cross off basil", "start timer". Scale servings, cross off ingredients, and start one-tap timers parsed from the step text.

PLAN, SHOP, PANTRY
Plan days, weeks, or months with reusable menus. Turn a week of meals into one aisle-sorted grocery list. Track pantry locations, expiry dates, and barcodes.

YOUR DATA, YOUR HOUSEHOLD
Works fully offline — 15 starter recipes ship in the app. Sync iPhone, iPad, Android, and web through your own household end-to-end-encrypted sync: invite codes only, no accounts, no passwords, no tracking. Recipes sync as encrypted blobs even we can't read. Export everything anytime: JSON, Markdown, self-contained HTML, Paprika, or YAML. MIT open source.
```

## Promotional text (170 chars, editable without review)

```
New: hands-free cook mode with voice commands, scan any cookbook page, and one-tap Paprika import. Free forever — no subscriptions.
```

(Verify ≤ 170 chars in Connect.)

## What's New in Version 1.0

```
Welcome to Keep Cooking 1.0 — your free, open-source recipe box.
• Clip recipes from the web, TikTok, Instagram, YouTube, or a cookbook photo
• Hands-free cook mode with voice commands, step read-aloud, and timers
• Meal plans, reusable menus, aisle-sorted grocery lists, pantry tracking
• End-to-end-encrypted household sync across iPhone, iPad, Android, and web
• Paprika import/export plus JSON, Markdown, and HTML export
```

## Age rating justification

- Expected rating: **4+** (no objectionable content).
- No pornography, violence, gambling, contests, messaging with strangers,
  web browsing, or user-generated content shared publicly. All recipe/photo
  content is private to the user's device/household (see review-notes UGC
  position). Camera, microphone, and speech recognition are user-initiated
  utility features with usage strings, not content risks.

### Age-rating questionnaire answers (recorded 2026-11-29, verify in Connect at submission)

Answer "None" / "No" to every content-trigger question:

- Violence / cartoon or fantasy violence / realistic violence: **None**.
- Sexual content / nudity: **None**.
- Profanity / crude humor: **None**.
- Alcohol, tobacco, drugs: **None**.
- Gambling (simulated or real): **No** — the app has no gambling of any kind.
- Contests / sweepstakes: **No**.
- Messaging, chat, or user-to-user communication (including with strangers):
  **No** — no chat, no comments, no friend discovery; sync is invite-code
  only within the user's own household.
- Unrestricted web access / web browser: **No** — the app extracts recipe
  data from a user-supplied URL server-side (`POST /clip`); there is no
  in-app browser and no open web navigation.
- User-generated content shared publicly / user-to-user sharing with
  strangers: **No** — all content is private to the device/household;
  sharing is limited to household sync + explicit owner-gated
  cookbook-share / export actions. No public feed, no stranger contact,
  no moderation queue (nothing public to moderate).
- Camera, microphone, speech recognition: **user-initiated utility only**
  (cookbook-page OCR, hands-free cook commands), each gated by its iOS
  permission string — not content risks and not grounds for a higher rating.

Result: **4+**. If Connect's questionnaire changes, re-answer from the above
and update this section; do not lower the bar without evidence.

## Content rights

- Users photograph/scan their own cookbooks and clip web recipes for private
  use. The app makes no claim of rights to third-party recipes; sharing is
  limited to the user's own household sync and explicit cookbook-share /
  export actions (owner-gated). No stock catalog of third-party recipes ships
  in the app (only 15 original seed recipes from `packages/contracts/seed`).

### Content-rights position (current product posture, recorded 2026-11-29)

- The app ships **15 original seed recipes only** — no third-party catalog,
  no bundled cookbook content, no licensed feed.
- Users clip web recipes or photograph/scan cookbook pages **they own for
  private household use**; the app stores the result in their private
  library (on-device + household E2E sync).
- Sync is **household-only** (invite-code, E2E-encrypted blobs the operator
  cannot read); redistribution beyond the household happens only through
  **explicit share/export actions** (cookbook share, JSON/Markdown/HTML/
  Paprika/YAML export), owner-gated.
- The app makes **no claim of rights** to third-party recipes and operates
  no public catalog or redistribution channel.
- **Owner legal review pending:** counsel has NOT signed off on the
  scanned-cookbook-text position. Do not represent otherwise in Connect —
  the honest answer is the product position above plus this pending line.
  Record counsel's final statement here once obtained.

## Version / build / release

- Marketing version 1.0 (`MARKETING_VERSION` in `project.yml`).
- Build numbering: `CURRENT_PROJECT_VERSION` stamped from `$CI_BUILD_NUMBER`.
  Never re-upload a build number.
- Release: **manual** (hold for developer release). Phased release off for 1.0.
