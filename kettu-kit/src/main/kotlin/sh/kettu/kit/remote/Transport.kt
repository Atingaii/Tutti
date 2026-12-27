// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.EOFException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.UnknownHostException
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLEngine
import javax.net.ssl.TrustManager
import javax.net.ssl.X509ExtendedTrustManager
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * 底层传输层抽象：无论底层是直连 TCP、中继 WebSocket 还是内存通道，
 * 每条消息都对应一条完整且保序的 Noise 消息（握手帧或加密传输帧）。
 */
interface Transport {
    /** 将一条 Noise 消息排入发送队列并保证按序发出。 */
    fun send(message: ByteArray)

    /** 挂起读取下一条完整消息；通道关闭后抛出 [TransportException]。同一时刻仅允许一个读取协程调用。 */
    suspend fun receive(): ByteArray

    /** 关闭底层连接并唤醒所有等待中的读写。 */
    fun close()

    /** 挂起直至未发送缓冲字节数低于 [limit]，或连接已关闭（用于流式上传背压控制）。 */
    suspend fun drained(below: Int) {}
}

/** 传输层异常类型。 */
class TransportException(
    val reason: Reason,
    message: String = reason.name,
    cause: Throwable? = null,
) : Exception(message, cause) {
    enum class Reason {
        /** 连接已关闭。 */
        CLOSED,
        /** 单条消息超过 65535 字节 Noise 上限。 */
        TOO_LONG,
        /** 目标主机或端口地址无效。 */
        INVALID_ADDRESS,
    }
}

/**
 * 直连裸 TCP 传输实现：无外层 TLS（通道内部由 Noise 全程端到端加密）。
 *
 * 默认采用 **2 字节大端无符号长度前缀**，与 Kettu 桌面主机 `direct.ts`/`stream-transport.ts`
 * 以及 iOS `TCPTransport` 保持 100% 线上协议一致（主机端通过首字节 `< 0x41` 区分通道流与 HTTP 请求，
 * 且 Noise 单消息最大 65535 字节）。如需自定义 4 字节前缀可通过 [headerBytes] 指定。
 */
class TcpTransport private constructor(
    private val socket: Socket,
    private val headerBytes: Int = DEFAULT_HEADER_BYTES,
) : Transport {
    private val input = BufferedInputStream(socket.getInputStream())
    private val output = BufferedOutputStream(socket.getOutputStream())
    private val sendQueue = Channel<ByteArray>(Channel.UNLIMITED)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val lock = Any()
    private var unsentBytes: Int = 0
    private var closed: Boolean = false
    private val drainWaiters = ArrayList<Pair<Int, Continuation<Unit>>>()

    init {
        scope.launch {
            try {
                for (framed in sendQueue) {
                    output.write(framed)
                    output.flush()
                    releaseUnsent(framed.size)
                }
            } catch (_: Throwable) {
                close()
            }
        }
    }

    override fun send(message: ByteArray) {
        if (message.size > MAX_NOISE_MESSAGE) {
            throw TransportException(TransportException.Reason.TOO_LONG, "Noise 消息超过 65535 字节")
        }
        val framed = ByteArray(headerBytes + message.size)
        if (headerBytes == 2) {
            framed[0] = ((message.size ushr 8) and 0xff).toByte()
            framed[1] = (message.size and 0xff).toByte()
        } else {
            framed[0] = ((message.size ushr 24) and 0xff).toByte()
            framed[1] = ((message.size ushr 16) and 0xff).toByte()
            framed[2] = ((message.size ushr 8) and 0xff).toByte()
            framed[3] = (message.size and 0xff).toByte()
        }
        message.copyInto(framed, headerBytes)

        val accepted = synchronized(lock) {
            if (closed) false else {
                unsentBytes += framed.size
                true
            }
        }
        if (!accepted) {
            throw TransportException(TransportException.Reason.CLOSED, "TCP 连接已关闭")
        }
        val result = sendQueue.trySend(framed)
        if (result.isFailure) {
            releaseUnsent(framed.size)
            throw TransportException(TransportException.Reason.CLOSED, "TCP 发送队列已关闭")
        }
    }

    override suspend fun receive(): ByteArray = suspendCancellableCoroutine { cont ->
        if (synchronized(lock) { closed }) {
            cont.resumeWithException(TransportException(TransportException.Reason.CLOSED, "TCP 连接已关闭"))
            return@suspendCancellableCoroutine
        }
        cont.invokeOnCancellation {
            close()
        }
        ioScope.launch {
            try {
                if (!cont.isActive) {
                    close()
                    return@launch
                }
                val header = readExact(headerBytes)
                val length = if (headerBytes == 2) {
                    ((header[0].toInt() and 0xff) shl 8) or (header[1].toInt() and 0xff)
                } else {
                    ((header[0].toInt() and 0xff) shl 24) or
                        ((header[1].toInt() and 0xff) shl 16) or
                        ((header[2].toInt() and 0xff) shl 8) or
                        (header[3].toInt() and 0xff)
                }
                if (length < 0 || length > MAX_NOISE_MESSAGE) {
                    close()
                    if (cont.isActive) {
                        cont.resumeWithException(
                            TransportException(TransportException.Reason.TOO_LONG, "收到非法长度前缀: $length"),
                        )
                    }
                    return@launch
                }
                val payload = if (length == 0) ByteArray(0) else readExact(length)
                cont.resume(payload) { _, _, _ ->
                    close()
                }
            } catch (e: TransportException) {
                close()
                if (cont.isActive) {
                    cont.resumeWithException(e)
                }
            } catch (e: Throwable) {
                close()
                if (cont.isActive) {
                    cont.resumeWithException(TransportException(TransportException.Reason.CLOSED, "TCP 读取失败", e))
                }
            }
        }
    }

    override suspend fun drained(below: Int) {
        suspendCancellableCoroutine<Unit> { cont ->
            val immediate = synchronized(lock) {
                if (closed || unsentBytes < below) {
                    true
                } else {
                    drainWaiters.add(below to cont)
                    false
                }
            }
            if (immediate) cont.resume(Unit)
            cont.invokeOnCancellation {
                synchronized(lock) {
                    drainWaiters.removeAll { it.second === cont }
                }
            }
        }
    }

    override fun close() {
        val toResume: List<Continuation<Unit>> = synchronized(lock) {
            if (closed) return
            closed = true
            val list = drainWaiters.map { it.second }
            drainWaiters.clear()
            list
        }
        sendQueue.close()
        try {
            socket.close()
        } catch (_: Throwable) {
        }
        scope.cancel()
        for (cont in toResume) {
            cont.resume(Unit)
        }
    }

    private fun releaseUnsent(count: Int) {
        val toResume = synchronized(lock) {
            unsentBytes = maxOf(0, unsentBytes - count)
            val ready = ArrayList<Continuation<Unit>>()
            val iterator = drainWaiters.iterator()
            while (iterator.hasNext()) {
                val (limit, cont) = iterator.next()
                if (closed || unsentBytes < limit) {
                    ready.add(cont)
                    iterator.remove()
                }
            }
            ready
        }
        for (cont in toResume) {
            cont.resume(Unit)
        }
    }

    private fun readExact(count: Int): ByteArray {
        val buf = ByteArray(count)
        var offset = 0
        while (offset < count) {
            val read = input.read(buf, offset, count - offset)
            if (read < 0) throw EOFException("对端关闭 TCP 流")
            offset += read
        }
        return buf
    }

    companion object {
        /** 默认 2 字节大端长度前缀，与 Kettu 桌面主机和 iOS 端一致。 */
        const val DEFAULT_HEADER_BYTES: Int = 2

        /** 专用 IO 派发作用域：将阻塞的 DNS/connect/read 隔离，确保协程取消时可立刻关闭 socket 并返回。 */
        private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

        /** 连接到指定直连地址，支持协程取消与超时。 */
        suspend fun connect(
            address: DirectAddress,
            timeoutMs: Int = 10_000,
            headerBytes: Int = DEFAULT_HEADER_BYTES,
        ): TcpTransport = connect(
            address = address,
            timeoutMs = timeoutMs,
            headerBytes = headerBytes,
            socketFactory = ::Socket,
        )

        /** 内部测试入口：允许注入自定义 [Socket] 工厂以确定性模拟慢连接与取消竞态。 */
        internal suspend fun connect(
            address: DirectAddress,
            timeoutMs: Int = 10_000,
            headerBytes: Int = DEFAULT_HEADER_BYTES,
            socketFactory: () -> Socket,
        ): TcpTransport {
            if (address.host.isBlank() || address.port !in 1..65535) {
                throw TransportException(TransportException.Reason.INVALID_ADDRESS, "无效直连地址: $address")
            }
            require(headerBytes == 2 || headerBytes == 4) { "headerBytes 仅支持 2 或 4" }
            return suspendCancellableCoroutine { cont ->
                val socket = socketFactory()
                val cancelled = AtomicBoolean(false)
                cont.invokeOnCancellation {
                    cancelled.set(true)
                    runCatching { socket.close() }
                }
                ioScope.launch {
                    var created: TcpTransport? = null
                    try {
                        if (cancelled.get() || !cont.isActive) {
                            runCatching { socket.close() }
                            return@launch
                        }
                        val endpoint = InetSocketAddress(address.host, address.port)
                        if (endpoint.isUnresolved) {
                            throw UnknownHostException("无法解析主机地址: ${address.host}")
                        }
                        if (cancelled.get() || !cont.isActive) {
                            runCatching { socket.close() }
                            return@launch
                        }
                        socket.tcpNoDelay = true
                        socket.keepAlive = true
                        socket.connect(endpoint, timeoutMs)
                        if (cancelled.get() || !cont.isActive) {
                            runCatching { socket.close() }
                            return@launch
                        }
                        val transport = TcpTransport(socket, headerBytes)
                        created = transport
                        if (cancelled.get() || !cont.isActive) {
                            transport.close()
                            return@launch
                        }
                        cont.resume(transport) { _, value, _ ->
                            value.close()
                        }
                    } catch (e: Throwable) {
                        created?.close() ?: runCatching { socket.close() }
                        if (cont.isActive) {
                            cont.resumeWithException(
                                TransportException(
                                    TransportException.Reason.CLOSED,
                                    "TCP 连接失败: ${address.host}:${address.port}",
                                    e,
                                ),
                            )
                        }
                    }
                }
            }
        }

        /** 将已连接的底层 [Socket] 包装为 [TcpTransport]（便于服务端/测试回环使用）。 */
        fun wrap(socket: Socket, headerBytes: Int = DEFAULT_HEADER_BYTES): TcpTransport {
            require(headerBytes == 2 || headerBytes == 4) { "headerBytes 仅支持 2 或 4" }
            socket.tcpNoDelay = true
            return TcpTransport(socket, headerBytes)
        }
    }
}

/**
 * 证书 SPKI SHA-256 指纹固定工具（对照 iOS `RelayPin.swift`）。
 *
 * 对于位于裸 IP 地址的自建中继或区域节点，仅按其签名区域列表或配对码给出的
 * SubjectPublicKeyInfo SHA-256 base64url 指纹校验叶证书（忽略签发者、SAN 与有效期）；
 * 未提供 pin 时完全交由系统默认 TLS 信任链验证。
 */
object RelayPin {
    /** 从原始 X.509 DER 证书字节计算 SPKI 的 SHA-256 base64url 指纹，无法解析返回 null。 */
    fun pin(certificateDer: ByteArray): String? {
        val spki = subjectPublicKeyInfo(certificateDer) ?: return null
        return Base64Url.encode(CryptoPrimitives.sha256(spki))
    }

    /** 从 [X509Certificate] 计算 SPKI 的 SHA-256 base64url 指纹（优先直接切原始 DER 以与 Go/iOS 严格一致）。 */
    fun pin(certificate: X509Certificate): String {
        val spki = runCatching { subjectPublicKeyInfo(certificate.encoded) }.getOrNull()
            ?: certificate.publicKey.encoded
        return Base64Url.encode(CryptoPrimitives.sha256(spki))
    }

    /** 校验叶证书是否匹配指定 [pin]。 */
    fun matches(certificate: X509Certificate, pin: String): Boolean =
        pin(certificate) == pin

    /**
     * 解析 X.509 DER 证书并提取其中的 SubjectPublicKeyInfo 完整 TLV 切片（含 tag 与 length）。
     * Certificate ::= SEQUENCE { tbsCertificate SEQUENCE { [0] version OPTIONAL, serialNumber,
     * signature, issuer, validity, subject, subjectPublicKeyInfo, ... }, ... }
     */
    fun subjectPublicKeyInfo(der: ByteArray): ByteArray? {
        val cert = derElement(der, 0) ?: return null
        if (cert.tag != 0x30) return null
        val tbs = derElement(der, cert.contentStart) ?: return null
        if (tbs.tag != 0x30) return null
        var offset = tbs.contentStart
        val first = derElement(der, offset)
        if (first != null && first.tag == 0xa0) {
            offset = first.end
        }
        repeat(5) {
            val skipped = derElement(der, offset) ?: return null
            if (skipped.end > tbs.end) return null
            offset = skipped.end
        }
        val spki = derElement(der, offset) ?: return null
        if (spki.tag != 0x30 || spki.end > tbs.end) return null
        return der.copyOfRange(offset, spki.end)
    }

    /**
     * 基于给定的 [baseClient] 构建支持 SPKI 指纹校验的 [OkHttpClient]。
     * 当 [pin] 为 null 时直接返回 [baseClient]；非 null 时启用仅校验叶证书 SPKI 指纹的信任管理器与主机名校验器。
     */
    fun applyPin(baseClient: OkHttpClient, pin: String?): OkHttpClient {
        if (pin == null) return baseClient
        // 使用 X509ExtendedTrustManager 兼容 Android Conscrypt 与 OkHttp 的全部校验入口，
        // 仅按叶证书 SPKI SHA-256 指纹放行，不受裸 IP 自签证书无 CA / 无 SAN / 有效期影响。
        val trustManager = object : X509ExtendedTrustManager() {
            private fun verifyLeaf(chain: Array<out X509Certificate>?) {
                val leaf = chain?.firstOrNull()
                    ?: throw CertificateException("服务端未返回证书链")
                if (!matches(leaf, pin)) {
                    throw CertificateException("服务端证书 SPKI 指纹与期望 pin 不匹配")
                }
            }

            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                throw CertificateException("不支持客户端证书校验")
            }

            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?, socket: Socket?) {
                throw CertificateException("不支持客户端证书校验")
            }

            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?, engine: SSLEngine?) {
                throw CertificateException("不支持客户端证书校验")
            }

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                verifyLeaf(chain)
            }

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?, socket: Socket?) {
                verifyLeaf(chain)
            }

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?, engine: SSLEngine?) {
                verifyLeaf(chain)
            }

            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }
        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf<TrustManager>(trustManager), SecureRandom())
        val verifier = HostnameVerifier { _, session ->
            val leaf = session.peerCertificates?.firstOrNull() as? X509Certificate ?: return@HostnameVerifier false
            matches(leaf, pin)
        }
        return baseClient.newBuilder()
            .sslSocketFactory(sslContext.socketFactory, trustManager)
            .hostnameVerifier(verifier)
            .build()
    }

    private data class DerElement(val tag: Int, val contentStart: Int, val end: Int)

    private fun derElement(bytes: ByteArray, offset: Int): DerElement? {
        if (offset + 2 > bytes.size) return null
        val tag = bytes[offset].toInt() and 0xff
        var length = bytes[offset + 1].toInt() and 0xff
        var content = offset + 2
        if ((length and 0x80) != 0) {
            val count = length and 0x7f
            if (count !in 1..4 || content + count > bytes.size) return null
            length = 0
            for (i in 0 until count) {
                length = (length shl 8) or (bytes[content + i].toInt() and 0xff)
            }
            content += count
        }
        val end = content + length
        if (end < content || end > bytes.size) return null
        return DerElement(tag, content, end)
    }
}

/** 中继 WebSocket 帧消息。 */
sealed class RelaySocketMessage {
    data class Text(val text: String) : RelaySocketMessage()
    class Data(val data: ByteArray) : RelaySocketMessage() {
        override fun equals(other: Any?): Boolean =
            this === other || (other is Data && data.contentEquals(other.data))

        override fun hashCode(): Int = data.contentHashCode()
    }
}

/** Relay WebSocket close exception carrying the optional server close code, HTTP status, and I/O cause. */
class RelaySocketClosedException(
    val code: Int?,
    message: String = "WebSocket closed (code=$code)",
    cause: Throwable? = null,
    val httpStatus: Int? = null,
) : Exception(message, cause)

/** 中继 WebSocket 连接抽象，便于单元测试替换模拟实现。 */
interface RelaySocket {
    /** 建立连接并等待握手打开，失败抛出异常。 */
    suspend fun open()

    /** 入队发送文本或二进制消息。 */
    fun send(message: RelaySocketMessage)

    /** 挂起接收下一条消息；连接关闭后抛出 [RelaySocketClosedException]。 */
    suspend fun receive(): RelaySocketMessage

    /** 挂起等待底层待发字节低于 [limit] 或连接关闭。 */
    suspend fun drained(below: Int)

    /** 以正常关闭码 1000 关闭连接。 */
    fun close()
}

/**
 * 基于 OkHttp WebSocket 的中继连接实现，支持可选 [RelayPin] 证书 SPKI SHA-256 指纹固定。
 */
class OkHttpRelaySocket(
    private val url: String,
    private val pin: String? = null,
    baseClient: OkHttpClient = defaultOkHttpClient,
) : RelaySocket {
    private val client: OkHttpClient = RelayPin.applyPin(baseClient, pin)
    private val incoming = Channel<RelaySocketMessage>(Channel.UNLIMITED)
    private val opened = CompletableDeferred<Unit>()

    private val lock = Any()
    private var webSocket: WebSocket? = null
    private var started: Boolean = false
    private var isOpen: Boolean = false
    private var closed: Boolean = false
    private var closeCode: Int? = null
    private var closeCause: Throwable? = null
    private var closeHttpStatus: Int? = null

    override suspend fun open() {
        val shouldStart = synchronized(lock) {
            if (closed || started) false else {
                started = true
                true
            }
        }
        if (shouldStart) {
            val request = Request.Builder().url(url).build()
            val ws = client.newWebSocket(request, object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    val alreadyClosed = synchronized(lock) {
                        this@OkHttpRelaySocket.webSocket = webSocket
                        if (closed) {
                            true
                        } else {
                            isOpen = true
                            false
                        }
                    }
                    if (alreadyClosed) {
                        webSocket.cancel()
                        return
                    }
                    opened.complete(Unit)
                }

                override fun onMessage(webSocket: WebSocket, text: String) {
                    incoming.trySend(RelaySocketMessage.Text(text))
                }

                override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                    incoming.trySend(RelaySocketMessage.Data(bytes.toByteArray()))
                }

                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                    // Echo normal close frame safely so reserved server codes never prevent markClosed.
                    runCatching { webSocket.close(1000, null) }
                    markClosed(code)
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    markClosed(code)
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    markClosed(code = null, cause = t, httpStatus = response?.code)
                }
            })
            val cancelNow = synchronized(lock) {
                if (webSocket == null) {
                    webSocket = ws
                }
                closed
            }
            if (cancelNow) {
                ws.cancel()
            }
        }
        try {
            opened.await()
        } catch (e: CancellationException) {
            close()
            throw e
        }
    }

    override fun send(message: RelaySocketMessage) {
        val ws = synchronized(lock) {
            if (closed) null else webSocket
        } ?: return
        val ok = when (message) {
            is RelaySocketMessage.Text -> ws.send(message.text)
            is RelaySocketMessage.Data -> ws.send(message.data.toByteString())
        }
        if (!ok) close()
    }

    override suspend fun receive(): RelaySocketMessage {
        val result = incoming.receiveCatching()
        val msg = result.getOrNull()
        if (msg != null) return msg
        val (code, cause, httpStatus) = synchronized(lock) {
            Triple(closeCode, closeCause, closeHttpStatus)
        }
        throw RelaySocketClosedException(code = code, cause = cause, httpStatus = httpStatus)
    }

    override suspend fun drained(below: Int) {
        while (true) {
            val (isClosed, queued) = synchronized(lock) { closed to (webSocket?.queueSize() ?: 0L) }
            if (isClosed || queued < below) return
            kotlinx.coroutines.delay(5)
        }
    }

    override fun close() {
        val (ws, wasOpen) = synchronized(lock) {
            val current = webSocket
            val openedBefore = isOpen
            if (!closed) {
                closed = true
            }
            current to openedBefore
        }
        opened.completeExceptionally(RelaySocketClosedException(null))
        incoming.close()
        if (ws != null) {
            if (!wasOpen) {
                // Cancel in-flight upgrade immediately so stalled handshakes do not occupy OkHttp
                // Dispatcher per-host slots.
                ws.cancel()
            } else {
                val closedGracefully = runCatching { ws.close(1000, null) }.getOrDefault(false)
                if (!closedGracefully) {
                    ws.cancel()
                }
            }
        }
    }

    private fun markClosed(code: Int?, cause: Throwable? = null, httpStatus: Int? = null) {
        synchronized(lock) {
            if (closeCode == null && code != null) closeCode = code
            if (closeCause == null && cause != null) closeCause = cause
            if (closeHttpStatus == null && httpStatus != null) closeHttpStatus = httpStatus
            closed = true
        }
        opened.completeExceptionally(
            RelaySocketClosedException(code = code, cause = cause, httpStatus = httpStatus),
        )
        incoming.close()
    }

    companion object {
        @Volatile
        private var clientInitialized: Boolean = false

        /**
         * Ensures RFC 6455 WebSocket upgrade compatibility behind reverse proxies and mobile
         * carrier middleboxes on OkHttp 4.12:
         * - Omits `Sec-WebSocket-Extensions` on the wire (matching `kettu-relay`'s disabled
         *   compression on already-encrypted Noise frames so proxies never negotiate unsupported
         *   `permessage-deflate` parameters rejected by OkHttp);
         * - Normalizes HTTP 101 `Connection` / `Upgrade` token lists or repeated headers (for
         *   example `Connection: keep-alive, Upgrade`) before OkHttp 4.12's exact-equality check.
         */
        internal val webSocketUpgradeCompatInterceptor: Interceptor = Interceptor { chain ->
            val original = chain.request()
            val request = if (original.header("Upgrade").equals("websocket", ignoreCase = true) &&
                original.header("Sec-WebSocket-Extensions") != null
            ) {
                original.newBuilder().removeHeader("Sec-WebSocket-Extensions").build()
            } else {
                original
            }
            val response = chain.proceed(request)
            if (response.code != 101) return@Interceptor response
            val rawConnection = response.header("Connection")
            val normalizeConnection = !"Upgrade".equals(rawConnection, ignoreCase = true) &&
                headerContainsToken(response.headers("Connection"), "upgrade")
            val rawUpgrade = response.header("Upgrade")
            val normalizeUpgrade = !"websocket".equals(rawUpgrade, ignoreCase = true) &&
                headerContainsToken(response.headers("Upgrade"), "websocket")
            if (!normalizeConnection && !normalizeUpgrade) return@Interceptor response
            val builder = response.newBuilder()
            if (normalizeConnection) builder.header("Connection", "Upgrade")
            if (normalizeUpgrade) builder.header("Upgrade", "websocket")
            builder.build()
        }

        internal fun headerContainsToken(values: List<String>, token: String): Boolean {
            for (value in values) {
                for (part in value.split(',')) {
                    if (part.trim().equals(token, ignoreCase = true)) return true
                }
            }
            return false
        }

        internal val defaultOkHttpClient: OkHttpClient by lazy {
            clientInitialized = true
            val dispatcher = okhttp3.Dispatcher().apply {
                maxRequests = 64
                maxRequestsPerHost = 16
            }
            OkHttpClient.Builder()
                .dispatcher(dispatcher)
                .followRedirects(false)
                .followSslRedirects(false)
                .addInterceptor(webSocketUpgradeCompatInterceptor)
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(0, TimeUnit.MILLISECONDS)
                .writeTimeout(15, TimeUnit.SECONDS)
                .build()
        }

        /** Evicts idle pooled HTTP/TCP connections after a network transition. */
        fun evictConnections() {
            if (clientInitialized) {
                defaultOkHttpClient.connectionPool.evictAll()
            }
        }
    }
}

/**
 * 基于 WebSocket（支持 SPKI Pin）的 [Transport] 实现：
 * 将二进制 WebSocket 帧直接映射为 Noise 消息，文本控制帧交给可选回调处理。
 */
class WebSocketTransport(
    private val socket: RelaySocket,
    private val onText: (String) -> Unit = {},
) : Transport {
    override fun send(message: ByteArray) {
        if (message.size > MAX_NOISE_MESSAGE) {
            throw TransportException(TransportException.Reason.TOO_LONG, "Noise 消息超过 65535 字节")
        }
        socket.send(RelaySocketMessage.Data(message))
    }

    override suspend fun receive(): ByteArray {
        while (true) {
            val msg = try {
                socket.receive()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                throw TransportException(TransportException.Reason.CLOSED, "WebSocket 已关闭", e)
            }
            when (msg) {
                is RelaySocketMessage.Text -> onText(msg.text)
                is RelaySocketMessage.Data -> {
                    if (msg.data.size > MAX_NOISE_MESSAGE) {
                        socket.close()
                        throw TransportException(TransportException.Reason.TOO_LONG, "收到超长二进制帧")
                    }
                    return msg.data
                }
            }
        }
    }

    override fun close() {
        socket.close()
    }

    override suspend fun drained(below: Int) {
        socket.drained(below)
    }

    companion object {
        /** 打开到指定 URL 的 WebSocket 并返回 [WebSocketTransport]，可选开启 [pin] SPKI 证书校验。 */
        suspend fun connect(
            url: String,
            pin: String? = null,
            baseClient: OkHttpClient = OkHttpRelaySocket.defaultOkHttpClient,
            onText: (String) -> Unit = {},
        ): WebSocketTransport {
            val socket = OkHttpRelaySocket(url = url, pin = pin, baseClient = baseClient)
            socket.open()
            return WebSocketTransport(socket, onText)
        }
    }
}

/**
 * 进程内双向内存传输，用于单元测试模拟直连与中继链路（含背压 pause/resume 支持）。
 */
class MemoryTransport private constructor() : Transport {
    private val lock = Any()
    private val messages = ArrayDeque<ByteArray>()
    private var waitingReader: Continuation<ByteArray>? = null
    private var closed: Boolean = false
    private var peer: MemoryTransport? = null

    private var paused: Boolean = false
    private val drainWaiters = ArrayList<Continuation<Unit>>()

    /** 连接是否已关闭。 */
    val isClosed: Boolean
        get() = synchronized(lock) { closed }

    /** 暂停排空信号，使 `drained()` 挂起，用于测试流控背压。 */
    fun pause() {
        synchronized(lock) { paused = true }
    }

    /** 恢复排空信号并唤醒等待中的 `drained()` 调用方。 */
    fun resume() {
        val waiters = synchronized(lock) {
            paused = false
            val copy = drainWaiters.toList()
            drainWaiters.clear()
            copy
        }
        for (w in waiters) w.resume(Unit)
    }

    override suspend fun drained(below: Int) {
        suspendCancellableCoroutine<Unit> { cont ->
            val shouldWait = synchronized(lock) {
                if (!paused || closed) {
                    false
                } else {
                    drainWaiters.add(cont)
                    true
                }
            }
            if (!shouldWait) cont.resume(Unit)
            cont.invokeOnCancellation {
                synchronized(lock) { drainWaiters.remove(cont) }
            }
        }
    }

    override fun send(message: ByteArray) {
        val target = synchronized(lock) {
            if (closed) throw TransportException(TransportException.Reason.CLOSED, "MemoryTransport 已关闭")
            peer
        }
        target?.deliver(message.copyOf())
    }

    override suspend fun receive(): ByteArray {
        return suspendCancellableCoroutine { cont ->
            var immediateData: ByteArray? = null
            var immediateClosed = false
            synchronized(lock) {
                if (messages.isNotEmpty()) {
                    immediateData = messages.removeFirst()
                } else if (closed) {
                    immediateClosed = true
                } else {
                    waitingReader = cont
                }
            }
            when {
                immediateData != null -> cont.resume(immediateData!!)
                immediateClosed -> cont.resumeWithException(TransportException(TransportException.Reason.CLOSED))
                else -> cont.invokeOnCancellation {
                    synchronized(lock) {
                        if (waitingReader === cont) waitingReader = null
                    }
                    close()
                }
            }
        }
    }

    override fun close() {
        end()
        val other = synchronized(lock) { peer }
        other?.end()
        resume()
    }

    private fun deliver(message: ByteArray) {
        val reader = synchronized(lock) {
            if (closed) return
            val w = waitingReader
            if (w != null) {
                waitingReader = null
                w
            } else {
                messages.addLast(message)
                null
            }
        }
        reader?.resume(message)
    }

    private fun end() {
        val reader = synchronized(lock) {
            closed = true
            val w = waitingReader
            waitingReader = null
            w
        }
        reader?.resumeWithException(TransportException(TransportException.Reason.CLOSED))
    }

    companion object {
        /** 创建一对互联的 [MemoryTransport]。 */
        fun pair(): Pair<MemoryTransport, MemoryTransport> {
            val a = MemoryTransport()
            val b = MemoryTransport()
            a.peer = b
            b.peer = a
            return a to b
        }
    }
}
