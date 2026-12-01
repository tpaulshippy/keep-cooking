# Photo variants — R2 `photos/{recipeId}/{variant}.jpg`
- `original` — as-uploaded, max 12MB, private.
- `1024` — longest edge 1024px, q80 JPEG, for detail view.
- `thumb` — 256px square crop, q70, for lists.
- Signed GET URLs, expiry <15min. Dedup by SHA-256: same hash reuses keys.
- EXIF stripped. Content-Type `image/jpeg`.

## Seeded photos (demo content only)

Contract seeds (`seed/recipe-*.json`) hotlink royalty-free Unsplash photos
instead of R2 keys, so screenshots and fresh installs show real food with no
photo serving configured: `original` is a 1600px rendition, `large1024` the
1024px detail image, `thumb` a 256px square crop (see `seed/ATTRIBUTION.md`).
All three clients pass absolute `https:` `photoKeys` values through without
signing (`photoURL(forKey:)` / `resolvePhotoUrl` / `safeHttpUrl`). Relative
`photos/...` keys resolve via signed R2 URLs on Android and web; iOS renders
its ember fallback tile for them (no signed-URL path) until launch-time
healing replaces them. Existing installs heal stale relative seed keys to
the hotlinked photos on launch (user-picked absolute/`data:` photos are
never touched).
