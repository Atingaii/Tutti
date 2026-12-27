package sh.kettu.kit.client

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.encodeToJsonElement
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.UserContent
import java.security.MessageDigest
import java.util.UUID

/**
 * A message sent to a session or a Bot. Its [requestId] is kept with what was sent until an answer
 * comes, so the same message sent again carries it and the host runs it once, and the host can be
 * asked whether the first one arrived.
 */
@Serializable
data class PendingSend(
    val requestId: String = UUID.randomUUID().toString(),
    /** What it was to, as its host knows it: the id of a session or a Bot. */
    val scope: String,
    /** Fingerprints of the message, and of what else the user chose for how it runs. */
    val message: String,
    val options: String = "",
    /** It went out and no answer came, so it is neither done nor failed. */
    val unsure: Boolean = false,
) {
    /**
     * What to keep of the send after it failed with [error], for the message sent again; null once
     * the host refused it, since it did not run. One that may have arrived before is kept whatever
     * the next try ends with: the host can refuse that one and still have run the first.
     */
    fun failed(error: Throwable): PendingSend? = when {
        mayHaveArrived(error) -> copy(unsure = true)
        unsure -> this
        else -> null
    }

    /** The user chose something else for the message, so sending it again is a new send. */
    fun withOtherOptions(): PendingSend = copy(options = CHANGED)

    /**
     * Asks the host until it says the message arrived. False once [isCurrent] says nobody waits for
     * it any more, the host is too old to tell, or it took too long. A host that has not got the
     * message is asked again, since it can still be on its way.
     */
    suspend fun confirm(
        client: HostClient,
        isCurrent: () -> Boolean,
        wait: suspend (Long) -> Unit = { delay(it) },
    ): Boolean {
        for (millis in WAITS_MS) {
            if (millis > 0L) wait(millis)
            if (!isCurrent()) return false
            try {
                if (client.checkSend(scope, requestId)) return isCurrent()
            } catch (e: CancellationException) {
                throw e
            } catch (e: HostRpcException) {
                if (e.code == "unknown_method") return false
            } catch (_: Exception) {
                // Not reached now; asked again.
            }
        }
        return false
    }

    companion object {
        private const val CHANGED = "changed"
        private val UNANSWERED = setOf("timeout", "host_restarted", "host_offline", "unavailable")

        /** How long to wait before each time the host is asked, for half an hour in all. */
        val WAITS_MS: List<Long> = listOf(0L, 2_000L, 5_000L, 10_000L, 30_000L) + List(30) { 60_000L }

        /** The send of a message: the one without an answer when nothing of it changed, else a new one. */
        fun next(before: PendingSend?, scope: String, message: String, options: String = ""): PendingSend =
            before?.takeIf { it.scope == scope && it.message == message && it.options == options }
                ?: PendingSend(scope = scope, message = message, options = options)

        /**
         * Whether the message went out and nothing is known of what became of it. `offline` is
         * thrown before anything is sent. An answer that can't be read is one the host gave, and a
         * cancelled wait says nothing about the message.
         */
        fun mayHaveArrived(error: Throwable): Boolean = when (error) {
            is HostRpcException -> error.code in UNANSWERED
            is SerializationException, is CancellationException -> true
            else -> false
        }

        /** A short text that is the same for the same values. */
        fun fingerprint(values: List<String>): String = digest(JsonArray(values.map { JsonPrimitive(it) }))

        /**
         * The fingerprint of what the user wrote and put in a box: the text but for the white space
         * around it, the host's records of the attachments, and what else is mentioned.
         */
        fun message(content: List<UserContent>): String = digest(
            JsonArray(
                content.map { part ->
                    val ref = (part as? UserContent.Ref)?.ref
                    when {
                        part is UserContent.Text -> JsonPrimitive(part.text.trim())
                        ref is ContentRef.AttachmentRef -> JsonArray(listOf(JsonPrimitive(ref.attachment.id)))
                        else -> ModelJson.encodeToJsonElement(part)
                    }
                },
            ),
        )

        private fun digest(value: JsonElement): String =
            MessageDigest.getInstance("SHA-256").digest(value.toString().toByteArray(Charsets.UTF_8))
                .take(16).joinToString("") { "%02x".format(it) }
    }
}

/**
 * Sends to one host from places that keep no draft, each message once: one whose answer never came
 * keeps its `requestId` while the app runs, which the same message sent again from there carries.
 */
class SendOnce(
    private val client: HostClient,
    private val scope: CoroutineScope,
    private val wait: suspend (Long) -> Unit = { delay(it) },
) {
    private data class Key(val place: String, val to: String, val message: String)

    private val kept = HashMap<Key, PendingSend>()

    /**
     * Runs [send] with the message's `requestId`. [place] is the control it is sent from, [to] the
     * id of what it is to, and [sent] holds everything that decides what runs. [arrived] is called
     * when the send failed for want of an answer and the host said later that it had come. With
     * [untilAnswered] the id stays until an answer comes, for a send whose answer the caller needs,
     * such as the session it made: the host gives it to the same send again.
     */
    suspend fun <T> send(
        place: String,
        to: String,
        sent: List<String>,
        untilAnswered: Boolean = false,
        arrived: suspend () -> Unit = {},
        send: suspend (requestId: String) -> T,
    ): T {
        val message = PendingSend.fingerprint(sent)
        val key = Key(place, to, message)
        val made = PendingSend.next(held(key), to, message)
        // Held while it is on its way too: the caller can be gone before the answer comes.
        hold(key, made)
        return try {
            send(made.requestId).also { hold(key, null) }
        } catch (e: Throwable) {
            val pending = made.failed(e)
            hold(key, pending)
            if (pending != null && !made.unsure && !untilAnswered) ask(pending, key, arrived)
            throw e
        }
    }

    /** Whether the same send from [place] got no answer before, so it may have arrived. */
    fun isUnsure(place: String, to: String, sent: List<String>): Boolean =
        held(Key(place, to, PendingSend.fingerprint(sent)))?.unsure == true

    private fun ask(pending: PendingSend, key: Key, arrived: suspend () -> Unit) {
        scope.launch {
            val came = pending.confirm(client, isCurrent = { held(key)?.requestId == pending.requestId }, wait = wait)
            if (!came) return@launch
            hold(key, null)
            arrived()
        }
    }

    private fun held(key: Key): PendingSend? = synchronized(kept) { kept[key] }

    private fun hold(key: Key, pending: PendingSend?) {
        synchronized(kept) { if (pending == null) kept.remove(key) else kept[key] = pending }
    }
}
