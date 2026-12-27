package cn.sparkon.tutti.app

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/**
 * [runCatching] for a request made while a page loads: a failure is a [Result], but when the caller
 * itself was cancelled this throws. Plain [runCatching] also catches the cancellation, so a load whose
 * page has closed goes on and stores empty values, or the cancellation's message as an error.
 *
 * A timeout inside [block] stays a failure, because the caller is still active.
 */
internal suspend inline fun <T> runCatchingActive(block: () -> T): Result<T> {
    val result = runCatching(block)
    if (result.isFailure) currentCoroutineContext().ensureActive()
    return result
}
