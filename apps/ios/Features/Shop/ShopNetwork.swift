// Keep Cooking — Shop/Pantry network (suggest + barcode lookup)
// Best-effort GETs against the Lane 1 API with graceful fallback:
//   GET /api/suggest?q=…            -> ingredient/product name suggestions
//   GET /api/products/lookup?barcode=… -> product name + aisle prefill
//   GET /api/pantry/by-barcode?barcode=… -> existing pantry match
// All three 404/throw to nil so callers fall back to local data. No auth
// beyond the shared base URL seam (SyncConfig in KeepCookingApp.swift).

import Foundation

// MARK: - Results

public struct SuggestResult: Sendable, Hashable {
    public var name: String
    public var aisle: String
    public var barcode: String
    public init(name: String, aisle: String = "", barcode: String = "") {
        self.name = name; self.aisle = aisle; self.barcode = barcode
    }
}

public struct ProductLookupResult: Sendable, Hashable {
    public var name: String
    public var aisle: String
    public var barcode: String
    public init(name: String, aisle: String = "", barcode: String = "") {
        self.name = name; self.aisle = aisle; self.barcode = barcode
    }
}

// MARK: - Client

public enum ShopNetwork {
    static func baseURL() -> URL? {
        if let o = UserDefaults.standard.string(forKey: "smidgen.apiBaseURL"),
           !o.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(string: o.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let s = Bundle.main.object(forInfoDictionaryKey: "SMIDGEN_API_BASE_URL") as? String,
           !s.isEmpty { return URL(string: s) }
        return URL(string: "https://keepcooking.app/api")
    }

    private static func getJSON(_ url: URL) async -> Any? {
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        } catch {
            return nil
        }
    }

    private static func string(_ dict: [String: Any], _ keys: String...) -> String {
        for k in keys {
            if let v = dict[k] as? String, !v.isEmpty { return v }
        }
        return ""
    }

    /// GET /api/suggest?q=… Returns [] on any failure (caller uses local fallback).
    public static func suggest(query: String) async -> [SuggestResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, let base = baseURL() else { return [] }
        var comps = URLComponents(url: base.appendingPathComponent("suggest"), resolvingAgainstBaseURL: false)
        let householdId = E2EKeyStore.loadMetadata()?.householdId ?? "hh-demo"
        comps?.queryItems = [URLQueryItem(name: "q", value: q),
                             URLQueryItem(name: "householdId", value: householdId)]
        guard let url = comps?.url else { return [] }
        guard let json = await getJSON(url) else { return [] }
        // Accept {suggestions:[{name,aisle,barcode}]}, {items:[…]}, or bare […].
        var arr: [[String: Any]] = []
        if let d = json as? [String: Any] {
            for key in ["suggestions", "items", "results"] {
                if let a = d[key] as? [[String: Any]] { arr = a; break }
            }
            if arr.isEmpty, let n = d["name"] as? String, !n.isEmpty {
                arr = [d as [String: Any]]
            }
        } else if let a = json as? [[String: Any]] {
            arr = a
        } else if let a = json as? [String] {
            return a.map { SuggestResult(name: $0) }
        }
        return arr.compactMap { d -> SuggestResult? in
            let n = string(d, "name", "title", "label")
            guard !n.isEmpty else { return nil }
            return SuggestResult(name: n, aisle: string(d, "aisle", "category"), barcode: string(d, "barcode", "code"))
        }
    }

    /// GET /api/products/lookup?barcode=… Prefill for a scanned code.
    public static func lookupProduct(barcode: String) async -> ProductLookupResult? {
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, let base = baseURL() else { return nil }
        var comps = URLComponents(url: base.appendingPathComponent("products/lookup"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "barcode", value: code)]
        guard let url = comps?.url, let json = await getJSON(url) else { return nil }
        if let d = json as? [String: Any] {
            // Accept bare product or {product:{…}}.
            let p = (d["product"] as? [String: Any]) ?? d
            let n = string(p, "name", "title", "label")
            guard !n.isEmpty else { return nil }
            return ProductLookupResult(name: n, aisle: string(p, "aisle", "category"), barcode: code)
        }
        return nil
    }

    /// GET /api/pantry/by-barcode?barcode=… Existing pantry match (name + aisle).
    /// The endpoint returns a JSON ARRAY — the first element is the match.
    public static func pantryByBarcode(barcode: String) async -> ProductLookupResult? {
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, let base = baseURL() else { return nil }
        var comps = URLComponents(url: base.appendingPathComponent("pantry/by-barcode"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "barcode", value: code)]
        guard let url = comps?.url, let json = await getJSON(url) else { return nil }
        // Array response: first element is the match.
        if let arr = json as? [[String: Any]], let d = arr.first {
            let n = string(d, "name", "title", "label")
            guard !n.isEmpty else { return nil }
            return ProductLookupResult(name: n, aisle: string(d, "aisle", "category"), barcode: code)
        }
        if let d = json as? [String: Any] {
            let p = (d["item"] as? [String: Any]) ?? (d["pantryItem"] as? [String: Any]) ?? d
            let n = string(p, "name", "title", "label")
            guard !n.isEmpty else { return nil }
            return ProductLookupResult(name: n, aisle: string(p, "aisle", "category"), barcode: code)
        }
        return nil
    }
}
