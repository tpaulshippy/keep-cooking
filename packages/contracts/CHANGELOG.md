# Changelog
## Unreleased — shop/pantry review fixes (PR #59)
- api/src/aisles.ts: canonical 16-aisle taxonomy (Produce/Dairy/Meat/Seafood/Bakery/Deli/Frozen/Dry Goods/Canned Goods/Pasta/Baking/Spices/Snacks/Beverages/Household/Other); evaluation order Frozen→Dairy→Snacks→Seafood→Meat→Beverages→Produce→Baking→Bakery→Deli→Canned Goods→Pasta→Spices→Dry Goods→Household (Baking before Bakery; Dairy before Snacks); Canned Goods exact name; frosting/cake mix→Baking; chocolate milk→Dairy
- api/drizzle/0008_shop_notes.sql + schema.sql + drizzle-schema.ts: list_items.notes, pantry_items.notes/in_stock/bought_at (0008 backfills existing DBs)
- api/src/store.ts + d1store.ts + zod.ts: ListItem.notes + PantryItem.notes/inStock/boughtAt end-to-end (create defaults, update pre-merge preserves omitted child fields, envelope round-trip, D1 persist/hydrate with in_stock 1/0↔bool, blank-aisle memory normalize)
- api/src/store.ts suggestNames: duplicate lowercase names merge missing aisle/barcode (first source wins)
- api/src/mcp.ts + index.ts product lookup: abort timer stays armed through res.json()
- scripts/deploy-backend.sh: sorted "$API_DIR"/drizzle/0*.sql glob (seed.sql skipped) so future migrations can't be missed; duplicate-column remains the only tolerated failure (atomic D1 batch, see /tmp/api_0774.txt)
- packages/contracts/openapi.yaml/json + mcp-tools.json: ListItem(+Input).notes, PantryItem(+Input).notes/inStock/boughtAt; list/pantry MCP schemas enumerate the new fields
## Unreleased — shop/pantry missing columns + suggest/barcode lookup
- api/src/aisles.ts: canonicalAisles (16 Title-Case aisles unifying web AISLE_RULES + mobile 15-aisle lists) + guessAisle() (chocolate/chips/cookies/candy → Snacks, unknown → Other)
- schema.sql + drizzle 0007_shop_pantry.sql: pantry_items gains aisle TEXT DEFAULT '', list_items gains barcode TEXT DEFAULT ''
- api/src/store.ts (MemoryStore, inherited by D1Store): lists auto-fill blank aisle via guessAisle + missing barcode → ''; pantry blanks location → 'Pantry' + blank aisle via guessAisle; new suggestNames() prefix-match across pantry/list/ingredient/recipe titles (dedupe lowercase, exact-first then alpha, limit default 8 max 20); sync envelopes round-trip both new fields
- openapi.yaml/json: ListItem(+Input) gains barcode, PantryItem(+Input) gains aisle; + GET /suggest, GET /pantry/by-barcode, GET /products/lookup (local history first, then Open Food Facts 5s timeout)
- mcp-tools.json + api/src/mcp.ts: suggest, pantry_by_barcode, product_lookup tools (enrolled-household scoped)
## Unreleased — editor metadata columns in D1 schema
- schema.sql + drizzle 0001/0006: recipes gains difficulty, cookbooks, total_minutes, notes, nutrition_text (matches the Recipe/RecipeInput contract fields; 0006 backfills pre-existing DBs)
## Unreleased — generic paste-text + photo-transcript clip sources
- openapi.yaml/json: ClipRequest `source` enum gains `text` (generic pasted text) + `photo` (photo/OCR transcript); request requires `url` or `caption` (caption `maxLength: 20000` in Zod + OpenAPI); when `url` is supplied the JSON-LD → reader pipeline runs first with `caption` as fallback; `recipe.source` stays `clip`
- api/src/zod.ts: clipRequestSchema source enum gains `text` + `photo` (validation otherwise unchanged: url or caption required, caption max 20000)
## Unreleased — Paprika full-parity import/export (on top of #26)
- openapi.yaml/json: POST /import (ImportRequest/ImportReport mirroring ClipRequest/ClipReport; format enum paprika-json|paprika-zip|paprika-recipe|yaml|html|mx2|mxp|mz2|mmf|fdx|fdxz|pepperplate-zip|pepperplate-db|copymethat-zip|yum-xml|ysr|mgourmet|dvo|mcb|recipe-manager-txt|hcb|myrecipebook-sqlite|rbox; payload base64 or payloadJson; importCookbooks; dryRun; response {imported, updated, warnings, dryRun?, cookbooksCreated?})
- openapi.yaml/json: GET /export/{id}.paprikarecipes (gzipped native JSON) + GET /export/{id}.yaml (JSON-as-YAML) + GET /export bulk (?format=json|md|html|paprikarecipes|yaml, ?all, ?ids, ?cookbook, ?householdId)
- openapi.yaml/json: Recipe/RecipeInput gain optional Paprika extension fields (non-breaking): notes, nutritionText, difficulty, servingsText, prepTimeText/cookTimeText/totalTimeText, paprikaUid, paprikaRaw, cookbooks[], isFavorite, scaleFactor; RecipeInput also gains optional totalMinutes
## Unreleased — key-only agent access (#26, on top of 0.2.0 device-auth)
- openapi.yaml/json: POST /agent/enroll, GET /agent/status, POST /mcp + AgentToken security scheme (agent token is an alternative credential to the device signature for mutations)
- mcp-tools.json: 32 versioned MCP tools (same Worker, stateless JSON-RPC)
- schema.sql + drizzle 0004: agent_enrollments (hash PK, household label, token verifier hash)
## 0.2.0 — device-auth contract (BREAKING)
- Every mutating endpoint now requires signed `x-device-*` headers (Ed25519 over `METHOD\npath+query\nts\nhex(SHA256(body))`, 5min replay window, documented limitation). Existing 0.1.0 clients get 401 on writes until they enroll + sign.
- openapi.yaml/json: + POST /v2/devices (open enroll; 201 first enroll, 200 same-key re-enroll, 410 revoked id re-enrolled, 409 id taken by another key) + POST /v2/devices/{id}/revoke (signed; self-revoke = logout), components.securitySchemes DeviceId/DeviceTs/DeviceSig (apiKey headers), security on mutating ops only (GET/health/openapi/enroll open).
- First-claim bootstrap: on an empty household the first verified writer becomes owner; further devices stay viewer until granted (no membership seed).
## 0.1.0 (2026-11-22) — initial contracts freeze
- openapi.yaml/json: clip, recipes+scale, lists, pantry, plans, menus, feed.ics, share, export, sync, health
- schema.sql D1 + SyncEnvelope (tombstones, LWW) + ClipReport (jsonld→reader→caption→ocr)
- Photo variants thumb/1024/original, signed URLs <15min
- Seed 12 + 3 near-dupes
