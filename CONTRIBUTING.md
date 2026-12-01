# Contributing to Keep Cooking

Thanks for helping build the MIT open-source Paprika replacement! Small, focused PRs beat big rewrites.

## Quick start

```bash
git clone https://github.com/tpaulshippy/keep-cooking.git
cd keep-cooking
npm install          # api + web workspaces
npm test --prefix api
npm test --prefix apps/web -- --run
```

- iOS: `cd apps/ios && xcodegen generate`, open `Smidgen.xcodeproj` (Xcode 26+, iOS 17+).
- Android: open `apps/android/` in Android Studio, run JVM unit tests.
- Backend: `npm run deploy:dry --prefix api` (real deploy needs a Cloudflare account; free tier is enough).

## Ground rules

1. **Contracts are law.** `packages/contracts/` (`openapi.yaml` + `openapi.json` byte-synced, `schema.sql`, seeds) is the cross-client spec. `contract-check` runs on PR — don't change contracts without opening an issue first and getting maintainer sign-off.
2. **One lane, one concern.** Touch only what your PR needs. Match existing style; don't refactor adjacent code.
3. **Offline-first.** Every feature must work with zero backend (seeded local store), then sync.
4. **Tests with behavior.** API + web: vitest. Android: JVM unit tests. iOS: XCTest. Add or update tests for cook/sync/search/edit logic.
5. **No secrets.** Cloudflare IDs, tokens, and device keys never go in git. Copy `.dev.vars.example` if present; real values stay local.

## PR checklist

- [ ] `contract-check` passes (or no contract files touched)
- [ ] Unit tests pass for touched lanes (`api`, `apps/web`, Android JVM, iOS where applicable)
- [ ] Demos/docs updated if behavior changed (`docs/demos/NOTES.md` for recordings)
- [ ] MIT-compatibility: new dependencies must be MIT/BSD/Apache-2.0 compatible (no GPL/AGPL, no Commons Clause)

## Good first issues

Look for `good first issue` label, or: richer seed recipes, pantry/barcode polish, cook-mode timers, aisle-sorting improvements, docs + demo polish.

Questions? Open an issue — include client (iOS/Android/web), repro steps, and what you expected.
