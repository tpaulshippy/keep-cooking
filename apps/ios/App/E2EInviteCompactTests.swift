// Keep Cooking — compact invite (kc3.) round-trip tests.
// apps/ios/App/E2EInviteCompactTests.swift
//
// Parity with web (apps/web/src/e2e.test.ts) + Android (CompactInviteTest):
// compact encode→parse, whitespace tolerance, legacy JSON fallback,
// tampered-code rejection, hint round-trip, empty hint.

import XCTest

final class E2EInviteCompactTests: XCTestCase {
    // hh-demo fixture: syncCode is standard-base64 of bytes 0x00..0x1f.
    private let code = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
    private let hh = "hh-demo"
    private let example = "kc3.AwdoaC1kZW1vAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8A"

    private func bundle(hint: String? = nil) -> SyncInviteBundle {
        SyncInviteBundle(
            householdId: hh,
            syncCode: code,
            kid: kid(syncCode: code),
            hash: householdHash(syncCode: code, householdId: hh),
            endpointHint: hint
        )
    }

    func testEncodesDocumentedVector() throws {
        let compact = try XCTUnwrap(e2eInviteCompact(bundle: bundle()))
        XCTAssertEqual(compact, example)
        XCTAssertEqual(compact.count, 60)
        XCTAssertEqual(e2eInviteJSONString(bundle()).count, 186)
    }

    func testRoundTripsEncodeToParse() throws {
        let expected = bundle()
        let compact = try XCTUnwrap(e2eInviteCompact(bundle: expected))
        let parsed = try XCTUnwrap(e2eParseCompact(compact))
        XCTAssertEqual(parsed.householdId, expected.householdId)
        XCTAssertEqual(parsed.syncCode, expected.syncCode)
        XCTAssertEqual(parsed.kid, expected.kid)
        XCTAssertEqual(parsed.hash, expected.hash)
        XCTAssertNil(parsed.endpointHint)
        XCTAssertTrue(parsed.verify())
        // Same through the unified entry point.
        let viaEntry = try e2eParseInvite(compact)
        XCTAssertEqual(viaEntry.syncCode, expected.syncCode)
    }

    func testStripsOuterASCIIWhitespaceOnly() throws {
        let expected = bundle()
        let compact = try XCTUnwrap(e2eInviteCompact(bundle: expected))
        // Outer ASCII whitespace (spaces, tabs, newlines, CR) pastes cleanly.
        XCTAssertEqual(try e2eParseInvite("  \t\n" + compact + "\r\n ").syncCode, expected.syncCode)
        // Interior whitespace is never stripped: the strict alphabet rejects it.
        let suffix = String(compact.dropFirst(e2eInviteCompactPrefix.count))
        XCTAssertNil(e2eParseCompact("kc3." + suffix.prefix(4) + " " + suffix.dropFirst(4)))
        XCTAssertThrowsError(try e2eParseInvite("kc3." + suffix.prefix(4) + " " + suffix.dropFirst(4)))
        XCTAssertNil(e2eParseCompact("kc3.\n" + suffix))
        // Non-ASCII whitespace is not stripped either.
        XCTAssertNil(e2eParseCompact("\u{00A0}" + compact + "\u{00A0}"))
        XCTAssertThrowsError(try e2eParseInvite("\u{00A0}" + compact + "\u{00A0}"))
    }

    func testRejectsNonBase64URLSuffixBytes() throws {
        let compact = try XCTUnwrap(e2eInviteCompact(bundle: bundle()))
        let suffix = String(compact.dropFirst(e2eInviteCompactPrefix.count))
        XCTAssertNil(e2eParseCompact("kc3.+" + suffix.dropFirst()))
        XCTAssertNil(e2eParseCompact("kc3./" + suffix.dropFirst()))
        XCTAssertNil(e2eParseCompact(compact + "="))
        XCTAssertNil(e2eParseCompact("kc3."))
        XCTAssertThrowsError(try e2eParseInvite("kc3.+" + suffix.dropFirst()))
    }

    func testRejectsMalformedUTF8() throws {
        // 0xFF as the first householdId byte: not valid UTF-8.
        let hid = Array(hh.utf8)
        var payload = Data([0x03, UInt8(hid.count)])
        payload.append(contentsOf: hid)
        payload.append(try XCTUnwrap(Data(base64Encoded: code)))
        payload.append(0)
        var evil = [UInt8](payload)
        evil[2] = 0xFF
        let suffix = Data(evil).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertNil(e2eParseCompact(e2eInviteCompactPrefix + suffix))
    }

    func testEncoderFallsBackToNil() throws {
        let expected = bundle()
        // Unpadded standard-base64 (not canonical) → nil.
        XCTAssertNil(e2eInviteCompact(bundle: SyncInviteBundle(
            householdId: hh, syncCode: String(code.dropLast()),
            kid: expected.kid, hash: expected.hash)))
        // URL-variant base64 (not canonical standard-base64) → nil.
        var urlVariant = ""
        for _ in 0 ..< 200 {
            let bytes = (0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) }
            let b64 = Data(bytes).base64EncodedString()
            if b64.contains("+") || b64.contains("/") {
                urlVariant = b64
                    .replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: "=", with: "")
                break
            }
        }
        XCTAssertFalse(urlVariant.isEmpty)
        XCTAssertNil(e2eInviteCompact(bundle: SyncInviteBundle(
            householdId: hh, syncCode: urlVariant, kid: expected.kid, hash: expected.hash)))
        // Over-255-byte householdId / hint → nil (legacy JSON fallback).
        XCTAssertNil(e2eInviteCompact(bundle: SyncInviteBundle(
            householdId: String(repeating: "x", count: 256), syncCode: code,
            kid: expected.kid, hash: expected.hash)))
        XCTAssertNil(e2eInviteCompact(bundle: SyncInviteBundle(
            householdId: hh, syncCode: code, kid: expected.kid, hash: expected.hash,
            endpointHint: String(repeating: "y", count: 256))))
    }

    func testLegacyJSONStillParses() throws {
        let expected = bundle()
        let parsed = try e2eParseInvite(e2eInviteJSONString(expected))
        XCTAssertEqual(parsed.syncCode, expected.syncCode)
        XCTAssertEqual(parsed.householdId, expected.householdId)
        // Historical passphrase fixture (non-base64 syncCode): compact
        // refuses it, legacy JSON keeps working.
        let legacyCode = "correct horse battery staple"
        let legacy = SyncInviteBundle(
            householdId: "hh1",
            syncCode: legacyCode,
            kid: kid(syncCode: legacyCode),
            hash: householdHash(syncCode: legacyCode, householdId: "hh1")
        )
        XCTAssertEqual(try e2eParseInvite(e2eInviteJSONString(legacy)).syncCode, legacyCode)
        XCTAssertNil(e2eInviteCompact(bundle: legacy))
    }

    func testTamperedCompactIsRejected() throws {
        let compact = try XCTUnwrap(e2eInviteCompact(bundle: bundle()))
        // Flip the first suffix char: corrupts the version byte.
        var bad = compact
        let idx = bad.index(bad.startIndex, offsetBy: e2eInviteCompactPrefix.count)
        bad.replaceSubrange(idx ... idx, with: bad[idx] == "B" ? "C" : "B")
        XCTAssertNil(e2eParseCompact(bad))
        XCTAssertThrowsError(try e2eParseInvite(bad))
        // Truncation breaks the length framing.
        XCTAssertNil(e2eParseCompact(String(compact.dropLast())))
        XCTAssertThrowsError(try e2eParseInvite(String(compact.dropLast())))
        // Garbage suffix.
        XCTAssertNil(e2eParseCompact("kc3.!!!"))
        // A parsed-then-tampered bundle fails verification.
        let parsed = try XCTUnwrap(e2eParseCompact(compact))
        var tampered = parsed
        tampered.syncCode = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
        XCTAssertFalse(tampered.verify())
    }

    func testHintRoundTripsAndEmptyHintStaysAbsent() throws {
        let withHint = try XCTUnwrap(e2eParseCompact(
            XCTUnwrap(e2eInviteCompact(bundle: bundle(hint: "https://api.example.com")))))
        XCTAssertEqual(withHint.endpointHint, "https://api.example.com")

        XCTAssertNil(try XCTUnwrap(e2eParseCompact(
            XCTUnwrap(e2eInviteCompact(bundle: bundle())))).endpointHint)
        XCTAssertNil(try XCTUnwrap(e2eParseCompact(
            XCTUnwrap(e2eInviteCompact(bundle: bundle(hint: ""))))).endpointHint)
    }

    func testWhitespacePaddedSyncCodeFallsBackToNil() throws {
        let expected = bundle()
        // Whitespace-padded codes are legacy-JSON-only: the compact encoder
        // must see the UNCHANGED syncCode and return nil (no re-encoding as
        // different credentials).
        XCTAssertNil(e2eInviteCompact(bundle: SyncInviteBundle(
            householdId: hh, syncCode: " " + code + " ",
            kid: expected.kid, hash: expected.hash)))
        XCTAssertNil(e2eInviteCompact(bundle: SyncInviteBundle(
            householdId: hh, syncCode: "\n" + code + "\n",
            kid: expected.kid, hash: expected.hash)))
    }

    func testOneBytePayloadFailsClosed() {
        // "Aw" is base64url for a single 0x03 (version) byte: no hidLen byte.
        // Must return nil / throw the controlled error, never trap.
        XCTAssertNil(e2eParseCompact("kc3.Aw"))
        XCTAssertNil(e2eParseCompact("  kc3.Aw  "))
        XCTAssertThrowsError(try e2eParseInvite("kc3.Aw"))
    }

    func testRejectsNonCanonicalBase64URL() throws {
        // 8-char householdId → 43-byte payload (43 % 3 == 1): the final
        // suffix char carries 4 pad bits, so a last-char mutation can decode
        // to identical bytes with a different (non-canonical) spelling.
        let hh8 = "hh-demo8"
        let b = SyncInviteBundle(
            householdId: hh8, syncCode: code,
            kid: kid(syncCode: code),
            hash: householdHash(syncCode: code, householdId: hh8))
        let compact = try XCTUnwrap(e2eInviteCompact(bundle: b))
        let suffix = String(compact.dropFirst(e2eInviteCompactPrefix.count))
        func stdDecode(_ s: String) -> Data? {
            var std = s.replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            std += String(repeating: "=", count: (4 - std.count % 4) % 4)
            return Data(base64Encoded: std)
        }
        guard let original = stdDecode(suffix) else {
            return XCTFail("fixture must decode")
        }
        let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        var evil: String?
        for ch in alphabet {
            if String(ch) == String(suffix.suffix(1)) { continue }
            let candidate = String(suffix.dropLast()) + String(ch)
            if let decoded = stdDecode(candidate), decoded == original {
                evil = e2eInviteCompactPrefix + candidate
                break
            }
        }
        let bad = try XCTUnwrap(evil, "need a non-canonical same-bytes spelling")
        XCTAssertNil(e2eParseCompact(bad))
        XCTAssertThrowsError(try e2eParseInvite(bad))
    }
}
