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
    "dairy", "frozen", "canned", "dry goods", "pasta",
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
/// by case or surrounding whitespace group into one section.
public func normalizedAisleKey(_ aisle: String) -> String {
    aisle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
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
/// Covers produce/bakery/deli/meat/seafood/dairy/frozen/canned/dry goods/
/// pasta/baking/spices plus expanded snacks (chocolate/chips/cookies/candy/
/// crackers/bars), beverages, and household.
public func guessAisle(for name: String) -> String {
    let n = name.lowercased()
    let table: [(aisle: String, keys: [String])] = [
        ("produce", ["onion", "garlic", "tomato", "lettuce", "spinach", "carrot", "potato",
                     "avocado", "lemon", "lime", "herb", "basil", "cilantro", "parsley",
                     "mushroom", "pepper", "cucumber", "broccoli", "apple", "banana", "berry", "berries",
                     "orange", "kale", "celery", "zucchini", "squash", "asparagus", "cauliflower",
                     "cabbage", "radish", "beet", "ginger", "lime", "mango", "melon", "peach", "pear",
                     "plum", "grape", "kiwi", "pineapple", "salad", "arugula", "chard"]),
        ("bakery", ["bread", "baguette", "bun", "roll", "tortilla", "pita", "bagel", "croissant",
                    "muffin", "donut", "doughnut", "cake", "pie crust", "croûton", "crouton"]),
        ("deli", ["deli", "salami", "prosciutto", "pastrami", "hummus", "tzatziki", "charcuterie",
                  "olive", "pickle", "pimento", "antipasto", "pâté", "pate", "coldcuts", "cold cuts",
                  "sandwich meat", "rotisserie"]),
        ("meat", ["chicken", "beef", "pork", "bacon", "sausage", "turkey", "ham", "steak",
                  "ground meat", "meatball", "brisket", "ribs", "lamb", "veal", "duck"]),
        ("seafood", ["salmon", "tuna", "shrimp", "cod", "fish", "crab", "lobster", "scallop",
                     "tilapia", "sardine", "anchovy", "mussel", "clam", "oyster", "halibut"]),
        ("dairy", ["milk", "cheese", "butter", "cream", "yogurt", "yoghurt", "egg", "parmesan",
                   "mozzarella", "cheddar", "ghee", "kefir", "ricotta", "feta", "brie", "half-and-half",
                   "half and half", "sour cream", "cottage cheese"]),
        ("frozen", ["frozen", "ice cream", "icecream", "gelato", "sorbet", "popsicle", "pizza rolls",
                    "frozen peas", "frozen berries"]),
        ("canned", ["canned", "can ", "beans", "tomato paste", "broth", "stock", "canned tuna",
                    "canned tomato", "chickpea", "lentil soup", "coconut milk", "jarred"]),
        ("dry goods", ["rice", "oat", "cereal", "quinoa", "lentil", "granola", "muesli", "couscous",
                       "bulgur", "farro", "barley", "oats", "grain"]),
        ("pasta", ["pasta", "spaghetti", "ramen", "noodle", "lasagna", "penne", "macaroni",
                   "fettuccine", "linguine", "orzo", "gnocchi", "udon", "soba", "mac and cheese"]),
        ("baking", ["flour", "baking", "yeast", "vanilla", "cocoa", "baking powder", "baking soda",
                    "cornstarch", "chocolate chip", "morsel", "shortening", "food coloring"]),
        ("spices", ["salt", "pepper", "cumin", "paprika", "oregano", "gochujang", "pesto",
                    "spice", "cinnamon", "curry", "masala", "thyme", "rosemary", "sage", "bay leaf",
                    "chili powder", "turmeric", "cayenne", "seasoning", "salsa", "soy sauce",
                    "hot sauce", "ketchup", "mustard", "mayo", "mayonnaise", "vinegar", "oil"]),
        ("snacks", ["snack", "chocolate", "chips", "cookie", "cookies", "candy", "crackers",
                    "cracker", "bars", "granola bar", "protein bar", "popcorn", "pretzel",
                    "trail mix", "nuts", "almond", "cashew", "peanut", "walnut", "pecan",
                    "gummy", "brownie", "cupcake", "pastry", "ice pop", "fruit snack"]),
        ("beverages", ["coffee", "tea", "juice", "wine", "beer", "soda", "seltzer", "sparkling water",
                       "lemonade", "kombucha", "energy drink", "milkshake", "smoothie", "water",
                       "cola", "cider", "liquor", "whiskey", "vodka", "latte", "espresso"]),
        ("household", ["soap", "detergent", "bleach", "cleaner", "disinfect", "paper towel",
                       "toilet paper", "napkin", "trash bag", "foil", "plastic wrap", "parchment",
                       "sponge", "broom", "mop", "laundry", "dishwasher", "shampoo", "conditioner",
                       "toothpaste", "deodorant", "lotion", "diaper", "wipe", "tissue", "battery",
                       "lightbulb", "trash", "recycling bag"]),
    ]
    for (aisle, keys) in table where keys.contains(where: { n.contains($0) }) {
        return aisle
    }
    return "Other"
}

// MARK: - Suggest (local fallback)

/// Local fallback for the suggest dropdown: filters pantry/list/ingredient
/// names by prefix/substring, deduped case-insensitively, capped.
public func localSuggest(query: String, candidates: [String], limit: Int = 8) -> [String] {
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
