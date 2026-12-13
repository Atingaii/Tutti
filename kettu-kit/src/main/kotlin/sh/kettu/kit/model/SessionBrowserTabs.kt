package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import java.net.URI
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * A browser tab currently open inside a desktop session, returned by `browser.tabs`
 * and pushed live via `browser.tabs` host events.
 */
@Serializable(with = SessionBrowserTabSerializer::class)
data class SessionBrowserTab(
    val id: String,
    val url: String = "",
    val title: String = "",
    val active: Boolean = false,
    /** Who opened the tab: the session's agent or the user (wire key `by`, fallback `opener`). */
    val by: Opener = Opener.AGENT,
    /** For a user-opened tab, whether the session's agent is allowed to use it. */
    val allowed: Boolean = true,
    /** True when the desktop released the tab's renderer to save memory. */
    val released: Boolean = false,
    /** Live surface operator when reported by a newer host. */
    val control: Control? = null,
    /** Active sign-in or user-step prompt on this tab, if any. */
    val asks: AskPrompt? = null,
    /** Logical viewport dimensions reported for a fixed-size browser page. */
    val viewport: Viewport? = null,
    val canGoBack: Boolean? = null,
    val canGoForward: Boolean? = null,
    val loading: Boolean? = null,
) {
    /** Backward-compatible alias for [by]. */
    val opener: Opener?
        get() = by

    @Serializable(with = SessionBrowserTabOpenerSerializer::class)
    enum class Opener(val rawValue: String) {
        USER("user"),
        AGENT("agent"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Opener =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    /** Who controls the browser tab right now: the agent, a step asked of the user, the user, or idle. */
    @Serializable(with = SessionBrowserTabControlSerializer::class)
    enum class Control(val rawValue: String) {
        IDLE("idle"),
        AGENT("agent"),
        ASKS("asks"),
        YOU("you"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Control =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    /** A step the agent asked the user to complete on this tab (for example signing in). */
    @Serializable
    data class AskPrompt(
        val entryId: String? = null,
        val title: String,
        val reason: String? = null,
    )

    /** Logical viewport dimensions reported for a fixed-size browser page. */
    @Serializable
    data class Viewport(
        val name: String? = null,
        val width: Int,
        val height: Int,
        val mobile: Boolean? = null,
    )

    /** Human-readable tab title, falling back to a concise address or `"New tab"`. */
    val displayName: String
        get() {
            val trimmedTitle = title.trim()
            if (trimmedTitle.isNotEmpty()) return trimmedTitle
            val addr = shortAddress
            if (addr.isNotEmpty()) return addr
            return "New tab"
        }

    /** Normalized http(s) URL when the tab points to a real web page, or null for internal/blank tabs. */
    val webUrl: String?
        get() {
            val trimmed = url.trim()
            if (trimmed.isEmpty()) return null
            val lower = trimmed.lowercase()
            if (!lower.startsWith("http://") && !lower.startsWith("https://")) return null
            return runCatching {
                val uri = URI(trimmed)
                if (uri.host.isNullOrBlank()) null else trimmed
            }.getOrNull()
        }

    /** Compact host + path address (without scheme or trailing slash) for subtitles and fallback names. */
    val shortAddress: String
        get() = formatAddress(url)

    /** Secondary subtitle shown beneath [displayName], omitted when identical to the title. */
    val subtitle: String?
        get() {
            val addr = shortAddress
            if (addr.isEmpty()) return null
            if (addr.equals(title.trim(), ignoreCase = true)) return null
            return addr
        }

    /** Short alphanumeric identifier segment used in `@page:<shortId>` tokens. */
    val shortId: String
        get() = shortId(id)

    /** Display token inserted into the composer when referencing this tab (`@page:<shortId>`). */
    val mentionToken: String
        get() = "@page:$shortId"

    /** Structured reference attached to `UserContent.Ref` when sending the message. */
    val ref: ContentRef.Page
        get() = ContentRef.Page(tabId = id, name = displayName)

    /** Returns true when a composer `@` mention query matches this tab. */
    fun matches(query: String): Boolean {
        val trimmed = query.trim().lowercase()
        if (trimmed.isEmpty()) return true
        val normalized = if (trimmed.startsWith("page:")) trimmed.removePrefix("page:").trim() else trimmed
        if (normalized.isEmpty()) return true
        if ("page".contains(trimmed) || "browser".contains(trimmed) || "tab".contains(trimmed)) {
            return true
        }
        return title.lowercase().contains(normalized) ||
            url.lowercase().contains(normalized) ||
            shortAddress.lowercase().contains(normalized) ||
            id.lowercase().contains(normalized) ||
            shortId.lowercase().contains(normalized) ||
            mentionToken.lowercase().contains(trimmed)
    }

    companion object {
        /** Extracts the compact surface token identifier (substring after last `:`, ASCII alnum, max 8 chars). */
        fun shortId(id: String): String {
            val raw = id.trim()
            if (raw.isEmpty()) return "tab"
            val tail = if (':' in raw) raw.substringAfterLast(':') else raw.removePrefix("tab-").removePrefix("page-")
            val alnum = tail.filter { it.code < 128 && (it.isLetter() || it.isDigit()) }.take(8)
            return alnum.ifEmpty { raw.take(8) }
        }

        /** Parses a `browser.tabs` event payload into `(sessionId, tabs)` or null for any other event. */
        fun fromEvent(json: JsonElement?): Pair<String, List<SessionBrowserTab>>? {
            val obj = json as? JsonObject ?: return null
            if ((obj["type"] as? JsonPrimitive)?.contentOrNull != "browser.tabs") return null
            val sessionId = (obj["sessionId"] as? JsonPrimitive)?.contentOrNull ?: return null
            val arr = obj["tabs"] as? JsonArray ?: JsonArray(emptyList())
            val tabs = arr.mapNotNull { item: JsonElement ->
                runCatching { ModelJson.decodeFromJsonElement<SessionBrowserTab>(item) }.getOrNull()
            }
            return sessionId to tabs
        }

        /** Formats a URL into a concise `host[:port]/path` string suitable for row subtitles. */
        fun formatAddress(rawUrl: String): String {
            val trimmed = rawUrl.trim()
            if (trimmed.isEmpty() || trimmed.equals("about:blank", ignoreCase = true)) return ""
            return runCatching {
                val uri = URI(trimmed)
                val host = uri.host?.removePrefix("www.") ?: return trimmed
                val portPart = if (uri.port > 0 && uri.port != 80 && uri.port != 443) ":${uri.port}" else ""
                val rawPath = uri.rawPath.orEmpty().trimEnd('/')
                val pathPart = if (rawPath.isNotEmpty() && rawPath != "/") rawPath else ""
                "$host$portPart$pathPart"
            }.getOrElse { trimmed }
        }
    }
}

private object SessionBrowserTabSerializer : KSerializer<SessionBrowserTab> {
    override val descriptor = buildClassSerialDescriptor("SessionBrowserTab")

    override fun serialize(encoder: Encoder, value: SessionBrowserTab) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SessionBrowserTab only supports JSON serialization")
        val obj = buildJsonObject {
            put("id", value.id)
            put("url", value.url)
            put("title", value.title)
            put("active", value.active)
            put("by", value.by.rawValue)
            put("allowed", value.allowed)
            put("released", value.released)
            value.control?.let { put("control", it.rawValue) }
            value.asks?.let { put("asks", ModelJson.encodeToJsonElement(it)) }
            value.viewport?.let { put("viewport", ModelJson.encodeToJsonElement(it)) }
            value.canGoBack?.let { put("canGoBack", it) }
            value.canGoForward?.let { put("canGoForward", it) }
            value.loading?.let { put("loading", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SessionBrowserTab {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SessionBrowserTab only supports JSON deserialization")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SessionBrowserTab expects JSON object")
        val id = obj.str("id")?.takeIf { it.isNotEmpty() }
            ?: throw SerializationException("Browser tab id must not be empty")
        val byRaw = obj.str("by") ?: obj.str("opener")
        val controlRaw = obj.str("control")
        val asksEl = obj["asks"]?.takeIf { it !is JsonNull }
        val viewportEl = obj["viewport"]?.takeIf { it !is JsonNull }
        return SessionBrowserTab(
            id = id,
            url = obj.str("url").orEmpty(),
            title = obj.str("title").orEmpty(),
            active = obj.bool("active") ?: false,
            by = if (byRaw != null) SessionBrowserTab.Opener.fromRaw(byRaw) else SessionBrowserTab.Opener.AGENT,
            allowed = obj.bool("allowed") ?: true,
            released = obj.bool("released") ?: false,
            control = controlRaw?.let { SessionBrowserTab.Control.fromRaw(it) },
            asks = asksEl?.let { runCatching { ModelJson.decodeFromJsonElement<SessionBrowserTab.AskPrompt>(it) }.getOrNull() },
            viewport = viewportEl?.let { runCatching { ModelJson.decodeFromJsonElement<SessionBrowserTab.Viewport>(it) }.getOrNull() },
            canGoBack = obj.bool("canGoBack"),
            canGoForward = obj.bool("canGoForward"),
            loading = obj.bool("loading"),
        )
    }
}

private object SessionBrowserTabOpenerSerializer : KSerializer<SessionBrowserTab.Opener> {
    override val descriptor = PrimitiveSerialDescriptor("SessionBrowserTabOpener", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SessionBrowserTab.Opener) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SessionBrowserTab.Opener =
        SessionBrowserTab.Opener.fromRaw(decoder.decodeString())
}

private object SessionBrowserTabControlSerializer : KSerializer<SessionBrowserTab.Control> {
    override val descriptor = PrimitiveSerialDescriptor("SessionBrowserTabControl", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SessionBrowserTab.Control) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SessionBrowserTab.Control =
        SessionBrowserTab.Control.fromRaw(decoder.decodeString())
}

/** Named page-size presets matching `PAGE_SIZES` in desktop `src/shared/browser.ts`. */
enum class BrowserPageSizePreset(
    val rawValue: String,
    val width: Int,
    val height: Int,
) {
    DESKTOP("desktop", 1280, 800),
    TABLET("tablet", 768, 1024),
    PHONE("phone", 390, 844);

    val dimensionsText: String get() = "$width × $height"

    companion object {
        fun fromViewport(viewport: SessionBrowserTab.Viewport?): BrowserPageSizePreset {
            if (viewport == null) return DESKTOP
            val name = viewport.name?.lowercase()
            return entries.firstOrNull { it.rawValue == name }
                ?: when {
                    viewport.width <= 450 -> PHONE
                    viewport.width <= 900 -> TABLET
                    else -> DESKTOP
                }
        }
    }
}

/** Computes uniform down-scaling of a fixed browser viewport inside a stage container. */
data class BrowserViewportFit(
    val width: Double,
    val height: Double,
    val scale: Double,
) {
    val percent: Int get() = max(1, (scale * 100.0).roundToInt())

    companion object {
        fun fit(
            viewportWidth: Double,
            viewportHeight: Double,
            containerWidth: Double,
            containerHeight: Double,
        ): BrowserViewportFit {
            if (viewportWidth <= 0.0 || viewportHeight <= 0.0 || containerWidth <= 0.0 || containerHeight <= 0.0) {
                return BrowserViewportFit(
                    width = max(1.0, containerWidth),
                    height = max(1.0, containerHeight),
                    scale = 1.0,
                )
            }
            val scale = min(1.0, min(containerWidth / viewportWidth, containerHeight / viewportHeight))
            return BrowserViewportFit(
                width = max(1.0, (viewportWidth * scale).roundToInt().toDouble()),
                height = max(1.0, (viewportHeight * scale).roundToInt().toDouble()),
                scale = scale,
            )
        }
    }
}

@Serializable
private data class BrowserTabsResponse(
    val tabs: List<SessionBrowserTab> = emptyList(),
)

/** Lists open desktop browser tabs attached to [sessionId]. */
suspend fun HostClient.browserTabs(sessionId: String): List<SessionBrowserTab> {
    val result = call<BrowserTabsResponse>(
        "browser.tabs",
        buildJsonObject { put("sessionId", sessionId) },
    )
    return result.tabs
}

/** Answers a surface ask-user step (such as signing in to a browser tab): `"done"` or `"skipped"`. */
suspend fun HostClient.answerSurfaceAsk(sessionId: String, entryId: String, done: Boolean) {
    send(
        "control.answerAsk",
        buildJsonObject {
            put("sessionId", sessionId)
            put("entryId", entryId)
            put("outcome", if (done) "done" else "skipped")
        },
    )
}

/** Takes over the desktop app the session's agent is using; calls pause until `handBackComputer`. */
suspend fun HostClient.takeOverComputer(sessionId: String) {
    send("computer.takeOver", buildJsonObject { put("sessionId", sessionId) })
}

/** Updates the host's Computer use switch when the host permits remote owner edits (D2). */
suspend fun HostClient.setComputerUseEnabled(enabled: Boolean): HostSettings =
    call(
        "settings.update",
        buildJsonObject {
            put(
                "patch",
                buildJsonObject {
                    put("computerUse", buildJsonObject { put("enabled", enabled) })
                },
            )
        },
    )

/** Optional live browser control RPCs forwarded when supported by a newer host. */
suspend fun HostClient.browserTakeOver(sessionId: String, tabId: String) {
    send(
        "browser.takeOver",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
        },
    )
}

suspend fun HostClient.browserHandBack(sessionId: String, durationMs: Int = 0) {
    send(
        "browser.handedBack",
        buildJsonObject {
            put("sessionId", sessionId)
            put("durationMs", max(0, durationMs))
        },
    )
}

suspend fun HostClient.browserSelectTab(sessionId: String, tabId: String) {
    send(
        "browser.selectTab",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
        },
    )
}

suspend fun HostClient.browserNewTab(sessionId: String, url: String? = null) {
    send(
        "browser.newTab",
        buildJsonObject {
            put("sessionId", sessionId)
            if (!url.isNullOrEmpty()) put("url", url)
        },
    )
}

suspend fun HostClient.browserCloseTab(sessionId: String, tabId: String) {
    send(
        "browser.closeTab",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
        },
    )
}

suspend fun HostClient.browserNavigate(sessionId: String, tabId: String, url: String) {
    send(
        "browser.navigate",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
            put("url", url)
        },
    )
}

suspend fun HostClient.browserReload(sessionId: String, tabId: String) {
    send(
        "browser.reload",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
        },
    )
}

suspend fun HostClient.browserBack(sessionId: String, tabId: String) {
    send(
        "browser.back",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
        },
    )
}

suspend fun HostClient.browserForward(sessionId: String, tabId: String) {
    send(
        "browser.forward",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
        },
    )
}

suspend fun HostClient.browserSetPageSize(
    sessionId: String,
    tabId: String,
    preset: BrowserPageSizePreset,
) {
    send(
        "browser.resize",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
            put("size", preset.rawValue)
        },
    )
}

suspend fun HostClient.browserRevokeAccess(sessionId: String, tabId: String) {
    send(
        "browser.revokeAccess",
        buildJsonObject {
            put("sessionId", sessionId)
            put("tabId", tabId)
        },
    )
}

/**
 * Pure per-host state tracker for session browser tabs with:
 * - revision guards so an older RPC response never clobbers a newer `browser.tabs` event,
 * - graceful `unknown_method` fallback on older hosts so repeated calls are skipped until reconnect,
 * - clean reset on disconnect/reconnect or session removal.
 */
class SessionBrowserTabsTracker {
    private val tabsBySession = LinkedHashMap<String, List<SessionBrowserTab>>()
    private val loadedSessions = HashSet<String>()
    private val revisions = HashMap<String, Long>()
    private var supported: Boolean = true
    private var connectionGeneration: Long = 0L

    /** Snapshot map of sessionId -> open tabs (sessions with zero tabs are omitted). */
    fun snapshot(): Map<String, List<SessionBrowserTab>> = LinkedHashMap(tabsBySession)

    /** Open tabs for [sessionId], or empty when none are open or unsupported. */
    fun tabs(sessionId: String): List<SessionBrowserTab> = tabsBySession[sessionId].orEmpty()

    /** Whether the current host supports `browser.tabs`. */
    val isSupported: Boolean get() = supported

    /** True when [sessionId] already has live data from an RPC or push event in this connection. */
    fun isLoaded(sessionId: String): Boolean = sessionId in loadedSessions

    /**
     * Begins a fetch token for [sessionId]. Returns `(generation, revision)` or null if this host
     * already responded with `unknown_method`.
     */
    fun beginFetch(sessionId: String): Pair<Long, Long>? {
        if (!supported) return null
        val rev = revisions[sessionId] ?: 0L
        return connectionGeneration to rev
    }

    /** Applies a fetched list if neither the connection nor the session's revision advanced since [beginFetch]. */
    fun applyFetchSuccess(
        sessionId: String,
        token: Pair<Long, Long>,
        tabs: List<SessionBrowserTab>,
    ): Boolean {
        val (gen, rev) = token
        if (gen != connectionGeneration) return false
        if ((revisions[sessionId] ?: 0L) != rev) return false
        loadedSessions.add(sessionId)
        setTabs(sessionId, tabs)
        return true
    }

    /** Handles a failed `browser.tabs` RPC, disabling further probes when the host returns `unknown_method`. */
    fun applyFetchFailure(token: Pair<Long, Long>, error: Throwable) {
        if (token.first != connectionGeneration) return
        if (error is HostRpcException && error.code == "unknown_method") {
            supported = false
            tabsBySession.clear()
            loadedSessions.clear()
        }
    }

    /** Applies a live `browser.tabs` push event, bumping the session's revision so stale RPCs are ignored. */
    fun applyEvent(sessionId: String, tabs: List<SessionBrowserTab>) {
        revisions[sessionId] = (revisions[sessionId] ?: 0L) + 1L
        loadedSessions.add(sessionId)
        setTabs(sessionId, tabs)
    }

    /** Removes cached state for a deleted session. */
    fun removeSession(sessionId: String) {
        tabsBySession.remove(sessionId)
        loadedSessions.remove(sessionId)
        revisions.remove(sessionId)
    }

    /** Clears transient tab lists on disconnect/reconnect so tabs are re-fetched cleanly. */
    fun resetForConnectionChange() {
        connectionGeneration += 1L
        supported = true
        tabsBySession.clear()
        loadedSessions.clear()
        revisions.clear()
    }

    private fun setTabs(sessionId: String, tabs: List<SessionBrowserTab>) {
        if (tabs.isEmpty()) {
            tabsBySession.remove(sessionId)
        } else {
            tabsBySession[sessionId] = tabs
        }
    }
}
