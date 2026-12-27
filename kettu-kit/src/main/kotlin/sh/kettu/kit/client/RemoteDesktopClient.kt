package sh.kettu.kit.client

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.str
import sh.kettu.kit.model.RemoteDesktopCodec
import sh.kettu.kit.model.RemoteDesktopEvent
import sh.kettu.kit.model.RemoteDesktopHostStatus
import sh.kettu.kit.model.RemoteDesktopInputEvent
import sh.kettu.kit.model.RemoteDesktopMode
import sh.kettu.kit.model.RemoteDesktopModeResult
import sh.kettu.kit.model.RemoteDesktopOpenResult
import sh.kettu.kit.model.RemoteDesktopQuality
import sh.kettu.kit.model.RemoteDesktopSelectDisplayResult

/**
 * Strongly-typed RPC client for the host `remoteDesktop.*` protocol.
 */
class RemoteDesktopClient(
    val channel: HostChannel,
) {
    /** Stream of parsed remote desktop events pushed by the host channel. */
    val events: Flow<RemoteDesktopEvent>
        get() = channel.events.mapNotNull { RemoteDesktopEvent.fromHostEvent(it) }

    /** Queries remote desktop support, installation, permissions, displays, and active controller. */
    suspend fun status(): RemoteDesktopHostStatus {
        val raw = channel.request("remoteDesktop.status") as? JsonObject
            ?: throw HostRpcException("internal", "Host returned an empty remoteDesktop.status response")
        return RemoteDesktopHostStatus.fromJson(raw)
    }

    /** Opens a new remote desktop viewer session on the host. */
    suspend fun open(
        mode: RemoteDesktopMode = RemoteDesktopMode.CONTROL,
        takeOver: Boolean = false,
        quality: RemoteDesktopQuality = RemoteDesktopQuality.AUTO,
        codec: RemoteDesktopCodec = RemoteDesktopCodec.H264,
        displayIndex: Int? = null,
        mapPrimaryModifier: Boolean = true,
        localCursor: Boolean? = null,
    ): RemoteDesktopOpenResult {
        val params = buildJsonObject {
            put("mode", mode.rawValue)
            put("takeOver", takeOver)
            put("quality", quality.rawValue)
            put("codec", codec.rawValue)
            if (displayIndex != null) put("displayIndex", displayIndex)
            put("mapPrimaryModifier", mapPrimaryModifier)
            if (localCursor != null) put("localCursor", localCursor)
        }
        val raw = channel.request("remoteDesktop.open", params) as? JsonObject
            ?: throw HostRpcException("internal", "Host returned an empty remoteDesktop.open response")
        return RemoteDesktopOpenResult.fromJson(raw)
            ?: throw HostRpcException("internal", "Host returned a malformed remoteDesktop.open response")
    }

    /** Closes an active remote desktop viewer session and releases capture resources if idle. */
    suspend fun close(viewerId: String) {
        channel.request(
            "remoteDesktop.close",
            buildJsonObject { put("viewerId", viewerId) },
        )
    }

    /** Atomically takes over active input control from another controlling device. */
    suspend fun takeOver(viewerId: String): RemoteDesktopModeResult {
        val raw = channel.request(
            "remoteDesktop.takeOver",
            buildJsonObject { put("viewerId", viewerId) },
        ) as? JsonObject
            ?: throw HostRpcException("internal", "Host returned an empty remoteDesktop.takeOver response")
        return RemoteDesktopModeResult.fromJson(raw)
    }

    /** Switches this viewer between active control and read-only view mode. */
    suspend fun setMode(viewerId: String, mode: RemoteDesktopMode): RemoteDesktopModeResult {
        val raw = channel.request(
            "remoteDesktop.setMode",
            buildJsonObject {
                put("viewerId", viewerId)
                put("mode", mode.rawValue)
            },
        ) as? JsonObject
            ?: throw HostRpcException("internal", "Host returned an empty remoteDesktop.setMode response")
        return RemoteDesktopModeResult.fromJson(raw)
    }

    /** Switches the captured monitor on multi-display hosts. */
    suspend fun selectDisplay(viewerId: String, displayIndex: Int): RemoteDesktopSelectDisplayResult {
        val raw = channel.request(
            "remoteDesktop.selectDisplay",
            buildJsonObject {
                put("viewerId", viewerId)
                put("displayIndex", displayIndex)
            },
        ) as? JsonObject
            ?: throw HostRpcException("internal", "Host returned an empty remoteDesktop.selectDisplay response")
        return RemoteDesktopSelectDisplayResult.fromJson(raw)
    }

    /** Updates the stream quality profile (`auto`, `smooth`, `crisp`, `native`). */
    suspend fun setQuality(viewerId: String, quality: RemoteDesktopQuality): RemoteDesktopQuality {
        val raw = channel.request(
            "remoteDesktop.setQuality",
            buildJsonObject {
                put("viewerId", viewerId)
                put("quality", quality.rawValue)
            },
        ) as? JsonObject
        return RemoteDesktopQuality.fromRaw(raw?.str("quality"))
    }

    /** Pauses or resumes video delivery (for background/foreground lifecycle transitions). */
    suspend fun pause(viewerId: String, paused: Boolean): Boolean {
        val raw = channel.request(
            "remoteDesktop.pause",
            buildJsonObject {
                put("viewerId", viewerId)
                put("paused", paused)
            },
        ) as? JsonObject
        return raw?.bool("paused") ?: paused
    }

    /** Requests a fresh H.264 configuration record + IDR keyframe without toggling pause. */
    suspend fun requestKeyframe(viewerId: String) {
        channel.request(
            "remoteDesktop.requestKeyframe",
            buildJsonObject { put("viewerId", viewerId) },
        )
    }

    /** Acknowledges frame [seq] with optional monotonic receive timestamp, wire byte count, and decode latency. */
    suspend fun ack(
        viewerId: String,
        seq: Int,
        decodeMs: Double? = null,
        recvAtUs: Long? = null,
        bytes: Int? = null,
    ) {
        val params = buildJsonObject {
            put("viewerId", viewerId)
            put("seq", seq)
            if (recvAtUs != null && recvAtUs >= 0L) {
                put("recvAtUs", recvAtUs)
            }
            if (bytes != null && bytes > 0) {
                put("bytes", bytes)
            }
            if (decodeMs != null && decodeMs.isFinite() && decodeMs >= 0.0) {
                put("decodeMs", decodeMs)
            }
        }
        channel.request("remoteDesktop.ack", params)
    }

    /** Dispatches a single mouse, wheel, keyboard, or Unicode text input event to the host. */
    suspend fun input(viewerId: String, event: RemoteDesktopInputEvent) {
        channel.request(
            "remoteDesktop.input",
            buildJsonObject {
                put("viewerId", viewerId)
                put("event", event.toJson())
            },
        )
    }
}
