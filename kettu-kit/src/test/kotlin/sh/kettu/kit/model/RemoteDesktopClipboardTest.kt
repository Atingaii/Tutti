package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson

class RemoteDesktopClipboardTest {
    private class Phone : RemoteDesktopPhoneClipboard {
        override var stamp: Long? = null
        var held: RemoteDesktopPhoneClipboard.Held? = null
        var reads = 0
        var takes = true

        fun copy(text: String, sensitive: Boolean = false) {
            stamp = (stamp ?: 0) + 1
            held = RemoteDesktopPhoneClipboard.Held(text, sensitive)
        }

        override fun read() = held.also { reads += 1 }

        override fun write(text: String): Boolean {
            if (takes) copy(text)
            return takes
        }
    }

    private val phone = Phone()
    private val sent = mutableListOf<RemoteDesktopClipboardPart>()
    private val typed = mutableListOf<RemoteDesktopInputEvent>()
    private val said = mutableListOf<RemoteDesktopClipboardShare.Notice>()
    private val share = RemoteDesktopClipboardShare(phone, { sent += it }, { typed += it }, { said += it })

    @Test
    fun `what was copied here is pasted once, then the computer pastes what it has`() {
        phone.copy("from the phone")
        assertTrue(share.paste())
        assertEquals(listOf(RemoteDesktopClipboardPart(0, 0, 1, "from the phone", paste = true)), sent)
        assertFalse(share.paste())
        assertEquals(1, phone.reads)

        phone.copy("something else")
        assertTrue(share.paste())
        assertEquals("something else", sent.last().text)
    }

    @Test
    fun `what was copied there is here, and does not go back`() {
        share.receive(RemoteDesktopClipboardPart(7, 0, 2, "from "))
        assertNull(phone.held)
        share.receive(RemoteDesktopClipboardPart(7, 1, 2, "there"))
        assertEquals("from there", phone.held?.text)
        assertFalse(share.paste())
        assertEquals(0, phone.reads)
    }

    @Test
    fun `a new connection may hold something else`() {
        phone.copy("text")
        share.paste()
        share.reset()
        assertTrue(share.paste())
        assertEquals(2, sent.size)
    }

    @Test
    fun `without a text the computer pastes what it has`() {
        assertFalse(share.paste())
        assertEquals(0, phone.reads)
    }

    @Test
    fun `a sensitive text is typed and never sent`() {
        phone.copy("p".repeat(1_300) + "w", sensitive = true)
        assertTrue(share.paste())
        assertTrue(share.paste())
        assertTrue(sent.isEmpty())
        assertEquals(listOf(1_300, 1, 1_300, 1), typed.map { (it as RemoteDesktopInputEvent.Text).text.length })
    }

    @Test
    fun `long texts go in whole parts and end at the limit`() {
        val text = "x".repeat(9_999) + "\uD83D\uDE00".repeat(6_000)
        phone.copy(text)
        share.paste()
        assertEquals(text, sent.joinToString("") { it.text })
        assertTrue(sent.none { it.text.length > 10_000 || it.text.last().isHighSurrogate() })
        assertTrue(sent.all { it.parts == sent.size && it.paste })

        phone.copy("x".repeat(REMOTE_DESKTOP_CLIPBOARD_CHARS + 1))
        assertTrue(share.paste())
        assertEquals(listOf(RemoteDesktopClipboardShare.Notice.TOO_LONG), said)
    }

    @Test
    fun `a text the phone does not take is told`() {
        phone.takes = false
        share.receive(RemoteDesktopClipboardPart(1, 0, 1, "text"))
        assertEquals(listOf(RemoteDesktopClipboardShare.Notice.NOT_TAKEN), said)
    }

    @Test
    fun `parts are checked`() {
        fun parse(json: String) = RemoteDesktopClipboardPart.fromJson(KettuJson.parseToJsonElement(json) as kotlinx.serialization.json.JsonObject)
        assertEquals(RemoteDesktopClipboardPart(3, 1, 2, "a"), parse("""{"type":"clipboard","id":3,"part":1,"parts":2,"text":"a"}"""))
        assertNull(parse("""{"type":"clipboard","id":3,"part":2,"parts":2,"text":"a"}"""))
        assertNull(parse("""{"type":"clipboard","id":-1,"part":0,"parts":1,"text":"a"}"""))
        assertNull(parse("""{"type":"clipboard","id":1,"part":0,"parts":1,"text":""}"""))
        assertNull(parse("""{"type":"clipboard","id":1,"part":0,"parts":102,"text":"a"}"""))
        assertNull(parse("""{"type":"clipboard","id":1,"part":0,"parts":1000000,"text":"a"}"""))
    }

    @Test
    fun `oversized part count or cumulative length drops transfer and clears buffer for next transfer`() {
        // Part count above the cap is rejected immediately and does not block the next transfer.
        share.receive(RemoteDesktopClipboardPart(10, 0, 102, "a".repeat(10_000)))
        assertNull(phone.held)
        assertEquals(0, share.bufferedPartCount)
        assertEquals(0, share.bufferedCharCount)
        share.receive(RemoteDesktopClipboardPart(11, 0, 1, "after over-parts"))
        assertEquals("after over-parts", phone.held?.text)

        // Cumulative length crossing the cap mid-transfer drops the transfer before the last part.
        phone.held = null
        val chunk = "x".repeat(10_000)
        for (i in 0 until 100) {
            share.receive(RemoteDesktopClipboardPart(12, i, 101, chunk))
        }
        assertEquals(100, share.bufferedPartCount)
        assertEquals(REMOTE_DESKTOP_CLIPBOARD_CHARS, share.bufferedCharCount)
        // Part 100 would push total past 1,000,000 chars and must drop and clear the buffer.
        share.receive(RemoteDesktopClipboardPart(12, 100, 101, "z"))
        assertNull(phone.held)
        assertEquals(0, share.bufferedPartCount)
        assertEquals(0, share.bufferedCharCount)

        // Next normal transfer works as usual after a dropped transfer.
        share.receive(RemoteDesktopClipboardPart(13, 0, 2, "clean "))
        share.receive(RemoteDesktopClipboardPart(13, 1, 2, "recovery"))
        assertEquals("clean recovery", phone.held?.text)
    }

    @Test
    fun `mismatched parts count mid-transfer drops the transfer cleanly`() {
        share.receive(RemoteDesktopClipboardPart(20, 0, 3, "first "))
        // Changed total parts mid-stream drops the buffered transfer.
        share.receive(RemoteDesktopClipboardPart(20, 1, 5, "second "))
        share.receive(RemoteDesktopClipboardPart(20, 2, 3, "third"))
        assertNull(phone.held)

        share.receive(RemoteDesktopClipboardPart(21, 0, 1, "valid"))
        assertEquals("valid", phone.held?.text)
    }

    @Test
    fun `max length text split around surrogate pairs round-trips within part cap`() {
        val text = "a" + "\uD83D\uDE00".repeat(499_999) + "a"
        assertEquals(REMOTE_DESKTOP_CLIPBOARD_CHARS, text.length)
        val parts = RemoteDesktopClipboardPart.of(id = 30, text = text, paste = false)
        assertEquals(101, parts.size)
        for (part in parts) {
            val decoded = RemoteDesktopClipboardPart.fromJson(part.toJson())
            assertEquals(part, decoded)
            share.receive(decoded!!)
        }
        assertEquals(text, phone.held?.text)
    }
}
