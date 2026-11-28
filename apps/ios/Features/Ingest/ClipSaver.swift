// Keep Cooking — In-sheet clipping (plumbing lane)
// apps/ios/Features/Ingest/ClipSaver.swift
//
// App-target-only autosave helper for staged ClipReport JSON.
// The Share extension stages REVIEWED ClipReport JSON via
// ShareStore.stageClip(json:); the host drains it with
// ShareStore.drainClips() and saves each entry here.
//
// Construction mirrors ClipView.save (Recipe + Ingredient + Step from a
// ClipReport) but takes the already-reviewed report decoded from JSON —
// no URL fetch, no user edits. Uses structured ingredients/steps directly
// (not IngredientParser line parsing) to preserve quantities.
//
// NOT compiled into the Share extension (imports SwiftData/Core models).

import Foundation
import SwiftData

/// Saves one reviewed ClipReport JSON string into SwiftData.
/// - Returns: the saved recipe title (for logging/banners).
/// - Throws: on undecodable JSON or SwiftData save failure (caller skips +
///   continues to the next staged entry).
public enum ClipSaver {
    public static func save(reportJSON: String, context: ModelContext) throws -> String? {
        let trimmed = reportJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            throw ClipSaverError.undecodable
        }
        let report: ClipReport
        do {
            report = try JSONDecoder().decode(ClipReport.self, from: data)
        } catch {
            throw ClipSaverError.undecodable
        }
        let deviceId = DeviceAuth.currentDeviceId()
        let household = E2EKeyStore.loadMetadata()?.householdId ?? "hh-demo"
        let title = cleanTitle(report.recipe.title)
        let recipe = Recipe(
            householdId: household,
            title: title.isEmpty ? report.recipe.title : title,
            recipeDescription: report.recipe.description ?? "",
            servings: report.recipe.servings ?? 4,
            prepMinutes: report.recipe.prepMinutes,
            cookMinutes: report.recipe.cookMinutes,
            source: report.recipe.source ?? "clip",
            sourceUrl: report.recipe.sourceUrl ?? report.sourceUrl ?? "",
            categories: report.recipe.categories ?? [],
            deviceId: deviceId
        )
        context.insert(recipe)
        var inserted: [any PersistentModel] = [recipe]
        for (i, ing) in (report.recipe.ingredients ?? []).enumerated() {
            let display = (ing.display?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? ing.name
            let m = Ingredient(
                recipeId: recipe.id,
                name: ing.name.isEmpty ? display : ing.name,
                quantity: ing.quantity,
                unit: ing.unit ?? "",
                display: display,
                position: i,
                updatedAt: Date(),
                deviceId: deviceId
            )
            m.recipe = recipe
            context.insert(m)
            inserted.append(m)
        }
        let steps = (report.recipe.steps ?? [])
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for (i, text) in steps.enumerated() {
            let m = Step(recipeId: recipe.id, position: i, text: text,
                         updatedAt: Date(), deviceId: deviceId)
            m.recipe = recipe
            context.insert(m)
            inserted.append(m)
        }
        do {
            try context.save()
        } catch {
            inserted.forEach { context.delete($0) }
            throw error
        }
        return recipe.title
    }
}

public enum ClipSaverError: Error {
    case undecodable
}
