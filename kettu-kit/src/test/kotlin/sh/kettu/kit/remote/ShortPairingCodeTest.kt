package sh.kettu.kit.remote

import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse

class ShortPairingCodeTest {
    @Test
    fun normalizesValidCodesAndRejectsAmbiguousChars() {
        assertEquals("K7M9-P4X2", ShortPairingCode.normalize("K7M9-P4X2"))
        assertEquals("K7M9-P4X2", ShortPairingCode.normalize("k7m9p4x2"))
        assertEquals("K7M9-P4X2", ShortPairingCode.normalize("  k7m9  p4x2 "))
        assertEquals("K7M9-P4X2", ShortPairingCode.normalize("K7M9\u2014P4X2"))

        assertNull(ShortPairingCode.normalize("07M9-P4X2"))
        assertNull(ShortPairingCode.normalize("O7M9-P4X2"))
        assertNull(ShortPairingCode.normalize("17M9-P4X2"))
        assertNull(ShortPairingCode.normalize("I7M9-P4X2"))
        assertNull(ShortPairingCode.normalize("L7M9-P4X2"))
        assertNull(ShortPairingCode.normalize("K7M9-P4X"))
        assertNull(ShortPairingCode.normalize("https://kettu.sh/pair#abc"))
    }

    @Test
    fun redeemsShortCodeAndMapsHttpErrors() = runBlocking {
        val expected = PairingCode.create(
            hostKey = ByteArray(32) { 0x11 },
            secret = ByteArray(32) { 0x22 },
            addresses = listOf(DirectAddress(host = "192.168.1.9", port = 4567)),
        )
        val link = expected.toLink()
        assertTrue(link.startsWith("https://tutti.sparkon.cn/pair#"))
        assertEquals(expected, PairingCode.parseLink(link.replace("tutti.sparkon.cn", "kettu.sh")))
        assertNull(PairingCode.parseLink(link.replace("tutti.sparkon.cn", "tutti.sparkon.cn.invalid")))

        val ok = ShortPairingCode.redeem(
            rawCode = "k7m9 p4x2",
            baseUrl = "https://account.test/",
            fetcher = AccountHttpFetcher { req ->
                assertEquals("https://account.test/api/v1/pairing-codes/redeem", req.url)
                assertEquals("POST", req.method)
                assertTrue(req.body!!.toString(Charsets.UTF_8).contains("K7M9-P4X2"))
                AccountHttpResponse(200, """{"link":"$link","expiresAt":999000}""".toByteArray())
            },
        )
        assertTrue(ok is ShortPairingCode.RedeemResult.Ok)
        assertEquals(expected, (ok as ShortPairingCode.RedeemResult.Ok).code)

        assertEquals(
            ShortPairingCode.RedeemResult.Failed(ShortPairingCode.RedeemFailure.INVALID),
            ShortPairingCode.redeem("BAD", "https://account.test", AccountHttpFetcher {
                throw AssertionError("Must not issue HTTP call for syntactically invalid code")
            }),
        )

        assertEquals(
            ShortPairingCode.RedeemResult.Failed(ShortPairingCode.RedeemFailure.NOT_FOUND),
            ShortPairingCode.redeem("K7M9-P4X2", "https://account.test", AccountHttpFetcher {
                AccountHttpResponse(404, ByteArray(0))
            }),
        )

        assertEquals(
            ShortPairingCode.RedeemResult.Failed(ShortPairingCode.RedeemFailure.RATE_LIMITED),
            ShortPairingCode.redeem("K7M9-P4X2", "https://account.test", AccountHttpFetcher {
                AccountHttpResponse(429, ByteArray(0))
            }),
        )

        assertEquals(
            ShortPairingCode.RedeemResult.Failed(ShortPairingCode.RedeemFailure.UNREACHABLE),
            ShortPairingCode.redeem("K7M9-P4X2", "https://account.test", AccountHttpFetcher {
                throw java.io.IOException("offline")
            }),
        )
    }
}
