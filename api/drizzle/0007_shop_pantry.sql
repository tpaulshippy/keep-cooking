-- Shop + pantry columns (feat/shopping-pantry-missing).
-- Fresh DBs created from 0001_init.sql already carry barcode on pantry_items;
-- this backfills existing D1 databases that were created before these columns.
-- Canonical apply order: append after 0006_editor_metadata.sql
-- (`npm run db:apply:local` / `db:apply:remote`). Re-applying is safe only
-- on SQLite builds that support ADD COLUMN IF NOT EXISTS; stock D1 raises if
-- the column already exists, so apply once per database.
ALTER TABLE pantry_items ADD COLUMN aisle TEXT DEFAULT '';
ALTER TABLE list_items ADD COLUMN barcode TEXT DEFAULT '';
