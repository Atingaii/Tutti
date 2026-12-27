package sh.kettu.kit.model

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.long
import sh.kettu.kit.core.str

/** The longest text that is carried over, in UTF-16 units. */
const val REMOTE_DESKTOP_CLIPBOARD_CHARS = 1_000_000

/** Of one part. Escaped in JSON, a unit takes up to six bytes of a message's 64 KiB. */
private const val PART_CHARS = 10_000

/**
 * Maximum parts a valid clipboard transfer can take. Because [piecesOf] stops one UTF-16 unit
 * early when avoiding splitting a surrogate pair, each non-final part holds at least
 * `PART_CHARS - 1` units, so a max-length text uses at most 101 parts.
 */
const val REMOTE_DESKTOP_CLIPBOARD_MAX_PARTS =
    (REMOTE_DESKTOP_CLIPBOARD_CHARS + PART_CHARS - 2) / (PART_CHARS - 1)

/** Of one `text` input event, which takes 4 KiB: a unit is at most three bytes of UTF-8. */
private const val TYPED_CHARS = 1_300

/** A part of a text that goes from one clipboard to the other, over `rd/control`. */
data class RemoteDesktopClipboardPart(
    /** Which text it is a part of. The sender counts them up. */
    val id: Long,
    val part: Int,
    val parts: Int,
    val text: String,
    /** The user pasted here: the computer is to paste the text as well. */
    val paste: Boolean = false,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("type", "clipboard")
        put("id", id)
        put("part", part)
        put("parts", parts)
        put("text", text)
        if (paste) put("paste", true)
    }

    companion object {
        fun fromJson(obj: JsonObject): RemoteDesktopClipboardPart? {
            val id = obj.long("id")?.takeIf { it >= 0 } ?: return null
            val parts = obj.int("parts")?.takeIf { it in 1..REMOTE_DESKTOP_CLIPBOARD_MAX_PARTS } ?: return null
            val part = obj.int("part")?.takeIf { it in 0 until parts } ?: return null
            val text = obj.str("text")?.takeIf { it.length in 1..PART_CHARS } ?: return null
            return RemoteDesktopClipboardPart(id, part, parts, text, obj.bool("paste") == true)
        }

        fun of(id: Long, text: String, paste: Boolean): List<RemoteDesktopClipboardPart> {
            val pieces = piecesOf(text, PART_CHARS)
            return pieces.mapIndexed { part, piece ->
                RemoteDesktopClipboardPart(id, part, pieces.size, piece, paste)
            }
        }
    }
}

/** Cuts text to pieces of [size] units at most, never inside a surrogate pair. */
private fun piecesOf(text: String, size: Int): List<String> = buildList {
    var at = 0
    while (at < text.length) {
        var end = minOf(at + size, text.length)
        if (end < text.length && text[end - 1].isHighSurrogate()) end -= 1
        add(text.substring(at, end))
        at = end
    }
}

/** This phone's clipboard. */
interface RemoteDesktopPhoneClipboard {
    /** Changes with every new thing copied; null without a text. Looking at it does not read the text. */
    val stamp: Long?

    fun read(): Held?

    /** False when it does not take the text. */
    fun write(text: String): Boolean

    /** [sensitive] is a text the app that copied it does not want to be kept anywhere. */
    data class Held(val text: String, val sensitive: Boolean)
}

/**
 * Shares the clipboard's text with the computer this phone controls. The phone's is read only when
 * the user pastes, since the system tells them about it each time.
 */
class RemoteDesktopClipboardShare(
    private val phone: RemoteDesktopPhoneClipboard,
    private val send: (RemoteDesktopClipboardPart) -> Unit,
    private val input: (RemoteDesktopInputEvent) -> Unit,
    private val say: (Notice) -> Unit,
) {
    enum class Notice { TOO_LONG, NOT_TAKEN }

    private var nextId = 0L

    /** The [RemoteDesktopPhoneClipboard.stamp] of what the computer's clipboard has too. */
    private var both: Long? = null

    private var comingId = -1L
    private var comingParts = 0
    private var comingChars = 0
    private val coming = mutableListOf<String>()

    internal val bufferedPartCount: Int get() = coming.size
    internal val bufferedCharCount: Int get() = comingChars

    private fun clearComing() {
        coming.clear()
        comingId = -1L
        comingParts = 0
        comingChars = 0
    }

    /** A new connection, whose computer may hold something else by now. */
    fun reset() {
        both = null
        clearComing()
    }

    /** The user pasted. Gives false when the computer is to paste what it has itself. */
    fun paste(): Boolean {
        val stamp = phone.stamp
        if (stamp == null || stamp == both) return false
        val held = phone.read()?.takeIf { it.text.isNotEmpty() } ?: return false
        if (held.text.length > REMOTE_DESKTOP_CLIPBOARD_CHARS) {
            say(Notice.TOO_LONG)
        } else if (held.sensitive) {
            for (piece in piecesOf(held.text, TYPED_CHARS)) input(RemoteDesktopInputEvent.Text(piece))
        } else {
            both = stamp
            for (part in RemoteDesktopClipboardPart.of(nextId++, held.text, paste = true)) send(part)
        }
        return true
    }

    /** A part came of what was copied there. They come in order, and a new text ends one that is not complete. */
    fun receive(part: RemoteDesktopClipboardPart) {
        if (part.part == 0) {
            clearComing()
            if (part.parts !in 1..REMOTE_DESKTOP_CLIPBOARD_MAX_PARTS) return
            if (part.text.isEmpty() || part.text.length > PART_CHARS) return
            comingId = part.id
            comingParts = part.parts
        }
        if (part.id != comingId) return
        if (part.parts != comingParts ||
            part.part != coming.size ||
            part.text.isEmpty() ||
            part.text.length > PART_CHARS ||
            part.text.length > REMOTE_DESKTOP_CLIPBOARD_CHARS - comingChars
        ) {
            clearComing()
            return
        }
        coming += part.text
        comingChars += part.text.length
        if (coming.size < comingParts) return
        val text = coming.joinToString("")
        clearComing()
        if (phone.write(text)) both = phone.stamp else say(Notice.NOT_TAKEN)
    }
}
