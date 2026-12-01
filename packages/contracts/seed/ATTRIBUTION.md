# Seed photo attribution

The 15 demo recipes carry royalty-free photography (Unsplash License:
free to use, no permission needed) so App Store screenshots and the
marketing site show real food. Variants per recipe (matching `PHOTO_VARIANTS.md`): `original` is a 1600px
rendition (`?auto=format&fit=crop&w=1600&q=80`), `large1024` is the 1024px
detail image (`?auto=format&fit=crop&w=1024&q=80`), and `thumb` is a 256px
square crop for lists (`?auto=format&fit=crop&w=256&h=256&q=70`).

| Seed | Recipe | Unsplash photo |
|---|---|---|
| recipe-01 | Weeknight Miso Salmon | `photo-1467003909585-2f8a72700288` (salmon dish) |
| recipe-02 | Margherita Pizza | `photo-1574071318508-1cdbab80d002` (pizza) |
| recipe-03 | Chicken Tikka Masala | `photo-1585937421612-70a008356fbe` (curry) |
| recipe-04 | Avocado Toast | `photo-1541519227354-08fa5d50c44d` (avocado toast) |
| recipe-05 | Blueberry Pancakes | `photo-1567620905732-2d1ec7ab7445` (pancakes) |
| recipe-06 | Caesar Salad | `photo-1546793665-c74683f339c1` (salad) |
| recipe-07 | Beef Tacos | `photo-1551504734-5ee1c4a1479b` (tacos) |
| recipe-08 | Tomato Basil Soup | `photo-1547592166-23ac45744acd` (tomato soup) |
| recipe-09 | Chocolate Chip Cookies | `photo-1499636136210-6f4ee915583e` (cookies) |
| recipe-10 | Banana Bread | `photo-1509440159596-0249088772ff` (bread) |
| recipe-11 | Garlic Butter Pasta | `photo-1621996346565-e3dbc646d9a9` (pasta) |
| recipe-12 | Greek Grain Bowl | `photo-1512621776951-a57141f2eefd` (veggie bowl) |
| recipe-13 | Lemon Herb Roast Chicken | `photo-1532550907401-a500c9a57435` (roast chicken) |
| recipe-14 | Vegetable Stir Fry | `photo-1512058454905-6b841e7ad132` (stir fry) |
| recipe-15 | Rainbow Buddha Bowl | `photo-1546069901-ba9599a7e63c` (veggie bowl) |

Full URLs: `https://images.unsplash.com/<photo-id>` + the variant params above.

Credit: photography via [Unsplash](https://unsplash.com) (Unsplash License).

All three clients already pass absolute `https:` photo values through
without signing (iOS `photoURL(forKey:)`, Android `resolvePhotoUrl`, web
`safeHttpUrl`), so these render with zero plumbing changes; offline
screenshots still fall back to the ember tile when there is no network.
