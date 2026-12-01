# Keep Cooking visual identity

Source of truth: the iOS app icon (`apps/ios/App/Assets.xcassets/AppIcon.appiconset/Icon-1024.png`) —
ember-orange gradient field, cream plate, charcoal pan, orange pot, basil garnish, bookmark badge.

## Tokens

| Token | Light | Dark | Usage |
|---|---|---|---|
| Ember primary | `#C2410C` | `#EA580C` (iOS) | CTAs, links, active nav, brand mark bg |
| Ember tint (dark) | — | `#FB923C` (Android) | Dark-mode tint only — never behind white text |
| Ember deep | `#7C2D12` | `#431407` | On-container text, launcher detail |
| Cream | `#FFF7ED` | — | Light bg (all clients), topbar, brand-ink on ember |
| Charcoal | `#1C1917` | `#1C1917` / `#292524` surface | Text, dark-mode bg |
| Basil | `#15803D` | `#4ADE80` | Secondary accents, success, checkmarks |
| Gold highlight | `#FBBF24` | `#FBBF24` | Pot highlight, ratings |

## Per-client mapping

- **iOS**: `App/Assets.xcassets/AccentColor.colorset` (ember light `#C2410C` / dark `#EA580C` — the dark value keeps 3.4:1 white-text contrast on prominent fills and 5:1 as a tint) drives
  `Brand.accent` (`Features/Ingest/ClipModels.swift`, compiled into app + Share targets),
  applied at the app root via `.tint(Brand.accent)` so default buttons, chips, and step
  indicators all tint on-brand. Recipe-list thumbnails and the detail hero load the seed
  food photos with the ember fork-and-knife fallback tile; the hero fallback is an ember
  gradient. No forced light/dark — follows the system.
- **Android**: `ui/theme/Color.kt` (`Tomato #C2410C`, `TomatoDark #9A3412`, `Basil`, `Cream #FFF7ED`,
  `Charcoal`); launcher background `res/values/colors.xml` is ember `#C2410C` so the
  white glyph reads on the home screen.
- **Web**: `src/styles.css` (`--accent` light `#9a3412`, dark `#fb923c`; topbar cream `#fff7ed` — the darker light-mode value keeps 7:1 link contrast on cream);
  topbar brand mark is the inline SVG pan badge in `main.ts` `shell()`.
- **Marketing**: `sites/marketing/public/styles.css` (`--brand #c2410c`, `--brand-ink #fff7ed`,
  `--accent #15803d`; dark: `#fb923c`/`#4ade80`); `favicon.svg`, header logo, and
  `og-image.svg` reuse the ember pan badge. `theme-color` is `#c2410c`.

## Rules

- Primary actions are ember; success/confirmation stays basil/green.
- Photography leads; fallback tile is the ember restaurant glyph on the light-orange `primaryContainer` (Android), the ember fork-and-knife tile (iOS/web).
- Never ship the old dark-green `K` mark — replaced by the ember pan badge everywhere.
