// Keep Cooking — Lane 2 iOS Foundation
// apps/ios/Core/SeedLoader.swift
//
// Loads frozen contract seeds (packages/contracts/seed/*.json, 15 recipes)
// into SwiftData so the app demos in airplane mode with zero network.
// All file I/O + decode runs off the main thread; inserts happen on @MainActor.
//
// Seed JSON shape: SyncEnvelope-flavoured Recipe objects (id, updatedAt,
// deviceId, deleted, entity + recipe fields + ingredients[] + steps[]).

import Foundation
import SwiftData

// MARK: - Decodable seed DTOs (mirror contracts/seed/*.json, NOT the @Models)

public struct SeedIngredientDTO: Sendable, Codable {
    public var id: String
    public var name: String
    public var quantity: Double?
    public var unit: String?
    public var display: String?
    public var position: Int?
    public var recipeId: String?
}

public struct SeedTimerDTO: Sendable, Codable {
    public var seconds: Int
    public var label: String
}

public struct SeedStepDTO: Sendable, Codable {
    public var id: String
    public var position: Int?
    public var text: String
    public var timers: [SeedTimerDTO]?
    public var recipeId: String?
}

public struct SeedPhotoKeysDTO: Sendable, Codable {
    public var original: String?
    public var large1024: String?
    public var thumb: String?
}

public struct SeedRecipeDTO: Sendable, Codable {
    public var id: String
    public var updatedAt: String?
    public var deviceId: String?
    public var deleted: Bool?
    public var entity: String?
    public var title: String
    public var description: String?
    public var servings: Double?
    public var prepMinutes: Int?
    public var cookMinutes: Int?
    public var rating: Double?
    public var source: String?
    public var sourceUrl: String?
    public var categories: [String]?
    public var householdId: String?
    public var photoKeys: SeedPhotoKeysDTO?
    public var ingredients: [SeedIngredientDTO]?
    public var steps: [SeedStepDTO]?
}

// MARK: - Loader

/// Result of a seed load, safe to pass across actors.
public struct SeedLoadResult: Sendable {
    public var loaded: Int
    public var skipped: Int
    public init(loaded: Int, skipped: Int) {
        self.loaded = loaded
        self.skipped = skipped
    }
}

@MainActor
public final class SeedLoader {
    private let deviceId: String
    private let iso: ISO8601DateFormatter

    public init(deviceId: String) {
        self.deviceId = deviceId
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        self.iso = f
    }

    /// Load every `recipe-*.json` in `seedDirectory` into `context`.
    /// Idempotent: live existing ids are skipped (counted as `skipped`);
    /// tombstoned ids are revived with a fresh timestamp (counted as
    /// `loaded`) so an explicit reload restores user-deleted demos.
    /// Never throws — returns counts; callers can retry or show demo data.
    public func loadSeeds(from seedDirectory: URL, into context: ModelContext) -> SeedLoadResult {
        var loaded = 0
        var skipped = 0
        let files = ((try? FileManager.default.contentsOfDirectory(
            at: seedDirectory,
            includingPropertiesForKeys: nil
        )) ?? []).filter { $0.lastPathComponent.hasPrefix("recipe-") }
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        for url in files {
            guard let data = try? Data(contentsOf: url),
                  let dto = try? JSONDecoder().decode(SeedRecipeDTO.self, from: data)
            else { skipped += 1; continue }
            if let existing = (try? context.fetch(FetchDescriptor<Recipe>(predicate: #Predicate { $0.id == dto.id })))?.first {
                // Explicit opt-in reload revives user-deleted demos: clear the
                // tombstone with a fresh timestamp so the revive wins LWW
                // over the deletion on the next sync.
                let wasTombstoned = existing.tombstoned
                if wasTombstoned {
                    existing.tombstoned = false
                }
                // Healing (brand lane): installs seeded before photos
                // existed keep stale relative R2 keys (`photos/...`), and
                // installs seeded before the ingredient gaps were filled
                // miss seed rows. Refresh them from the seed — but never
                // touch absolute/data URLs (user-picked photos) or rows the
                // user edited. Bumping updatedAt routes the healed row
                // through the sync LWW path so a stale remote envelope can't
                // undo it.
                var healed = false
                if isLegacySeedPhotoKey(existing.photoOriginal) {
                    existing.photoOriginal = dto.photoKeys?.original
                    existing.photoLarge1024 = dto.photoKeys?.large1024
                    existing.photoThumb = dto.photoKeys?.thumb
                    healed = true
                }
                if healSeedChildren(dto: dto, existing: existing, into: context) {
                    healed = true
                }
                if healed || wasTombstoned { existing.updatedAt = Date() }
                if wasTombstoned || healed { loaded += 1 } else { skipped += 1 }
                continue
            }
            insert(dto: dto, into: context)
            loaded += 1
        }
        try? context.save()
        return SeedLoadResult(loaded: loaded, skipped: skipped)
    }

    /// Bundle-based convenience: looks for a `Seed` resource folder or
    /// flat `recipe-*.json` files in the main bundle. Returns (0,0) when
    /// absent (e.g. unit tests) instead of crashing.
    public func loadBundledSeeds(into context: ModelContext) -> SeedLoadResult {
        if let dir = Bundle.main.resourceURL?.appendingPathComponent("Seed"),
           (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) != nil
        {
            return loadSeeds(from: dir, into: context)
        }
        // Flat fallback: recipe-*.json copied as individual bundle resources
        // (XcodeGen adds them at the bundle root, not in a Seed/ subfolder).
        if let root = Bundle.main.resourceURL {
            return loadSeeds(from: root, into: context)
        }
        return SeedLoadResult(loaded: 0, skipped: 0)
    }

    // MARK: - Private

    /// Old-form seed photo: a non-empty relative R2 key (`photos/...`).
    /// Absolute `http(s)` and `data:` URLs are user photos — never heal those.
    private func isLegacySeedPhotoKey(_ value: String?) -> Bool {
        guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !v.isEmpty else { return false }
        let lower = v.lowercased()
        return !lower.hasPrefix("http://") && !lower.hasPrefix("https://")
            && !lower.hasPrefix("data:") && !lower.hasPrefix("content://")
            && !lower.hasPrefix("file://")
    }

    /// Idempotent child reconciliation: untouched legacy stubs (a single
    /// salt ingredient + a single "Cook and serve." step) are replaced with
    /// the seed's full child set; otherwise only seed children whose ids are
    /// absent are inserted (pure additions like the filled-in egg/vanilla
    /// rows — user edits to existing rows are never overwritten). Returns
    /// true when anything changed.
    private func healSeedChildren(dto: SeedRecipeDTO, existing: Recipe, into context: ModelContext) -> Bool {
        let ings = existing.ingredients
        let steps = existing.steps
        let isLegacyStub = ings.count == 1 && steps.count == 1
            && (ings.first?.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "salt")
            && (steps.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) == "Cook and serve.")
        let updatedAt = dto.updatedAt.flatMap { iso.date(from: $0) } ?? Date()
        let deviceId = dto.deviceId ?? "seed"
        if isLegacyStub {
            for old in ings { context.delete(old) }
            for old in steps { context.delete(old) }
            existing.ingredients.removeAll()
            existing.steps.removeAll()
            insertChildren(dto: dto, recipe: existing, recipeId: dto.id,
                           updatedAt: updatedAt, deviceId: deviceId, into: context)
            return true
        }
        var changed = false
        let knownIngIds = Set(ings.map { $0.id })
        for ing in dto.ingredients ?? [] where !knownIngIds.contains(ing.id) {
            let m = Ingredient(
                id: ing.id,
                recipeId: dto.id,
                name: ing.name,
                quantity: ing.quantity,
                unit: ing.unit ?? "",
                display: ing.display ?? "",
                position: ing.position ?? 0,
                updatedAt: updatedAt,
                deviceId: deviceId
            )
            m.recipe = existing
            context.insert(m)
            changed = true
        }
        let knownStepIds = Set(steps.map { $0.id })
        for st in dto.steps ?? [] where !knownStepIds.contains(st.id) {
            let timers = (st.timers ?? []).map { StepTimer(seconds: $0.seconds, label: $0.label) }
            let m = Step(
                id: st.id,
                recipeId: dto.id,
                position: st.position ?? 0,
                text: st.text,
                timers: timers,
                updatedAt: updatedAt,
                deviceId: deviceId
            )
            m.recipe = existing
            context.insert(m)
            changed = true
        }
        return changed
    }

    private func insert(dto: SeedRecipeDTO, into context: ModelContext) {
        let updatedAt = dto.updatedAt.flatMap { iso.date(from: $0) } ?? Date()
        let recipe = Recipe(
            id: dto.id,
            householdId: dto.householdId ?? "hh-demo",
            title: dto.title,
            recipeDescription: dto.description ?? "",
            servings: dto.servings ?? 4,
            prepMinutes: dto.prepMinutes,
            cookMinutes: dto.cookMinutes,
            rating: dto.rating,
            source: dto.source ?? "",
            sourceUrl: dto.sourceUrl ?? "",
            categories: dto.categories ?? [],
            photoOriginal: dto.photoKeys?.original,
            photoLarge1024: dto.photoKeys?.large1024,
            photoThumb: dto.photoKeys?.thumb,
            updatedAt: updatedAt,
            deviceId: dto.deviceId ?? "seed",
            tombstoned: dto.deleted ?? false
        )
        context.insert(recipe)
        insertChildren(dto: dto, recipe: recipe, recipeId: dto.id,
                       updatedAt: updatedAt, deviceId: dto.deviceId ?? "seed", into: context)
    }

    /// Shared child-row insertion for fresh inserts and stub replacement.
    private func insertChildren(dto: SeedRecipeDTO, recipe: Recipe, recipeId: String,
                                updatedAt: Date, deviceId: String, into context: ModelContext) {
        for ing in dto.ingredients ?? [] {
            let m = Ingredient(
                id: ing.id,
                recipeId: recipeId,
                name: ing.name,
                quantity: ing.quantity,
                unit: ing.unit ?? "",
                display: ing.display ?? "",
                position: ing.position ?? 0,
                updatedAt: updatedAt,
                deviceId: deviceId
            )
            m.recipe = recipe
            context.insert(m)
        }
        for st in dto.steps ?? [] {
            let timers = (st.timers ?? []).map { StepTimer(seconds: $0.seconds, label: $0.label) }
            let m = Step(
                id: st.id,
                recipeId: recipeId,
                position: st.position ?? 0,
                text: st.text,
                timers: timers,
                updatedAt: updatedAt,
                deviceId: deviceId
            )
            m.recipe = recipe
            context.insert(m)
        }
    }
}
