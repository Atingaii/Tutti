package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class InternalIntentAuthTest {

    private val keyA = ByteArray(32) { (it + 1).toByte() }
    private val keyB = ByteArray(32) { (it + 65).toByte() }

    @Test
    fun `signed update notification extras verify with matching key and reject modified flags`() {
        val progressFields = mapOf(
            AppUpdateDownloadService.EXTRA_OPEN_APP_UPDATE to "B:true",
            AppUpdateDownloadService.EXTRA_AUTO_INSTALL_UPDATE to "B:false",
        )
        val installFields = mapOf(
            AppUpdateDownloadService.EXTRA_OPEN_APP_UPDATE to "B:true",
            AppUpdateDownloadService.EXTRA_AUTO_INSTALL_UPDATE to "B:true",
        )

        val progressToken = InternalIntentSigner.signFields(keyA, progressFields)
        val installToken = InternalIntentSigner.signFields(keyA, installFields)

        assertTrue(InternalIntentSigner.verifyFields(keyA, progressFields, progressToken))
        assertTrue(InternalIntentSigner.verifyFields(keyA, installFields, installToken))
        assertNotEquals(progressToken, installToken)

        // Token for a progress notification cannot verify an auto-install payload or another key.
        assertFalse(InternalIntentSigner.verifyFields(keyA, installFields, progressToken))
        assertFalse(InternalIntentSigner.verifyFields(keyB, installFields, installToken))
        assertFalse(InternalIntentSigner.verifyFields(keyA, installFields, null))
        assertFalse(InternalIntentSigner.verifyFields(keyA, installFields, ""))
        assertFalse(InternalIntentSigner.verifyFields(keyA, emptyMap(), progressToken))
    }

    @Test
    fun `canonicalization is independent of map insertion order and avoids delimiter ambiguity`() {
        val firstOrder = linkedMapOf(
            KettuNotificationManager.EXTRA_HOST_ID to "S:host-1",
            KettuNotificationManager.EXTRA_SESSION_ID to "S:sess-2",
        )
        val reversedOrder = linkedMapOf(
            KettuNotificationManager.EXTRA_SESSION_ID to "S:sess-2",
            KettuNotificationManager.EXTRA_HOST_ID to "S:host-1",
        )
        assertEquals(
            InternalIntentSigner.signFields(keyA, firstOrder),
            InternalIntentSigner.signFields(keyA, reversedOrder),
        )

        // Length-prefixed canonicalization keeps keys and values unambiguous even with separators.
        val a = mapOf("k1" to "S:a\n2:k2=S:b")
        val b = mapOf("k1" to "S:a", "k2" to "S:b")
        assertNotEquals(
            InternalIntentSigner.canonicalize(a),
            InternalIntentSigner.canonicalize(b),
        )
        assertNotEquals(
            InternalIntentSigner.signFields(keyA, a),
            InternalIntentSigner.signFields(keyA, b),
        )
    }
}
