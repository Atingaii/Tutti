package cn.sparkon.tutti.ui.devices

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import sh.kettu.kit.model.MobileDeviceCodec
import sh.kettu.kit.model.MobileDeviceVideoFormat
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * 基于 Android 原生 `MediaCodec` 的低延迟硬件视频解码器（支持 H.264 / HEVC）。
 *
 * 所有编解码器配置、入队、出队渲染与资源释放都在独立单线程 `HandlerThread` 上串行执行，
 * 绝不阻塞 Compose 主线程；若设备不支持目标编码或渲染 Surface 尚未就绪，则平滑通知调用方走位图兜底。
 */
internal class DeviceVideoDecoder(
    private val onHardwareFrameRendered: (width: Int, height: Int) -> Unit,
    private val onDecoderUnavailable: () -> Unit,
) {
    private val thread = HandlerThread("kettu-device-decoder").apply { start() }
    private val handler = Handler(thread.looper)

    private var surface: Surface? = null
    private var videoFormat: MobileDeviceVideoFormat? = null
    private var codec: MediaCodec? = null
    private var widthHint: Int = 720
    private var heightHint: Int = 1280
    private var outputWidth: Int = 0
    private var outputHeight: Int = 0
    private var ptsCounter: Long = 0L

    private val released = AtomicBoolean(false)
    private val lastRenderedAtMs = AtomicLong(0L)

    /** 最近一次硬件帧上屏时间戳（毫秒）；用于自动抑制冗余截图轮询。 */
    fun lastRenderedTimestampMs(): Long = lastRenderedAtMs.get()

    /** 绑定或解绑来自 `TextureView` 的输出 `Surface`。 */
    fun attachSurface(newSurface: Surface?, width: Int, height: Int) {
        if (released.get()) return
        handler.post {
            if (width > 0 && height > 0) {
                widthHint = width
                heightHint = height
            }
            if (surface === newSurface) return@post
            stopCodecLocked()
            surface = newSurface
            if (surface != null && videoFormat != null) {
                startCodecLocked()
            }
        }
    }

    /** 更新远端设备上报的屏幕宽高提示，供 MediaFormat 初始配置使用。 */
    fun updateScreenHint(width: Int, height: Int) {
        if (released.get() || width <= 0 || height <= 0) return
        handler.post {
            widthHint = width
            heightHint = height
        }
    }

    /** 收到 `DESCRIPTION` 帧时重新解析 `avcC`/`hvcC` 并配置硬件解码器。 */
    fun configure(record: ByteArray, codecHint: MobileDeviceCodec?) {
        if (released.get()) return
        val copy = record.copyOf()
        handler.post {
            stopCodecLocked()
            val parsed = MobileDeviceVideoFormat.parse(copy, codecHint)
            videoFormat = parsed
            if (parsed == null) {
                onDecoderUnavailable()
                return@post
            }
            if (surface != null) {
                startCodecLocked()
            }
        }
    }

    /** 收到 `KEY` 或 `DELTA` 帧时转换为 Annex-B 喂入 `MediaCodec` 并立即渲染到 `Surface`。 */
    fun decodeFrame(accessUnit: ByteArray, isKeyFrame: Boolean, onDone: (rendered: Boolean) -> Unit) {
        if (released.get()) {
            onDone(false)
            return
        }
        val copy = accessUnit.copyOf()
        handler.post {
            val rendered = decodeLocked(copy, isKeyFrame)
            onDone(rendered)
        }
    }

    /** 重置解码状态（切换设备或流停止时调用），保留解码线程以便下次复用。 */
    fun reset() {
        if (released.get()) return
        handler.post {
            stopCodecLocked()
            videoFormat = null
            outputWidth = 0
            outputHeight = 0
            lastRenderedAtMs.set(0L)
        }
    }

    /** 永久销毁解码器、释放 `MediaCodec` 实例与后台线程，页面退出时务必调用。 */
    fun release() {
        if (!released.compareAndSet(false, true)) return
        handler.post {
            stopCodecLocked()
            videoFormat = null
            surface = null
            thread.quitSafely()
        }
    }

    private fun startCodecLocked() {
        val targetSurface = surface ?: return
        val fmt = videoFormat ?: return
        if (!targetSurface.isValid) return
        stopCodecLocked()
        runCatching {
            val mediaFormat = MediaFormat.createVideoFormat(
                fmt.codec.mimeType,
                widthHint.coerceAtLeast(16),
                heightHint.coerceAtLeast(16),
            )
            val (csd0, csd1) = fmt.toCsdBuffers()
            mediaFormat.setByteBuffer("csd-0", ByteBuffer.wrap(csd0))
            if (csd1 != null) {
                mediaFormat.setByteBuffer("csd-1", ByteBuffer.wrap(csd1))
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                // Android 11+ 请求低延迟解码管线，避免解码器内部缓存多帧拖慢交互手感
                mediaFormat.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
            val instance = MediaCodec.createDecoderByType(fmt.codec.mimeType)
            instance.configure(mediaFormat, targetSurface, null, 0)
            instance.start()
            codec = instance
            outputWidth = widthHint
            outputHeight = heightHint
        }.onFailure {
            stopCodecLocked()
            onDecoderUnavailable()
        }
    }

    private fun decodeLocked(accessUnit: ByteArray, isKeyFrame: Boolean): Boolean {
        val fmt = videoFormat ?: return false
        if (codec == null && surface != null) {
            startCodecLocked()
        }
        val instance = codec ?: return false
        val annexB = fmt.accessUnitToAnnexB(accessUnit) ?: return false

        return runCatching {
            val inputIndex = instance.dequeueInputBuffer(15_000L)
            if (inputIndex >= 0) {
                val inputBuf = instance.getInputBuffer(inputIndex) ?: return@runCatching false
                inputBuf.clear()
                if (inputBuf.remaining() < annexB.size) return@runCatching false
                inputBuf.put(annexB)
                ptsCounter += 16_667L
                val flags = if (isKeyFrame) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                instance.queueInputBuffer(inputIndex, 0, annexB.size, ptsCounter, flags)
            }

            var renderedAny = false
            val info = MediaCodec.BufferInfo()
            var drainTries = 0
            while (drainTries < 8) {
                drainTries++
                val outIndex = instance.dequeueOutputBuffer(info, if (drainTries == 1) 12_000L else 0L)
                when {
                    outIndex >= 0 -> {
                        val render = info.size > 0
                        instance.releaseOutputBuffer(outIndex, render)
                        if (render) {
                            renderedAny = true
                            lastRenderedAtMs.set(System.currentTimeMillis())
                            onHardwareFrameRendered(
                                outputWidth.coerceAtLeast(widthHint),
                                outputHeight.coerceAtLeast(heightHint),
                            )
                        }
                    }
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = instance.outputFormat
                        val w = runCatching { outFmt.getInteger(MediaFormat.KEY_WIDTH) }.getOrDefault(0)
                        val h = runCatching { outFmt.getInteger(MediaFormat.KEY_HEIGHT) }.getOrDefault(0)
                        if (w > 0 && h > 0) {
                            outputWidth = w
                            outputHeight = h
                        }
                    }
                    else -> break
                }
            }
            renderedAny
        }.getOrElse {
            // 硬件会话失效（如后台切回被系统回收）：销毁后等下一个关键帧自动重建
            stopCodecLocked()
            false
        }
    }

    private fun stopCodecLocked() {
        val current = codec ?: return
        codec = null
        runCatching { current.stop() }
        runCatching { current.release() }
    }
}
