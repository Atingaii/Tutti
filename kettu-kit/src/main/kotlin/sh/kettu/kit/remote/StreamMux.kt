// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import sh.kettu.kit.core.HostRpcException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

// Encrypted Data Lane stream multiplexer (`StreamMux`) matching Kettu's shared wire protocol:
// - Initiator allocates odd stream IDs (1, 3, 5...); responder allocates even IDs (2, 4, 6...).
// - Strict per-stream send-credit flow control so one slow stream never blocks sibling streams.
// - Batched receive-credit replenishment (`lane.credit`) at `creditThreshold` (default 25%).
// - TCP-style half-close (`stream.end`) and immediate bidirectional cancellation (`stream.cancel`).

/** Role of a [StreamMux] endpoint, determining stream ID parity. */
enum class StreamMuxRole {
    /** Allocates odd stream IDs (1, 3, 5...) and accepts incoming even stream IDs. */
    INITIATOR,

    /** Allocates even stream IDs (2, 4, 6...) and accepts incoming odd stream IDs. */
    RESPONDER;

    fun isLocalStreamId(id: UInt): Boolean = when (this) {
        INITIATOR -> DataLaneValidation.isInitiatorStreamId(id)
        RESPONDER -> DataLaneValidation.isResponderStreamId(id)
    }

    fun isRemoteStreamId(id: UInt): Boolean = when (this) {
        INITIATOR -> DataLaneValidation.isResponderStreamId(id)
        RESPONDER -> DataLaneValidation.isInitiatorStreamId(id)
    }
}

/** Underlying channel adapter for [StreamMux] (backed by encrypted [NoiseChannel] or in-memory test pipe). */
interface StreamMuxTransport {
    fun sendJson(message: DataLaneControlMessage)
    fun sendBytes(stream: UInt, data: ByteArray)
    fun bufferedBytes(): Int = 0
    suspend fun drained(below: Int) {}
}

/** Ordered inbound events delivered by a [MuxStream]. */
sealed class MuxStreamEvent {
    class Data(val data: ByteArray) : MuxStreamEvent()
    data object End : MuxStreamEvent()
    data class Closed(val error: HostRpcException? = null) : MuxStreamEvent()
}

/** Inbound `lane.open` request delivered to a [StreamMux]'s `onIncoming` handler. */
class MuxIncomingRequest internal constructor(
    val streamId: UInt,
    val target: LaneTarget,
    val initWindow: Int,
    val meta: JsonObject?,
    private val acceptHandler: (initWindow: Int?) -> MuxStream,
    private val rejectHandler: (error: HostRpcException?) -> Unit,
) {
    private val settled = AtomicBoolean(false)

    /** Accepts the stream, registers it in [StreamMux], replies `lane.ack { ok: true }`, and returns it. */
    fun accept(initWindow: Int? = null): MuxStream {
        check(settled.compareAndSet(false, true)) { "MuxIncomingRequest already settled" }
        return acceptHandler(initWindow)
    }

    /** Rejects the stream and replies `lane.ack { ok: false, error }`. */
    fun reject(error: HostRpcException? = null) {
        if (!settled.compareAndSet(false, true)) return
        rejectHandler(error)
    }
}

/** A full-duplex, flow-controlled logical stream multiplexed over an encrypted Data Lane. */
class MuxStream internal constructor(
    val id: UInt,
    val target: LaneTarget,
    val meta: JsonObject?,
    initialSendCredit: Int,
    initialReceiveWindow: Int,
    private val creditThreshold: Double,
    private val mux: StreamMux,
) {
    private val lock = Any()
    private val writeMutex = Mutex()
    private var _sendCredit: Int = initialSendCredit
    private var _receiveWindow: Int = initialReceiveWindow
    private var recvInFlight: Int = 0
    private var unackedConsumed: Int = 0
    private var _localEnded: Boolean = false
    private var _localEndSent: Boolean = false
    private var _remoteEnded: Boolean = false
    private var _closed: Boolean = false
    private var closeError: HostRpcException? = null
    private val creditWaiters = ArrayList<Continuation<Unit>>()

    private val eventChannel = Channel<MuxStreamEvent>(Channel.UNLIMITED)

    /** Ordered inbound stream of [MuxStreamEvent.Data], [MuxStreamEvent.End], and [MuxStreamEvent.Closed]. */
    val events: ReceiveChannel<MuxStreamEvent>
        get() = eventChannel

    val sendCredit: Int
        get() = synchronized(lock) { _sendCredit }

    val receiveWindow: Int
        get() = synchronized(lock) { _receiveWindow }

    val isLocalEnded: Boolean
        get() = synchronized(lock) { _localEnded }

    val isRemoteEnded: Boolean
        get() = synchronized(lock) { _remoteEnded }

    val isClosed: Boolean
        get() = synchronized(lock) { _closed }

    /**
     * Writes [data] in chunks bounded by frame limit and per-stream [sendCredit].
     * Suspends waiting for `lane.credit` when `sendCredit == 0` without blocking sibling streams.
     */
    suspend fun write(data: ByteArray) {
        if (data.isEmpty()) return
        writeMutex.withLock {
            checkWritable()
            var offset = 0
            while (offset < data.size) {
                currentCoroutineContext().ensureActive()
                mux.transport.drained(DataLaneConstants.TRANSPORT_HIGH_WATER)
                currentCoroutineContext().ensureActive()

                val desired = minOf(DataLaneConstants.BYTES_PER_FRAME, data.size - offset)
                val reserved = reserveSendCredit(desired)
                val slice = data.copyOfRange(offset, offset + reserved)
                offset += reserved

                try {
                    mux.transport.sendBytes(id, slice)
                } catch (e: CancellationException) {
                    finalize(HostRpcException("unavailable", "Failed writing to stream $id"))
                    throw e
                } catch (_: Throwable) {
                    val err = HostRpcException("unavailable", "Failed writing to stream $id")
                    finalize(err)
                    throw err
                }
            }
        }
    }

    /** Sends `stream.end` (half-close local send direction). */
    suspend fun end() {
        writeMutex.withLock {
            val shouldSend = synchronized(lock) {
                if (_closed || _localEnded) {
                    false
                } else {
                    _localEnded = true
                    true
                }
            }
            if (!shouldSend) return
            try {
                mux.transport.sendJson(DataLaneControlMessage.End(id))
            } catch (e: CancellationException) {
                finalize(HostRpcException("unavailable", "Failed ending stream $id"))
                throw e
            } catch (_: Throwable) {
                val err = HostRpcException("unavailable", "Failed ending stream $id")
                finalize(err)
                throw err
            }
            val shouldFinalize = synchronized(lock) {
                _localEndSent = true
                !_closed && _remoteEnded
            }
            if (shouldFinalize) {
                finalize(null)
            }
        }
    }

    /** Immediately cancels the stream bidirectionally and notifies the peer with `stream.cancel`. */
    fun cancel(error: HostRpcException? = null) {
        val didFinalize = finalize(error)
        if (!didFinalize) return
        runCatching { mux.transport.sendJson(DataLaneControlMessage.Cancel(id, error)) }
    }

    /**
     * Reports [bytes] consumed by the local reader; automatically batches `lane.credit` once
     * consumed bytes reach [creditThreshold] (default 25%) of [receiveWindow].
     */
    fun consume(bytes: Int) {
        if (bytes <= 0) return
        val grant = synchronized(lock) {
            if (_closed || _remoteEnded) return@synchronized 0
            val remainingUnclaimed = maxOf(0, recvInFlight - unackedConsumed)
            val accepted = minOf(bytes, remainingUnclaimed)
            if (accepted <= 0) return@synchronized 0
            unackedConsumed += accepted
            val threshold = maxOf(1, (_receiveWindow * creditThreshold).toInt())
            if (unackedConsumed < threshold) return@synchronized 0
            val addBytes = unackedConsumed
            unackedConsumed = 0
            recvInFlight = maxOf(0, recvInFlight - addBytes)
            addBytes
        }
        if (grant > 0) sendCreditUpdate(grant)
    }

    /**
     * Explicitly grants [bytes] of receive credit immediately (reclaiming in-flight bytes and
     * expanding [receiveWindow] up to [DataLaneConstants.MAX_STREAM_WINDOW_BYTES] if needed).
     */
    fun grantCredit(bytes: Int) {
        if (bytes <= 0) return
        val grant = synchronized(lock) {
            if (_closed || _remoteEnded) return@synchronized 0
            val reclaimed = minOf(bytes, recvInFlight)
            val extra = bytes - reclaimed
            val allowedExtra = minOf(extra, maxOf(0, DataLaneConstants.MAX_STREAM_WINDOW_BYTES - _receiveWindow))
            val total = reclaimed + allowedExtra
            if (total <= 0) return@synchronized 0
            recvInFlight -= reclaimed
            unackedConsumed = maxOf(0, unackedConsumed - reclaimed)
            _receiveWindow += allowedExtra
            total
        }
        if (grant > 0) sendCreditUpdate(grant)
    }

    internal fun applyRemoteCredit(addBytes: Int) {
        var overflow = false
        val waiters = synchronized(lock) {
            if (_closed) return@synchronized emptyList<Continuation<Unit>>()
            if (_sendCredit.toLong() + addBytes.toLong() > DataLaneConstants.MAX_STREAM_WINDOW_BYTES.toLong()) {
                overflow = true
                return@synchronized emptyList<Continuation<Unit>>()
            }
            _sendCredit += addBytes
            val copy = creditWaiters.toList()
            creditWaiters.clear()
            copy
        }
        if (overflow) {
            cancel(HostRpcException("invalid_params", "Peer granted credit exceeding maximum window on stream $id"))
            return
        }
        for (waiter in waiters) waiter.resume(Unit)
    }

    internal fun deliverBytes(data: ByteArray) {
        val errorMsg: String? = synchronized(lock) {
            if (_closed) return
            if (_remoteEnded) return@synchronized "Received bytes after stream.end on stream $id"
            if (recvInFlight + data.size > _receiveWindow) {
                return@synchronized "Peer exceeded receive window on stream $id"
            }
            recvInFlight += data.size
            null
        }
        if (errorMsg != null) {
            cancel(HostRpcException("invalid_params", errorMsg))
            return
        }
        eventChannel.trySend(MuxStreamEvent.Data(data))
    }

    internal fun deliverRemoteEnd() {
        val (shouldEmit, shouldFinalize) = synchronized(lock) {
            if (_closed || _remoteEnded) {
                false to false
            } else {
                _remoteEnded = true
                true to _localEndSent
            }
        }
        if (!shouldEmit) return
        eventChannel.trySend(MuxStreamEvent.End)
        if (shouldFinalize) {
            finalize(null)
        }
    }

    internal fun finalize(error: HostRpcException?): Boolean {
        val (wasOpen, waiters, failure) = synchronized(lock) {
            if (_closed) return@synchronized Triple(false, emptyList<Continuation<Unit>>(), null)
            _closed = true
            closeError = error
            val err = error ?: HostRpcException("unavailable", "Stream $id is closed")
            val w = creditWaiters.toList()
            creditWaiters.clear()
            Triple(true, w, err)
        }
        if (!wasOpen) return false
        for (waiter in waiters) {
            waiter.resumeWithException(failure!!)
        }
        eventChannel.trySend(MuxStreamEvent.Closed(error))
        eventChannel.close()
        mux.removeStream(id)
        return true
    }

    private fun checkWritable() {
        val err = synchronized(lock) {
            when {
                _closed -> closeError ?: HostRpcException("unavailable", "Stream $id is closed")
                _localEnded -> HostRpcException("invalid_params", "Stream $id is already ended")
                else -> null
            }
        }
        if (err != null) throw err
    }

    private fun sendCreditUpdate(addBytes: Int) {
        var remaining = addBytes
        while (remaining > 0) {
            val chunk = minOf(remaining, DataLaneConstants.MAX_STREAM_WINDOW_BYTES)
            remaining -= chunk
            runCatching { mux.transport.sendJson(DataLaneControlMessage.Credit(id, chunk)) }
        }
    }

    private suspend fun reserveSendCredit(maxDesired: Int): Int {
        while (true) {
            currentCoroutineContext().ensureActive()
            var taken = 0
            var failErr: HostRpcException? = null
            synchronized(lock) {
                when {
                    _closed -> failErr = closeError ?: HostRpcException("unavailable", "Stream $id is closed")
                    _sendCredit > 0 -> {
                        taken = minOf(maxDesired, _sendCredit)
                        _sendCredit -= taken
                    }
                }
            }
            if (failErr != null) throw failErr!!
            if (taken > 0) return taken

            suspendCancellableCoroutine<Unit> { cont ->
                val immediate: Result<Unit>? = synchronized(lock) {
                    when {
                        _closed -> Result.failure(
                            closeError ?: HostRpcException("unavailable", "Stream $id is closed"),
                        )
                        _sendCredit > 0 -> Result.success(Unit)
                        else -> {
                            creditWaiters.add(cont)
                            null
                        }
                    }
                }
                if (immediate != null) {
                    immediate.fold(
                        onSuccess = { cont.resume(Unit) },
                        onFailure = { cont.resumeWithException(it) },
                    )
                    return@suspendCancellableCoroutine
                }
                cont.invokeOnCancellation {
                    synchronized(lock) {
                        creditWaiters.removeAll { it === cont }
                    }
                }
            }
        }
    }
}

/** Multiplexes full-duplex logical streams over a single encrypted Data Lane transport. */
class StreamMux(
    val role: StreamMuxRole,
    internal val transport: StreamMuxTransport,
    defaultWindowBytes: Int = DataLaneConstants.DEFAULT_STREAM_WINDOW_BYTES,
    creditThreshold: Double = DataLaneConstants.CREDIT_THRESHOLD,
    private val onIncoming: ((MuxIncomingRequest) -> Unit)? = null,
    private val onActiveCountChange: ((Int) -> Unit)? = null,
) {
    private class PendingOpen(
        val id: UInt,
        val target: LaneTarget,
        val meta: JsonObject?,
        val receiveWindow: Int,
        val deferred: CompletableDeferred<MuxStream>,
        val timer: Job,
    )

    private val defaultWindow: Int = defaultWindowBytes.coerceIn(1, DataLaneConstants.MAX_STREAM_WINDOW_BYTES)
    private val effectiveThreshold: Double = creditThreshold.coerceIn(0.05, 0.95)
    private val lock = Any()
    private var nextLocalId: UInt = if (role == StreamMuxRole.INITIATOR) 1u else 2u
    private val streams = HashMap<UInt, MuxStream>()
    private val pendingOpens = HashMap<UInt, PendingOpen>()
    private var closed: Boolean = false
    private var closeError: HostRpcException? = null
    private var notifiedActiveCount: Int = -1
    private var notifyingActiveCount: Boolean = false

    /** Total active + opening streams on this multiplexer. */
    val activeCount: Int
        get() = synchronized(lock) { streams.size + pendingOpens.size }

    val isClosed: Boolean
        get() = synchronized(lock) { closed }

    /** Opens a new logical stream targeting [target] and awaits `lane.ack`. */
    suspend fun openStream(
        target: LaneTarget,
        initWindow: Int? = null,
        meta: JsonObject? = null,
        timeoutMs: Long = DataLaneConstants.DEFAULT_OPEN_TIMEOUT_MS,
    ): MuxStream {
        currentCoroutineContext().ensureActive()
        val window = initWindow ?: defaultWindow
        if (!DataLaneValidation.isValidWindow(window)) {
            throw HostRpcException("invalid_params", "Invalid initWindow: $window")
        }
        if (!DataLaneValidation.isValidMeta(meta)) {
            throw HostRpcException("invalid_params", "lane.open meta exceeds ${DataLaneConstants.MAX_META_BYTES} bytes")
        }

        val deferred = CompletableDeferred<MuxStream>()
        val streamId: UInt = synchronized(lock) {
            if (closed) {
                throw closeError ?: HostRpcException("unavailable", "Data lane is closed")
            }
            if (streams.size + pendingOpens.size >= DataLaneConstants.MAX_STREAMS) {
                throw HostRpcException("busy", "Maximum concurrent data lane streams reached")
            }
            val id = nextLocalId
            if (id < 1u || id > UInt.MAX_VALUE - 2u) {
                throw HostRpcException("unavailable", "Stream ID space exhausted")
            }
            nextLocalId = id + 2u

            val timer = muxScope.launch {
                delay(timeoutMs)
                failPendingOpen(
                    id = id,
                    error = HostRpcException("timeout", "Timed out waiting for lane.ack on stream $id"),
                    sendCancel = true,
                )
            }
            pendingOpens[id] = PendingOpen(
                id = id,
                target = target,
                meta = meta,
                receiveWindow = window,
                deferred = deferred,
                timer = timer,
            )
            id
        }

        try {
            notifyActiveCount()
        } catch (t: Throwable) {
            val removed = removePendingOpen(streamId)
            removed?.timer?.cancel()
            removed?.deferred?.cancel()
            throw t
        }

        return try {
            try {
                transport.sendJson(DataLaneControlMessage.Open(streamId, target, window, meta))
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                val err = HostRpcException("unavailable", "Failed sending lane.open")
                if (!failPendingOpen(id = streamId, error = err, sendCancel = false)) {
                    val opened = synchronized(lock) { streams[streamId] }
                    if (opened != null) {
                        opened.cancel(err)
                        throw err
                    }
                }
            }

            val stream = deferred.await()
            // `CompletableDeferred.await()` returns via its fast path without checking caller
            // cancellation when `handleAckOk()` completed `deferred` before suspension.
            currentCoroutineContext().ensureActive()
            stream
        } catch (e: CancellationException) {
            cancelPendingOpen(streamId)
            throw e
        }
    }

    /** Processes one decoded JSON control message arriving from the underlying encrypted channel. */
    fun handleJson(value: JsonElement) {
        if (isClosed) return
        val message = DataLaneControlMessage.fromJson(value)
        if (message == null) {
            val badId = DataLaneControlMessage.invalidLaneOpenStreamId(value)
            if (badId != null && role.isRemoteStreamId(badId)) {
                runCatching {
                    transport.sendJson(
                        DataLaneControlMessage.AckReject(
                            stream = badId,
                            error = HostRpcException("unsupported", "Unsupported lane.open target or parameters"),
                        ),
                    )
                }
            }
            return
        }

        when (message) {
            is DataLaneControlMessage.Open -> handleIncomingOpen(message)
            is DataLaneControlMessage.AckOk -> handleAckOk(message.stream, message.initWindow)
            is DataLaneControlMessage.AckReject -> handleAckReject(message.stream, message.error)
            is DataLaneControlMessage.Credit -> {
                synchronized(lock) { streams[message.stream] }?.applyRemoteCredit(message.addBytes)
            }
            is DataLaneControlMessage.End -> {
                synchronized(lock) { streams[message.stream] }?.deliverRemoteEnd()
            }
            is DataLaneControlMessage.Cancel -> {
                val (pending, stream) = synchronized(lock) {
                    pendingOpens.remove(message.stream) to streams[message.stream]
                }
                if (pending != null) {
                    pending.timer.cancel()
                    notifyActiveCount()
                    pending.deferred.completeExceptionally(
                        message.error ?: HostRpcException("unavailable", "Stream ${message.stream} cancelled by peer"),
                    )
                    return
                }
                stream?.finalize(message.error)
            }
        }
    }

    /** Processes one binary `bytes` frame arriving from the underlying encrypted channel. */
    fun handleBytes(stream: UInt, data: ByteArray) {
        synchronized(lock) { streams[stream] }?.deliverBytes(data)
    }

    /** Closes the multiplexer and tears down all active and opening streams. */
    fun close(error: HostRpcException? = null) {
        val teardown = synchronized(lock) {
            if (closed) return@synchronized null
            closed = true
            closeError = error
            val err = error ?: HostRpcException("unavailable", "Data lane closed")
            val activeStreams = streams.values.toList()
            val opens = pendingOpens.values.toList()
            streams.clear()
            pendingOpens.clear()
            Triple(activeStreams, opens, err)
        } ?: return

        val (activeStreams, opens, err) = teardown
        for (open in opens) {
            open.timer.cancel()
            open.deferred.completeExceptionally(err)
        }
        for (stream in activeStreams) {
            stream.finalize(error)
        }
        notifyActiveCount()
    }

    internal fun removeStream(id: UInt) {
        val removed = synchronized(lock) {
            streams.remove(id) != null
        }
        if (removed) {
            notifyActiveCount()
        }
    }

    private fun handleIncomingOpen(msg: DataLaneControlMessage.Open) {
        if (!role.isRemoteStreamId(msg.stream)) {
            runCatching {
                transport.sendJson(
                    DataLaneControlMessage.AckReject(
                        stream = msg.stream,
                        error = HostRpcException("invalid_params", "Invalid stream ID parity for peer"),
                    ),
                )
            }
            return
        }
        val rejectErr: HostRpcException? = synchronized(lock) {
            when {
                closed -> HostRpcException("unavailable", "Data lane closed")
                msg.stream in streams || msg.stream in pendingOpens ->
                    HostRpcException("conflict", "Stream ${msg.stream} already exists")
                streams.size + pendingOpens.size >= DataLaneConstants.MAX_STREAMS ->
                    HostRpcException("busy", "Too many concurrent streams")
                else -> null
            }
        }
        if (rejectErr != null) {
            runCatching { transport.sendJson(DataLaneControlMessage.AckReject(msg.stream, rejectErr)) }
            return
        }
        val handler = onIncoming
        if (handler == null) {
            runCatching {
                transport.sendJson(
                    DataLaneControlMessage.AckReject(
                        stream = msg.stream,
                        error = HostRpcException("unsupported", "Incoming data lane streams are not accepted"),
                    ),
                )
            }
            return
        }

        val request = MuxIncomingRequest(
            streamId = msg.stream,
            target = msg.target,
            initWindow = msg.initWindow,
            meta = msg.meta,
            acceptHandler = { localWindow ->
                val recvWindow = (localWindow ?: defaultWindow).coerceIn(1, DataLaneConstants.MAX_STREAM_WINDOW_BYTES)
                val stream = MuxStream(
                    id = msg.stream,
                    target = msg.target,
                    meta = msg.meta,
                    initialSendCredit = msg.initWindow,
                    initialReceiveWindow = recvWindow,
                    creditThreshold = effectiveThreshold,
                    mux = this,
                )
                val accepted = synchronized(lock) {
                    if (closed) false else {
                        streams[msg.stream] = stream
                        true
                    }
                }
                if (!accepted) {
                    stream.finalize(HostRpcException("unavailable", "Data lane closed"))
                    stream
                } else {
                    val sent = runCatching {
                        transport.sendJson(DataLaneControlMessage.AckOk(msg.stream, recvWindow))
                    }.isSuccess
                    if (sent) {
                        notifyActiveCount()
                    } else {
                        stream.finalize(
                            HostRpcException("unavailable", "Failed sending lane.ack for stream ${msg.stream}"),
                        )
                    }
                    stream
                }
            },
            rejectHandler = { err ->
                runCatching { transport.sendJson(DataLaneControlMessage.AckReject(msg.stream, err)) }
            },
        )
        handler(request)
    }

    private fun handleAckOk(streamId: UInt, peerWindow: Int) {
        var sendStaleCancel = false
        val resolved = synchronized(lock) {
            if (closed) return@synchronized null
            val pending = pendingOpens.remove(streamId)
            if (pending == null) {
                if (role.isLocalStreamId(streamId) && streamId !in streams) {
                    sendStaleCancel = true
                }
                return@synchronized null
            }
            val stream = MuxStream(
                id = streamId,
                target = pending.target,
                meta = pending.meta,
                initialSendCredit = peerWindow,
                initialReceiveWindow = pending.receiveWindow,
                creditThreshold = effectiveThreshold,
                mux = this,
            )
            streams[streamId] = stream
            pending to stream
        }
        if (resolved == null) {
            if (sendStaleCancel) {
                runCatching { transport.sendJson(DataLaneControlMessage.Cancel(streamId, null)) }
            }
            return
        }
        val (pending, stream) = resolved
        pending.timer.cancel()
        notifyActiveCount()
        pending.deferred.complete(stream)
    }

    private fun handleAckReject(streamId: UInt, error: HostRpcException?) {
        val pending = removePendingOpen(streamId) ?: return
        pending.timer.cancel()
        notifyActiveCount()
        pending.deferred.completeExceptionally(
            error ?: HostRpcException("unavailable", "Stream $streamId rejected by host"),
        )
    }

    private fun cancelPendingOpen(id: UInt) {
        val (pending, openedStream) = synchronized(lock) {
            pendingOpens.remove(id) to streams[id]
        }
        if (pending != null) {
            pending.timer.cancel()
            notifyActiveCount()
            runCatching { transport.sendJson(DataLaneControlMessage.Cancel(id, null)) }
            pending.deferred.cancel()
        } else {
            openedStream?.cancel()
        }
    }

    private fun failPendingOpen(id: UInt, error: HostRpcException, sendCancel: Boolean): Boolean {
        val pending = removePendingOpen(id) ?: return false
        pending.timer.cancel()
        notifyActiveCount()
        if (sendCancel) {
            runCatching { transport.sendJson(DataLaneControlMessage.Cancel(id, error)) }
        }
        pending.deferred.completeExceptionally(error)
        return true
    }

    private fun removePendingOpen(id: UInt): PendingOpen? = synchronized(lock) { pendingOpens.remove(id) }

    /**
     * Serializes `onActiveCountChange` outside [lock] while reading the live count, so an earlier
     * stale `count > 0` callback (for example from a racing `handleAckOk` or `openStream`) can
     * never overwrite a newer `0` transition and cancel [ClientDataLane]'s idle timer.
     */
    private fun notifyActiveCount() {
        val listener = onActiveCountChange ?: return
        var nextCount = synchronized(lock) {
            val current = streams.size + pendingOpens.size
            if (notifyingActiveCount || current == notifiedActiveCount) {
                return
            }
            notifyingActiveCount = true
            notifiedActiveCount = current
            current
        }
        while (true) {
            try {
                listener(nextCount)
            } catch (t: Throwable) {
                synchronized(lock) {
                    notifiedActiveCount = -1
                    notifyingActiveCount = false
                }
                throw t
            }
            nextCount = synchronized(lock) {
                val current = streams.size + pendingOpens.size
                if (current != notifiedActiveCount) {
                    notifiedActiveCount = current
                    current
                } else {
                    notifyingActiveCount = false
                    return
                }
            }
        }
    }
}

private val muxScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
