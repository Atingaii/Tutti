package cn.sparkon.tutti.system

import kotlinx.coroutines.CompletableDeferred

/** A yes-or-no prompt that every caller arriving while it is up waits for, instead of asking again. */
internal class SharedPrompt(private val ask: suspend () -> Boolean) {
    private var open: CompletableDeferred<Boolean>? = null

    suspend fun answer(): Boolean {
        val waiting: CompletableDeferred<Boolean>?
        val mine: CompletableDeferred<Boolean>
        synchronized(this) {
            waiting = open
            mine = waiting ?: CompletableDeferred<Boolean>().also { open = it }
        }
        if (waiting != null) return waiting.await()
        return try {
            ask().also { mine.complete(it) }
        } finally {
            // A prompt cut short grants nothing to the callers waiting on it.
            mine.complete(false)
            synchronized(this) { if (open === mine) open = null }
        }
    }
}
