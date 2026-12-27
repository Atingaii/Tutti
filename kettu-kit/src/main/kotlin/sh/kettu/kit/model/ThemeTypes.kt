package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.util.Base64
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

// Theme package format 1 and format 2 wire models, constants, Marketplace theme summary,
// and pure CSS color + safe gradient fallback parser matching desktop `src/shared/themes.ts`
// and `src/shared/market-publish.ts`.

object KettuThemeConstants {
    const val FORMAT_V1 = 1
    const val FORMAT_V2 = 2
    const val BUILTIN_ID = "kettu"
    const val MAX_BYTES = 256 * 1024
    const val MAX_PACKAGE_BYTES = 25 * 1024 * 1024
    const val MAX_PACKAGE_FILES = 500
    const val MAX_CSS_BYTES = 512 * 1024
    const val MAX_IMAGE_BYTES = 5 * 1024 * 1024
    const val MAX_SVG_BYTES = 512 * 1024
    const val MAX_VIDEO_BYTES = 15 * 1024 * 1024
    const val MAX_FONT_BYTES = 4 * 1024 * 1024
    const val MAX_AUDIO_BYTES = 2 * 1024 * 1024
    const val MAX_CODE_BYTES = 512 * 1024
    const val MAX_OPTIONS = 8
    const val MAX_OPTION_CHOICES = 12

    /** Tokens drawn in Marketplace theme preview cards (`PREVIEW_TOKENS`). */
    val previewTokens: List<String> = listOf(
        "bg-app",
        "bg-sidebar",
        "bg-surface",
        "bg-subtle",
        "bg-selected",
        "border-default",
        "border-subtle",
        "border-strong",
        "primary-from",
        "primary-to",
    )

    /**
     * Color tokens a theme may override (`THEME_TOKENS`). Brand marks and agent brand colors
     * are intentionally excluded so Kettu and agent marks remain protected.
     */
    val knownColorTokens: Set<String> = setOf(
        "bg-app", "bg-sidebar", "bg-surface", "bg-subtle", "bg-code-inline", "bg-code-block",
        "bg-hover", "bg-selected", "bg-raised", "queue-back",
        "border-default", "border-subtle", "border-strong",
        "text-primary", "text-secondary", "text-tertiary", "text-placeholder", "text-disabled",
        "icon-default", "attention", "attention-dot", "danger", "success", "merged", "info", "warning",
        "link", "link-hover",
        "danger-tint", "danger-border", "success-tint", "info-tint", "warning-tint", "info-tint-hover",
        "focus", "selection", "edit-ring", "edit-selection",
        "primary-from", "primary-to", "primary-hover-from", "primary-hover-to",
        "primary-ring", "primary-highlight", "primary-foreground",
        "switch-on", "switch-thumb", "track", "control-on", "send",
        "scrollbar-thumb", "scrim", "viewer-scrim",
        "toast", "toast-foreground", "toast-success", "toast-warning", "toast-info", "toast-muted",
        "tooltip-bg", "tooltip-fg", "tooltip-border", "mark", "checker",
        "agent-opencode", "agent-pi", "agent-other",
        "heat-hue", "heat-0",
        "context-1", "context-2", "context-3", "context-4", "context-5", "context-6", "context-7",
        "limit-ok", "limit-warn", "limit-bad",
        "usage-green", "usage-blue", "usage-orange", "usage-red",
        "syntax-keyword", "syntax-string", "syntax-number", "syntax-function", "syntax-type", "syntax-comment",
        "diff-add", "diff-add-word", "diff-del", "diff-del-word",
        "code-success", "code-danger", "code-inline",
        "terminal-background", "terminal-foreground", "terminal-cursor", "terminal-selection",
        "ansi-black", "ansi-red", "ansi-green", "ansi-yellow", "ansi-blue", "ansi-magenta", "ansi-cyan", "ansi-white",
        "ansi-bright-black", "ansi-bright-red", "ansi-bright-green", "ansi-bright-yellow",
        "ansi-bright-blue", "ansi-bright-magenta", "ansi-bright-cyan", "ansi-bright-white",
        "message-user-bg", "message-user-fg", "message-user-border",
        "message-agent-bg", "message-agent-fg", "message-agent-border",
        "link-underline-color", "link-underline-hover-color", "link-icon-bg",
        "code-block-header-bg", "code-block-header-fg", "code-block-border",
        "composer-bg", "composer-tray-bg", "composer-border", "composer-fg", "composer-send-bg", "composer-send-fg",
        "sidebar-item-fg", "sidebar-item-hover-bg", "sidebar-item-hover-fg",
        "sidebar-item-active-bg", "sidebar-item-active-fg", "sidebar-group-fg",
        "tab-track-bg", "tab-bg", "tab-fg", "tab-hover-bg", "tab-hover-fg", "tab-active-bg", "tab-active-fg",
        "tab-indicator",
        "button-secondary-bg", "button-secondary-fg", "button-secondary-hover-bg",
        "button-outline-bg", "button-outline-fg", "button-outline-border",
        "button-ghost-fg", "button-ghost-hover-bg",
        "button-destructive-bg", "button-destructive-fg",
        "switch-off", "scrollbar-thumb-hover", "scrollbar-track",
        "subagent-bg", "subagent-border", "subagent-done", "subagent-done-bg", "subagent-done-border",
        "subagent-stopped", "subagent-stopped-bg", "subagent-stopped-border",
        "subagent-failed", "subagent-failed-bg", "subagent-failed-border",
        "status-dot-running", "status-dot-active", "status-dot-waiting", "status-dot-done",
        "status-dot-error", "status-dot-warning", "status-dot-idle", "status-dot-live", "status-dot-unread",
    )

    /** Background color tokens that also accept safe CSS gradients in format 2 themes. */
    val backgroundColorTokens: Set<String> = setOf(
        "bg-app", "bg-sidebar", "bg-surface", "bg-subtle", "bg-code-inline", "bg-code-block",
        "bg-hover", "bg-selected", "bg-raised", "queue-back", "tooltip-bg", "toast", "scrim", "viewer-scrim",
    )

    /** Fallback token derivation order matching desktop `THEME_FALLBACKS`. */
    val fallbacks: List<Pair<String, String>> = listOf(
        "primary-to" to "primary-from",
        "primary-hover-from" to "primary-from",
        "primary-hover-to" to "primary-to",
        "primary-foreground" to "bg-surface",
        "bg-raised" to "bg-surface",
        "track" to "border-default",
        "control-on" to "attention",
        "switch-on" to "control-on",
        "send" to "control-on",
        "code-success" to "success",
        "code-danger" to "danger",
        "code-inline" to "text-primary",
        "message-user-bg" to "bg-hover",
        "message-user-fg" to "text-primary",
        "message-agent-fg" to "text-primary",
        "link-underline-color" to "border-strong",
        "link-underline-hover-color" to "link-hover",
        "code-block-header-fg" to "text-secondary",
        "composer-bg" to "bg-surface",
        "composer-tray-bg" to "bg-subtle",
        "composer-border" to "border-subtle",
        "composer-fg" to "text-primary",
        "composer-send-bg" to "primary-from",
        "composer-send-fg" to "primary-foreground",
        "sidebar-item-fg" to "text-secondary",
        "sidebar-item-hover-bg" to "bg-hover",
        "sidebar-item-hover-fg" to "text-primary",
        "sidebar-item-active-bg" to "bg-selected",
        "sidebar-item-active-fg" to "text-primary",
        "sidebar-group-fg" to "text-disabled",
        "tab-track-bg" to "bg-hover",
        "tab-fg" to "text-secondary",
        "tab-hover-bg" to "bg-hover",
        "tab-hover-fg" to "text-primary",
        "tab-active-bg" to "bg-app",
        "tab-active-fg" to "text-primary",
        "tab-indicator" to "text-primary",
        "button-secondary-bg" to "bg-subtle",
        "button-secondary-fg" to "text-primary",
        "button-secondary-hover-bg" to "bg-hover",
        "button-outline-bg" to "bg-surface",
        "button-outline-fg" to "text-primary",
        "button-outline-border" to "border-default",
        "button-ghost-fg" to "text-secondary",
        "button-ghost-hover-bg" to "bg-hover",
        "button-destructive-bg" to "danger",
        "button-destructive-fg" to "bg-surface",
        "switch-off" to "track",
        "scrollbar-thumb-hover" to "scrollbar-thumb",
        "subagent-bg" to "bg-surface",
        "subagent-border" to "border-subtle",
        "subagent-done" to "success",
        "subagent-done-border" to "border-subtle",
        "subagent-stopped" to "text-tertiary",
        "subagent-stopped-border" to "border-subtle",
        "subagent-failed" to "danger",
        "subagent-failed-border" to "border-subtle",
        "status-dot-running" to "control-on",
        "status-dot-active" to "send",
        "status-dot-waiting" to "attention-dot",
        "status-dot-done" to "success",
        "status-dot-error" to "danger",
        "status-dot-warning" to "warning",
        "status-dot-idle" to "border-strong",
        "status-dot-live" to "success",
        "status-dot-unread" to "control-on",
    )

    val bundledUiFonts: Set<String> = setOf("system", "inter", "source-serif-4", "jetbrains-mono")
    val bundledProseFonts: Set<String> = setOf("system", "inter", "source-serif-4", "jetbrains-mono")
    val bundledCodeFonts: Set<String> = setOf("system", "jetbrains-mono")
}

/** Color mode supported by a Kettu theme variant. */
@Serializable
enum class KettuThemeMode(val wireValue: String) {
    @SerialName("light")
    LIGHT("light"),

    @SerialName("dark")
    DARK("dark");

    companion object {
        fun fromWire(value: String?): KettuThemeMode? = when (value?.lowercase(Locale.ROOT)) {
            "light" -> LIGHT
            "dark" -> DARK
            else -> null
        }
    }
}

/** Regions that may define a theme background image or overlay. */
@Serializable
enum class KettuThemeBackgroundRegion(val wireValue: String) {
    @SerialName("window")
    WINDOW("window"),

    @SerialName("sidebar")
    SIDEBAR("sidebar"),

    @SerialName("thread")
    THREAD("thread"),

    @SerialName("composer")
    COMPOSER("composer");

    companion object {
        fun fromWire(value: String?): KettuThemeBackgroundRegion? = when (value) {
            "window" -> WINDOW
            "sidebar" -> SIDEBAR
            "thread" -> THREAD
            "composer" -> COMPOSER
            else -> null
        }
    }
}

/** Image scaling mode for a theme background. */
@Serializable
enum class KettuThemeBackgroundFit(val wireValue: String) {
    @SerialName("cover")
    COVER("cover"),

    @SerialName("contain")
    CONTAIN("contain"),

    @SerialName("fill")
    FILL("fill"),

    @SerialName("tile")
    TILE("tile");

    companion object {
        fun fromWire(value: String?): KettuThemeBackgroundFit? = when (value?.lowercase(Locale.ROOT)) {
            "cover" -> COVER
            "contain" -> CONTAIN
            "fill" -> FILL
            "tile" -> TILE
            else -> null
        }
    }
}

/** Notification sound scenarios a format 2 theme package may customize. */
@Serializable
enum class KettuNotificationSoundScenario(val wireValue: String) {
    @SerialName("approval")
    APPROVAL("approval"),

    @SerialName("turnEnded")
    TURN_ENDED("turnEnded"),

    @SerialName("bot")
    BOT("bot"),

    @SerialName("subtask")
    SUBTASK("subtask"),

    @SerialName("error")
    ERROR("error");

    companion object {
        fun fromWire(value: String?): KettuNotificationSoundScenario? = when (value) {
            "approval" -> APPROVAL
            "turnEnded" -> TURN_ENDED
            "bot" -> BOT
            "subtask" -> SUBTASK
            "error" -> ERROR
            else -> null
        }
    }
}

/** A non-color token value in `tokens`: numeric length/number or string (such as `"12px"` or enum). */
@Serializable(with = KettuThemeTokenValueSerializer::class)
sealed class KettuThemeTokenValue {
    data class Number(val value: Double) : KettuThemeTokenValue()
    data class Text(val value: String) : KettuThemeTokenValue()

    /** Parses a CSS px length or bare number (e.g. `12`, `"12px"`, `"0"`). */
    val lengthPx: Double?
        get() = when (this) {
            is Number -> value.takeIf { it.isFinite() }
            is Text -> {
                val trimmed = value.trim()
                if (trimmed == "0") {
                    0.0
                } else if (trimmed.endsWith("px", ignoreCase = true)) {
                    trimmed.dropLast(2).trim().toDoubleOrNull()?.takeIf { it.isFinite() }
                } else {
                    trimmed.toDoubleOrNull()?.takeIf { it.isFinite() }
                }
            }
        }

    /** Returns numeric value when encoded as a number or numeric string. */
    val numericValue: Double?
        get() = when (this) {
            is Number -> value.takeIf { it.isFinite() }
            is Text -> value.trim().toDoubleOrNull()?.takeIf { it.isFinite() }
        }

    val textValue: String?
        get() = (this as? Text)?.value
}

private object KettuThemeTokenValueSerializer : KSerializer<KettuThemeTokenValue> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeTokenValue", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeTokenValue) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeTokenValue requires JSON")
        val prim = when (value) {
            is KettuThemeTokenValue.Number -> {
                val asLong = value.value.toLong()
                if (asLong.toDouble() == value.value) JsonPrimitive(asLong) else JsonPrimitive(value.value)
            }
            is KettuThemeTokenValue.Text -> JsonPrimitive(value.value)
        }
        jsonEncoder.encodeJsonElement(prim)
    }

    override fun deserialize(decoder: Decoder): KettuThemeTokenValue {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeTokenValue requires JSON")
        val el = jsonDecoder.decodeJsonElement()
        val prim = el as? JsonPrimitive
            ?: throw SerializationException("Expected number or string token value")
        if (prim.isString) return KettuThemeTokenValue.Text(prim.content)
        val num = prim.doubleOrNull ?: prim.longOrNull?.toDouble()
            ?: throw SerializationException("Expected finite numeric token value")
        if (!num.isFinite()) throw SerializationException("Token value must be finite")
        return KettuThemeTokenValue.Number(num)
    }
}

/** Package-bundled font face declaration in format 2 `fonts.faces`. */
@Serializable
data class KettuThemeFontFace(
    val family: String,
    /** Package-relative font path under `assets/` (`.woff2`, `.ttf`, or `.otf`). */
    val src: String,
    val weight: String? = null,
    val style: String? = null,
)

@Serializable
data class KettuThemeFonts(
    val ui: String? = null,
    val prose: String? = null,
    val code: String? = null,
    val heading: String? = null,
    val faces: List<KettuThemeFontFace>? = null,
)

/** Image or video background configuration for a surface region. */
@Serializable
data class KettuThemeBackground(
    val src: String,
    val fit: KettuThemeBackgroundFit? = null,
    val position: String? = null,
    val overlay: String? = null,
    val overlayOpacity: Double? = null,
    val blur: Double? = null,
    val opacity: Double? = null,
)

/** Desktop window translucency/vibrancy settings (decoded and cleanly ignored on Android). */
@Serializable
data class KettuThemeWindowStyle(
    val material: String? = null,
    val opacity: Double? = null,
)

/** Desktop icon overrides (decoded and cleanly ignored on Android). */
@Serializable
data class KettuThemeIcons(
    val app: String? = null,
    val tray: String? = null,
    val ui: Map<String, String>? = null,
    val files: Map<String, String>? = null,
    val folders: Map<String, String>? = null,
)

// ============================================================================
// Format 2 Declarative Theme Options (`options` in theme.json)
// ============================================================================

/** Localized option text: either a single plain string or a locale-keyed map (`{ "en": ..., "zh-CN": ... }`). */
@Serializable(with = KettuThemeLocalizedTextSerializer::class)
sealed class KettuThemeLocalizedText {
    data class Plain(val text: String) : KettuThemeLocalizedText()
    data class Localized(val locales: Map<String, String>) : KettuThemeLocalizedText()

    /** Resolves localized text for the active UI [locale] with language-prefix and English fallbacks. */
    fun resolve(locale: String): String = when (this) {
        is Plain -> text
        is Localized -> {
            locales[locale]?.takeIf { it.isNotEmpty() }
                ?: run {
                    val normalized = locale.replace('_', '-')
                    locales[normalized]?.takeIf { it.isNotEmpty() }
                        ?: run {
                            val lang = normalized.substringBefore('-').lowercase(Locale.ROOT)
                            if (lang.isNotEmpty()) {
                                locales[lang]?.takeIf { it.isNotEmpty() }
                                    ?: locales.entries.firstOrNull { (k, v) ->
                                        k.replace('_', '-').lowercase(Locale.ROOT).startsWith("$lang-") && v.isNotEmpty()
                                    }?.value
                            } else {
                                null
                            }
                        }
                }
                ?: locales["en"]?.takeIf { it.isNotEmpty() }
                ?: locales["zh-CN"]?.takeIf { it.isNotEmpty() }
                ?: locales.values.firstOrNull { it.isNotEmpty() }
                ?: ""
        }
    }
}

private object KettuThemeLocalizedTextSerializer : KSerializer<KettuThemeLocalizedText> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeLocalizedText", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeLocalizedText) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeLocalizedText requires JSON")
        val el: JsonElement = when (value) {
            is KettuThemeLocalizedText.Plain -> JsonPrimitive(value.text)
            is KettuThemeLocalizedText.Localized -> buildJsonObject {
                value.locales.forEach { (k, v) -> put(k, v) }
            }
        }
        jsonEncoder.encodeJsonElement(el)
    }

    override fun deserialize(decoder: Decoder): KettuThemeLocalizedText {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeLocalizedText requires JSON")
        return when (val el = jsonDecoder.decodeJsonElement()) {
            is JsonPrimitive -> {
                if (!el.isString) throw SerializationException("Expected string or localized map")
                KettuThemeLocalizedText.Plain(el.content)
            }
            is JsonObject -> {
                val map = LinkedHashMap<String, String>(el.size)
                for ((k, v) in el) {
                    val p = v as? JsonPrimitive
                    if (p != null && p.isString) map[k] = p.content
                }
                KettuThemeLocalizedText.Localized(map)
            }
            else -> throw SerializationException("Expected string or localized map")
        }
    }
}

/** Optional swatch color dot shown next to a `choice` option value (single or light/dark pair). */
@Serializable(with = KettuThemeOptionSwatchSerializer::class)
sealed class KettuThemeOptionSwatch {
    data class Single(val color: String) : KettuThemeOptionSwatch()
    data class Dual(val light: String, val dark: String) : KettuThemeOptionSwatch()

    fun colorFor(mode: KettuThemeMode): String = when (this) {
        is Single -> color
        is Dual -> if (mode == KettuThemeMode.DARK) dark else light
    }
}

private object KettuThemeOptionSwatchSerializer : KSerializer<KettuThemeOptionSwatch> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeOptionSwatch", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeOptionSwatch) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeOptionSwatch requires JSON")
        val el: JsonElement = when (value) {
            is KettuThemeOptionSwatch.Single -> JsonPrimitive(value.color)
            is KettuThemeOptionSwatch.Dual -> buildJsonObject {
                put("light", value.light)
                put("dark", value.dark)
            }
        }
        jsonEncoder.encodeJsonElement(el)
    }

    override fun deserialize(decoder: Decoder): KettuThemeOptionSwatch {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeOptionSwatch requires JSON")
        return when (val el = jsonDecoder.decodeJsonElement()) {
            is JsonPrimitive -> {
                if (!el.isString) throw SerializationException("Expected swatch string or {light,dark}")
                KettuThemeOptionSwatch.Single(el.content)
            }
            is JsonObject -> {
                val light = (el["light"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                    ?: throw SerializationException("Missing swatch.light")
                val dark = (el["dark"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                    ?: throw SerializationException("Missing swatch.dark")
                KettuThemeOptionSwatch.Dual(light = light, dark = dark)
            }
            else -> throw SerializationException("Expected swatch string or {light,dark}")
        }
    }
}

/** Partial background patch inside a declarative option (`clearOverlay = true` encodes `"overlay": null`). */
@Serializable(with = KettuThemeOptionBackgroundPatchSerializer::class)
data class KettuThemeOptionBackgroundPatch(
    val src: String? = null,
    val fit: KettuThemeBackgroundFit? = null,
    val position: String? = null,
    val overlay: String? = null,
    val clearOverlay: Boolean = false,
    val overlayOpacity: Double? = null,
    val blur: Double? = null,
    val opacity: Double? = null,
) {
    val isEmpty: Boolean
        get() = src == null && fit == null && position == null && overlay == null && !clearOverlay &&
            overlayOpacity == null && blur == null && opacity == null
}

private object KettuThemeOptionBackgroundPatchSerializer : KSerializer<KettuThemeOptionBackgroundPatch> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeOptionBackgroundPatch", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeOptionBackgroundPatch) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeOptionBackgroundPatch requires JSON")
        val obj = buildJsonObject {
            value.src?.let { put("src", it) }
            value.fit?.let { put("fit", it.wireValue) }
            value.position?.let { put("position", it) }
            if (value.clearOverlay) {
                put("overlay", JsonNull)
            } else {
                value.overlay?.let { put("overlay", it) }
            }
            value.overlayOpacity?.let { put("overlayOpacity", it) }
            value.blur?.let { put("blur", it) }
            value.opacity?.let { put("opacity", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): KettuThemeOptionBackgroundPatch {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeOptionBackgroundPatch requires JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Expected object for background patch")
        val src = (obj["src"] as? JsonPrimitive)?.takeIf { it.isString }?.content
        val fit = (obj["fit"] as? JsonPrimitive)?.takeIf { it.isString }?.content?.let {
            KettuThemeBackgroundFit.fromWire(it)
        }
        val position = (obj["position"] as? JsonPrimitive)?.takeIf { it.isString }?.content
        val overlayEl = obj["overlay"]
        val clearOverlay = overlayEl is JsonNull
        val overlay = (overlayEl as? JsonPrimitive)?.takeIf { it.isString }?.content
        val overlayOpacity = (obj["overlayOpacity"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
        val blur = (obj["blur"] as? JsonPrimitive)?.let { p ->
            if (p.isString) KettuThemeTokenValue.Text(p.content).lengthPx else p.doubleOrNull
        }
        val opacity = (obj["opacity"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
        return KettuThemeOptionBackgroundPatch(
            src = src,
            fit = fit,
            position = position,
            overlay = overlay,
            clearOverlay = clearOverlay,
            overlayOpacity = overlayOpacity,
            blur = blur,
            opacity = opacity,
        )
    }
}

/** Mode-specific variant patch inside a declarative option (`clearCode`/`clearWindow` preserve explicit `null`). */
@Serializable(with = KettuThemeOptionVariantPatchSerializer::class)
data class KettuThemeOptionVariantPatch(
    val colors: Map<String, String>? = null,
    val tokens: Map<String, KettuThemeTokenValue>? = null,
    val code: String? = null,
    val clearCode: Boolean = false,
    val backgrounds: Map<String, KettuThemeOptionBackgroundPatch?>? = null,
    val window: KettuThemeWindowStyle? = null,
    val clearWindow: Boolean = false,
) {
    val isEmpty: Boolean
        get() = colors.isNullOrEmpty() && tokens.isNullOrEmpty() && code == null && !clearCode &&
            backgrounds.isNullOrEmpty() && window == null && !clearWindow
}

private object KettuThemeOptionVariantPatchSerializer : KSerializer<KettuThemeOptionVariantPatch> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeOptionVariantPatch", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeOptionVariantPatch) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeOptionVariantPatch requires JSON")
        val json = jsonEncoder.json
        val obj = buildJsonObject {
            value.colors?.takeIf { it.isNotEmpty() }?.let { map ->
                put("colors", buildJsonObject { map.forEach { (k, v) -> put(k, v) } })
            }
            value.tokens?.takeIf { it.isNotEmpty() }?.let { map ->
                put("tokens", buildJsonObject { map.forEach { (k, v) -> put(k, json.encodeToJsonElement(v)) } })
            }
            if (value.clearCode) {
                put("code", JsonNull)
            } else {
                value.code?.let { put("code", it) }
            }
            value.backgrounds?.takeIf { it.isNotEmpty() }?.let { map ->
                put(
                    "backgrounds",
                    buildJsonObject {
                        map.forEach { (k, v) ->
                            put(k, if (v == null) JsonNull else json.encodeToJsonElement(v))
                        }
                    },
                )
            }
            if (value.clearWindow) {
                put("window", JsonNull)
            } else {
                value.window?.let { put("window", json.encodeToJsonElement(it)) }
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): KettuThemeOptionVariantPatch {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeOptionVariantPatch requires JSON")
        val json = jsonDecoder.json
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Expected object for variant patch")
        val colors = (obj["colors"] as? JsonObject)?.let { cObj ->
            val out = LinkedHashMap<String, String>(cObj.size)
            cObj.forEach { (k, v) -> (v as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { out[k] = it } }
            out.takeIf { it.isNotEmpty() }
        }
        val tokens = (obj["tokens"] as? JsonObject)?.let { tObj ->
            val out = LinkedHashMap<String, KettuThemeTokenValue>(tObj.size)
            tObj.forEach { (k, v) ->
                if (v !is JsonNull) {
                    runCatching { json.decodeFromJsonElement<KettuThemeTokenValue>(v) }.getOrNull()?.let { out[k] = it }
                }
            }
            out.takeIf { it.isNotEmpty() }
        }
        val codeEl = obj["code"]
        val clearCode = codeEl is JsonNull
        val code = (codeEl as? JsonPrimitive)?.takeIf { it.isString }?.content
        val backgrounds = (obj["backgrounds"] as? JsonObject)?.let { bObj ->
            val out = LinkedHashMap<String, KettuThemeOptionBackgroundPatch?>(bObj.size)
            bObj.forEach { (k, v) ->
                if (v is JsonNull) {
                    out[k] = null
                } else if (v is JsonObject) {
                    runCatching { json.decodeFromJsonElement<KettuThemeOptionBackgroundPatch>(v) }.getOrNull()
                        ?.let { out[k] = it }
                }
            }
            out.takeIf { it.isNotEmpty() }
        }
        val winEl = obj["window"]
        val clearWindow = winEl is JsonNull
        val window = if (winEl is JsonObject) {
            runCatching { json.decodeFromJsonElement<KettuThemeWindowStyle>(winEl) }.getOrNull()
        } else {
            null
        }
        return KettuThemeOptionVariantPatch(
            colors = colors,
            tokens = tokens,
            code = code,
            clearCode = clearCode,
            backgrounds = backgrounds,
            window = window,
            clearWindow = clearWindow,
        )
    }
}

/** Static style patch applied when a declarative option choice or toggle state is active. */
@Serializable(with = KettuThemeOptionPatchSerializer::class)
data class KettuThemeOptionPatch(
    val fonts: KettuThemeFonts? = null,
    val tokens: Map<String, KettuThemeTokenValue>? = null,
    val backgrounds: Map<String, KettuThemeOptionBackgroundPatch?>? = null,
    val window: KettuThemeWindowStyle? = null,
    val clearWindow: Boolean = false,
    val light: KettuThemeOptionVariantPatch? = null,
    val dark: KettuThemeOptionVariantPatch? = null,
) {
    val isEmpty: Boolean
        get() = fonts == null && tokens.isNullOrEmpty() && backgrounds.isNullOrEmpty() &&
            window == null && !clearWindow && (light == null || light.isEmpty) && (dark == null || dark.isEmpty)

    /** True when this patch only affects desktop-only properties (`window` or `tokens.blur-*`). */
    val isDesktopOnly: Boolean
        get() {
            var hasAny = false
            fun isDesktopToken(key: String): Boolean = key.startsWith("blur-")
            if (fonts != null && (fonts.ui != null || fonts.prose != null || fonts.code != null || fonts.heading != null || !fonts.faces.isNullOrEmpty())) {
                return false
            }
            if (!backgrounds.isNullOrEmpty()) return false
            if (!tokens.isNullOrEmpty()) {
                hasAny = true
                if (tokens.keys.any { !isDesktopToken(it) }) return false
            }
            if (window != null || clearWindow) hasAny = true
            for (variant in listOfNotNull(light, dark)) {
                if (!variant.colors.isNullOrEmpty()) return false
                if (variant.code != null || variant.clearCode) return false
                if (!variant.backgrounds.isNullOrEmpty()) return false
                if (!variant.tokens.isNullOrEmpty()) {
                    hasAny = true
                    if (variant.tokens.keys.any { !isDesktopToken(it) }) return false
                }
                if (variant.window != null || variant.clearWindow) hasAny = true
            }
            return hasAny
        }
}

private object KettuThemeOptionPatchSerializer : KSerializer<KettuThemeOptionPatch> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeOptionPatch", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeOptionPatch) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeOptionPatch requires JSON")
        val json = jsonEncoder.json
        val obj = buildJsonObject {
            value.fonts?.let { put("fonts", json.encodeToJsonElement(it)) }
            value.tokens?.takeIf { it.isNotEmpty() }?.let { map ->
                put("tokens", buildJsonObject { map.forEach { (k, v) -> put(k, json.encodeToJsonElement(v)) } })
            }
            value.backgrounds?.takeIf { it.isNotEmpty() }?.let { map ->
                put(
                    "backgrounds",
                    buildJsonObject {
                        map.forEach { (k, v) ->
                            put(k, if (v == null) JsonNull else json.encodeToJsonElement(v))
                        }
                    },
                )
            }
            if (value.clearWindow) {
                put("window", JsonNull)
            } else {
                value.window?.let { put("window", json.encodeToJsonElement(it)) }
            }
            value.light?.takeIf { !it.isEmpty }?.let { put("light", json.encodeToJsonElement(it)) }
            value.dark?.takeIf { !it.isEmpty }?.let { put("dark", json.encodeToJsonElement(it)) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): KettuThemeOptionPatch {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeOptionPatch requires JSON")
        val json = jsonDecoder.json
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Expected object for option patch")
        val fonts = (obj["fonts"] as? JsonObject)?.let {
            runCatching { json.decodeFromJsonElement<KettuThemeFonts>(it) }.getOrNull()
        }
        val tokens = (obj["tokens"] as? JsonObject)?.let { tObj ->
            val out = LinkedHashMap<String, KettuThemeTokenValue>(tObj.size)
            tObj.forEach { (k, v) ->
                if (v !is JsonNull) {
                    runCatching { json.decodeFromJsonElement<KettuThemeTokenValue>(v) }.getOrNull()?.let { out[k] = it }
                }
            }
            out.takeIf { it.isNotEmpty() }
        }
        val backgrounds = (obj["backgrounds"] as? JsonObject)?.let { bObj ->
            val out = LinkedHashMap<String, KettuThemeOptionBackgroundPatch?>(bObj.size)
            bObj.forEach { (k, v) ->
                if (v is JsonNull) {
                    out[k] = null
                } else if (v is JsonObject) {
                    runCatching { json.decodeFromJsonElement<KettuThemeOptionBackgroundPatch>(v) }.getOrNull()
                        ?.let { out[k] = it }
                }
            }
            out.takeIf { it.isNotEmpty() }
        }
        val winEl = obj["window"]
        val clearWindow = winEl is JsonNull
        val window = if (winEl is JsonObject) {
            runCatching { json.decodeFromJsonElement<KettuThemeWindowStyle>(winEl) }.getOrNull()
        } else {
            null
        }
        val light = (obj["light"] as? JsonObject)?.let {
            runCatching { json.decodeFromJsonElement<KettuThemeOptionVariantPatch>(it) }.getOrNull()
        }
        val dark = (obj["dark"] as? JsonObject)?.let {
            runCatching { json.decodeFromJsonElement<KettuThemeOptionVariantPatch>(it) }.getOrNull()
        }
        return KettuThemeOptionPatch(
            fonts = fonts,
            tokens = tokens,
            backgrounds = backgrounds,
            window = window,
            clearWindow = clearWindow,
            light = light,
            dark = dark,
        )
    }
}

@Serializable
data class KettuThemeOptionChoice(
    val value: String,
    val label: KettuThemeLocalizedText,
    val swatch: KettuThemeOptionSwatch? = null,
    val patch: KettuThemeOptionPatch? = null,
)

/** Declarative user-configurable option declared in format 2 `theme.json` `options`. */
@Serializable(with = KettuThemeOptionSerializer::class)
sealed class KettuThemeOption {
    abstract val id: String
    abstract val label: KettuThemeLocalizedText
    abstract val description: KettuThemeLocalizedText?

    data class Choice(
        override val id: String,
        override val label: KettuThemeLocalizedText,
        override val description: KettuThemeLocalizedText? = null,
        val default: String,
        val choices: List<KettuThemeOptionChoice>,
    ) : KettuThemeOption()

    data class Toggle(
        override val id: String,
        override val label: KettuThemeLocalizedText,
        override val description: KettuThemeLocalizedText? = null,
        val default: Boolean,
        val whenTrue: KettuThemeOptionPatch? = null,
        val whenFalse: KettuThemeOptionPatch? = null,
    ) : KettuThemeOption()

    data class Range(
        override val id: String,
        override val label: KettuThemeLocalizedText,
        override val description: KettuThemeLocalizedText? = null,
        val default: Double,
        val min: Double,
        val max: Double,
        val step: Double? = null,
        val unit: String? = null,
        val target: String,
    ) : KettuThemeOption()

    /** True when this option only affects desktop-only surfaces (window translucency or `blur-*`). */
    val isDesktopOnly: Boolean
        get() = when (this) {
            is Range -> target == "window.opacity" || target.startsWith("tokens.blur-")
            is Toggle -> {
                val patches = listOfNotNull(whenTrue, whenFalse)
                patches.isNotEmpty() && patches.all { it.isDesktopOnly }
            }
            is Choice -> {
                val patches = choices.mapNotNull { it.patch }
                patches.isNotEmpty() && patches.all { it.isDesktopOnly }
            }
        }
}

private object KettuThemeOptionSerializer : KSerializer<KettuThemeOption> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeOption", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeOption) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeOption requires JSON")
        val json = jsonEncoder.json
        val obj = buildJsonObject {
            put("id", value.id)
            put("label", json.encodeToJsonElement(value.label))
            value.description?.let { put("description", json.encodeToJsonElement(it)) }
            when (value) {
                is KettuThemeOption.Choice -> {
                    put("type", "choice")
                    put("default", value.default)
                    put("choices", json.encodeToJsonElement(value.choices))
                }
                is KettuThemeOption.Toggle -> {
                    put("type", "toggle")
                    put("default", value.default)
                    value.whenTrue?.let { put("whenTrue", json.encodeToJsonElement(it)) }
                    value.whenFalse?.let { put("whenFalse", json.encodeToJsonElement(it)) }
                }
                is KettuThemeOption.Range -> {
                    put("type", "range")
                    put("default", value.default)
                    put("min", value.min)
                    put("max", value.max)
                    value.step?.let { put("step", it) }
                    value.unit?.let { put("unit", it) }
                    put("target", value.target)
                }
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): KettuThemeOption {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeOption requires JSON")
        val json = jsonDecoder.json
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Expected object for theme option")
        val id = (obj["id"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            ?: throw SerializationException("Missing option.id")
        val labelEl = obj["label"] ?: throw SerializationException("Missing option.label")
        val label = json.decodeFromJsonElement<KettuThemeLocalizedText>(labelEl)
        val description = obj["description"]?.takeIf { it !is JsonNull }?.let {
            json.decodeFromJsonElement<KettuThemeLocalizedText>(it)
        }
        val type = (obj["type"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            ?: throw SerializationException("Missing option.type")
        return when (type) {
            "choice" -> {
                val default = (obj["default"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                    ?: throw SerializationException("Missing choice default")
                val rawChoices = obj["choices"] as? JsonArray
                    ?: throw SerializationException("Missing choice choices")
                val choices = rawChoices.map { json.decodeFromJsonElement<KettuThemeOptionChoice>(it) }
                KettuThemeOption.Choice(
                    id = id,
                    label = label,
                    description = description,
                    default = default,
                    choices = choices,
                )
            }
            "toggle" -> {
                val default = (obj["default"] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
                    ?: throw SerializationException("Missing toggle default")
                val whenTrue = (obj["whenTrue"] as? JsonObject)?.let {
                    json.decodeFromJsonElement<KettuThemeOptionPatch>(it)
                }
                val whenFalse = (obj["whenFalse"] as? JsonObject)?.let {
                    json.decodeFromJsonElement<KettuThemeOptionPatch>(it)
                }
                KettuThemeOption.Toggle(
                    id = id,
                    label = label,
                    description = description,
                    default = default,
                    whenTrue = whenTrue,
                    whenFalse = whenFalse,
                )
            }
            "range" -> {
                val default = (obj["default"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
                    ?: throw SerializationException("Missing range default")
                val min = (obj["min"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
                    ?: throw SerializationException("Missing range min")
                val max = (obj["max"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
                    ?: throw SerializationException("Missing range max")
                val step = (obj["step"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
                val unit = (obj["unit"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                val target = (obj["target"] as? JsonPrimitive)?.takeIf { it.isString }?.content
                    ?: throw SerializationException("Missing range target")
                KettuThemeOption.Range(
                    id = id,
                    label = label,
                    description = description,
                    default = default,
                    min = min,
                    max = max,
                    step = step,
                    unit = unit,
                    target = target,
                )
            }
            else -> throw SerializationException("Unknown option type: $type")
        }
    }
}

/** User-chosen value for one declarative theme option (`string | boolean | number`). */
@Serializable(with = KettuThemeOptionValueSerializer::class)
sealed class KettuThemeOptionValue {
    data class Text(val value: String) : KettuThemeOptionValue()
    data class Bool(val value: Boolean) : KettuThemeOptionValue()
    data class Num(val value: Double) : KettuThemeOptionValue()
}

private object KettuThemeOptionValueSerializer : KSerializer<KettuThemeOptionValue> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("KettuThemeOptionValue", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: KettuThemeOptionValue) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("KettuThemeOptionValue requires JSON")
        val prim = when (value) {
            is KettuThemeOptionValue.Text -> JsonPrimitive(value.value)
            is KettuThemeOptionValue.Bool -> JsonPrimitive(value.value)
            is KettuThemeOptionValue.Num -> {
                val asLong = value.value.toLong()
                if (asLong.toDouble() == value.value) JsonPrimitive(asLong) else JsonPrimitive(value.value)
            }
        }
        jsonEncoder.encodeJsonElement(prim)
    }

    override fun deserialize(decoder: Decoder): KettuThemeOptionValue {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("KettuThemeOptionValue requires JSON")
        val prim = jsonDecoder.decodeJsonElement() as? JsonPrimitive
            ?: throw SerializationException("Expected primitive option value")
        if (prim.isString) return KettuThemeOptionValue.Text(prim.content)
        prim.booleanOrNull?.let { return KettuThemeOptionValue.Bool(it) }
        val num = prim.doubleOrNull ?: prim.longOrNull?.toDouble()
            ?: throw SerializationException("Expected string, boolean, or finite number option value")
        if (!num.isFinite()) throw SerializationException("Option numeric value must be finite")
        return KettuThemeOptionValue.Num(num)
    }
}

@Serializable
data class KettuThemeVariant(
    val colors: Map<String, String> = emptyMap(),
    val tokens: Map<String, KettuThemeTokenValue>? = null,
    val code: String? = null,
    val backgrounds: Map<String, KettuThemeBackground>? = null,
    val window: KettuThemeWindowStyle? = null,
    val icons: KettuThemeIcons? = null,
) {
    /** Resolves token color strings with desktop fallback inheritance applied. */
    fun resolvedColors(): Map<String, String> {
        val resolved = LinkedHashMap(colors)
        for ((token, from) in KettuThemeConstants.fallbacks) {
            if (token !in resolved) {
                val inherited = resolved[from]
                if (inherited != null) {
                    resolved[token] = inherited
                }
            }
        }
        return resolved
    }
}

@Serializable
data class KettuThemeDefinition(
    val format: Int? = null,
    val name: String,
    val author: String? = null,
    val version: String? = null,
    val license: String? = null,
    val description: String? = null,
    val preview: String? = null,
    val fonts: KettuThemeFonts? = null,
    val tokens: Map<String, KettuThemeTokenValue>? = null,
    val backgrounds: Map<String, KettuThemeBackground>? = null,
    val window: KettuThemeWindowStyle? = null,
    val icons: KettuThemeIcons? = null,
    val sounds: Map<String, String>? = null,
    val options: List<KettuThemeOption>? = null,
    val light: KettuThemeVariant? = null,
    val dark: KettuThemeVariant? = null,
) {
    /** Mode pinned by a single-mode theme, or `null` when both light and dark modes are provided. */
    val pinnedMode: KettuThemeMode?
        get() = when {
            light != null && dark == null -> KettuThemeMode.LIGHT
            dark != null && light == null -> KettuThemeMode.DARK
            else -> null
        }

    /** Modes supplied by this theme in canonical order (`light`, `dark`). */
    val supportedModes: List<KettuThemeMode>
        get() = buildList {
            if (light != null) add(KettuThemeMode.LIGHT)
            if (dark != null) add(KettuThemeMode.DARK)
        }

    /** Returns the variant for [mode], falling back to the single variant of a single-mode theme. */
    fun variantFor(mode: KettuThemeMode): KettuThemeVariant? = when (mode) {
        KettuThemeMode.LIGHT -> light ?: dark
        KettuThemeMode.DARK -> dark ?: light
    }

    /** Merges top-level and mode-variant value tokens for [mode]. */
    fun resolvedTokens(mode: KettuThemeMode): Map<String, KettuThemeTokenValue> {
        val out = LinkedHashMap<String, KettuThemeTokenValue>()
        tokens?.let { out.putAll(it) }
        variantFor(mode)?.tokens?.let { out.putAll(it) }
        return out
    }

    /** Merges top-level and mode-variant backgrounds for [mode]. */
    fun resolvedBackgrounds(mode: KettuThemeMode): Map<KettuThemeBackgroundRegion, KettuThemeBackground> {
        val out = LinkedHashMap<KettuThemeBackgroundRegion, KettuThemeBackground>()
        backgrounds?.forEach { (key, value) ->
            KettuThemeBackgroundRegion.fromWire(key)?.let { out[it] = value }
        }
        variantFor(mode)?.backgrounds?.forEach { (key, value) ->
            KettuThemeBackgroundRegion.fromWire(key)?.let { out[it] = value }
        }
        return out
    }

    /** Resolves color tokens (with desktop fallback chain) for [mode]. */
    fun resolvedColors(mode: KettuThemeMode): Map<String, String> =
        variantFor(mode)?.resolvedColors().orEmpty()

    /** Returns normalized package-relative asset paths Android actually uses (backgrounds, fonts, sounds). */
    fun androidApplicableAssetPaths(): List<String> {
        val paths = LinkedHashSet<String>()
        fonts?.faces.orEmpty().forEach { face ->
            val normalized = KettuThemePath.normalizeAssetPath(face.src)
            if (normalized != null && KettuThemePath.isAndroidLoadableFont(normalized)) {
                paths.add(normalized)
            }
        }
        fun collectBackgrounds(map: Map<String, KettuThemeBackground>?) {
            map?.values?.forEach { bg ->
                val normalized = KettuThemePath.normalizeAssetPath(bg.src)
                if (normalized != null && KettuThemePath.isSupportedBackgroundImage(normalized)) {
                    paths.add(normalized)
                }
            }
        }
        collectBackgrounds(backgrounds)
        collectBackgrounds(light?.backgrounds)
        collectBackgrounds(dark?.backgrounds)
        fun collectOptionPatchBackgrounds(patch: KettuThemeOptionPatch?) {
            if (patch == null) return
            fun collectMap(map: Map<String, KettuThemeOptionBackgroundPatch?>?) {
                map?.values?.forEach { bg ->
                    val src = bg?.src ?: return@forEach
                    val normalized = KettuThemePath.normalizeAssetPath(src)
                    if (normalized != null && KettuThemePath.isSupportedBackgroundImage(normalized)) {
                        paths.add(normalized)
                    }
                }
            }
            collectMap(patch.backgrounds)
            collectMap(patch.light?.backgrounds)
            collectMap(patch.dark?.backgrounds)
        }
        options.orEmpty().forEach { opt ->
            when (opt) {
                is KettuThemeOption.Choice -> opt.choices.forEach { collectOptionPatchBackgrounds(it.patch) }
                is KettuThemeOption.Toggle -> {
                    collectOptionPatchBackgrounds(opt.whenTrue)
                    collectOptionPatchBackgrounds(opt.whenFalse)
                }
                is KettuThemeOption.Range -> Unit
            }
        }
        sounds?.values?.forEach { rawPath ->
            val normalized = KettuThemePath.normalizeAssetPath(rawPath)
            if (normalized != null && KettuThemePath.isPlayableAudioOnAndroid(normalized)) {
                paths.add(normalized)
            }
        }
        return paths.toList()
    }
}

/** Marketplace origin recorded for a theme installed from the Kettu Marketplace. */
@Serializable
data class ThemeMarketplaceSource(
    val listingId: String,
    val version: String,
    val handle: String? = null,
    val official: Boolean? = null,
)

@Serializable
data class InstalledThemePlugin(
    val id: String,
    val title: String,
)

@Serializable
data class InstalledTheme(
    val id: String,
    val theme: KettuThemeDefinition,
    val ignored: List<String> = emptyList(),
    val catalog: String? = null,
    val marketplace: ThemeMarketplaceSource? = null,
    val plugin: InstalledThemePlugin? = null,
    val hasCss: Boolean? = null,
    val assets: List<String>? = null,
) {
    /** Whether this theme comes from a plugin (and is managed/removed with that plugin). */
    val isFromPlugin: Boolean get() = plugin != null
}

@Serializable
data class ThemeFileError(
    val code: String,
    val path: String? = null,
    val variant: String? = null,
    val asset: String? = null,
    val rule: String? = null,
    val file: String? = null,
    val line: Int? = null,
)

@Serializable
data class ThemeLoadFailure(
    val code: String,
    val error: ThemeFileError? = null,
)

@Serializable
data class FailedThemeEntry(
    val id: String,
    val failure: ThemeLoadFailure,
    val marketplace: ThemeMarketplaceSource? = null,
)

/** A plugin-provided theme that failed validation, kept visible instead of silently hidden. */
@Serializable
data class FailedPluginTheme(
    val id: String,
    val plugin: InstalledThemePlugin,
    val failure: ThemeLoadFailure,
)

@Serializable
data class HostThemes(
    val installed: List<InstalledTheme> = emptyList(),
    val failed: List<FailedThemeEntry> = emptyList(),
    val failedPlugins: List<FailedPluginTheme> = emptyList(),
) {
    companion object {
        val EMPTY = HostThemes()
    }
}

/** Binary package asset response from `themes.asset`. */
@Serializable
data class ThemeAssetPayload(
    val mimeType: String,
    val dataBase64: String,
) {
    fun decodedBytes(): ByteArray? = runCatching {
        Base64.getDecoder().decode(dataBase64)
    }.getOrNull()
}

@Serializable
data class ThemeInstallResponse(
    /** `installed`, `conflict`, `failed`, or `cancelled`. */
    val status: String,
    val id: String? = null,
    val ignored: List<String> = emptyList(),
    val show: Boolean? = null,
    val token: String? = null,
    val name: String? = null,
    val installedName: String? = null,
    val file: String? = null,
    val error: ThemeFileError? = null,
)

/** Parts a Marketplace theme package declares (`MARKET_THEME_PARTS`). */
@Serializable(with = MarketThemePartSerializer::class)
enum class MarketThemePart(val wireValue: String) {
    COLORS("colors"),
    FONTS("fonts"),
    SHAPE("shape"),
    TYPE("type"),
    DENSITY("density"),
    COMPONENTS("components"),
    BACKGROUND("background"),
    ICONS("icons"),
    SOUNDS("sounds"),
    CODE("code"),
    CSS("css"),
    UNKNOWN("unknown");

    companion object {
        fun fromWire(value: String?): MarketThemePart =
            entries.firstOrNull { it.wireValue == value } ?: UNKNOWN
    }
}

private object MarketThemePartSerializer : KSerializer<MarketThemePart> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("MarketThemePart", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: MarketThemePart) {
        encoder.encodeString(value.wireValue)
    }

    override fun deserialize(decoder: Decoder): MarketThemePart =
        MarketThemePart.fromWire(decoder.decodeString())
}

/**
 * Summary attached to a Marketplace `theme` listing (`MarketThemeSummary` in `market-publish.ts`)
 * so Discover cards and detail screens render without downloading the package.
 */
@Serializable
data class MarketThemeSummary(
    val modes: List<KettuThemeMode> = emptyList(),
    val preview: Map<String, Map<String, String>> = emptyMap(),
    val image: MarketIcon? = null,
    val parts: List<MarketThemePart> = emptyList(),
    val contrast: Map<String, Int> = emptyMap(),
    val css: Boolean = false,
) {
    /** Mode pinned when this listing only defines a single mode, or `null` for dual-mode themes. */
    val pinnedMode: KettuThemeMode?
        get() = if (modes.size == 1) modes.first() else null

    /** Preview color token map for [mode], falling back to the single available mode if needed. */
    fun previewColors(mode: KettuThemeMode): Map<String, String> =
        preview[mode.wireValue]
            ?: preview[pinnedMode?.wireValue]
            ?: preview.values.firstOrNull()
            ?: emptyMap()

    val lightContrastIssues: Int get() = (contrast["light"] ?: 0).coerceAtLeast(0)
    val darkContrastIssues: Int get() = (contrast["dark"] ?: 0).coerceAtLeast(0)
    val totalContrastIssues: Int get() = lightContrastIssues + darkContrastIssues

    /** Known parts excluding unknown future entries. */
    val knownParts: List<MarketThemePart>
        get() = parts.filter { it != MarketThemePart.UNKNOWN }
}

/**
 * sRGB color channels in `0.0..1.0` parsed from theme CSS tokens
 * (`#hex`, `rgb()`, `rgba()`, `hsl()`, `hsla()`, `oklch()`, `oklab()`, `transparent`)
 * with safe CSS gradient fallback extraction.
 */
data class ThemeColorRGBA(
    val r: Double,
    val g: Double,
    val b: Double,
    val a: Double = 1.0,
) {
    val clampedR: Double get() = r.coerceIn(0.0, 1.0)
    val clampedG: Double get() = g.coerceIn(0.0, 1.0)
    val clampedB: Double get() = b.coerceIn(0.0, 1.0)
    val clampedA: Double get() = a.coerceIn(0.0, 1.0)

    /** 32-bit ARGB integer suitable for Android / Compose Color constructors. */
    fun toArgb(): Int {
        val ai = (clampedA * 255.0 + 0.5).toInt().coerceIn(0, 255)
        val ri = (clampedR * 255.0 + 0.5).toInt().coerceIn(0, 255)
        val gi = (clampedG * 255.0 + 0.5).toInt().coerceIn(0, 255)
        val bi = (clampedB * 255.0 + 0.5).toInt().coerceIn(0, 255)
        return (ai shl 24) or (ri shl 16) or (gi shl 8) or bi
    }

    companion object {
        private const val MAX_GRADIENT_CHARS = 512
        private val FORBIDDEN_GRADIENT = Regex("""[;{}\\]|/\*|url\s*\(|var\s*\(""", RegexOption.IGNORE_CASE)
        private val GRADIENT_FN = Regex(
            """^((?:repeating-)?(linear|radial|conic)-gradient)\(([\s\S]+)\)$""",
            RegexOption.IGNORE_CASE,
        )
        private val ANGLE_TOKEN = Regex("""^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:deg|rad|grad|turn)$""", RegexOption.IGNORE_CASE)
        private val STOP_POS_LINEAR = Regex("""^(?:0|[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:%|px))$""", RegexOption.IGNORE_CASE)
        private val STOP_POS_CONIC = Regex(
            """^(?:0|[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:%|deg|rad|grad|turn))$""",
            RegexOption.IGNORE_CASE,
        )
        private val HORIZONTAL_SIDE = setOf("left", "right")
        private val VERTICAL_SIDE = setOf("top", "bottom")
        private val RADIAL_SHAPE = setOf("circle", "ellipse")
        private val RADIAL_EXTENT = setOf("closest-side", "closest-corner", "farthest-side", "farthest-corner")
        private val RADIAL_POS_KEYWORD = setOf("left", "center", "right", "top", "bottom")

        fun clamped(r: Double, g: Double, b: Double, a: Double = 1.0): ThemeColorRGBA =
            ThemeColorRGBA(
                r = r.coerceIn(0.0, 1.0),
                g = g.coerceIn(0.0, 1.0),
                b = b.coerceIn(0.0, 1.0),
                a = a.coerceIn(0.0, 1.0),
            )

        /** Parses a single CSS color or extracts the first valid stop color from a safe CSS gradient. */
        fun parseOrGradientFallback(raw: String): ThemeColorRGBA? =
            parse(raw) ?: gradientFallbackColor(raw)

        /** Returns true if [raw] is a safe CSS gradient (`linear/radial/conic-gradient`) with valid color stops. */
        fun isSafeGradient(raw: String): Boolean = gradientFallbackColor(raw) != null

        /**
         * Checks a safe CSS gradient (`linear-gradient`, `radial-gradient`, `conic-gradient` and
         * their repeating forms) whose stops all pass [parse]. Returns the first stop color or null.
         */
        fun gradientFallbackColor(raw: String): ThemeColorRGBA? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty() || trimmed.length > MAX_GRADIENT_CHARS) return null
            if (FORBIDDEN_GRADIENT.containsMatchIn(trimmed)) return null
            val match = GRADIENT_FN.matchEntire(trimmed) ?: return null
            val kind = match.groupValues[2].lowercase(Locale.ROOT)
            val args = splitTopLevelCommas(match.groupValues[3]) ?: return null
            if (args.size < 2 || args.any { it.isEmpty() }) return null
            val conic = kind == "conic"
            var startIndex = 0
            val firstColor = parseGradientStop(args[0], conic)
            if (firstColor == null) {
                if (!isValidGradientLead(kind, args[0])) return null
                startIndex = 1
            }
            val stops = args.subList(startIndex, args.size)
            if (stops.size < 2) return null
            var fallback: ThemeColorRGBA? = null
            for (stop in stops) {
                val color = parseGradientStop(stop, conic) ?: return null
                if (fallback == null) fallback = color
            }
            return fallback
        }

        private fun splitTopLevelCommas(input: String): List<String>? {
            val parts = mutableListOf<String>()
            var depth = 0
            var start = 0
            for (i in input.indices) {
                when (input[i]) {
                    '(' -> {
                        depth++
                        if (depth > 1) return null
                    }
                    ')' -> {
                        depth--
                        if (depth < 0) return null
                    }
                    ',' -> if (depth == 0) {
                        parts.add(input.substring(start, i).trim())
                        start = i + 1
                    }
                }
            }
            if (depth != 0) return null
            parts.add(input.substring(start).trim())
            return parts
        }

        private fun splitTopLevelSpaces(input: String): List<String>? {
            val tokens = mutableListOf<String>()
            var depth = 0
            var start = -1
            for (i in input.indices) {
                val ch = input[i]
                when {
                    ch == '(' -> {
                        if (start < 0) start = i
                        depth++
                        if (depth > 1) return null
                    }
                    ch == ')' -> {
                        depth--
                        if (depth < 0) return null
                    }
                    ch.isWhitespace() && depth == 0 -> {
                        if (start >= 0) {
                            tokens.add(input.substring(start, i))
                            start = -1
                        }
                    }
                    start < 0 -> start = i
                }
            }
            if (depth != 0) return null
            if (start >= 0) tokens.add(input.substring(start))
            return tokens
        }

        private fun isValidAtPosition(tokens: List<String>): Boolean {
            if (tokens.isEmpty() || tokens.size > 2) return false
            return tokens.all { it in RADIAL_POS_KEYWORD || STOP_POS_LINEAR.matches(it) }
        }

        private fun isValidGradientLead(kind: String, raw: String): Boolean {
            val tokens = splitTopLevelSpaces(raw.lowercase(Locale.ROOT)) ?: return false
            if (tokens.isEmpty()) return false
            return when (kind) {
                "linear" -> {
                    if (tokens.size == 1) {
                        tokens[0] == "0" || ANGLE_TOKEN.matches(tokens[0])
                    } else if (tokens[0] != "to" || tokens.size > 3) {
                        false
                    } else if (tokens.size == 2) {
                        tokens[1] in HORIZONTAL_SIDE || tokens[1] in VERTICAL_SIDE
                    } else {
                        (tokens[1] in HORIZONTAL_SIDE && tokens[2] in VERTICAL_SIDE) ||
                            (tokens[1] in VERTICAL_SIDE && tokens[2] in HORIZONTAL_SIDE)
                    }
                }
                "radial" -> {
                    val atIndex = tokens.indexOf("at")
                    val head = if (atIndex >= 0) tokens.subList(0, atIndex) else tokens
                    if (atIndex >= 0 && !isValidAtPosition(tokens.subList(atIndex + 1, tokens.size))) return false
                    if (head.isEmpty()) return atIndex == 0
                    if (head.size > 2) return false
                    var sawShape = false
                    var sawExtent = false
                    for (tok in head) {
                        when {
                            tok in RADIAL_SHAPE && !sawShape -> sawShape = true
                            tok in RADIAL_EXTENT && !sawExtent -> sawExtent = true
                            else -> return false
                        }
                    }
                    true
                }
                else -> {
                    var i = 0
                    if (tokens[i] == "from") {
                        i++
                        if (i >= tokens.size || !(tokens[i] == "0" || ANGLE_TOKEN.matches(tokens[i]))) return false
                        i++
                    }
                    if (i < tokens.size && tokens[i] == "at") {
                        return isValidAtPosition(tokens.subList(i + 1, tokens.size))
                    }
                    i > 0 && i == tokens.size
                }
            }
        }

        private fun parseGradientStop(raw: String, conic: Boolean): ThemeColorRGBA? {
            val tokens = splitTopLevelSpaces(raw) ?: return null
            if (tokens.isEmpty() || tokens.size > 3) return null
            val color = parse(tokens[0]) ?: return null
            val posRegex = if (conic) STOP_POS_CONIC else STOP_POS_LINEAR
            for (i in 1 until tokens.size) {
                if (!posRegex.matches(tokens[i])) return null
            }
            return color
        }

        fun parse(raw: String): ThemeColorRGBA? {
            val source = raw.trim().lowercase(Locale.ROOT)
            if (source == "transparent") return ThemeColorRGBA(0.0, 0.0, 0.0, 0.0)

            if (source.startsWith("#")) {
                val hex = source.substring(1)
                if (hex.length !in setOf(3, 4, 6, 8) || !hex.all { it.isHexDigit() }) return null
                val full = if (hex.length <= 4) {
                    buildString(hex.length * 2) {
                        for (c in hex) {
                            append(c)
                            append(c)
                        }
                    }
                } else {
                    hex
                }
                fun byte(offset: Int): Double =
                    full.substring(offset, offset + 2).toInt(16) / 255.0
                return clamped(
                    r = byte(0),
                    g = byte(2),
                    b = byte(4),
                    a = if (full.length == 8) byte(6) else 1.0,
                )
            }

            val open = source.indexOf('(')
            if (open <= 0 || !source.endsWith(")")) return null
            val name = source.substring(0, open)
            if (name !in setOf("rgb", "rgba", "hsl", "hsla", "oklch", "oklab")) return null
            val args = source.substring(open + 1, source.length - 1)

            val parts: MutableList<String>
            var alphaPart: String? = null
            if (',' in args) {
                if ('/' in args) return null
                parts = args.split(',').map { it.trim() }.toMutableList()
                if (parts.size == 4) alphaPart = parts.removeAt(parts.lastIndex)
            } else {
                val slashSplit = args.split('/')
                if (slashSplit.size > 2) return null
                parts = slashSplit[0].trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.toMutableList()
                if (slashSplit.size == 2) alphaPart = slashSplit[1].trim()
            }
            if (parts.size != 3 || parts.any { it.isEmpty() }) return null
            val x = parseComponent(parts[0]) ?: return null
            val y = parseComponent(parts[1]) ?: return null
            val z = parseComponent(parts[2]) ?: return null
            val alphaComp = if (alphaPart != null) parseComponent(alphaPart) ?: return null else Component(1.0, "")
            val alpha = amount(alphaComp, range = 1.0) ?: return null

            return when (name) {
                "rgb", "rgba" -> {
                    val r = amount(x, range = 255.0) ?: return null
                    val g = amount(y, range = 255.0) ?: return null
                    val b = amount(z, range = 255.0) ?: return null
                    clamped(r / 255.0, g / 255.0, b / 255.0, alpha)
                }
                "hsl", "hsla" -> {
                    val h = hue(x) ?: return null
                    val s = if (y.unit.isEmpty()) y.value / 100.0 else amount(y, range = 1.0) ?: return null
                    val l = if (z.unit.isEmpty()) z.value / 100.0 else amount(z, range = 1.0) ?: return null
                    fromHsl(h = h, s = s.coerceIn(0.0, 1.0), l = l.coerceIn(0.0, 1.0), alpha = alpha)
                }
                "oklch" -> {
                    val lightness = amount(x, range = 1.0) ?: return null
                    val chroma = amount(y, range = 0.4) ?: return null
                    val angle = hue(z) ?: return null
                    val rad = angle * PI / 180.0
                    fromOklab(l = lightness, a = chroma * cos(rad), b = chroma * sin(rad), alpha = alpha)
                }
                "oklab" -> {
                    val lightness = amount(x, range = 1.0) ?: return null
                    val a = amount(y, range = 0.4) ?: return null
                    val b = amount(z, range = 0.4) ?: return null
                    fromOklab(l = lightness, a = a, b = b, alpha = alpha)
                }
                else -> null
            }
        }

        private data class Component(val value: Double, val unit: String)

        private fun Char.isHexDigit(): Boolean =
            this in '0'..'9' || this in 'a'..'f' || this in 'A'..'F'

        private fun parseComponent(part: String): Component? {
            if (part == "none") return Component(0.0, "")
            val units = listOf("deg", "rad", "grad", "turn", "%")
            for (unit in units) {
                if (part.endsWith(unit)) {
                    val numStr = part.dropLast(unit.length)
                    val value = numStr.toDoubleOrNull()
                    return if (value != null && value.isFinite()) Component(value, unit) else null
                }
            }
            val value = part.toDoubleOrNull()
            return if (value != null && value.isFinite()) Component(value, "") else null
        }

        private fun amount(part: Component, range: Double): Double? = when (part.unit) {
            "%" -> (part.value / 100.0) * range
            "" -> part.value
            else -> null
        }

        private fun hue(part: Component): Double? {
            if (part.unit == "%") return null
            val factor = when (part.unit) {
                "", "deg" -> 1.0
                "rad" -> 180.0 / PI
                "grad" -> 0.9
                "turn" -> 360.0
                else -> return null
            }
            return (((part.value * factor) % 360.0) + 360.0) % 360.0
        }

        private fun encodeSRgb(linear: Double): Double {
            val c = linear.coerceIn(0.0, 1.0)
            return if (c <= 0.0031308) 12.92 * c else 1.055 * c.pow(1.0 / 2.4) - 0.055
        }

        private fun fromOklab(l: Double, a: Double, b: Double, alpha: Double): ThemeColorRGBA {
            val lCube = (l + 0.3963377774 * a + 0.2158037573 * b).pow(3)
            val mCube = (l - 0.1055613458 * a - 0.0638541728 * b).pow(3)
            val sCube = (l - 0.0894841775 * a - 1.291485548 * b).pow(3)
            return clamped(
                r = encodeSRgb(4.0767416621 * lCube - 3.3077115913 * mCube + 0.2309699292 * sCube),
                g = encodeSRgb(-1.2684380046 * lCube + 2.6097574011 * mCube - 0.3413193965 * sCube),
                b = encodeSRgb(-0.0041960863 * lCube - 0.7034186147 * mCube + 1.707614701 * sCube),
                a = alpha,
            )
        }

        private fun fromHsl(h: Double, s: Double, l: Double, alpha: Double): ThemeColorRGBA {
            fun channel(n: Double): Double {
                val k = (n + h / 30.0) % 12.0
                return l - s * min(l, 1.0 - l) * max(-1.0, min(min(k - 3.0, 9.0 - k), 1.0))
            }
            return clamped(r = channel(0.0), g = channel(8.0), b = channel(4.0), a = alpha)
        }
    }
}
