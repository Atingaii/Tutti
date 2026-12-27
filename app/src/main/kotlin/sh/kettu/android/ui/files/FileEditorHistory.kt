package cn.sparkon.tutti.ui.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.input.TextFieldValue

/** Maximum undo or redo snapshots kept for small files. */
internal const val FILE_EDITOR_MAX_HISTORY_ENTRIES: Int = 100

/**
 * Total byte budget across undo and redo snapshots (measured at 2 bytes per UTF-16 code unit,
 * matching worst-case JVM/ART String storage). Keeps all 100 steps for files up to ~80 KiB and
 * 8 full snapshots for 1 MiB text files.
 */
internal const val FILE_EDITOR_MAX_HISTORY_BYTES: Long = 16L * 1024L * 1024L

/**
 * Minimum recent steps always kept so large files (such as multi-megabyte HTML files) still allow
 * undoing recent edits without retaining dozens of full copies.
 */
internal const val FILE_EDITOR_MIN_RECENT_STEPS: Int = 3

/** Computes UTF-8 byte length without allocating a full encoded `ByteArray` on every keystroke. */
internal fun utf8ByteLength(text: CharSequence): Int {
    var bytes = 0
    var i = 0
    val len = text.length
    while (i < len) {
        val c = text[i].code
        when {
            c < 0x80 -> bytes += 1
            c < 0x800 -> bytes += 2
            c in 0xD800..0xDBFF && i + 1 < len && text[i + 1].code in 0xDC00..0xDFFF -> {
                bytes += 4
                i += 1
            }
            c in 0xD800..0xDFFF -> {
                // Unpaired surrogate encodes as '?' (1 byte) in String.toByteArray(Charsets.UTF_8).
                bytes += 1
            }
            else -> bytes += 3
        }
        i += 1
    }
    return bytes
}

/**
 * Undo/redo history capped by both entry count and total memory footprint while always keeping at
 * least [minRecentSteps] recent steps.
 */
internal class FileEditorHistory(
    private val maxEntries: Int = FILE_EDITOR_MAX_HISTORY_ENTRIES,
    private val maxBytes: Long = FILE_EDITOR_MAX_HISTORY_BYTES,
    private val minRecentSteps: Int = FILE_EDITOR_MIN_RECENT_STEPS,
) {
    private val undoStack = ArrayDeque<TextFieldValue>()
    private val redoStack = ArrayDeque<TextFieldValue>()
    private var undoBytes: Long = 0L
    private var redoBytes: Long = 0L

    var canUndo: Boolean by mutableStateOf(false)
        private set

    var canRedo: Boolean by mutableStateOf(false)
        private set

    internal val undoCount: Int get() = undoStack.size
    internal val redoCount: Int get() = redoStack.size
    internal val totalBytes: Long get() = undoBytes + redoBytes

    fun push(previous: TextFieldValue) {
        if (undoStack.lastOrNull()?.text != previous.text) {
            undoStack.addLast(previous)
            undoBytes += snapshotBytes(previous)
        }
        redoStack.clear()
        redoBytes = 0L
        trimAfterPush()
        syncFlags()
    }

    fun undo(current: TextFieldValue): TextFieldValue? {
        val prev = undoStack.removeLastOrNull() ?: return null
        undoBytes = (undoBytes - snapshotBytes(prev)).coerceAtLeast(0L)
        redoStack.addLast(current)
        redoBytes += snapshotBytes(current)
        trimStackCount(redoStack) { redoBytes = (redoBytes - it).coerceAtLeast(0L) }
        trimCombinedBudget(evictUndoFirst = true)
        syncFlags()
        return prev
    }

    fun redo(current: TextFieldValue): TextFieldValue? {
        val next = redoStack.removeLastOrNull() ?: return null
        redoBytes = (redoBytes - snapshotBytes(next)).coerceAtLeast(0L)
        undoStack.addLast(current)
        undoBytes += snapshotBytes(current)
        trimStackCount(undoStack) { undoBytes = (undoBytes - it).coerceAtLeast(0L) }
        trimCombinedBudget(evictUndoFirst = false)
        syncFlags()
        return next
    }

    fun clear() {
        undoStack.clear()
        redoStack.clear()
        undoBytes = 0L
        redoBytes = 0L
        syncFlags()
    }

    private fun trimAfterPush() {
        while (undoStack.size > maxEntries || (undoStack.size > minRecentSteps && undoBytes > maxBytes)) {
            val oldest = undoStack.removeFirst()
            undoBytes = (undoBytes - snapshotBytes(oldest)).coerceAtLeast(0L)
        }
    }

    private fun trimStackCount(stack: ArrayDeque<TextFieldValue>, onDropBytes: (Long) -> Unit) {
        while (stack.size > maxEntries) {
            val oldest = stack.removeFirst()
            onDropBytes(snapshotBytes(oldest))
        }
    }

    private fun trimCombinedBudget(evictUndoFirst: Boolean) {
        while (undoStack.size + redoStack.size > minRecentSteps && totalBytes > maxBytes) {
            val dropFromUndo = when {
                evictUndoFirst && undoStack.isNotEmpty() -> true
                !evictUndoFirst && redoStack.isNotEmpty() -> false
                undoStack.isNotEmpty() -> true
                redoStack.isNotEmpty() -> false
                else -> break
            }
            if (dropFromUndo) {
                val oldest = undoStack.removeFirst()
                undoBytes = (undoBytes - snapshotBytes(oldest)).coerceAtLeast(0L)
            } else {
                val oldest = redoStack.removeFirst()
                redoBytes = (redoBytes - snapshotBytes(oldest)).coerceAtLeast(0L)
            }
        }
    }

    private fun syncFlags() {
        canUndo = undoStack.isNotEmpty()
        canRedo = redoStack.isNotEmpty()
    }

    companion object {
        internal fun snapshotBytes(value: TextFieldValue): Long = value.text.length.toLong() * 2L
    }
}
