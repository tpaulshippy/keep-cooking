// Keep Cooking — compact invite (kc3.) transport, preferred QR/copy encoding.
// apps/ios/App/E2EInviteCompact.swift
//
// Preferred out-of-band encoding for invite bundles (QR + manual copy):
// `kc3.<base64url-nopad(payload)>` where payload bytes are
// `u8 version 0x03 || u8 hidLen || hid UTF-8 || 32 raw sync bytes
// (base64-std-decoded from the bundle syncCode) || u8 hintLen || hint UTF-8`
// (empty when no hint). kid/hash are NOT carried — the receiver recomputes
// them via `kid(syncCode:)` / `householdHash` (make-equivalent) and accepts
// the bundle only through the existing verify gates (`bundle.verify()` plus
// an explicit kid check, since `verify()` here covers the hash binding).
//
// Strictness (parity with web + Android):
// - strict `kc3.` prefix, version byte `0x03`;
// - suffix alphabet is base64url with NO padding: `+`, `/`, `=` reject;
// - payload framing is exact: no trailing bytes, empty hid rejects,
//   hintLen 0 means absent;
// - parsers strip OUTER ASCII whitespace only (space, \t, \n, \r, \f, \v).
//   Interior or non-ASCII whitespace is never stripped and fails the
//   alphabet check. The UI layer must remove any display grouping before
//   calling the parser / rendering the QR.
// - the encoder accepts canonical syncCodes only: decode→re-encode must be
//   identity (standard-base64, padded, exactly as generated), otherwise it
//   returns nil and the caller falls back to the legacy v2 JSON transport.
//
// Legacy v2 JSON (`e2eInviteJSONString`) is unchanged and stays accepted as
// a fallback by `e2eParseInvite`.

import Foundation

/// Compact invite prefix: `kc3.<base64url-nopad(payload)>`.
public let e2eInviteCompactPrefix = "kc3."

/// Outer ASCII whitespace stripped by the compact parsers (shared with
/// `e2eParseInvite` so dispatch and decode trim identically).
let e2eInviteOuterWhitespace = CharacterSet(charactersIn: " \t\n\r\u{0B}\u{0C}")

private let e2eInviteCompactVersion: UInt8 = 0x03

private func e2eBase64URLEncode(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func e2eIsCompactAlphabet(_ c: Character) -> Bool {
    guard c.isASCII else { return false }
    return c.isLetter || c.isNumber || c == "-" || c == "_"
}

private func e2eBase64URLDecode(_ s: String) -> Data? {
    guard !s.isEmpty, s.allSatisfy(e2eIsCompactAlphabet) else { return nil }
    var std = s
        .replacingOccurrences(of: "-", with: "+")
        .replacingOccurrences(of: "_", with: "/")
    std += String(repeating: "=", count: (4 - std.count % 4) % 4)
    return Data(base64Encoded: std)
}

/// Encodes a bundle in the compact `kc3.` transport. Returns nil when the
/// bundle is not compact-encodable (non-canonical syncCode, hid/hint over
/// 255 UTF-8 bytes): the caller falls back to the legacy v2 JSON transport.
public func e2eInviteCompact(bundle: SyncInviteBundle) -> String? {
    let hid = Array(bundle.householdId.utf8)
    let hintBytes = Array((bundle.endpointHint ?? "").utf8)
    guard !hid.isEmpty, hid.count <= 255, hintBytes.count <= 255 else { return nil }
    // Canonical syncCode only: decode→re-encode must be identity on the
    // UNCHANGED syncCode (no trimming). Whitespace-padded codes are
    // legacy-JSON-only: the caller falls back to the v2 JSON transport.
    guard let raw = Data(base64Encoded: bundle.syncCode), raw.count == 32,
          raw.base64EncodedString() == bundle.syncCode
    else { return nil }
    var payload = Data()
    payload.append(e2eInviteCompactVersion)
    payload.append(UInt8(hid.count))
    payload.append(contentsOf: hid)
    payload.append(raw)
    payload.append(UInt8(hintBytes.count))
    payload.append(contentsOf: hintBytes)
    return e2eInviteCompactPrefix + e2eBase64URLEncode(payload)
}

/// Parses a compact `kc3.` invite, recomputing kid/hash and accepting only
/// through the verify gates. Returns nil for non-compact text and for any
/// structural or verification failure (bad alphabet, version, framing,
/// UTF-8, hash). Only outer ASCII whitespace is stripped.
public func e2eParseCompact(_ text: String) -> SyncInviteBundle? {
    let trimmed = text.trimmingCharacters(in: e2eInviteOuterWhitespace)
    guard trimmed.hasPrefix(e2eInviteCompactPrefix) else { return nil }
    let suffix = String(trimmed.dropFirst(e2eInviteCompactPrefix.count))
    guard let payload = e2eBase64URLDecode(suffix) else { return nil }
    // Canonical encoding only: re-encode must be identity. Rejects
    // non-canonical base64url (altered pad bits decoding to the same bytes).
    guard e2eBase64URLEncode(payload) == suffix else { return nil }
    let bytes = [UInt8](payload)
    // Explicit short-payload guard (fail closed, no indexing past the end).
    guard bytes.count >= 2 else { return nil }
    guard bytes.count >= 1 + 1 + 1 + 32 + 1, bytes[0] == e2eInviteCompactVersion else { return nil }
    let hidLen = Int(bytes[1])
    guard hidLen > 0, bytes.count >= 1 + 1 + hidLen + 32 + 1 else { return nil }
    var o = 2
    guard let householdId = String(bytes: bytes[o ..< (o + hidLen)], encoding: .utf8),
          !householdId.isEmpty
    else { return nil }
    o += hidLen
    let rawSync = Data(bytes[o ..< (o + 32)])
    o += 32
    let hintLen = Int(bytes[o])
    o += 1
    guard bytes.count == o + hintLen else { return nil }
    guard let hint = String(bytes: bytes[o ..< (o + hintLen)], encoding: .utf8) else { return nil }
    // Decoder re-encodes canonical standard-base64 (padded); kid/hash are
    // recomputed from it exactly like SyncInviteBundle.make.
    let syncCode = rawSync.base64EncodedString()
    let bundle = SyncInviteBundle(
        householdId: householdId,
        syncCode: syncCode,
        kid: kid(syncCode: syncCode),
        hash: householdHash(syncCode: syncCode, householdId: householdId),
        endpointHint: hint.isEmpty ? nil : hint
    )
    // verify() covers the hash binding only — enforce the kid binding
    // explicitly, mirroring the legacy path in e2eParseInvite.
    guard kid(syncCode: bundle.syncCode) == bundle.kid, bundle.verify() else { return nil }
    return bundle
}
