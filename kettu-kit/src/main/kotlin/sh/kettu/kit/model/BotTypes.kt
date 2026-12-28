package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import java.security.MessageDigest
import java.util.Base64
import sh.kettu.kit.core.jsonObjNullable
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import java.util.Locale

// ============================================================================
// Kettu Bots protocol models (aligned with Bots v2 host contract & legacy compat)
// ============================================================================

/**
 * 12 flat origami animal presets for Bot avatars (never reusing agent vendor logos),
 * with automatic decoding and static aliases for the 7 legacy preset IDs.
 */
@Serializable(with = BotAvatarPresetSerializer::class)
sealed class BotAvatarPreset {
    data object Whale : BotAvatarPreset()
    data object Fox : BotAvatarPreset()
    data object Elephant : BotAvatarPreset()
    data object Penguin : BotAvatarPreset()
    data object Rabbit : BotAvatarPreset()
    data object Bear : BotAvatarPreset()
    data object Owl : BotAvatarPreset()
    data object Lion : BotAvatarPreset()
    data object Turtle : BotAvatarPreset()
    data object Snail : BotAvatarPreset()
    data object Bat : BotAvatarPreset()
    data object Lamb : BotAvatarPreset()
    data class Other(val value: String) : BotAvatarPreset()

    val rawValue: String
        get() = when (this) {
            Whale -> "whale"
            Fox -> "fox"
            Elephant -> "elephant"
            Penguin -> "penguin"
            Rabbit -> "rabbit"
            Bear -> "bear"
            Owl -> "owl"
            Lion -> "lion"
            Turtle -> "turtle"
            Snail -> "snail"
            Bat -> "bat"
            Lamb -> "lamb"
            is Other -> value
        }

    /** Normalized known origami animal (unknown IDs fall back to [Fox]). */
    val resolvedAnimal: BotAvatarPreset
        get() = when (this) {
            is Other -> {
                val mapped = fromRaw(value)
                if (mapped is Other) Fox else mapped
            }
            else -> this
        }

    /** Canonical English animal name used for rendering and accessibility. */
    val animalName: String
        get() = resolvedAnimal.rawValue

    /** Legacy asset-basename helper matching iOS `BotAvatar-<animal>`. */
    val assetName: String
        get() = "BotAvatar-$animalName"

    companion object {
        /** Legacy preset aliases mapped to their canonical Bots v2 origami animals. */
        val Architect: BotAvatarPreset get() = Fox
        val Sentinel: BotAvatarPreset get() = Penguin
        val Scribe: BotAvatarPreset get() = Bear
        val Courier: BotAvatarPreset get() = Rabbit
        val Compass: BotAvatarPreset get() = Lion
        val Anvil: BotAvatarPreset get() = Elephant
        val Spark: BotAvatarPreset get() = Whale

        /**
         * All 12 built-in origami animal presets in canonical order.
         * Computed on access so referencing a subclass singleton first never traps a `null`
         * `INSTANCE` inside `ALL_PRESETS` during class initialization.
         */
        val ALL_PRESETS: List<BotAvatarPreset>
            get() = listOf(
                Whale,
                Fox,
                Elephant,
                Penguin,
                Rabbit,
                Bear,
                Owl,
                Lion,
                Turtle,
                Snail,
                Bat,
                Lamb,
            )

        /** Decodes both canonical 12 animal IDs and the 7 legacy preset IDs, preserving unknown IDs in [Other]. */
        fun fromRaw(raw: String?): BotAvatarPreset {
            val trimmed = raw?.trim().orEmpty()
            if (trimmed.isEmpty()) return Fox
            return when (trimmed.lowercase(Locale.ROOT)) {
                "whale", "spark" -> Whale
                "fox", "architect" -> Fox
                "elephant", "anvil" -> Elephant
                "penguin", "sentinel" -> Penguin
                "rabbit", "courier" -> Rabbit
                "bear", "scribe" -> Bear
                "owl" -> Owl
                "lion", "compass" -> Lion
                "turtle" -> Turtle
                "snail" -> Snail
                "bat" -> Bat
                "lamb" -> Lamb
                else -> Other(trimmed)
            }
        }
    }
}

private object BotAvatarPresetSerializer : KSerializer<BotAvatarPreset> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotAvatarPreset", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotAvatarPreset) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotAvatarPreset {
        val raw = if (decoder is JsonDecoder) {
            decoder.decodeJsonElement().strVal()
        } else {
            decoder.decodeString()
        }
        return BotAvatarPreset.fromRaw(raw)
    }
}

/** Curated background palettes shared by preset and monogram Bot avatars. */
@Serializable(with = BotAvatarPaletteSerializer::class)
enum class BotAvatarPalette(val rawValue: String) {
    FOX("fox"),
    SLATE("slate"),
    SAGE("sage"),
    INDIGO("indigo"),
    AMBER("amber"),
    ROSE("rose"),
    CYAN("cyan"),
    PLUM("plum");

    companion object {
        fun fromRaw(raw: String?): BotAvatarPalette {
            val normalized = raw?.trim()?.lowercase(Locale.ROOT) ?: return FOX
            return entries.firstOrNull { it.rawValue == normalized } ?: FOX
        }
    }
}

private object BotAvatarPaletteSerializer : KSerializer<BotAvatarPalette> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotAvatarPalette", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotAvatarPalette) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotAvatarPalette {
        val raw = if (decoder is JsonDecoder) {
            decoder.decodeJsonElement().strVal()
        } else {
            decoder.decodeString()
        }
        return BotAvatarPalette.fromRaw(raw)
    }
}

/** Bot avatar descriptor: bundled origami preset, monogram tile, uploaded image, or an avatar from an installed pack. */
@Serializable(with = BotAvatarSerializer::class)
sealed class BotAvatar {
    @Serializable
    data class Crop(
        val x: Double = 0.0,
        val y: Double = 0.0,
        val scale: Double = 1.0,
    )

    data class Preset(
        val preset: BotAvatarPreset = BotAvatarPreset.Fox,
        val palette: BotAvatarPalette = BotAvatarPalette.FOX,
    ) : BotAvatar()

    data class Monogram(
        val text: String,
        val palette: BotAvatarPalette = BotAvatarPalette.FOX,
    ) : BotAvatar()

    data class Image(
        val file: String,
        val crop: Crop? = null,
    ) : BotAvatar()

    /**
     * An avatar from an avatar pack on the computer. [json] is kept as received, so the moving
     * parts this app does not draw survive when the avatar is sent back.
     */
    data class Pack(val json: JsonObject) : BotAvatar() {
        /** The still idle image. The host names it after its content, so a changed avatar has a new name. */
        val file: String
            get() = json.str("file")?.takeIf { it.isNotBlank() }
                ?: (json["stateFiles"] as? JsonObject)?.str("idle").orEmpty()

        /** Tile behind the image: the chosen palette for a tinted avatar, neutral for one that fills the tile. */
        val tilePalette: BotAvatarPalette
            get() = if (json.str("mode") == "tinted") {
                BotAvatarPalette.fromRaw(json.str("palette"))
            } else {
                BotAvatarPalette.SLATE
            }
    }

    /** An avatar kind this app does not know yet: drawn as the Bot's initials and kept as received. */
    data class Unknown(val json: JsonObject) : BotAvatar()

    /** Name of the image to read from the computer, or null for an avatar that is drawn here. */
    val imageFile: String?
        get() = when (this) {
            is Image -> file
            is Pack -> file
            is Preset, is Monogram, is Unknown -> null
        }?.takeIf { it.isNotBlank() }

    /** Every image file this avatar is drawn from. */
    val assetFiles: Set<String>
        get() = setOfNotNull(imageFile)

    companion object {
        /** Largest decoded avatar image accepted (4 MiB). */
        const val MAX_IMAGE_BYTES: Int = 4 * 1024 * 1024

        /** Computed on access to avoid initializing `BotAvatar.Preset` during `BotAvatar.<clinit>`. */
        val DEFAULT: BotAvatar
            get() = Preset(BotAvatarPreset.Fox, BotAvatarPalette.FOX)

        /**
         * Whether the host named [file] after its content (`avatar.<12 hex digits>.png`), so a
         * copy under that name is never out of date. An avatar set on an older host keeps a fixed
         * name such as `avatar.png`, whatever picture is behind it.
         */
        fun isNamedByContent(file: String): Boolean = digest(file) != null

        /**
         * Whether [data] can be kept as [file]. The host answers with the avatar a Bot has now,
         * whichever file was asked for, so a read that crosses a change brings another picture
         * than the name's.
         */
        fun isContent(data: ByteArray, file: String): Boolean {
            val expected = digest(file) ?: return true
            return sha256Prefix6Hex(data) == expected
        }

        /**
         * Extracts the raw image bytes from a `data:image/...;base64,...` URL, or null when the
         * header is not an image data URL, the base64 payload is malformed, or the size exceeds
         * [maxBytes].
         */
        fun decodeDataUrlBytes(dataUrl: String, maxBytes: Int = MAX_IMAGE_BYTES): ByteArray? {
            val comma = dataUrl.indexOf(',')
            if (comma < 0 || dataUrl.length > maxBytes * 3L / 2) return null
            val header = dataUrl.substring(0, comma).lowercase(Locale.ROOT)
            if (!header.startsWith("data:image/") || !header.endsWith(";base64")) return null
            val payload = dataUrl.substring(comma + 1)
            val cleaned = if (payload.any { it == '\n' || it == '\r' || it == ' ' || it == '\t' }) {
                buildString(payload.length) {
                    for (ch in payload) {
                        if (ch != '\n' && ch != '\r' && ch != ' ' && ch != '\t') append(ch)
                    }
                }
            } else {
                payload
            }
            if (cleaned.isEmpty()) return null
            val bytes = runCatching { Base64.getDecoder().decode(cleaned) }.getOrNull() ?: return null
            if (bytes.isEmpty() || bytes.size > maxBytes) return null
            return bytes
        }

        private fun digest(file: String): String? {
            val parts = file.split('.')
            if (parts.size < 3) return null
            val candidate = parts[parts.size - 2]
            if (candidate.length != 12) return null
            for (ch in candidate) {
                val hex = ch in '0'..'9' || ch in 'a'..'f' || ch in 'A'..'F'
                if (!hex) return null
            }
            return candidate.lowercase(Locale.ROOT)
        }

        private fun sha256Prefix6Hex(data: ByteArray): String {
            val hash = MessageDigest.getInstance("SHA-256").digest(data)
            val sb = StringBuilder(12)
            for (i in 0 until 6) {
                val v = hash[i].toInt() and 0xFF
                sb.append(HEX[v ushr 4])
                sb.append(HEX[v and 0x0F])
            }
            return sb.toString()
        }

        private const val HEX = "0123456789abcdef"
    }
}

private object BotAvatarSerializer : KSerializer<BotAvatar> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotAvatar")

    override fun serialize(encoder: Encoder, value: BotAvatar) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotAvatar supports JSON encoding only")
        val obj = when (value) {
            is BotAvatar.Preset -> buildJsonObject {
                put("kind", "preset")
                put("preset", value.preset.rawValue)
                put("palette", value.palette.rawValue)
            }
            is BotAvatar.Monogram -> buildJsonObject {
                put("kind", "monogram")
                put("text", value.text)
                put("palette", value.palette.rawValue)
            }
            is BotAvatar.Image -> buildJsonObject {
                put("kind", "image")
                put("file", value.file)
                value.crop?.let { put("crop", ModelJson.encodeToJsonElement(it)) }
            }
            is BotAvatar.Pack -> value.json
            is BotAvatar.Unknown -> value.json
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BotAvatar {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotAvatar supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: return BotAvatar.DEFAULT
        return when (obj.str("kind")?.trim().orEmpty()) {
            "monogram" -> BotAvatar.Monogram(
                text = obj.str("text")?.takeIf { it.isNotBlank() } ?: "B",
                palette = BotAvatarPalette.fromRaw(obj.str("palette")),
            )
            "image" -> BotAvatar.Image(
                file = obj.str("file") ?: "",
                crop = obj["crop"]?.takeIf { it !is JsonNull }?.let {
                    runCatching { ModelJson.decodeFromJsonElement<BotAvatar.Crop>(it) }.getOrNull()
                },
            )
            "pack" -> BotAvatar.Pack(obj)
            "preset", "" -> BotAvatar.Preset(
                preset = BotAvatarPreset.fromRaw(obj.str("preset")),
                palette = BotAvatarPalette.fromRaw(obj.str("palette")),
            )
            else -> BotAvatar.Unknown(obj)
        }
    }
}

/** Aggregate visual status of a Bot, prioritized as needs_you > running > paused > idle. */
@Serializable(with = BotStatusSerializer::class)
enum class BotStatus(val rawValue: String) {
    NEEDS_YOU("needs_you"),
    RUNNING("running"),
    PAUSED("paused"),
    IDLE("idle");

    companion object {
        fun fromRaw(raw: String?): BotStatus =
            entries.firstOrNull { it.rawValue == raw } ?: IDLE
    }
}

private object BotStatusSerializer : KSerializer<BotStatus> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotStatus", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotStatus) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotStatus =
        BotStatus.fromRaw(decoder.decodeString())
}

// ============================================================================
// Pure plugin-based Bot channels (zero hardcoded external platforms)
// ============================================================================

/** Standard reply modes supported by plugin-provided Bot channels. */
object BotChannelReplyModes {
    const val REVIEW_FIRST = "review_first"
    const val AUTO = "auto"
    const val KETTU_ONLY = "kettu_only"
    const val SUMMARY = "summary"
    const val FULL = "full"

    val ALL: List<String> = listOf(REVIEW_FIRST, AUTO, KETTU_ONLY, SUMMARY, FULL)
}

/** Live connection state of a plugin-provided Bot channel. */
@Serializable(with = BotChannelConnectionStateSerializer::class)
enum class BotChannelConnectionState(val rawValue: String) {
    OFF("off"),
    CONNECTING("connecting"),
    CONNECTED("connected"),
    RECONNECTING("reconnecting"),
    ERROR("error");

    companion object {
        fun fromRaw(raw: String?): BotChannelConnectionState =
            entries.firstOrNull { it.rawValue == raw } ?: OFF
    }
}

private object BotChannelConnectionStateSerializer : KSerializer<BotChannelConnectionState> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotChannelConnectionState", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotChannelConnectionState) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotChannelConnectionState =
        BotChannelConnectionState.fromRaw(decoder.decodeString())
}

/**
 * 单个 Bot 在已安装渠道插件上的绑定配置（`plugin:<pluginId>:<channelId>`），`maxLevel` 可由用户放开至 [BotGrantLevel.FULL]。
 */
@Serializable(with = BotChannelBindingSerializer::class)
class BotChannelBinding(
    val enabled: Boolean = false,
    val replyMode: String? = null,
    val replyLength: String? = null,
    val scope: List<String>? = null,
    val maxLevel: BotGrantLevel? = null,
    val start: BotChatStart? = null,
    val project: BotChannelProject? = null,
) {

    fun copy(
        enabled: Boolean = this.enabled,
        replyMode: String? = this.replyMode,
        replyLength: String? = this.replyLength,
        scope: List<String>? = this.scope,
        maxLevel: BotGrantLevel? = this.maxLevel,
        start: BotChatStart? = this.start,
        project: BotChannelProject? = this.project,
    ): BotChannelBinding = BotChannelBinding(
        enabled = enabled,
        replyMode = replyMode,
        replyLength = replyLength,
        scope = scope,
        maxLevel = maxLevel,
        start = start,
        project = project,
    )

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is BotChannelBinding) return false
        return enabled == other.enabled &&
            replyMode == other.replyMode &&
            replyLength == other.replyLength &&
            scope == other.scope &&
            maxLevel == other.maxLevel &&
            start == other.start &&
            project == other.project
    }

    override fun hashCode(): Int {
        var result = enabled.hashCode()
        result = 31 * result + (replyMode?.hashCode() ?: 0)
        result = 31 * result + (replyLength?.hashCode() ?: 0)
        result = 31 * result + (scope?.hashCode() ?: 0)
        result = 31 * result + (maxLevel?.hashCode() ?: 0)
        result = 31 * result + (start?.hashCode() ?: 0)
        result = 31 * result + (project?.hashCode() ?: 0)
        return result
    }

    override fun toString(): String =
        "BotChannelBinding(enabled=$enabled, replyMode=$replyMode, replyLength=$replyLength, " +
            "scope=$scope, maxLevel=$maxLevel, start=$start, project=$project)"
}

private object BotChannelBindingSerializer : KSerializer<BotChannelBinding> {
    @Serializable
    private data class Surrogate(
        val enabled: Boolean = false,
        val replyMode: String? = null,
        val replyLength: String? = null,
        val scope: List<String>? = null,
        val maxLevel: BotGrantLevel? = null,
        val start: BotChatStart? = null,
        val project: BotChannelProject? = null,
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun serialize(encoder: Encoder, value: BotChannelBinding) {
        Surrogate.serializer().serialize(
            encoder,
            Surrogate(
                enabled = value.enabled,
                replyMode = value.replyMode,
                replyLength = value.replyLength,
                scope = value.scope,
                maxLevel = value.maxLevel,
                start = value.start,
                project = value.project,
            ),
        )
    }

    override fun deserialize(decoder: Decoder): BotChannelBinding {
        val raw = Surrogate.serializer().deserialize(decoder)
        return BotChannelBinding(
            enabled = raw.enabled,
            replyMode = raw.replyMode,
            replyLength = raw.replyLength,
            scope = raw.scope,
            maxLevel = raw.maxLevel,
            start = raw.start,
            project = raw.project,
        )
    }
}

/** Per-Bot channel bindings keyed by `plugin:<pluginId>:<channelId>`. */
typealias BotChannelsConfig = Map<String, BotChannelBinding>

/**
 * Tolerant serializer for `BotChannelsConfig` that ignores malformed or legacy entries
 * when reading older cached snapshots.
 */
object BotChannelsConfigSerializer : KSerializer<BotChannelsConfig> {
    private val delegate = MapSerializer(String.serializer(), BotChannelBinding.serializer())
    override val descriptor: SerialDescriptor = delegate.descriptor

    override fun serialize(encoder: Encoder, value: BotChannelsConfig) {
        delegate.serialize(encoder, value)
    }

    override fun deserialize(decoder: Decoder): BotChannelsConfig {
        val jsonDecoder = decoder as? JsonDecoder ?: return delegate.deserialize(decoder)
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return emptyMap()
        val out = linkedMapOf<String, BotChannelBinding>()
        for ((key, value) in obj) {
            if (!key.startsWith("plugin:")) continue
            val entry = value as? JsonObject ?: continue
            val decoded = runCatching {
                ModelJson.decodeFromJsonElement<BotChannelBinding>(entry)
            }.getOrNull() ?: continue
            out[key] = decoded
        }
        return out
    }
}

/** Capability flags declared by a plugin Bot channel manifest. */
@Serializable
data class BotChannelCapabilities(
    val direct: Boolean? = null,
    val group: Boolean? = null,
    val pairing: Boolean? = null,
    val replyModes: List<String>? = null,
    val scopes: Boolean? = null,
    val sharedApp: Boolean? = null,
)

/** Host-level shared configuration for one plugin Bot channel (persisted once across all Bots). */
@Serializable
data class BotChannelConfig(
    val enabled: Boolean = false,
    val defaultBotId: String? = null,
    val ownerIds: List<String> = emptyList(),
    val allowGroupMention: Boolean = false,
    val allowedChatIds: List<String> = emptyList(),
)

/** Active 6-digit owner pairing code generated for a channel on the Home Host. */
@Serializable
data class BotPairingCode(
    val code: String,
    val expiresAt: Long,
)

/** Live snapshot of an installed Bot channel plugin broadcast to desktop and mobile clients. */
@Serializable
data class BotChannelView(
    val channelKey: String,
    val pluginId: String = "",
    val pluginName: String = "",
    val pluginTitle: String = "",
    val pluginIcon: String? = null,
    val channelId: String = "",
    val title: Map<String, String> = emptyMap(),
    val description: Map<String, String>? = null,
    val shortLabel: String = "",
    val capabilities: BotChannelCapabilities = BotChannelCapabilities(),
    val howToAsk: String = "",
    val missingRequiredSettings: List<String> = emptyList(),
    val config: BotChannelConfig = BotChannelConfig(),
    val state: BotChannelConnectionState = BotChannelConnectionState.OFF,
    val detail: String? = null,
    val connectedAt: Long? = null,
    val pairingCode: BotPairingCode? = null,
    val mode: BotChannelMode? = null,
    val connection: BotChannelConnectionSpec? = null,
    val connections: List<BotChannelConnectionView>? = null,
) {
    val id: String get() = channelKey

    /** Effective operating mode for this channel (defaults to [BotChannelMode.SHARED] on legacy hosts). */
    val effectiveMode: BotChannelMode
        get() = mode ?: if (connection != null) BotChannelMode.CONNECTIONS else BotChannelMode.SHARED

    /** Returns the dedicated 1:1 connection snapshot for [botId], if present. */
    fun connection(botId: String): BotChannelConnectionView? =
        connections?.firstOrNull { it.botId == botId }

    /** Resolves the localized channel title for the active locale with English and ID fallback. */
    fun localizedTitle(locale: String): String =
        resolvePluginText(title, pluginTitle.ifBlank { channelId.ifBlank { channelKey } }, locale)

    /** Alias matching iOS `shownTitle(locale:)`. */
    fun shownTitle(locale: String): String = localizedTitle(locale)

    /** Resolves the localized channel description, or null if none was provided. */
    fun localizedDescription(locale: String): String? {
        val map = description ?: return null
        if (map.isEmpty()) return null
        return resolvePluginText(map, "", locale).takeIf { it.isNotBlank() }
    }

    /** Alias matching iOS `shownDescription(locale:)`. */
    fun shownDescription(locale: String): String? = localizedDescription(locale)

    /** Compact badge text used on Bot rows, headers, and dispatch cards. */
    val displayShortLabel: String
        get() = shortLabel.trim().takeIf { it.isNotEmpty() }
            ?: channelId.trim().uppercase(Locale.ROOT).take(6).takeIf { it.isNotEmpty() }
            ?: pluginTitle.trim().take(6).ifEmpty { "CH" }

    /** Compact badge label falling back to localized title, matching iOS `badgeLabel(locale:)`. */
    fun badgeLabel(locale: String): String =
        shortLabel.trim().takeIf { it.isNotEmpty() } ?: localizedTitle(locale)

    /** Formats `howToAsk` with the given Bot handle replacing `{{handle}}`. */
    fun formatHowToAsk(handle: String): String {
        val safeHandle = handle.ifEmpty { "bot" }
        return howToAsk.replace(Regex("""\{\{\s*handle\s*\}\}"""), safeHandle)
    }

    companion object {
        /** Picks the best matching text for a BCP-47 locale tag. */
        fun resolvePluginText(texts: Map<String, String>, fallback: String, locale: String): String {
            if (texts.isEmpty()) return fallback
            val normalized = locale.replace('_', '-')
            val short = normalized.substringBefore('-')
            return texts[normalized]
                ?: texts[short]
                ?: (if (short.equals("zh", ignoreCase = true)) texts["zh-CN"] ?: texts["zh-Hans"] else null)
                ?: texts["en"]
                ?: texts.values.firstOrNull { it.isNotBlank() }
                ?: fallback
        }
    }
}

/** Result returned by `bots.channelTest`. */
@Serializable
data class BotChannelTestResult(
    val ok: Boolean = false,
    val label: String? = null,
    val error: String? = null,
    val conflict: Boolean? = null,
)

/** Partial update payload for `bots.channelConfigure`. */
data class BotChannelConfigPatch(
    val enabled: Boolean? = null,
    val defaultBotId: String? = null,
    val clearDefaultBotId: Boolean = false,
    val ownerIds: List<String>? = null,
    val allowGroupMention: Boolean? = null,
    val allowedChatIds: List<String>? = null,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (enabled != null) put("enabled", enabled)
        if (clearDefaultBotId) {
            put("defaultBotId", JsonNull)
        } else if (defaultBotId != null) {
            put("defaultBotId", defaultBotId)
        }
        if (ownerIds != null) put("ownerIds", buildJsonArray { ownerIds.forEach { add(JsonPrimitive(it)) } })
        if (allowGroupMention != null) put("allowGroupMention", allowGroupMention)
        if (allowedChatIds != null) {
            put("allowedChatIds", buildJsonArray { allowedChatIds.forEach { add(JsonPrimitive(it)) } })
        }
    }
}

/** Partial update payload for `bots.channelBind`. */
data class BotChannelBindingPatch(
    val enabled: Boolean? = null,
    val replyMode: String? = null,
    val replyLength: String? = null,
    val scope: List<String>? = null,
    val maxLevel: BotGrantLevel? = null,
    val start: BotChatStart? = null,
    /** When true, explicitly encodes `"start": null` to inherit the Bot's default agent/model. */
    val clearStart: Boolean = false,
    val project: BotChannelProject? = null,
    /** When true, explicitly encodes `"project": null` to run in the Bot's own space. */
    val clearProject: Boolean = false,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (enabled != null) put("enabled", enabled)
        if (replyMode != null) put("replyMode", replyMode)
        if (replyLength != null) put("replyLength", replyLength)
        if (scope != null) put("scope", buildJsonArray { scope.forEach { add(JsonPrimitive(it)) } })
        if (maxLevel != null) {
            put("maxLevel", maxLevel.rawValue)
        }
        if (clearStart) {
            put("start", JsonNull)
        } else if (start != null) {
            put("start", start.toJsonObject())
        }
        if (clearProject) {
            put("project", JsonNull)
        } else if (project != null) {
            put("project", project.toJsonObject())
        }
    }
}

/** Target authorization mode controlling which computers and projects a Bot may dispatch to. */
@Serializable(with = BotTargetModeSerializer::class)
sealed class BotTargetMode {
    data object Local : BotTargetMode()
    data object Selected : BotTargetMode()
    data object All : BotTargetMode()
    data class Other(val value: String) : BotTargetMode()

    val rawValue: String
        get() = when (this) {
            Local -> "local"
            Selected -> "selected"
            All -> "all"
            is Other -> value
        }

    companion object {
        fun fromRaw(raw: String?): BotTargetMode = when (raw) {
            "local" -> Local
            "selected" -> Selected
            "all" -> All
            null, "" -> Local
            else -> Other(raw)
        }
    }
}

private object BotTargetModeSerializer : KSerializer<BotTargetMode> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotTargetMode", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotTargetMode) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotTargetMode =
        BotTargetMode.fromRaw(decoder.decodeString())
}

/** Per-computer project authorization granularity for explicit Bot host allowlists. */
@Serializable(with = BotHostProjectModeSerializer::class)
enum class BotHostProjectMode(val rawValue: String) {
    ALL_PROJECTS("all_projects"),
    SELECTED_PROJECTS("selected_projects");

    companion object {
        fun fromRaw(raw: String?): BotHostProjectMode =
            entries.firstOrNull { it.rawValue == raw } ?: SELECTED_PROJECTS
    }
}

private object BotHostProjectModeSerializer : KSerializer<BotHostProjectMode> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotHostProjectMode", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotHostProjectMode) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotHostProjectMode =
        BotHostProjectMode.fromRaw(decoder.decodeString())
}

/** Policy applied when a Bot targets an unauthorized computer or project. */
@Serializable(with = BotUnassignedTargetPolicySerializer::class)
sealed class BotUnassignedTargetPolicy {
    data object Ask : BotUnassignedTargetPolicy()
    data object Deny : BotUnassignedTargetPolicy()
    data class Other(val value: String) : BotUnassignedTargetPolicy()

    val rawValue: String
        get() = when (this) {
            Ask -> "ask"
            Deny -> "deny"
            is Other -> value
        }

    companion object {
        fun fromRaw(raw: String?): BotUnassignedTargetPolicy = when (raw) {
            "ask" -> Ask
            "deny" -> Deny
            null, "" -> Ask
            else -> Other(raw)
        }
    }
}

private object BotUnassignedTargetPolicySerializer : KSerializer<BotUnassignedTargetPolicy> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotUnassignedTargetPolicy", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotUnassignedTargetPolicy) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotUnassignedTargetPolicy =
        BotUnassignedTargetPolicy.fromRaw(decoder.decodeString())
}

/** Single authorized project entry under a Bot's explicit computer authorization record. */
@Serializable
data class BotAuthorizedProject(
    val path: String,
    val name: String? = null,
)

/** Explicit authorization record for one computer (`hostId == null` refers to the local Home Host). */
@Serializable(with = BotAuthorizedHostSerializer::class)
data class BotAuthorizedHost(
    val hostId: String? = null,
    val hostName: String? = null,
    val projectMode: BotHostProjectMode = BotHostProjectMode.SELECTED_PROJECTS,
    val projects: List<BotAuthorizedProject> = emptyList(),
    val extraFolders: List<BotAuthorizedFolder>? = null,
) {
    /** Serializes with an explicit JSON null for `hostId` when targeting the local Home Host. */
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (hostId == null) {
            put("hostId", JsonNull)
        } else {
            put("hostId", hostId)
        }
        if (hostName != null) put("hostName", hostName)
        put("projectMode", projectMode.rawValue)
        put(
            "projects",
            buildJsonArray {
                for (project in projects) {
                    add(
                        buildJsonObject {
                            put("path", project.path)
                            if (project.name != null) put("name", project.name)
                        },
                    )
                }
            },
        )
        if (extraFolders != null) {
            put(
                "extraFolders",
                buildJsonArray {
                    for (folder in extraFolders) {
                        add(folder.toJsonObject())
                    }
                },
            )
        }
    }
}

private object BotAuthorizedHostSerializer : KSerializer<BotAuthorizedHost> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotAuthorizedHost")

    override fun serialize(encoder: Encoder, value: BotAuthorizedHost) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotAuthorizedHost supports JSON encoding only")
        jsonEncoder.encodeJsonElement(value.toJsonObject())
    }

    override fun deserialize(decoder: Decoder): BotAuthorizedHost {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotAuthorizedHost supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: return BotAuthorizedHost()
        val rawProjects = obj["projects"] as? JsonArray
        val projects = rawProjects?.mapNotNull { elem ->
            runCatching { ModelJson.decodeFromJsonElement<BotAuthorizedProject>(elem) }.getOrNull()
        } ?: emptyList()
        val rawFolders = obj["extraFolders"] as? JsonArray
        val extraFolders = rawFolders?.mapNotNull { elem ->
            runCatching { ModelJson.decodeFromJsonElement<BotAuthorizedFolder>(elem) }.getOrNull()
        }
        return BotAuthorizedHost(
            hostId = obj.str("hostId"),
            hostName = obj.str("hostName"),
            projectMode = BotHostProjectMode.fromRaw(obj.str("projectMode")),
            projects = projects,
            extraFolders = extraFolders,
        )
    }
}

/** Payload for `bots.dispatch` to start or queue a Bot work session on a local or paired computer. */
data class BotDispatchParams(
    val botId: String,
    /** Null encodes as explicit JSON `null` to target the Bot's local Home Host. */
    val targetHostId: String? = null,
    val projectPath: String,
    val title: String,
    val prompt: String,
    val agentId: String? = null,
    val model: String? = null,
    /** When true, explicitly encodes `"model": null`. */
    val clearModel: Boolean = false,
    val worktree: Boolean? = null,
    val sourceSessionId: String? = null,
    val sourceHostId: String? = null,
    /** When true, explicitly encodes `"sourceHostId": null`. */
    val clearSourceHostId: Boolean = false,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        put("botId", botId)
        if (targetHostId == null) put("targetHostId", JsonNull) else put("targetHostId", targetHostId)
        put("projectPath", projectPath)
        put("title", title)
        put("prompt", prompt)
        if (agentId != null) put("agentId", agentId)
        if (clearModel) {
            put("model", JsonNull)
        } else if (model != null) {
            put("model", model)
        }
        if (worktree != null) put("worktree", worktree)
        if (sourceSessionId != null) put("sourceSessionId", sourceSessionId)
        if (clearSourceHostId) {
            put("sourceHostId", JsonNull)
        } else if (sourceHostId != null) {
            put("sourceHostId", sourceHostId)
        }
    }
}

/** Single managed project target; null `hostId` refers to the Bot's local Home Host. */
@Serializable(with = BotTargetRefSerializer::class)
data class BotTargetRef(
    val hostId: String? = null,
    val projectPath: String,
    val projectName: String? = null,
) {
    /** Serializes with an explicit JSON null for `hostId` as required by host target validation. */
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (hostId == null) {
            put("hostId", JsonNull)
        } else {
            put("hostId", hostId)
        }
        put("projectPath", projectPath)
        if (projectName != null) put("projectName", projectName)
    }
}

private object BotTargetRefSerializer : KSerializer<BotTargetRef> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotTargetRef")

    override fun serialize(encoder: Encoder, value: BotTargetRef) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotTargetRef supports JSON encoding only")
        jsonEncoder.encodeJsonElement(value.toJsonObject())
    }

    override fun deserialize(decoder: Decoder): BotTargetRef {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotTargetRef supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("BotTargetRef must be a JSON object")
        return BotTargetRef(
            hostId = obj.str("hostId"),
            projectPath = obj.str("projectPath") ?: "",
            projectName = obj.str("projectName"),
        )
    }
}

/** 单个 Bot 可选的防跑飞运行限额；各项为 null 表示无限制。 */
@Serializable
data class BotLimits(
    /** 该 Bot 最多同时运行的工作会话数；null 表示无限制。 */
    val maxConcurrent: Int? = null,
    /** 该 Bot 每日最多派发的无人值守工作会话数；null 表示无限制。 */
    val maxDaily: Int? = null,
    /** 触发类工作会话的单次运行时长上限（分钟）；null 表示无限制。 */
    val timeLimitMinutes: Int? = null,
    /** 无人值守来回唤醒次数上限；null 表示无限制。 */
    val maxUnattendedRounds: Int? = null,
) {
    /**
     * 显式编码四个限额字段（null 编码为 JsonNull），避免 `KettuJson` / `ModelJson` 的
     * `explicitNulls = false` 在用户从有限值改回「无限制（null）」时丢弃该字段。
     */
    fun toJsonObject(): JsonObject = jsonObjNullable(
        "maxConcurrent" to maxConcurrent,
        "maxDaily" to maxDaily,
        "timeLimitMinutes" to timeLimitMinutes,
        "maxUnattendedRounds" to maxUnattendedRounds,
    )

    companion object {
        /** 默认配置：四项限额全部无限制（null）。 */
        val STANDARD: BotLimits = BotLimits()
    }
}

/** Full Bot view sent by the Home Host, combining configuration, ROLE.md, grants, chats, and live counts. */
@Serializable
data class BotView(
    val id: String,
    val name: String,
    val handle: String = "",
    val description: String = "",
    val avatar: BotAvatar = BotAvatar.DEFAULT,
    val agentId: String = "claude-code",
    val model: String? = null,
    val effort: String? = null,
    @Serializable(with = TolerantBotGrantListSerializer::class)
    val grants: List<BotGrant>? = null,
    val authorizedHosts: List<BotAuthorizedHost>? = null,
    val unassignedTargetPolicy: BotUnassignedTargetPolicy? = null,
    val targetMode: BotTargetMode? = null,
    val targets: List<BotTargetRef> = emptyList(),
    val scope: PermissionScope = PermissionScope.STANDARD,
    val ownerPermissionMode: String? = null,
    val limits: BotLimits = BotLimits.STANDARD,
    @Serializable(with = BotChannelsConfigSerializer::class)
    val channels: BotChannelsConfig? = null,
    val webhooks: List<BotWebhook>? = null,
    val paused: Boolean = false,
    val mainSessionId: String? = null,
    val defaultChatId: String? = null,
    val chats: List<BotChat>? = null,
    val chatLevel: BotGrantLevel? = null,
    val notify: BotNotify? = null,
    val collab: BotCollab? = null,
    val roleChangedAt: Double? = null,
    val createdBy: BotCreatedBy? = null,
    val lastWorkAt: Double? = null,
    val idleDismissedAt: Double? = null,
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val roleMarkdown: String = "",
    val status: BotStatus = BotStatus.IDLE,
    val unread: Boolean = false,
    val activeCount: Int = 0,
    val needsYouCount: Int = 0,
    val pendingHostCount: Int = 0,
    val todayCount: Int = 0,
    val memoryCount: Int = 0,
    val lastActivityAt: Double? = null,
    val webhookBaseUrl: String? = null,
    val webhookDeliveries: List<BotWebhookDelivery>? = null,
    val channelReplies: List<BotChannelReplyWait>? = null,
    val handoffs: List<BotHandoffView>? = null,
    val grantAsks: List<BotGrantAsk>? = null,
    val pausedCalls: List<BotPausedCall>? = null,
    val roleHash: String? = null,
) {
    /** Effective aggregate status, ensuring paused flag is reflected when idle. */
    val effectiveStatus: BotStatus
        get() = when {
            needsYouCount > 0 || status == BotStatus.NEEDS_YOU -> BotStatus.NEEDS_YOU
            activeCount > 0 || status == BotStatus.RUNNING -> BotStatus.RUNNING
            paused || status == BotStatus.PAUSED -> BotStatus.PAUSED
            else -> BotStatus.IDLE
        }

    /** Returns this Bot's binding for [channelKey], if present. */
    fun binding(channelKey: String): BotChannelBinding? = channels?.get(channelKey)

    /** True when private mode is enabled (hidden from other Bots, direct chats only). */
    val isPrivate: Boolean get() = collab?.isPrivate == true

    /**
     * Effective unified resource grants. On legacy hosts that do not send `grants`, derives
     * equivalent grants from `authorizedHosts` and `scope`.
     */
    val effectiveGrants: List<BotGrant>
        get() {
            if (grants != null) return grants
            val fallbackLevel = when (scope.level) {
                PermissionScope.Level.READ -> BotGrantLevel.READ
                PermissionScope.Level.EDIT -> BotGrantLevel.WRITE
                PermissionScope.Level.COMMANDS -> BotGrantLevel.COMMANDS
            }
            val derived = mutableListOf<BotGrant>()
            for (host in authorizedHosts.orEmpty()) {
                if (host.projectMode == BotHostProjectMode.ALL_PROJECTS) {
                    derived += BotGrant.Computer(
                        hostId = host.hostId,
                        hostName = host.hostName,
                        level = fallbackLevel,
                    )
                } else {
                    for (proj in host.projects) {
                        derived += BotGrant.Project(
                            hostId = host.hostId,
                            hostName = host.hostName,
                            path = proj.path,
                            name = proj.name,
                            level = fallbackLevel,
                        )
                    }
                }
                for (folder in host.extraFolders.orEmpty()) {
                    derived += BotGrant.Folder(
                        hostId = host.hostId,
                        hostName = host.hostName,
                        path = folder.path,
                        name = folder.name,
                        level = if (folder.access == BotFolderAccess.WRITE) BotGrantLevel.WRITE else BotGrantLevel.READ,
                    )
                }
            }
            return derived
        }

    /**
     * Resolves the current dynamic default conversation (priority: `defaultChatId`, matching
     * `mainSessionId`, legacy `main`, then most recently updated candidate). Channel chats never
     * become the default conversation.
     */
    val defaultChat: BotChat?
        get() {
            val raw = chats.orEmpty()
            val candidates = raw.filter { it.isDefaultCandidate }
            if (defaultChatId != null) {
                candidates.firstOrNull { it.id == defaultChatId }?.let { return it }
            }
            if (!mainSessionId.isNullOrEmpty()) {
                candidates.firstOrNull { it.sessionId == mainSessionId }?.let { return it }
            }
            candidates.firstOrNull { it.kind == BotChatKind.MAIN }?.let { return it }
            candidates.maxByOrNull { it.updatedAt }?.let { return it }
            if (raw.none { !it.archived }) {
                return BotChat(
                    id = unusedMainChatId(raw),
                    kind = BotChatKind.MAIN,
                    sessionId = mainSessionId,
                    title = "",
                    archived = false,
                    createdAt = createdAt,
                    updatedAt = lastActivityAt ?: updatedAt,
                )
            }
            return null
        }

    /** Returns true when [chat] is this Bot's current default conversation. */
    fun isDefaultChat(chat: BotChat?): Boolean {
        val current = defaultChat ?: return false
        return chat != null && current.id == chat.id
    }

    /** Returns true when [chatId] identifies this Bot's current default conversation. */
    fun isDefaultChat(chatId: String?): Boolean {
        val current = defaultChat ?: return false
        return chatId != null && current.id == chatId
    }

    /**
     * All persistent conversations owned by this Bot with the current default chat placed first.
     * Synthesizes a blank main slot only when there are no unarchived chats at all.
     */
    val allChats: List<BotChat>
        get() {
            val raw = chats.orEmpty()
            if (raw.isEmpty()) {
                return listOf(
                    BotChat(
                        id = "main",
                        kind = BotChatKind.MAIN,
                        sessionId = mainSessionId,
                        title = "",
                        archived = false,
                        createdAt = createdAt,
                        updatedAt = lastActivityAt ?: updatedAt,
                    ),
                )
            }
            val list = raw.toMutableList()
            if (list.none { !it.archived }) {
                val blank = BotChat(
                    id = unusedMainChatId(list),
                    kind = BotChatKind.MAIN,
                    sessionId = mainSessionId,
                    title = "",
                    archived = false,
                    createdAt = createdAt,
                    updatedAt = lastActivityAt ?: updatedAt,
                )
                return listOf(blank) + list
            }
            if (!mainSessionId.isNullOrEmpty() &&
                list.none { !it.archived && it.sessionId == mainSessionId }
            ) {
                val mainIdx = list.indexOfFirst { !it.archived && it.kind == BotChatKind.MAIN }
                if (mainIdx >= 0) {
                    list[mainIdx] = list[mainIdx].copy(sessionId = mainSessionId)
                } else {
                    list.add(
                        0,
                        BotChat(
                            id = unusedMainChatId(list),
                            kind = BotChatKind.MAIN,
                            sessionId = mainSessionId,
                            title = "",
                            archived = false,
                            createdAt = createdAt,
                            updatedAt = lastActivityAt ?: updatedAt,
                        ),
                    )
                }
            }
            val def = defaultChat
            if (def != null) {
                val idx = list.indexOfFirst { it.id == def.id }
                if (idx > 0) {
                    val head = list.removeAt(idx)
                    list.add(0, head)
                }
            }
            return list
        }

    /** Looks up a conversation by [chatId]. */
    fun chat(id: String): BotChat? = allChats.firstOrNull { it.id == id }

    /** Looks up the conversation backed by [sessionId]. */
    fun chatForSessionId(sessionId: String?): BotChat? {
        if (sessionId.isNullOrEmpty()) return null
        return allChats.firstOrNull { it.sessionId == sessionId }
    }

    /** 返回对话允许的最高权限级别（外部渠道按入口 `maxLevel` 配置，缺省 `read`，可放开至 `full`）。 */
    fun chatCeiling(chat: BotChat?): BotGrantLevel {
        if (chat == null || !chat.isOutsideGroup) return BotGrantLevel.FULL
        val key = chat.channel?.channelKey ?: return BotGrantLevel.FULL
        return channels?.get(key)?.maxLevel ?: BotGrantLevel.READ
    }

    /** Effective grant level for [chat], never exceeding [chatCeiling]. */
    fun effectiveChatLevel(chat: BotChat?): BotGrantLevel {
        val ceiling = chatCeiling(chat)
        val raw = chat?.level
            ?: (if (chat?.isOutsideGroup == true) ceiling else chatLevel)
            ?: DEFAULT_CHAT_LEVEL
        return BotGrantLevel.minLevel(raw, ceiling)
    }

    /** Most recent known work timestamp combining persisted `lastWorkAt` and live `lastActivityAt`. */
    val lastWorkTimestamp: Double?
        get() {
            val persisted = lastWorkAt?.takeIf { it > 0.0 }
            val live = lastActivityAt?.takeIf { it > 0.0 }
            return when {
                persisted != null && live != null -> maxOf(persisted, live)
                else -> persisted ?: live
            }
        }

    /** Returns true when this Bot qualifies for the 30-day idle cleanup suggestion. */
    fun isIdleEligible(now: Double, hasRoutine: Boolean, isChannelDefault: Boolean = false): Boolean {
        if (activeCount > 0 || pendingHostCount > 0) return false
        if (status == BotStatus.RUNNING || status == BotStatus.NEEDS_YOU) return false
        if (hasRoutine || isChannelDefault) return false
        if (!webhooks.isNullOrEmpty()) return false
        if (channels?.values?.any { it.enabled } == true) return false
        val lastWork = lastWorkTimestamp
        val dismissed = idleDismissedAt
        if (dismissed != null && dismissed > 0.0 && (lastWork == null || lastWork <= dismissed)) {
            return false
        }
        val ref = lastWork ?: createdAt.takeIf { it > 0.0 } ?: return false
        return now - ref >= IDLE_THRESHOLD_MS
    }

    /** Total items waiting for owner attention (work requests, group replies, and grant asks). */
    val totalWaitingCount: Int
        get() = needsYouCount + (channelReplies?.size ?: 0) + (grantAsks?.size ?: 0)

    /** Most recent activity timestamp, falling back to `updatedAt`. */
    val sortTimestamp: Double get() = lastActivityAt ?: updatedAt

    /** Priority rank for Home ordering: needs-you first, then active/running, then idle, paused last. */
    val homePriority: Int
        get() = when {
            needsYouCount > 0 || status == BotStatus.NEEDS_YOU -> 0
            activeCount > 0 || status == BotStatus.RUNNING -> 1
            !paused -> 2
            else -> 3
        }

    /** Channel keys explicitly enabled on this Bot. */
    val enabledChannelKeys: Set<String>
        get() = channels?.filterValues { it.enabled }?.keys ?: emptySet()

    companion object {
        /** 30 days in milliseconds before a quiet Bot becomes eligible for idle cleanup. */
        const val IDLE_THRESHOLD_MS: Double = 30.0 * 24.0 * 60.0 * 60.0 * 1000.0

        /** Default permission level for newly created Bot chats. */
        val DEFAULT_CHAT_LEVEL: BotGrantLevel = BotGrantLevel.COMMANDS

        private fun unusedMainChatId(chats: List<BotChat>): String {
            val ids = chats.mapTo(HashSet()) { it.id }
            if ("main" !in ids) return "main"
            var index = ids.size
            while ("main-$index" in ids) index += 1
            return "main-$index"
        }

        /** Sorts Bots for Home's pinned contacts section: waiting approval, active, then recency. */
        fun homeOrdered(bots: List<BotView>): List<BotView> =
            bots.sortedWith(
                compareBy<BotView> { it.homePriority }
                    .thenByDescending { it.needsYouCount }
                    .thenByDescending { it.sortTimestamp }
                    .thenBy { it.name.lowercase(Locale.ROOT) },
            )
    }
}

/** Payload for creating a new Bot via `bots.create`. */
data class BotDraft(
    val name: String,
    val handle: String? = null,
    val description: String? = null,
    val avatar: BotAvatar? = null,
    val agentId: String = "claude-code",
    val model: String? = null,
    val effort: String? = null,
    val grants: List<BotGrant>? = null,
    val authorizedHosts: List<BotAuthorizedHost>? = null,
    val unassignedTargetPolicy: BotUnassignedTargetPolicy? = null,
    val targetMode: BotTargetMode? = null,
    val targets: List<BotTargetRef>? = null,
    val scope: PermissionScope? = null,
    val ownerPermissionMode: String? = null,
    val limits: BotLimits? = null,
    val channels: BotChannelsConfig? = null,
    val roleMarkdown: String? = null,
    val createdBy: BotCreatedBy? = null,
    val chatLevel: BotGrantLevel? = null,
) {
    /** Encodes fields matching the host `bots.create` validator contract. */
    fun toJsonObject(): JsonObject = buildJsonObject {
        put("name", name)
        if (handle != null) put("handle", handle)
        if (description != null) put("description", description)
        if (avatar != null) put("avatar", ModelJson.encodeToJsonElement(BotAvatar.serializer(), avatar))
        put("agentId", agentId)
        model?.takeIf { it.isNotBlank() }?.let { put("model", it) }
        effort?.takeIf { it.isNotBlank() }?.let { put("effort", it) }
        if (grants != null) {
            put("grants", buildJsonArray { grants.forEach { add(it.toJsonObject()) } })
        }
        if (authorizedHosts != null) {
            put("authorizedHosts", buildJsonArray { authorizedHosts.forEach { add(it.toJsonObject()) } })
        }
        if (unassignedTargetPolicy != null) put("unassignedTargetPolicy", unassignedTargetPolicy.rawValue)
        if (targetMode != null) put("targetMode", targetMode.rawValue)
        if (targets != null) {
            put("targets", buildJsonArray { targets.forEach { add(it.toJsonObject()) } })
        }
        if (scope != null) put("scope", ModelJson.encodeToJsonElement(PermissionScope.serializer(), scope))
        if (ownerPermissionMode != null) put("ownerPermissionMode", ownerPermissionMode)
        // 显式写入 JsonNull，确保传给宿主机的无限制字段不被 explicitNulls=false 丢弃
        if (limits != null) put("limits", limits.toJsonObject())
        if (channels != null) {
            put("channels", ModelJson.encodeToJsonElement(BotChannelsConfigSerializer, channels))
        }
        if (roleMarkdown != null) put("roleMarkdown", roleMarkdown)
        if (createdBy != null) put("createdBy", ModelJson.encodeToJsonElement(BotCreatedBy.serializer(), createdBy))
        if (chatLevel != null) put("chatLevel", chatLevel.rawValue)
    }
}

/** Partial update payload for `bots.update` supporting explicit null clearing for model and effort. */
data class BotChanges(
    val name: String? = null,
    val handle: String? = null,
    val description: String? = null,
    val avatar: BotAvatar? = null,
    val agentId: String? = null,
    val model: String? = null,
    val effort: String? = null,
    val clearModel: Boolean = false,
    val clearEffort: Boolean = false,
    val grants: List<BotGrant>? = null,
    val authorizedHosts: List<BotAuthorizedHost>? = null,
    val unassignedTargetPolicy: BotUnassignedTargetPolicy? = null,
    val targetMode: BotTargetMode? = null,
    val targets: List<BotTargetRef>? = null,
    val scope: PermissionScope? = null,
    val ownerPermissionMode: String? = null,
    val limits: BotLimits? = null,
    val channels: BotChannelsConfig? = null,
    val roleMarkdown: String? = null,
    val paused: Boolean? = null,
    val chatLevel: BotGrantLevel? = null,
    val notify: BotNotify? = null,
    val collab: BotCollab? = null,
    val expectedRoleHash: String? = null,
) {
    /** Encodes only populated keys accepted by the host `bots.update` validator. */
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (name != null) put("name", name)
        if (handle != null) put("handle", handle)
        if (description != null) put("description", description)
        if (avatar != null) put("avatar", ModelJson.encodeToJsonElement(BotAvatar.serializer(), avatar))
        if (agentId != null) put("agentId", agentId)
        if (clearModel) {
            put("model", JsonNull)
        } else {
            model?.takeIf { it.isNotBlank() }?.let { put("model", it) }
        }
        if (clearEffort) {
            put("effort", JsonNull)
        } else {
            effort?.takeIf { it.isNotBlank() }?.let { put("effort", it) }
        }
        if (grants != null) {
            put("grants", buildJsonArray { grants.forEach { add(it.toJsonObject()) } })
        }
        if (authorizedHosts != null) {
            put("authorizedHosts", buildJsonArray { authorizedHosts.forEach { add(it.toJsonObject()) } })
        }
        if (unassignedTargetPolicy != null) put("unassignedTargetPolicy", unassignedTargetPolicy.rawValue)
        if (targetMode != null) put("targetMode", targetMode.rawValue)
        if (targets != null) {
            put("targets", buildJsonArray { targets.forEach { add(it.toJsonObject()) } })
        }
        if (scope != null) put("scope", ModelJson.encodeToJsonElement(PermissionScope.serializer(), scope))
        if (ownerPermissionMode != null) put("ownerPermissionMode", ownerPermissionMode)
        // 显式写入 JsonNull，确保传给宿主机的无限制字段不被 explicitNulls=false 丢弃
        if (limits != null) put("limits", limits.toJsonObject())
        if (channels != null) {
            put("channels", ModelJson.encodeToJsonElement(BotChannelsConfigSerializer, channels))
        }
        if (roleMarkdown != null) {
            put("roleMarkdown", roleMarkdown)
            if (expectedRoleHash != null) put("expectedRoleHash", expectedRoleHash)
        }
        if (paused != null) put("paused", paused)
        if (chatLevel != null) put("chatLevel", chatLevel.rawValue)
        if (notify != null) put("notify", ModelJson.encodeToJsonElement(BotNotify.serializer(), notify))
        if (collab != null) put("collab", ModelJson.encodeToJsonElement(BotCollab.serializer(), collab))
    }
}

/** Single managed project entry reported by `bots.listTargets`. */
@Serializable
data class BotHostProject(
    val path: String,
    val name: String = "",
)

/** Available agent summary on a local or paired computer target. */
@Serializable
data class BotHostAgent(
    val id: String,
    val name: String = "",
    val ready: Boolean = false,
    val mcp: Boolean = false,
)

/** Live load snapshot for a computer target reported by `bots.listTargets`. */
@Serializable
data class BotHostLoad(
    val cpuPct: Double? = null,
    val memPct: Double? = null,
    val workingSessions: Int = 0,
)

/** Local or paired computer target with its discoverable projects (`bots.listTargets`). */
@Serializable
data class BotHostTarget(
    val hostId: String? = null,
    val name: String = "",
    val platform: String = "darwin",
    val online: Boolean = false,
    @SerialName("self")
    val isSelf: Boolean = false,
    val projects: List<BotHostProject> = emptyList(),
    val extraFolders: List<BotAuthorizedFolder>? = null,
    val agents: List<BotHostAgent> = emptyList(),
    val load: BotHostLoad? = null,
) {
    val stableId: String get() = hostId ?: "__self__"
}

/** Lifecycle status of a Bot dispatch or offline pending work request. */
@Serializable(with = BotRequestStatusSerializer::class)
sealed class BotRequestStatus {
    data object Received : BotRequestStatus()
    data object Queued : BotRequestStatus()
    data object WaitingHost : BotRequestStatus()
    data object Running : BotRequestStatus()
    data object WaitingUser : BotRequestStatus()
    data object ApprovalTimeout : BotRequestStatus()
    data object Delivered : BotRequestStatus()
    data object Failed : BotRequestStatus()
    data object Cancelled : BotRequestStatus()
    data object Expired : BotRequestStatus()
    data class Other(val value: String) : BotRequestStatus()

    val rawValue: String
        get() = when (this) {
            Received -> "received"
            Queued -> "queued"
            WaitingHost -> "waiting_host"
            Running -> "running"
            WaitingUser -> "waiting_user"
            ApprovalTimeout -> "approval_timeout"
            Delivered -> "delivered"
            Failed -> "failed"
            Cancelled -> "cancelled"
            Expired -> "expired"
            is Other -> value
        }

    /** True while this request occupies one of the Bot's concurrency slots. */
    val holdsSlot: Boolean
        get() = this == Running || this == WaitingUser

    /** True while the request is actively executing or waiting for user approval. */
    val isWorking: Boolean
        get() = this == Received || this == Queued || this == Running || this == WaitingUser

    /** True once the request has reached an end state. */
    val isTerminal: Boolean
        get() = this == Delivered || this == Failed || this == Cancelled || this == Expired

    companion object {
        fun fromRaw(raw: String?): BotRequestStatus = when (raw) {
            "received" -> Received
            "queued" -> Queued
            "waiting_host" -> WaitingHost
            "running" -> Running
            "waiting_user" -> WaitingUser
            "approval_timeout" -> ApprovalTimeout
            "delivered" -> Delivered
            "failed" -> Failed
            "cancelled" -> Cancelled
            "expired" -> Expired
            else -> Other(raw ?: "")
        }
    }
}

private object BotRequestStatusSerializer : KSerializer<BotRequestStatus> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotRequestStatus", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotRequestStatus) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotRequestStatus =
        BotRequestStatus.fromRaw(decoder.decodeString())
}

/** Trigger origin for a Bot request or external work thread. */
@Serializable(with = BotRequestSourceKindSerializer::class)
sealed class BotRequestSourceKind {
    data object Main : BotRequestSourceKind()
    data object Mention : BotRequestSourceKind()
    data object Handoff : BotRequestSourceKind()
    data object Channel : BotRequestSourceKind()
    data object Routine : BotRequestSourceKind()
    data object Webhook : BotRequestSourceKind()
    data class Other(val value: String) : BotRequestSourceKind()

    val rawValue: String
        get() = when (this) {
            Main -> "main"
            Mention -> "mention"
            Handoff -> "handoff"
            Channel -> "channel"
            Routine -> "routine"
            Webhook -> "webhook"
            is Other -> value
        }

    /** True when triggered by an external channel plugin, webhook, or scheduled routine rather than in-app chat. */
    val isExternal: Boolean
        get() = when (this) {
            Channel, Routine, Webhook -> true
            is Other -> value.isNotEmpty()
            Main, Mention, Handoff -> false
        }

    companion object {
        fun fromRaw(raw: String?): BotRequestSourceKind = when (raw) {
            "main" -> Main
            "mention" -> Mention
            "handoff" -> Handoff
            "channel" -> Channel
            "routine" -> Routine
            "webhook" -> Webhook
            else -> Other(raw ?: "main")
        }
    }
}

private object BotRequestSourceKindSerializer : KSerializer<BotRequestSourceKind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotRequestSourceKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotRequestSourceKind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotRequestSourceKind =
        BotRequestSourceKind.fromRaw(decoder.decodeString())
}

/** Provenance metadata attached to a Bot request for UI badges and external reply routing. */
@Serializable
data class BotRequestSource(
    val kind: BotRequestSourceKind = BotRequestSourceKind.Main,
    val sessionId: String? = null,
    val hostId: String? = null,
    val channelKey: String? = null,
    val channelTitle: String? = null,
    val channelShortLabel: String? = null,
    val deliveryId: String? = null,
    val chatId: String? = null,
    val threadId: String? = null,
    val messageId: String? = null,
    val senderLabel: String? = null,
    val webhookId: String? = null,
    val webhookKey: String? = null,
    val handoffId: String? = null,
    val routineId: String? = null,
    val runId: String? = null,
    val asked: String? = null,
    val externalUrl: String? = null,
    val repliedAt: Double? = null,
) {
    /** Compact external channel badge text supplied by the originating channel plugin. */
    val badgeLabel: String?
        get() = channelShortLabel?.trim()?.takeIf { it.isNotEmpty() }
            ?: channelTitle?.trim()?.takeIf { it.isNotEmpty() }
}

/** Single dispatched work session or offline pending item tracked in the Home Host ledger. */
@Serializable
data class BotRequest(
    val id: String,
    val botId: String,
    val title: String = "",
    val prompt: String = "",
    val source: BotRequestSource = BotRequestSource(),
    val targetHostId: String? = null,
    val targetHostName: String = "",
    val targetPlatform: String = "darwin",
    val projectPath: String = "",
    val projectName: String = "",
    val extraFolder: Boolean? = null,
    val folderAccess: BotFolderAccess? = null,
    val workspace: Boolean? = null,
    val parentRequestId: String? = null,
    val handedOff: Boolean? = null,
    val handoffChain: List<String>? = null,
    val handoffOrigin: String? = null,
    val agentId: String = "claude-code",
    val model: String? = null,
    val effort: String? = null,
    val scope: PermissionScope = PermissionScope.STANDARD,
    val permissionMode: String? = null,
    val level: BotGrantLevel? = null,
    val worktree: Boolean = false,
    val branch: String? = null,
    val sessionId: String? = null,
    val status: BotRequestStatus = BotRequestStatus.Queued,
    val summary: String? = null,
    val error: String? = null,
    val dedupKey: String? = null,
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val startedAt: Double? = null,
    val endedAt: Double? = null,
    val archivedAt: Double? = null,
    val workedMs: Double? = null,
    val waitingSince: Double? = null,
    val waitingUserSince: Double? = null,
    val askedAt: Double? = null,
    val releasedAt: Double? = null,
    val cutAt: Double? = null,
    val reconnectedAt: Double? = null,
    val interruptions: Int? = null,
    val taskId: String? = null,
    val attempt: Int? = null,
    val supersededBy: String? = null,
    val waitsFor: String? = null,
    val waitsForWriter: Boolean? = null,
    val queuedSince: Double? = null,
    val queueAt: Double? = null,
    val inPlace: Boolean? = null,
    val waitingTitle: String? = null,
    val escalatedEntryId: String? = null,
    val escalatedSessionId: String? = null,
    val delivery: BotDelivery? = null,
) {
    /** Queue ordering key (smaller appears earlier; `moveToFront` assigns a smaller `queueAt`). */
    val queueOrderKey: Double get() = queueAt ?: createdAt

    /** Task grouping identifier shared across retries of the same logical work item. */
    val groupTaskId: String get() = taskId ?: id

    companion object {
        /**
         * Collapses multiple attempts of the same task into a single primary row (latest attempt)
         * plus an `earlier[latest.id]` map sorted newest-attempt-first.
         */
        fun groupedAttempts(requests: List<BotRequest>): Pair<List<BotRequest>, Map<String, List<BotRequest>>> {
            val byTask = LinkedHashMap<String, MutableList<BotRequest>>()
            for (req in requests) {
                byTask.getOrPut(req.groupTaskId) { mutableListOf() }.add(req)
            }
            val rows = mutableListOf<BotRequest>()
            val earlier = LinkedHashMap<String, List<BotRequest>>()
            for (req in requests) {
                val group = byTask[req.groupTaskId] ?: continue
                val latest = group.firstOrNull { it.supersededBy == null } ?: group.last()
                if (latest.id != req.id) continue
                rows += req
                val rest = group.filter { it.id != latest.id }
                    .sortedByDescending { it.attempt ?: 1 }
                if (rest.isNotEmpty()) earlier[req.id] = rest
            }
            return rows to earlier
        }
    }
}

/** Bot ownership metadata carried on SessionSummary and SessionView. */
@Serializable
data class BotSessionRef(
    val botId: String,
    val role: Role = Role.WORK,
    val requestId: String? = null,
    val homeHostId: String? = null,
    val botName: String? = null,
    val botHandle: String? = null,
    val sourceKind: BotRequestSourceKind? = null,
    val channelShortLabel: String? = null,
    val channelTitle: String? = null,
) {
    val badgeLabel: String?
        get() = channelShortLabel?.takeIf { it.isNotBlank() }
            ?: channelTitle?.takeIf { it.isNotBlank() }

    @Serializable(with = BotSessionRoleSerializer::class)
    enum class Role(val rawValue: String) {
        MAIN("main"),
        WORK("work");

        companion object {
            fun fromRaw(raw: String?): Role =
                entries.firstOrNull { it.rawValue == raw } ?: WORK
        }
    }
}

private object BotSessionRoleSerializer : KSerializer<BotSessionRef.Role> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotSessionRole", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotSessionRef.Role) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotSessionRef.Role =
        BotSessionRef.Role.fromRaw(decoder.decodeString())
}

/** Response payload for bots.list. */
@Serializable
data class BotList(
    val bots: List<BotView> = emptyList(),
    val requests: List<BotRequest> = emptyList(),
    val channels: List<BotChannelView> = emptyList(),
) {
    companion object {
        val EMPTY: BotList = BotList()
    }
}

/** Result returned by bots.sendMain and bots.sendChat. */
@Serializable
data class BotSendMainResult(
    val sessionId: String,
    val bot: BotView,
)

/** Result returned by bots.handoff when handing off a session message to a Bot. */
@Serializable
data class BotHandoffResult(
    val botSessionId: String,
    val entryId: String,
)

// ============================================================================
// Thread entries for Bot dispatches, handoffs, and self-management cards
// ============================================================================

/** Dispatch card inside a Bot's main conversation tracking a local or cross-computer session. */
@Serializable
data class BotDispatchEntry(
    val id: String,
    val requestId: String,
    val botId: String,
    val title: String = "",
    val targetHostId: String? = null,
    val targetHostName: String = "",
    val targetPlatform: String = "darwin",
    val projectPath: String = "",
    val projectName: String = "",
    val agentId: String = "claude-code",
    val model: String? = null,
    val branch: String? = null,
    val scope: PermissionScope = PermissionScope.STANDARD,
    val sessionId: String? = null,
    val status: BotRequestStatus = BotRequestStatus.Queued,
    val sourceKind: BotRequestSourceKind? = null,
    val sourceLabel: String? = null,
    val repliedAt: Double? = null,
    val summary: String? = null,
    val error: String? = null,
    val after: String? = null,
)

/** Lightweight inline row inside a normal session showing an @Bot handoff and its summary. */
@Serializable
data class BotHandoffEntry(
    val id: String,
    val botId: String,
    val botName: String = "",
    val botHandle: String = "",
    val botSessionId: String? = null,
    val prompt: String = "",
    val status: Status = Status.SENT,
    val summary: String? = null,
    val dispatches: List<BotHandoffDispatchRef>? = null,
    val fromBot: Boolean? = null,
    val title: String? = null,
    val endedAt: Double? = null,
    val after: String? = null,
) {
    @Serializable(with = BotHandoffStatusSerializer::class)
    enum class Status(val rawValue: String) {
        SENT("sent"),
        COMPLETED("completed"),
        FAILED("failed");

        companion object {
            fun fromRaw(raw: String?): Status =
                entries.firstOrNull { it.rawValue == raw } ?: SENT
        }
    }
}

private object BotHandoffStatusSerializer : KSerializer<BotHandoffEntry.Status> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotHandoffStatus", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotHandoffEntry.Status) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotHandoffEntry.Status =
        BotHandoffEntry.Status.fromRaw(decoder.decodeString())
}

/** Confirmation card proposed by an agent to create, update, or delete a Bot or edit ROLE.md. */
@Serializable
data class BotChangeEntry(
    val id: String,
    val action: Action,
    val botId: String? = null,
    val bot: CardFields,
    val before: CardFields? = null,
    val sessions: Int? = null,
    val proposer: BotProposerInfo? = null,
    val expiresAt: Double = 0.0,
    val outcome: Outcome? = null,
    val device: FromDevice? = null,
    val after: String? = null,
) {
    @Serializable(with = BotChangeActionSerializer::class)
    enum class Action(val rawValue: String) {
        CREATE("create"),
        UPDATE("update"),
        DELETE("delete"),
        ROLE_EDIT("role_edit");

        companion object {
            fun fromRaw(raw: String?): Action =
                entries.firstOrNull { it.rawValue == raw } ?: UPDATE
        }
    }

    enum class Decision(val rawValue: String) {
        CONFIRM("confirm"),
        DECLINE("decline"),
    }

    @Serializable
    data class CardFields(
        val name: String = "",
        val handle: String = "",
        val description: String = "",
        val avatar: BotAvatar = BotAvatar.DEFAULT,
        val agentId: String = "claude-code",
        val model: String? = null,
        val effort: String? = null,
        @Serializable(with = TolerantBotGrantListSerializer::class)
        val grants: List<BotGrant>? = null,
        val authorizedHosts: List<BotAuthorizedHost>? = null,
        val targets: List<BotTargetRef> = emptyList(),
        val scope: PermissionScope = PermissionScope.STANDARD,
        val limits: BotLimits = BotLimits.STANDARD,
        val roleMarkdown: String? = null,
        val keepSessions: Boolean? = null,
    )

    @Serializable(with = BotChangeOutcomeSerializer::class)
    sealed class Outcome {
        data class Done(val botId: String) : Outcome()
        data object Declined : Outcome()
        data object Expired : Outcome()
        data object Ended : Outcome()
        data class Failed(val message: String) : Outcome()
    }
}

private object BotChangeActionSerializer : KSerializer<BotChangeEntry.Action> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotChangeAction", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotChangeEntry.Action) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotChangeEntry.Action =
        BotChangeEntry.Action.fromRaw(decoder.decodeString())
}

private object BotChangeOutcomeSerializer : KSerializer<BotChangeEntry.Outcome> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotChangeOutcome")

    override fun serialize(encoder: Encoder, value: BotChangeEntry.Outcome) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotChangeOutcome supports JSON encoding only")
        val obj = when (value) {
            is BotChangeEntry.Outcome.Done -> buildJsonObject {
                put("kind", "done")
                put("botId", value.botId)
            }
            BotChangeEntry.Outcome.Declined -> buildJsonObject { put("kind", "declined") }
            BotChangeEntry.Outcome.Expired -> buildJsonObject { put("kind", "expired") }
            BotChangeEntry.Outcome.Ended -> buildJsonObject { put("kind", "ended") }
            is BotChangeEntry.Outcome.Failed -> buildJsonObject {
                put("kind", "failed")
                put("message", value.message)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BotChangeEntry.Outcome {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotChangeOutcome supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("BotChangeOutcome must be a JSON object")
        return when (obj.str("kind")) {
            "done" -> BotChangeEntry.Outcome.Done(botId = obj.str("botId") ?: "")
            "declined" -> BotChangeEntry.Outcome.Declined
            "expired" -> BotChangeEntry.Outcome.Expired
            "ended" -> BotChangeEntry.Outcome.Ended
            "failed" -> BotChangeEntry.Outcome.Failed(message = obj.str("message") ?: "")
            else -> BotChangeEntry.Outcome.Ended
        }
    }
}
