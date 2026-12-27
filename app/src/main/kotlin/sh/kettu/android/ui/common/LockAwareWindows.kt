package cn.sparkon.tutti.ui.common

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheetDefaults
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.SheetState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.dismiss
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.PopupProperties
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.Palette
import kotlin.math.abs

// Sheets, dialogs and menus are windows of their own, above the lock cover drawn in the content,
// so the app uses these instead of Material's: each closes once Kettu locks, as a tap outside would,
// and applies Kettu's surface geometry, hairline borders, and drag handle by default.

/** Whether Kettu is locked. */
val LocalAppLocked = compositionLocalOf { false }

private val SheetTopShape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)
private val DialogCardShape = RoundedCornerShape(20.dp)
private val MenuPopoverShape = RoundedCornerShape(18.dp)

@Composable
private fun DismissWhenLocked(onDismissRequest: () -> Unit) {
    val dismiss by rememberUpdatedState(onDismissRequest)
    LaunchedEffect(Unit) { dismiss() }
}

/** Slim `36×4dp` rounded grabber pill used at the top of Kettu bottom sheets. */
@Composable
fun KettuSheetDragHandle(modifier: Modifier = Modifier) {
    val colors = Palette.colors
    val closeLabel = KettuStrings.t("Close")
    Box(
        modifier = modifier
            .fillMaxWidth()
            .semantics { contentDescription = closeLabel }
            .padding(top = 10.dp, bottom = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(width = 36.dp, height = 4.dp)
                .clip(CircleShape)
                .background(colors.lineStrong),
        )
    }
}

/**
 * Shared nested-scroll barrier placed inside [ModalBottomSheet] so downward scroll overscroll
 * and residual downward fling velocity from any scrollable list (`LazyColumn`, `LazyVerticalGrid`,
 * `verticalScroll`) never propagate up to Material 3's sheet drag-to-dismiss connection.
 *
 * - Upward scroll (`available.y < 0`) is left untouched so partially expanded sheets can expand.
 * - Horizontal scroll/fling (`x`) is left untouched so pagers and horizontal strips work normally.
 * - Direct vertical drags started on the top drag handle or a non-scrollable header/title row
 *   still drag and dismiss the sheet via Material 3's sheet draggable.
 */
internal object SheetScrollDismissBarrier : NestedScrollConnection {
    override fun onPostScroll(
        consumed: Offset,
        available: Offset,
        source: NestedScrollSource,
    ): Offset = if (available.y > 0f) Offset(0f, available.y) else Offset.Zero

    override suspend fun onPostFling(
        consumed: Velocity,
        available: Velocity,
    ): Velocity = if (available.y > 0f) Velocity(0f, available.y) else Velocity.Zero
}

internal enum class SheetBodyDragDecision {
    UNDECIDED,
    CONSUME_VERTICAL,
    RELEASE_HORIZONTAL,
}

internal fun decideSheetBodyDrag(
    totalDx: Float,
    totalDy: Float,
    touchSlop: Float,
): SheetBodyDragDecision {
    val absX = abs(totalDx)
    val absY = abs(totalDy)
    return when {
        absY >= touchSlop && absY >= absX -> SheetBodyDragDecision.CONSUME_VERTICAL
        absX >= touchSlop && absX > absY -> SheetBodyDragDecision.RELEASE_HORIZONTAL
        else -> SheetBodyDragDecision.UNDECIDED
    }
}

/**
 * Protects a bottom sheet's list/body container so vertical drags or flings started inside it
 * never drag or dismiss the enclosing [ModalBottomSheet] — even when the list is short, empty,
 * or loading and exposes non-scrollable space below the items.
 *
 * Descendant scrollables (`LazyColumn`, `verticalScroll`, `horizontalScroll`) run first in
 * [PointerEventPass.Main] and continue scrolling normally; taps, clicks, long-presses, and
 * horizontal drags are never consumed. Only dragging from the sheet's top drag handle or header
 * dismisses the sheet.
 */
fun Modifier.sheetProtectedBody(): Modifier = this
    .nestedScroll(SheetScrollDismissBarrier)
    .pointerInput(Unit) {
        val touchSlop = viewConfiguration.touchSlop
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            var lockedVertical = false
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Main)
                val change = event.changes.firstOrNull { it.id == down.id } ?: break
                if (!change.pressed) break
                if (change.isConsumed) {
                    // A descendant (scrollable list, slider, text selection) already claimed it.
                    break
                }
                if (!lockedVertical) {
                    val total = change.position - down.position
                    when (decideSheetBodyDrag(total.x, total.y, touchSlop)) {
                        SheetBodyDragDecision.CONSUME_VERTICAL -> lockedVertical = true
                        SheetBodyDragDecision.RELEASE_HORIZONTAL -> break
                        SheetBodyDragDecision.UNDECIDED -> Unit
                    }
                }
                if (lockedVertical) {
                    change.consume()
                }
            }
        }
    }

/**
 * Computes the top breathing clearance (in dp) applied to every [ModalBottomSheet] so tall sheets
 * stop comfortably below the status bar and display cutout rather than colliding with system icons.
 */
internal fun computeSheetTopClearanceDp(statusAndCutoutTopDp: Float): Float =
    statusAndCutoutTopDp.coerceAtLeast(24f) + 24f

/** Kettu-styled [androidx.compose.material3.ModalBottomSheet], closed while Kettu is locked. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ModalBottomSheet(
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    sheetState: SheetState = rememberModalBottomSheetState(),
    sheetMaxWidth: Dp = BottomSheetDefaults.SheetMaxWidth,
    shape: Shape = SheetTopShape,
    containerColor: Color = Palette.colors.card,
    contentColor: Color = Palette.colors.ink,
    tonalElevation: Dp = 0.dp,
    scrimColor: Color = Palette.colors.scrim,
    dragHandle: @Composable (() -> Unit)? = { KettuSheetDragHandle() },
    contentWindowInsets: @Composable () -> WindowInsets = { BottomSheetDefaults.windowInsets },
    properties: ModalBottomSheetProperties = ModalBottomSheetDefaults.properties,
    content: @Composable ColumnScope.() -> Unit,
) {
    if (LocalAppLocked.current) {
        DismissWhenLocked(onDismissRequest)
        return
    }
    val scope = rememberCoroutineScope()
    val latestDismiss by rememberUpdatedState(onDismissRequest)
    val closeLabel = KettuStrings.t("Close")
    val statusAndCutoutTop = WindowInsets.statusBars
        .union(WindowInsets.displayCutout)
        .asPaddingValues()
        .calculateTopPadding()
    val topClearance = computeSheetTopClearanceDp(statusAndCutoutTop.value).dp
    androidx.compose.material3.ModalBottomSheet(
        onDismissRequest = onDismissRequest,
        modifier = Modifier.padding(top = topClearance).then(modifier),
        sheetState = sheetState,
        sheetMaxWidth = sheetMaxWidth,
        shape = shape,
        containerColor = containerColor,
        contentColor = contentColor,
        tonalElevation = tonalElevation,
        scrimColor = scrimColor,
        dragHandle = dragHandle,
        contentWindowInsets = contentWindowInsets,
        properties = properties,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .nestedScroll(SheetScrollDismissBarrier)
                .then(
                    if (dragHandle == null) {
                        Modifier.semantics {
                            dismiss(label = closeLabel) {
                                scope.launch { sheetState.hide() }.invokeOnCompletion {
                                    if (!sheetState.isVisible) latestDismiss()
                                }
                                true
                            }
                        }
                    } else {
                        Modifier
                    },
                ),
            content = content,
        )
    }
}

/** Kettu-styled [androidx.compose.material3.AlertDialog], closed while Kettu is locked. */
@Composable
fun AlertDialog(
    onDismissRequest: () -> Unit,
    confirmButton: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    dismissButton: @Composable (() -> Unit)? = null,
    icon: @Composable (() -> Unit)? = null,
    title: @Composable (() -> Unit)? = null,
    text: @Composable (() -> Unit)? = null,
    shape: Shape = DialogCardShape,
    containerColor: Color = Palette.colors.card,
    iconContentColor: Color = Palette.colors.ink2,
    titleContentColor: Color = Palette.colors.ink,
    textContentColor: Color = Palette.colors.ink2,
    tonalElevation: Dp = 0.dp,
    properties: DialogProperties = DialogProperties(),
) {
    if (LocalAppLocked.current) {
        DismissWhenLocked(onDismissRequest)
        return
    }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismissRequest,
        confirmButton = confirmButton,
        modifier = modifier,
        dismissButton = dismissButton,
        icon = icon,
        title = title,
        text = text,
        shape = shape,
        containerColor = containerColor,
        iconContentColor = iconContentColor,
        titleContentColor = titleContentColor,
        textContentColor = textContentColor,
        tonalElevation = tonalElevation,
        properties = properties,
    )
}

/** Compose's [androidx.compose.ui.window.Dialog], closed while Kettu is locked. */
@Composable
fun Dialog(
    onDismissRequest: () -> Unit,
    properties: DialogProperties = DialogProperties(),
    content: @Composable () -> Unit,
) {
    if (LocalAppLocked.current) {
        DismissWhenLocked(onDismissRequest)
        return
    }
    androidx.compose.ui.window.Dialog(onDismissRequest = onDismissRequest, properties = properties, content = content)
}

/** Kettu-styled [androidx.compose.material3.DropdownMenu], closed while Kettu is locked. */
@Composable
fun DropdownMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    offset: DpOffset = DpOffset(0.dp, 0.dp),
    scrollState: ScrollState = rememberScrollState(),
    properties: PopupProperties = PopupProperties(focusable = true),
    shape: Shape = MenuPopoverShape,
    containerColor: Color = Palette.colors.raised,
    tonalElevation: Dp = 0.dp,
    shadowElevation: Dp = 10.dp,
    border: BorderStroke? = BorderStroke(0.5.dp, Palette.colors.lineStrong),
    content: @Composable ColumnScope.() -> Unit,
) {
    val locked = LocalAppLocked.current
    if (locked && expanded) DismissWhenLocked(onDismissRequest)
    androidx.compose.material3.DropdownMenu(
        expanded = expanded && !locked,
        onDismissRequest = onDismissRequest,
        modifier = modifier,
        offset = offset,
        scrollState = scrollState,
        properties = properties,
        shape = shape,
        containerColor = containerColor,
        tonalElevation = tonalElevation,
        shadowElevation = shadowElevation,
        border = border,
        content = content,
    )
}
