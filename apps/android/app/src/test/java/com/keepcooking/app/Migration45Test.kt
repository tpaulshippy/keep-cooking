package com.keepcooking.app

import androidx.room.Room
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory
import com.keepcooking.app.data.AppDatabase
import com.keepcooking.app.data.MIGRATION_2_3
import com.keepcooking.app.data.MIGRATION_3_4
import com.keepcooking.app.data.MIGRATION_4_5
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * MIGRATION_4_5 regression test (robolectric, hermetic file DB, no network):
 * a v4 database (list_items without notes; pantry_items without
 * notes/inStock/boughtAt) migrates to v5 with the rows intact, the new
 * columns backfilled (notes '', inStock 1, boughtAt NULL), and Room opens
 * the migrated file without a schema validation failure.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class Migration45Test {

    @Test
    fun `migrate 4 to 5 adds shop extras with backfill defaults and passes Room validation`() = runTest {
        val context = RuntimeEnvironment.getApplication()
        val dbName = "migration45-test.db"
        context.getDatabasePath(dbName).delete()

        // Canonical v5 DDL + identity hash straight from Room so every
        // non-migrated table matches Room's expected schema exactly.
        val reference = Room.inMemoryDatabaseBuilder(
            context,
            AppDatabase::class.java,
        ).allowMainThreadQueries().build()
        val refDb = reference.openHelper.writableDatabase
        val v5Ddl = mutableListOf<Pair<String, String>>()
        refDb.query(
            "SELECT name, sql FROM sqlite_master " +
                "WHERE type = 'table' AND name NOT IN " +
                "('android_metadata', 'room_master_table', 'sqlite_sequence')",
            emptyArray(),
        ).use { c ->
            while (c.moveToNext()) {
                v5Ddl += c.getString(0) to c.getString(1)
            }
        }
        val identityHash = refDb.query(
            "SELECT identity_hash FROM room_master_table WHERE id = 42 LIMIT 1",
            emptyArray(),
        ).use { c ->
            assertTrue("reference Room db has an identity hash", c.moveToFirst())
            c.getString(0)
        }
        reference.close()
        assertTrue("reference schema covers list_items", v5Ddl.any { it.first == "list_items" })
        assertTrue("reference schema covers pantry_items", v5Ddl.any { it.first == "pantry_items" })

        // v4 schema = v5 schema minus the 0008 shop-extra columns.
        val v4Ddl = v5Ddl.map { (name, sql) ->
            var out = sql
            if (name == "list_items") out = stripColumnDef(out, "notes")
            if (name == "pantry_items") {
                out = stripColumnDef(out, "notes")
                out = stripColumnDef(out, "inStock")
                out = stripColumnDef(out, "boughtAt")
            }
            if (name == "list_items" || name == "pantry_items") {
                assertTrue("stripped v4 $name DDL drops v5 columns: $out", !out.contains("notes") && !out.contains("inStock") && !out.contains("boughtAt"))
            }
            out
        }

        val factory = FrameworkSQLiteOpenHelperFactory()
        val callback = object : SupportSQLiteOpenHelper.Callback(4) {
            override fun onCreate(db: SupportSQLiteDatabase) {
                v4Ddl.forEach { db.execSQL(it) }
            }

            override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        val helper = factory.create(
            SupportSQLiteOpenHelper.Configuration.builder(context)
                .name(dbName)
                .callback(callback)
                .build(),
        )
        val db = helper.writableDatabase
        db.execSQL(
            "INSERT INTO list_items (id, listId, name, quantity, aisle, checked, recipeId, barcode, updatedAt, deviceId, deleted) VALUES " +
                "('li1', 'list1', 'Milk', '1 gal', 'Dairy', 0, NULL, 'bc1', 1700000000000, 'd1', 0)",
        )
        db.execSQL(
            "INSERT INTO pantry_items (id, householdId, name, quantity, location, expiresAt, lowThreshold, barcode, aisle, updatedAt, deviceId, deleted) VALUES " +
                "('p1', 'hh-demo', 'Flour', '2 lb', 'Pantry', NULL, '1', 'bc2', 'Baking', 1700000000000, 'd1', 0)",
        )

        // The migration under test.
        MIGRATION_4_5.migrate(db)

        // Rows survive with the backfill defaults.
        db.query("SELECT notes FROM list_items WHERE id = 'li1'", emptyArray()).use { c ->
            assertTrue("migrated list row is present", c.moveToFirst())
            assertEquals("", c.getString(0))
        }
        db.query("SELECT notes, inStock, boughtAt FROM pantry_items WHERE id = 'p1'", emptyArray()).use { c ->
            assertTrue("migrated pantry row is present", c.moveToFirst())
            assertEquals("", c.getString(0))
            assertEquals(1, c.getInt(1))
            assertTrue("boughtAt stays NULL", c.isNull(2))
        }

        // Stamp Room metadata + version so the follow-up Room open validates
        // the migrated schema instead of re-running the migration.
        db.execSQL("CREATE TABLE IF NOT EXISTS room_master_table (id INTEGER PRIMARY KEY, identity_hash TEXT)")
        db.execSQL(
            "INSERT OR REPLACE INTO room_master_table (id, identity_hash) VALUES (42, ?)",
            arrayOf(identityHash),
        )
        db.version = 5
        helper.close()

        // Must not throw "Room cannot verify the data integrity" (or any
        // IllegalStateException): this is what fails without matching
        // @ColumnInfo defaults on upgraded databases.
        val migrated = Room.databaseBuilder(
            context,
            AppDatabase::class.java,
            dbName,
        ).addMigrations(MIGRATION_2_3, MIGRATION_3_4, MIGRATION_4_5).allowMainThreadQueries().build()
        val listRows = migrated.listItems().forList("list1")
        assertEquals(1, listRows.size)
        assertEquals("", listRows[0].notes)
        assertEquals("bc1", listRows[0].barcode)
        val pantryRows = migrated.pantry().liveItems()
        assertEquals(1, pantryRows.size)
        assertNotNull(pantryRows[0])
        assertEquals("", pantryRows[0].notes)
        assertEquals(true, pantryRows[0].inStock)
        assertNull(pantryRows[0].boughtAt)
        assertEquals("bc2", pantryRows[0].barcode)
        migrated.close()

        context.getDatabasePath(dbName).delete()
    }

    /** Drops a `, "col" <type> ...` column definition (text/numeric defaults). */
    private fun stripColumnDef(sql: String, col: String): String {
        var out = sql
        for (q in listOf("`", "\"")) {
            for (def in listOf(
                ", $q$col$q TEXT NOT NULL DEFAULT ''",
                ", $q$col$q TEXT NOT NULL DEFAULT ('')",
                ", $q$col$q INTEGER NOT NULL DEFAULT 1",
                ", $q$col$q INTEGER NOT NULL DEFAULT (1)",
            )) {
                out = out.replace(def, "")
            }
        }
        if (out.contains(col)) {
            out = out.replace(Regex(",\\s*[`\"']$col[`\"']\\s+[^,)]*"), "")
        }
        return out
    }
}
