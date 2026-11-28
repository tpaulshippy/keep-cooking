// Keep Cooking — Lane 3 Capture
// apps/ios/ShareExtension/ShareStore.swift
//
// App Group bridge between ShareExtension and host app.
// Group id: group.com.smidgen.share. Extension writes pending URLs;
// host app (ClipboardMonitor / ClipView) reads + clears them.

import Foundation

public enum ShareStore {
    public static let suiteName = "group.com.smidgen.share"
    public static let pendingKey = "smidgen.pendingShareURLs"
    /// Staged REVIEWED ClipReport JSON (extension → host auto-save).
    /// Separate key from the URL queue: the URL path stays a manual
    /// review flow (ClipView prefill / deep link); clips auto-save.
    /// App Group suite: group.com.smidgen.share.
    public static let pendingClipsKey = "smidgen.pendingClips"
    private static let maxPending = 20
    private static let maxPendingClips = 10

    static var defaults: UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    /// Append a shared URL (extension side). No-ops when App Group missing.
    /// Trims input, ignores empty strings, dedupes, caps at maxPending.
    public static func enqueue(url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let d = defaults else { return }
        var arr = d.stringArray(forKey: pendingKey) ?? []
        if !arr.contains(trimmed) {
            arr.append(trimmed)
            if arr.count > maxPending { arr = Array(arr.suffix(maxPending)) }
            d.set(arr, forKey: pendingKey)
            // Explicit synchronize: extensions may be suspended before
            // the system flushes defaults; host reads on next foreground.
            d.synchronize()
        }
    }

    /// Read + clear pending URLs (host-app side).
    public static func drain() -> [String] {
        guard let d = defaults else { return [] }
        let arr = d.stringArray(forKey: pendingKey) ?? []
        d.removeObject(forKey: pendingKey)
        d.synchronize()
        return arr
    }

    /// Remove one matching URL (deep-link handoff consumed it). Preserves
    /// all other queued URLs. No-op when App Group missing or absent.
    public static func consume(url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let d = defaults else { return }
        var arr = d.stringArray(forKey: pendingKey) ?? []
        guard let i = arr.firstIndex(of: trimmed) else { return }
        arr.remove(at: i)
        d.set(arr, forKey: pendingKey)
        d.synchronize()
    }

    public static func pending() -> [String] {
        defaults?.stringArray(forKey: pendingKey) ?? []
    }

    // MARK: - Staged clips (reviewed ClipReport JSON, extension → host)

    /// Stage a REVIEWED ClipReport JSON string (extension side).
    /// Trims, ignores empty, dedupes, caps at maxPendingClips (oldest
    /// dropped). No-op when the App Group is missing.
    public static func stageClip(json: String) {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let d = defaults else { return }
        var arr = d.stringArray(forKey: pendingClipsKey) ?? []
        if !arr.contains(trimmed) {
            arr.append(trimmed)
            if arr.count > maxPendingClips { arr = Array(arr.suffix(maxPendingClips)) }
            d.set(arr, forKey: pendingClipsKey)
            // Explicit synchronize: extensions may be suspended before
            // the system flushes defaults; host reads on next foreground.
            d.synchronize()
        }
    }

    /// Read + clear staged clips (host-app side). Returns [] when the
    /// App Group is missing. Callers skip + continue on undecodable entries.
    public static func drainClips() -> [String] {
        guard let d = defaults else { return [] }
        let arr = d.stringArray(forKey: pendingClipsKey) ?? []
        d.removeObject(forKey: pendingClipsKey)
        d.synchronize()
        return arr
    }

    public static func pendingClips() -> [String] {
        defaults?.stringArray(forKey: pendingClipsKey) ?? []
    }
}
