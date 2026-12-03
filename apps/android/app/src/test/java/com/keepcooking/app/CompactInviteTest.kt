package com.keepcooking.app

import com.keepcooking.app.sync.E2EJoinException
import com.keepcooking.app.sync.SyncInviteBundle
import com.keepcooking.app.sync.householdHash
import com.keepcooking.app.sync.inviteBundleCompact
import com.keepcooking.app.sync.inviteBundleJson
import com.keepcooking.app.sync.kid
import com.keepcooking.app.sync.parseInviteBundle
import java.security.SecureRandom
import java.util.Base64 as JavaBase64
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Compact invite (kc3.) codec: parity with web e2e.ts + iOS E2EInviteCompact. */
class CompactInviteTest {

    // hh-demo fixture: syncCode is standard-base64 of bytes 0x00..0x1f.
    private val code = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
    private val hh = "hh-demo"
    private val example = "kc3.AwdoaC1kZW1vAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8A"

    private fun bundle(hint: String? = null): SyncInviteBundle {
        val k = kid(code)
        val h = householdHash(code, hh)
        return SyncInviteBundle(hh, code, k, h, hint)
    }

    private fun mustCompact(bundle: SyncInviteBundle): String {
        val compact = inviteBundleCompact(bundle)
        assertNotNull(compact)
        return compact!!
    }

    @Test
    fun `encodes the documented hh-demo vector`() {
        val compact = mustCompact(bundle())
        assertEquals(example, compact)
        assertEquals(60, compact.length)
        assertEquals(186, inviteBundleJson(bundle()).length)
    }

    @Test
    fun `round-trips encode to parse with recomputed kid and hash`() {
        val parsed = parseInviteBundle(mustCompact(bundle()))
        assertEquals(bundle(), parsed)
        assertTrue(parsed.verify())
    }

    @Test
    fun `round-trips random codes`() {
        repeat(8) {
            val raw = ByteArray(32).also { SecureRandom().nextBytes(it) }
            val c = JavaBase64.getEncoder().encodeToString(raw)
            val b = SyncInviteBundle.make(hh, c, kid(c))
            assertEquals(b, parseInviteBundle(mustCompact(b)))
        }
    }

    @Test
    fun `strips outer ASCII whitespace only`() {
        val compact = mustCompact(bundle())
        assertEquals(bundle(), parseInviteBundle("  \t\n$compact\r\n "))
        // Interior whitespace is never stripped: strict alphabet rejects it.
        val suffix = compact.removePrefix("kc3.")
        assertThrows(E2EJoinException::class.java) {
            parseInviteBundle("kc3." + suffix.take(4) + " " + suffix.drop(4))
        }
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("kc3.\n$suffix") }
        // Non-ASCII whitespace is not stripped either.
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("\u00A0$compact\u00A0") }
    }

    @Test
    fun `rejects non-base64url suffix bytes`() {
        val compact = mustCompact(bundle())
        val suffix = compact.removePrefix("kc3.")
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("kc3.+" + suffix.drop(1)) }
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("kc3./" + suffix.drop(1)) }
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("$compact=") }
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("kc3.") }
    }

    @Test
    fun `rejects malformed UTF-8`() {
        val suffix = mustCompact(bundle()).removePrefix("kc3.")
        val payload = JavaBase64.getUrlDecoder().decode(suffix)
        payload[2] = 0xFF.toByte() // first householdId byte: not valid UTF-8
        val evil = "kc3." + JavaBase64.getUrlEncoder().withoutPadding().encodeToString(payload)
        assertThrows(E2EJoinException::class.java) { parseInviteBundle(evil) }
    }

    @Test
    fun `encoder returns null for non-compact-encodable bundles`() {
        val b = bundle()
        // Historical passphrase syncCode (not base64 at all) → legacy JSON only.
        assertNull(inviteBundleCompact(SyncInviteBundle("hh1", "correct horse battery staple", "xLvLH77JnWW_", "8bf8111bffef7ec689deef9b62b86072f5a78266d2b0728ddaf27978edea421f")))
        // Unpadded standard-base64 (not canonical) → null.
        assertNull(inviteBundleCompact(b.copy(syncCode = code.dropLast(1))))
        // URL-variant base64 (not canonical standard-base64) → null.
        var urlVariant = ""
        repeat(100) {
            if (urlVariant.isNotEmpty()) return@repeat
            val c = JavaBase64.getEncoder().encodeToString(ByteArray(32).also { SecureRandom().nextBytes(it) })
            if (c.any { it == '+' || it == '/' }) {
                urlVariant = c.replace('+', '-').replace('/', '_').trimEnd('=')
            }
        }
        assertTrue(urlVariant.isNotEmpty())
        assertNull(inviteBundleCompact(b.copy(syncCode = urlVariant)))
        // Over-255-byte householdId / hint → null (legacy JSON fallback).
        assertNull(inviteBundleCompact(b.copy(householdId = "x".repeat(256))))
        assertNull(inviteBundleCompact(b.copy(endpointHint = "y".repeat(256))))
    }

    @Test
    fun `legacy v2 JSON still parses`() {
        assertEquals(bundle(), parseInviteBundle(inviteBundleJson(bundle())))
        val legacy = SyncInviteBundle(
            householdId = "hh1",
            syncCode = "correct horse battery staple",
            kid = "xLvLH77JnWW_",
            hash = "8bf8111bffef7ec689deef9b62b86072f5a78266d2b0728ddaf27978edea421f",
        )
        // Historical passphrase fixture: not base64, so compact refuses it —
        // but legacy JSON keeps working byte-identically.
        assertEquals(legacy, parseInviteBundle(inviteBundleJson(legacy)))
    }

    @Test
    fun `tampered compact codes are rejected`() {
        val compact = mustCompact(bundle())
        val flipped = "kc3." + (if (compact[4] == 'B') 'C' else 'B') + compact.drop(5)
        assertThrows(E2EJoinException::class.java) { parseInviteBundle(flipped) }
        assertThrows(E2EJoinException::class.java) { parseInviteBundle(compact.dropLast(1)) }
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("kc3.!!!") }
        // A parsed-then-tampered bundle still fails verification.
        val parsed = parseInviteBundle(compact)
        val other = JavaBase64.getEncoder().encodeToString(ByteArray(32).also { SecureRandom().nextBytes(it) })
        assertFalse(parsed.copy(syncCode = other).verify())
    }

    @Test
    fun `hint round-trips and empty hint stays absent`() {
        val withHint = parseInviteBundle(mustCompact(bundle("https://api.example.com")))
        assertEquals("https://api.example.com", withHint.endpointHint)

        assertNull(parseInviteBundle(mustCompact(bundle())).endpointHint)
        assertNull(parseInviteBundle(mustCompact(bundle(""))).endpointHint)
    }

    @Test
    fun `one-byte payload fails closed with E2EJoinException`() {
        // "Aw" is base64url for a single 0x03 (version) byte: no hidLen byte.
        // Must raise E2EJoinException, not IndexOutOfBoundsException.
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("kc3.Aw") }
        assertThrows(E2EJoinException::class.java) { parseInviteBundle("  kc3.Aw  ") }
    }

    @Test
    fun `non-canonical base64url is rejected`() {
        // 8-char householdId -> 43-byte payload (43 % 3 == 1): the final
        // suffix char carries 4 pad bits, so a last-char mutation can decode
        // to identical bytes with a different (non-canonical) spelling.
        val hh8 = "hh-demo8"
        val b = SyncInviteBundle(hh8, code, kid(code), householdHash(code, hh8))
        val suffix = mustCompact(b).removePrefix("kc3.")
        val bytes = JavaBase64.getUrlDecoder().decode(suffix)
        val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        var evil: String? = null
        for (ch in alphabet) {
            if (ch == suffix.last()) continue
            val candidate = suffix.dropLast(1) + ch
            val decoded = runCatching { JavaBase64.getUrlDecoder().decode(candidate) }.getOrNull()
                ?: continue
            if (decoded.contentEquals(bytes)) {
                evil = "kc3.$candidate"
                break
            }
        }
        assertNotNull("need a non-canonical same-bytes spelling", evil)
        assertThrows(E2EJoinException::class.java) { parseInviteBundle(evil!!) }
    }

    @Test
    fun `encoder rejects whitespace-padded syncCodes`() {
        val b = bundle()
        assertNull(inviteBundleCompact(b.copy(syncCode = " $code ")))
        assertNull(inviteBundleCompact(b.copy(syncCode = "\n$code\n")))
    }
}
