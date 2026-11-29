package com.keepcooking.app.data

import androidx.room.Database
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

val MIGRATION_2_3 = object : Migration(2, 3) {
    override fun migrate(db: SupportSQLiteDatabase) {
        db.execSQL("ALTER TABLE recipes ADD COLUMN nutritionText TEXT NOT NULL DEFAULT ''")
    }
}

val MIGRATION_3_4 = object : Migration(3, 4) {
    override fun migrate(db: SupportSQLiteDatabase) {
        db.execSQL("ALTER TABLE list_items ADD COLUMN barcode TEXT NOT NULL DEFAULT ''")
        db.execSQL("ALTER TABLE pantry_items ADD COLUMN aisle TEXT NOT NULL DEFAULT ''")
    }
}

/** v4 → v5: shop/pantry extras (parity with the API lane's 0008). */
val MIGRATION_4_5 = object : Migration(4, 5) {
    override fun migrate(db: SupportSQLiteDatabase) {
        db.execSQL("ALTER TABLE list_items ADD COLUMN notes TEXT NOT NULL DEFAULT ''")
        db.execSQL("ALTER TABLE pantry_items ADD COLUMN notes TEXT NOT NULL DEFAULT ''")
        db.execSQL("ALTER TABLE pantry_items ADD COLUMN inStock INTEGER NOT NULL DEFAULT 1")
        db.execSQL("ALTER TABLE pantry_items ADD COLUMN boughtAt INTEGER")
    }
}

/** Offline-first store. Local Room is the source of truth (mirrors iOS SwiftData container). */
@Database(
    entities = [
        RecipeEntity::class,
        IngredientEntity::class,
        StepEntity::class,
        ShoppingListEntity::class,
        ListItemEntity::class,
        PantryItemEntity::class,
        PlanEntity::class,
        MenuEntity::class,
        OutboxRow::class,
    ],
    version = 5,
    exportSchema = false,
)
abstract class AppDatabase : RoomDatabase() {
    abstract fun recipes(): RecipeDao
    abstract fun ingredients(): IngredientDao
    abstract fun steps(): StepDao
    abstract fun shoppingLists(): ShoppingListDao
    abstract fun listItems(): ListItemDao
    abstract fun pantry(): PantryDao
    abstract fun plans(): PlanDao
    abstract fun menus(): MenuDao
    abstract fun outbox(): OutboxDao
}
