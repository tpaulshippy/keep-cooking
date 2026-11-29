// Keep Cooking — Lane 4 Shop: aisle sorting + pantry helpers (pure)
//   - aisleSortKey: canonical grocery order so lists group by aisle.
//   - guessAisle: keyword → canonical aisle. Unknown → "Other".
//   - Pantry expiry/low-stock helpers for locations + expiry + low-stock UI.

import Foundation

// MARK: - Aisle sort

/// Canonical aisle order (15). Used for sort, group, and picker rows.
/// Unknown aisles sort after known ones, alphabetically.
public let canonicalAisles = [
    "produce", "bakery", "deli", "meat", "seafood",
    "dairy", "frozen", "canned goods", "dry goods", "pasta",
    "baking", "spices", "snacks", "beverages", "household",
]

/// Display name for an aisle value. Empty/blank → "Other".
public func displayAisleName(_ aisle: String) -> String {
    let t = aisle.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return "Other" }
    if t.lowercased() == "other" { return "Other" }
    return t.capitalized
}

/// Group header: "SNACKS 1" style (uppercased aisle + count).
public func aisleGroupHeader(aisle: String, count: Int) -> String {
    "\(displayAisleName(aisle).uppercased()) \(count)"
}

/// Sort key: (known-aisle rank, aisle name, item name), all lowercased.
public func aisleSortKey(aisle: String, name: String) -> (Int, String, String) {
    let a = aisle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if a.isEmpty || a == "other" { return (canonicalAisles.count, "other", name.lowercased()) }
    if let rank = canonicalAisles.firstIndex(of: a) { return (rank, a, name.lowercased()) }
    return (canonicalAisles.count, a, name.lowercased())
}

/// Normalized aisle key: trimmed + lowercased, so values that differ only
/// by case or surrounding whitespace group into one section. Blank and
/// "other" collapse to the same "other" bucket (both display as Other).
public func normalizedAisleKey(_ aisle: String) -> String {
    let key = aisle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return key.isEmpty ? "other" : key
}

public func aisleGroupedNames<T>(items: [T], aisleOf: (T) -> String, nameOf: (T) -> String) -> [String] {
    // Dedupe on the normalized key; keep the first-seen raw value as the
    // section representative so identical inputs render byte-identically.
    var seen: [String: String] = [:]
    for item in items {
        let raw = aisleOf(item)
        let key = normalizedAisleKey(raw)
        if seen[key] == nil { seen[key] = raw }
    }
    return seen.values.sorted { l, r in
        let kl = aisleSortKey(aisle: l, name: "")
        let kr = aisleSortKey(aisle: r, name: "")
        if kl.0 != kr.0 { return kl.0 < kr.0 }
        return kl.1 < kr.1
    }
}

// MARK: - Aisle guess (canonical keyword table)

/// Keyword → canonical aisle. Unknown → "Other".
/// Evaluation order: frozen → dairy → snacks → seafood → meat → beverages →
/// produce → baking → bakery → deli → canned goods → pasta → spices →
/// dry goods → household. Snacks evaluates before produce/baking so
/// "potato chips" and "chocolate chip cookies" land in snacks.
/// Matching: single-word keys match whole words only (the name is
/// tokenized on non-alphanumerics, so "egg" never matches "eggplant",
/// "oil" never matches "foil", and "ham" never matches "graham");
/// multiword keys (contain a space) keep substring matching and are
/// checked first across all tables (most-specific wins, so "tomato
/// paste" lands in canned goods despite produce's "tomato", and
/// "bell pepper" lands in produce despite spices' "pepper").
/// Produce has NO bare "pepper" or "pizza" keys.
public func guessAisle(for name: String) -> String {
    let n = name.lowercased()
    let words: Set<String> = Set(n.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    func hit(_ key: String) -> Bool {
        if key.contains(" ") { return n.contains(key) }
        return words.contains(key)
    }
    let table: [(aisle: String, keys: [String])] = [
        ("frozen", ["frozen", "ice cream", "frozen pizza", "peas"]),
        ("dairy", ["milk", "cheese", "yogurt", "yoghurt", "butter", "cream",
                   "egg", "eggs", "parmesan", "mozzarella"]),
        ("snacks", ["chocolate", "chips", "chip", "crackers", "cracker",
                    "cookies", "cookie", "candy", "candies", "snack", "popcorn",
                    "pretzel", "granola bar", "protein bar", "trail mix", "nuts",
                    "nut", "almond", "cashew", "peanut", "walnut", "pecan",
                    "bars", "nachos"]),
        ("seafood", ["salmon", "tuna", "shrimp", "cod", "fish", "crab", "lobster",
                     "scallop", "tilapia", "sardine", "anchovy", "mussel", "clam",
                     "oyster", "halibut"]),
        ("meat", ["chicken", "beef", "pork", "bacon", "sausage", "turkey", "ham",
                  "steak", "ground meat", "meatball", "brisket", "ribs", "lamb",
                  "veal", "duck"]),
        ("beverages", ["coffee", "tea", "juice", "wine", "beer", "soda", "cola",
                       "beverage", "water", "lemonade"]),
        ("produce", ["apple", "banana", "berries", "berry", "avocado", "onion",
                     "garlic", "tomato", "lettuce", "spinach", "potato", "carrot",
                     "lemon", "lime", "herb", "parsley", "cilantro", "basil",
                     "eggplant", "mushroom", "cucumber", "broccoli", "kale",
                     "fruit", "vegetable", "orange", "bell pepper", "jalapeño",
                     "habanero", "sweet pepper", "chili pepper", "pepperoncini",
                     "banana pepper"]),
        ("baking", ["flour", "sugar", "baking", "yeast", "vanilla", "cocoa",
                    "frosting", "cake mix", "brownie", "muffin mix",
                    "baking powder", "baking soda"]),
        ("bakery", ["bread", "tortilla", "bun", "rolls", "roll", "bagel",
                    "croissant", "muffin", "donut", "doughnut", "pastry", "pita",
                    "pizza", "dough"]),
        ("deli", ["deli", "salami", "prosciutto", "pastrami", "hummus", "tzatziki",
                  "charcuterie", "olive", "pickle", "pimento", "antipasto",
                  "pâté", "pate", "coldcuts", "cold cuts", "sandwich meat",
                  "rotisserie"]),
        ("canned goods", ["canned", "can", "soup", "broth", "stock", "tomato paste"]),
        ("pasta", ["pasta", "spaghetti", "ramen", "noodle", "lasagna", "macaroni",
                   "penne"]),
        ("spices", ["spice", "cinnamon", "curry", "masala", "thyme", "rosemary",
                    "sage", "bay leaf", "turmeric", "cayenne", "seasoning",
                    "salsa", "soy sauce", "hot sauce", "ketchup", "mustard",
                    "mayo", "mayonnaise", "vinegar", "salt", "pepper", "paprika",
                    "cumin", "oregano"]),
        ("dry goods", ["rice", "oil", "bean", "beans", "lentil", "oat", "cereal",
                       "honey", "quinoa"]),
        ("household", ["soap", "detergent", "cleaner", "paper towel", "toilet",
                       "napkin", "foil", "trash bag", "sponge", "toothpaste",
                       "deodorant", "lotion", "diaper", "wipe", "tissue",
                       "battery", "lightbulb", "trash", "recycling bag"]),
    ]
    // Pass 1: multiword keys in table order (most specific first).
    for (aisle, keys) in table where keys.contains(where: { $0.contains(" ") && hit($0) }) {
        return aisle
    }
    // Pass 2: single-word keys (whole-word only) in table order.
    for (aisle, keys) in table where keys.contains(where: { !$0.contains(" ") && hit($0) }) {
        return aisle
    }
    return "Other"
}

// MARK: - Suggest (local fallback)

/// Local fallback for the suggest dropdown: filters pantry/list/ingredient
/// names by prefix/substring, deduped case-insensitively, capped.
public func localSuggest(query: String, candidates: [String], limit: Int = 8) -> [String] {
    guard limit > 0 else { return [] }
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard q.count >= 1 else { return [] }
    var seen = Set<String>()
    var out: [String] = []
    // Prefix matches first, then substring matches.
    for pass in [0, 1] {
        for c in candidates {
            let t = c.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            let k = t.lowercased()
            guard !seen.contains(k) else { continue }
            let hit = (pass == 0) ? k.hasPrefix(q) : k.contains(q)
            if hit {
                seen.insert(k)
                out.append(t)
                if out.count >= limit { return out }
            }
        }
    }
    return out
}

// MARK: - Pantry helpers

public enum ExpiryStatus: String, Sendable, Equatable {
    case expired
    case expiringSoon // within 7 days
    case fresh
    case noDate
}

/// Classifies an expiry date relative to `now` (default: today).
public func expiryStatus(expiresAt: Date?, now: Date = Date()) -> ExpiryStatus {
    guard let expiresAt else { return .noDate }
    if expiresAt < now { return .expired }
    let weekOut = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now
    if expiresAt <= weekOut { return .expiringSoon }
    return .fresh
}

/// True when `quantity` is at/below the low-stock threshold.
/// Both are free-text ("2", "500g"); compares numeric prefixes when possible,
/// otherwise falls back to non-empty equality (any stock beats empty).
public func isLowStock(quantity: String, threshold: String) -> Bool {
    let q = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
    let t = threshold.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return false } // no threshold set
    if q.isEmpty { return true } // nothing left
    if let qn = Double(q.prefix(while: { $0.isNumber || $0 == "." })),
       let tn = Double(t.prefix(while: { $0.isNumber || $0 == "." })),
       qn > 0 || tn > 0
    {
        return qn <= tn
    }
    return false
}
