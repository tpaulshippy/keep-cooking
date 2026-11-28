// Keep Cooking — In-sheet clipping (plumbing lane)
// apps/ios/ShareExtension/ShareConfig.swift
//
// Extension-safe API seam for the Share extension target.
// SyncConfig lives in the app target and must NOT be linked here;
// this mirrors its semantics (Info.plist SMIDGEN_API_BASE_URL → prod
// default, beta-user identity) with Foundation only.
//
// Identity decision (accepted, documented here at the call-site seam):
// the extension keeps its OWN device identity — UserDefaults.standard +
// the default Keychain are per-process, so DeviceAuth in this target
// reads/writes the extension's sandbox, NOT the host app's. The designer
// lane MUST call `DeviceAuth.enrollIfNeeded(baseURL:deviceId:)` (with the
// id from `DeviceAuth.currentDeviceId()`) before POST /clip. That is a
// legal second enrollment (server keys by deviceId; one row per install
// endpoint), NOT a shared-identity sync — no shared-keychain work in
// this PR. Re-read `currentDeviceId()` after enroll (409 recovery rotates
// it) and pass the enrolled id + `requestSigner(deviceId:)` into ClipClient.

import Foundation

public enum ShareConfig {
    public static let prodBaseURLString = "https://keepcooking.app/api"

    /// Extension Bundle's SMIDGEN_API_BASE_URL (Info.plist) → prod default.
    /// Matches KeepCookingApp.SyncConfig semantics for the app target.
    /// Precedence: App Group mirror of the host override
    /// (`ShareStore.sharedApiBaseURL()`, synced by the host on
    /// launch/foreground) → Info.plist SMIDGEN_API_BASE_URL → prod default.
    public static var baseURL: URL {
        if let mirrored = ShareStore.sharedApiBaseURL(),
           let url = URL(string: mirrored) {
            return url
        }
        if let s = Bundle.main.object(forInfoDictionaryKey: "SMIDGEN_API_BASE_URL") as? String,
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let url = URL(string: s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return url
        }
        return URL(string: prodBaseURLString)!
    }

    /// Shared household identity (beta default beta-user; no login).
    /// Display hint only — the device key is the identity.
    public static var userId: String { "beta-user" }
}
