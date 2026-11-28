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
    // Staged-clip cap: 50 bounds App Group memory while making loss
    // unlikely. Overflow drops the OLDEST entry (reviewed edits are
    // unrecoverable once dropped) — 50 keeps that path rare.
    private static let maxPendingClips = 50
    /// App Group mirror of the host's `smidgen.apiBaseURL` override
    /// (UserDefaults.standard). The extension cannot read the host's
    /// standard defaults; the host copies it here on launch/foreground
    /// via `syncApiBaseURLFromHost()`.
    public static let apiBaseURLKey = "smidgen.apiBaseURL"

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
    /// - Returns: true when the entry was appended; false when the trimmed
    ///   input is empty, the entry was already queued, or the App Group
    ///   is missing.
    @discardableResult
    public static func stageClip(json: String) -> Bool {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let d = defaults else { return false }
        var arr = d.stringArray(forKey: pendingClipsKey) ?? []
        if !arr.contains(trimmed) {
            arr.append(trimmed)
            if arr.count > maxPendingClips { arr = Array(arr.suffix(maxPendingClips)) }
            d.set(arr, forKey: pendingClipsKey)
            // Explicit synchronize: extensions may be suspended before
            // the system flushes defaults; host reads on next foreground.
            d.synchronize()
            return true
        }
        return false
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

    // MARK: - API base URL mirror (host → extension)

    /// Extension-side read of the host's `smidgen.apiBaseURL` override,
    /// mirrored into the App Group by `syncApiBaseURLFromHost()`.
    /// Returns nil when no override is mirrored (caller falls through to
    /// Info.plist SMIDGEN_API_BASE_URL, then the prod default).
    public static func sharedApiBaseURL() -> String? {
        guard let d = defaults else { return nil }
        let raw = d.string(forKey: apiBaseURLKey) ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Host-side copy of `UserDefaults.standard["smidgen.apiBaseURL"]`
    /// into the App Group suite so the extension can read it. Removes the
    /// suite key when the host override is empty (extension falls back to
    /// its Info.plist value). No-op when the App Group is missing.
    public static func syncApiBaseURLFromHost() {
        guard let d = defaults else { return }
        let raw = UserDefaults.standard.string(forKey: apiBaseURLKey) ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            d.removeObject(forKey: apiBaseURLKey)
        } else {
            d.set(trimmed, forKey: apiBaseURLKey)
        }
        d.synchronize()
    }
}
