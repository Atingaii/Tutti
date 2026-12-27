package cn.sparkon.tutti.ui.common

import android.os.SystemClock
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToDownIgnoreConsumed
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay

/** How long the answers of an item that took another's place wait. */
internal const val ANSWER_PAUSE_MS = 600L

/** Extra time while a newly opened page, sheet, or dock settles into place. */
internal const val ANSWER_PAUSE_SLIDE_MS = 250L

/** How long answers that have just appeared from nothing wait before taking a tap. */
internal const val ANSWER_PAUSE_OPEN_MS = ANSWER_PAUSE_SLIDE_MS + ANSWER_PAUSE_MS

/** The same for one that comes up while a message is written, as the next keys are already on their way. */
internal const val ANSWER_PAUSE_WHILE_WRITING_MS = 1_000L

/** Wait when a request appears from nothing while the user was writing a message. */
internal const val ANSWER_PAUSE_OPEN_WHILE_WRITING_MS = ANSWER_PAUSE_SLIDE_MS + ANSWER_PAUSE_WHILE_WRITING_MS

/** How long after its last change a message still counts as being written, for an outside keyboard. */
private const val WRITING_MS = 2_000L

/** The longest a pause waits for its answers to come to rest, such as for a keyboard that stays. */
private const val SETTLE_LIMIT_MS = 3_000L

/** An item a page shows and can answer. */
internal class AnswerableItem(
    val id: String,
    /** What it belongs to, so a request that finishes loading or a task's next step is recognised. */
    val group: String? = null,
    /** Shown before the request itself has loaded (for example "Open session" or "Review"). */
    val loading: Boolean = false,
    /**
     * Whether answering the previous request on this device may skip the pause for this one.
     * False for a Bot approval, a decision, or a task step taking another request's place.
     */
    val mayFollowAnswer: Boolean = true,
    /** Whether this device gave its answer. Asked only once the item is gone. */
    val answeredHere: () -> Boolean = { false },
)

/**
 * Holds back answers for a moment whenever they have only just come up: a tap or key meant for
 * what stood there, or the second tap on what opened the page or sheet, must not answer.
 *
 * Answers work at once only from one settled request to the next, when the user turned to another
 * already-waiting item or answered the one before it on this device. Everything else waits: opening
 * a page or sheet, returning from the composer, a request finishing its load, a task's next step,
 * and cards that moved because another arrived or was handled elsewhere.
 *
 * Read and changed on the main thread, while the page composes, so the pause is there from the
 * first frame that shows the new item.
 */
internal class AnswerPause(private val now: () -> Long = SystemClock::uptimeMillis) {
    private var shown: AnswerableItem? = null
    private var settledId: String? = null
    private var waitingIds: Set<String> = emptySet()
    private var watched: List<AnswerableItem> = emptyList()
    private var watchedOpened = false
    private var movedByItself = false
    internal var until = 0L
        private set
    private var hold = ANSWER_PAUSE_MS
    private var opened = false
    private var fromComposer = false
    private var draft: String? = null
    private var typedAt: Long? = null
    private var unsettled = false
    private var place = 0
    private var keyPress: Press? = null

    /** Whether the item came up while a message was being written. */
    var whileWriting = false
        private set

    /** Whether the current pause started on an initial page or sheet open rather than a later change. */
    var isOpening = false
        private set

    /** How many pauses there have been. */
    var count = 0
        private set

    val active: Boolean get() = remainingMs > 0L

    val remainingMs: Long get() = (until - now()).coerceAtLeast(0L)

    /**
     * The page shows its message field and no item. Any request that comes up afterward takes the
     * message field's place and waits. [opening] is true while the page has yet to load an item
     * that is already known to wait, so the first pause still counts as opening for screen readers.
     */
    fun composer(draft: String, opening: Boolean = false) {
        if (opening && !opened) return
        opened = true
        if (this.draft.let { it != null && it != draft } && draft.isNotEmpty()) typedAt = now()
        this.draft = draft
        show(null, emptyList())
        fromComposer = true
    }

    /** The page shows [item], one of [waiting]; null while it shows none. */
    fun show(item: AnswerableItem?, waiting: Collection<String>, keyboardUp: Boolean = false) {
        val before = shown
        if (before != null && !before.loading && !active) {
            settledId = before.id
        }
        val cameFromComposer = fromComposer
        fromComposer = false
        if (item != null) opened = true
        val prevWaiting = waitingIds
        val ids = waiting.toSet()
        val sameItems = ids == prevWaiting
        shown = item
        waitingIds = ids
        if (item == null) {
            settledId = null
            end()
            return
        }
        if (before == null) {
            start(writing = writing(keyboardUp), appearing = true, opening = !cameFromComposer)
            return
        }
        if (before.id == item.id) {
            when {
                before.loading && !item.loading -> {
                    start(
                        writing = (whileWriting && active) || writing(keyboardUp),
                        appearing = true,
                        opening = false,
                    )
                }
                !before.loading && item.loading -> {
                    settledId = null
                }
            }
            return
        }
        if (item.loading) {
            settledId = null
            start(writing = whileWriting && active, appearing = true, opening = false)
            return
        }
        val userTurned = sameItems && !before.loading && settledId != null
        val followedOwnAnswer = !before.loading &&
            before.id == settledId &&
            before.answeredHere() &&
            item.mayFollowAnswer &&
            (before.group == null || before.group != item.group) &&
            item.id in prevWaiting
        val returnedToSettled = item.id == settledId
        val byItself = !(userTurned || followedOwnAnswer || returnedToSettled)
        val writing = (whileWriting && active) || (before.loading && writing(keyboardUp))
        if (byItself) {
            start(writing = writing, appearing = before.loading, opening = false)
        } else {
            settledId = item.id
            end()
        }
    }

    /**
     * Where the answers stand, told on every frame they move. The pause counts from when they have
     * come to rest: it waits while they are still [moving], and starts over when [place] changes.
     */
    fun settle(moving: Boolean, place: Int) {
        val wasMoving = unsettled
        val moved = place != this.place
        unsettled = moving
        this.place = place
        if (!movedByItself || !active) return
        if (moving) {
            if (!wasMoving) until = maxOf(until, now() + SETTLE_LIMIT_MS)
        } else if (wasMoving || moved) {
            until = now() + hold
        }
    }

    /**
     * For cards that stand one above the other, from the top. Answers wait when cards first appear,
     * when a card arrives above or between existing ones, when cards reorder or replace all prior
     * cards, when a card finishes loading, or when one goes without being answered on this device.
     */
    fun watch(items: List<AnswerableItem>) {
        val before = watched
        watched = items
        if (items.isEmpty()) {
            watchedOpened = true
            end()
            return
        }
        if (before.isEmpty()) {
            start(writing = false, appearing = true, opening = !watchedOpened)
            watchedOpened = true
            return
        }
        val beforeById = before.associateBy { it.id }
        val anyLoaded = items.any { beforeById[it.id]?.loading == true && !it.loading }
        if (before.size == items.size && before.indices.all { before[it].id == items[it].id }) {
            if (anyLoaded) start(writing = false, appearing = true, opening = false)
            return
        }
        val nowIds = items.map { it.id }
        val nowSet = nowIds.toHashSet()
        val keptIds = before.map { it.id }.filter { it in nowSet }
        val stands = !anyLoaded &&
            keptIds.isNotEmpty() &&
            nowIds.take(keptIds.size) == keptIds &&
            before.all { it.id in nowSet || (!it.loading && it.answeredHere()) }
        if (!stands) {
            start(writing = false, appearing = anyLoaded, opening = false)
        }
    }

    /** A finger that has just come down. */
    fun press(): Press = Press(active, count)

    /**
     * Whether to drop an event of a key that presses what has the focus. A key that went down before
     * the answers were there, or during a pause, presses nothing, also when it repeats or comes up later.
     */
    fun dropsKey(down: Boolean, repeated: Boolean): Boolean {
        val press = if (down && (!repeated || keyPress == null)) Press(active || repeated, count) else keyPress
        keyPress = press.takeIf { down }
        return press == null || press.dropped
    }

    /** One tap. Dropped when any part of it falls in a pause, however long it is held. */
    inner class Press internal constructor(private val startedInPause: Boolean, private val startCount: Int) {
        val dropped: Boolean get() = startedInPause || active || count != startCount
    }

    private fun writing(keyboardUp: Boolean): Boolean =
        keyboardUp || typedAt?.let { now() - it <= WRITING_MS } == true

    private fun start(writing: Boolean = false, appearing: Boolean = false, opening: Boolean = false) {
        movedByItself = true
        whileWriting = writing
        isOpening = opening
        hold = when {
            writing && appearing -> ANSWER_PAUSE_OPEN_WHILE_WRITING_MS
            writing -> ANSWER_PAUSE_WHILE_WRITING_MS
            appearing -> ANSWER_PAUSE_OPEN_MS
            else -> ANSWER_PAUSE_MS
        }
        unsettled = false
        count += 1
        until = now() + hold
    }

    private fun end() {
        movedByItself = false
        whileWriting = false
        isOpening = false
        until = 0L
    }
}

/** An [AnswerPause] as the composition sees it: [paused] is false again once the pause is over. */
internal class AnswerPauseView(val pause: AnswerPause, val paused: Boolean, val opening: Boolean = false)

/** The pause of the page around an answer; null where nothing moves by itself. */
internal val LocalAnswerPause = compositionLocalOf<AnswerPauseView?> { null }

/** Read this after [AnswerPause.show], [AnswerPause.settle] or [AnswerPause.watch], in the same composition. */
@Composable
internal fun AnswerPause.view(): AnswerPauseView {
    var tick by remember(this) { mutableIntStateOf(0) }
    val current = count
    val target = until
    val paused = active
    LaunchedEffect(this, current, target) {
        while (active) {
            delay(remainingMs.coerceAtLeast(1L))
        }
        tick += 1
    }
    // Read tick so Compose recomposes as soon as the pause finishes.
    @Suppress("UNUSED_EXPRESSION")
    tick
    return AnswerPauseView(pause = this, paused = paused, opening = isOpening)
}

@Composable
internal fun AnswerPauseScope(view: AnswerPauseView?, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalAnswerPause provides view, content = content)
}

/** Whether answers here take nothing at the moment. */
@Composable
internal fun answersPaused(): Boolean = LocalAnswerPause.current?.paused == true

/** How an answer looks: faded during a pause, and back without a flash. */
@Composable
internal fun answerPauseAlpha(): Float {
    val alpha by animateFloatAsState(
        targetValue = if (answersPaused()) 0.45f else 1f,
        animationSpec = tween(durationMillis = 120),
        label = "answerPause",
    )
    return alpha
}

/**
 * Drops the taps and key presses that fall in a pause, and lets scrolling and swiping through. It
 * has to stand on the answers before the pause too, for a finger that is already down when the item
 * changes.
 */
internal fun Modifier.dropsPausedTaps(pause: AnswerPause?): Modifier = if (pause == null) {
    this
} else {
    onPreviewKeyEvent { event ->
        event.key in PRESSING_KEYS && pause.dropsKey(
            down = event.type == KeyEventType.KeyDown,
            repeated = event.nativeKeyEvent.repeatCount > 0,
        )
    }.pointerInput(pause) {
        awaitPointerEventScope {
            var press: AnswerPause.Press? = null
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                val pressedCount = event.changes.count { it.pressed }
                if (event.changes.any { it.changedToDownIgnoreConsumed() } && (press == null || pressedCount == 1)) {
                    press = pause.press()
                }
                if (press?.dropped == true) {
                    event.changes.forEach { if (it.changedToUpIgnoreConsumed()) it.consume() }
                }
                if (pressedCount == 0) press = null
            }
        }
    }
}

/** The keys that press what has the focus. */
private val PRESSING_KEYS = setOf(Key.Enter, Key.NumPadEnter, Key.Spacebar, Key.DirectionCenter)

/** [dropsPausedTaps] for the page around it. */
@Composable
internal fun Modifier.dropsPausedTaps(): Modifier = dropsPausedTaps(LocalAnswerPause.current?.pause)

/** Brings in the title of an item that came up by itself. Still when animations are off or opening. */
@Composable
internal fun Modifier.entersByItself(): Modifier {
    val view = LocalAnswerPause.current ?: return this
    val context = LocalContext.current
    val progress = remember(view.pause, view.pause.count) {
        Animatable(if (view.paused && !view.opening && isSystemAnimationEnabled(context)) 0f else 1f)
    }
    LaunchedEffect(progress) { progress.animateTo(1f, tween(durationMillis = 220)) }
    return graphicsLayer {
        alpha = 0.3f + 0.7f * progress.value
        translationY = (1f - progress.value) * 6.dp.toPx()
    }
}

/** Has the screen reader say the [title] of an item that came up by itself after the page opened. */
@Composable
internal fun AnnounceItemByItself(view: AnswerPauseView, title: String) {
    val root = LocalView.current
    LaunchedEffect(view.pause, view.pause.count) {
        @Suppress("DEPRECATION")
        if (view.paused && !view.opening) root.announceForAccessibility(title)
    }
}
