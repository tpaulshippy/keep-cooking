-- Shop/pantry notes + pantry stock flags (feat/shopping-pantry-missing).
-- schema.sql is canonical; this backfills existing D1 databases created from
-- an older 0001_init.sql. Canonical apply order: append after
-- 0007_shop_pantry.sql (`npm run db:apply:local` / `db:apply:remote`). Re-applying fails with
-- "duplicate column name" (SQLite has no ADD COLUMN IF NOT EXISTS) — that
-- single failure is benign and tolerated by apply-migration.sh.
ALTER TABLE list_items ADD COLUMN notes TEXT DEFAULT '';
ALTER TABLE pantry_items ADD COLUMN notes TEXT DEFAULT '';
ALTER TABLE pantry_items ADD COLUMN in_stock INTEGER DEFAULT 1;
ALTER TABLE pantry_items ADD COLUMN bought_at TEXT;
