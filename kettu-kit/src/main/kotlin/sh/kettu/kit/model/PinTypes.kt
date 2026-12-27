package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.descriptors.nullable
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.double
import sh.kettu.kit.core.str

/**
 * Where a pinned item lives in the sidebar / Home list.
 *
 * Wire contract:
 * - absent or `"global"` means pinned on its computer (everything pinned before global pins).
 * - `"project"` means pinned at the top of its project (sessions and tasks).
 * - `"sidebar"` means pinned globally in the top Pinned section across computers.
 * - Any unknown wire value reads as absent (`null`).
 */
enum class PinScope(val rawValue: String) {
    PROJECT("project"),
    GLOBAL("global"),
    SIDEBAR("sidebar");

    companion object {
        /** Decodes a wire scope value; unknown or blank values read as absent (`null`). */
        fun fromWire(raw: String?): PinScope? = when (raw) {
            "project" -> PROJECT
            "global" -> GLOBAL
            "sidebar" -> SIDEBAR
            else -> null
        }
    }
}

/** Nullable serializer for [PinScope] that decodes unknown wire values safely as `null`. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
object PinScopeNullableSerializer : KSerializer<PinScope?> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("PinScope", PrimitiveKind.STRING).nullable

    override fun serialize(encoder: Encoder, value: PinScope?) {
        val jsonEncoder = encoder as? JsonEncoder
        if (jsonEncoder != null) {
            if (value == null) {
                jsonEncoder.encodeJsonElement(JsonNull)
            } else {
                jsonEncoder.encodeJsonElement(JsonPrimitive(value.rawValue))
            }
            return
        }
        if (value == null) {
            encoder.encodeNull()
        } else {
            encoder.encodeString(value.rawValue)
        }
    }

    override fun deserialize(decoder: Decoder): PinScope? {
        val jsonDecoder = decoder as? JsonDecoder
        if (jsonDecoder != null) {
            val el = jsonDecoder.decodeJsonElement()
            if (el is JsonNull) return null
            val prim = el as? JsonPrimitive ?: return null
            if (!prim.isString) return null
            return PinScope.fromWire(prim.content)
        }
        return PinScope.fromWire(runCatching { decoder.decodeString() }.getOrNull())
    }
}

/** Snapshot of an item's pin timestamp and scope, used for optimistic rollback and Undo. */
data class PinSnapshot(
    val pinnedAt: Double?,
    val pinScope: PinScope?,
) {
    val isPinned: Boolean get() = pinnedAt != null
}

/** Host-persisted pin entry for a single Bot inside [BotGroupsState.pins]. */
@Serializable(with = BotPinSerializer::class)
data class BotPin(
    val pinnedAt: Double,
    val pinScope: PinScope? = null,
) {
    /** True when this Bot is pinned globally in the top Pinned section (`pinScope == "sidebar"`). */
    val isGlobal: Boolean get() = pinScope == PinScope.SIDEBAR
}

private object BotPinSerializer : KSerializer<BotPin> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotPin")

    override fun serialize(encoder: Encoder, value: BotPin) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotPin only supports JSON encoding")
        val obj = buildJsonObject {
            put("pinnedAt", value.pinnedAt)
            value.pinScope?.let { put("pinScope", it.rawValue) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BotPin {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotPin only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("BotPin must be a JSON object")
        val pinnedAt = obj.double("pinnedAt") ?: 0.0
        val scope = PinScope.fromWire(obj.str("pinScope"))
        return BotPin(pinnedAt = pinnedAt, pinScope = scope)
    }
}

/**
 * Host-side Bot groups and pins (`bots.groups` RPC & `bot.groupsChanged` event).
 * Phones do not show Bot groups, so only `pins` is modeled here.
 */
@Serializable(with = BotGroupsStateSerializer::class)
data class BotGroupsState(
    val pins: Map<String, BotPin> = emptyMap(),
) {
    companion object {
        val EMPTY: BotGroupsState = BotGroupsState()

        fun fromJson(obj: JsonObject): BotGroupsState {
            val rawPins = obj["pins"] as? JsonObject ?: return EMPTY
            val parsed = LinkedHashMap<String, BotPin>(rawPins.size)
            for ((botId, element) in rawPins) {
                val pinObj = element as? JsonObject ?: continue
                val pinnedAt = pinObj.double("pinnedAt") ?: continue
                if (!pinnedAt.isFinite()) continue
                val scope = PinScope.fromWire(pinObj.str("pinScope"))
                parsed[botId] = BotPin(pinnedAt = pinnedAt, pinScope = scope)
            }
            return BotGroupsState(pins = parsed)
        }
    }
}

private object BotGroupsStateSerializer : KSerializer<BotGroupsState> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotGroupsState")

    override fun serialize(encoder: Encoder, value: BotGroupsState) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotGroupsState only supports JSON encoding")
        val obj = buildJsonObject {
            if (value.pins.isNotEmpty()) {
                put(
                    "pins",
                    buildJsonObject {
                        for ((botId, pin) in value.pins) {
                            put(
                                botId,
                                buildJsonObject {
                                    put("pinnedAt", pin.pinnedAt)
                                    pin.pinScope?.let { put("pinScope", it.rawValue) }
                                },
                            )
                        }
                    },
                )
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BotGroupsState {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotGroupsState only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return BotGroupsState.EMPTY
        return BotGroupsState.fromJson(obj)
    }
}
