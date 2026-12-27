package cn.sparkon.tutti.ui.settings

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import coil.size.Scale
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.MAX_REPORT_SCREENSHOTS
import cn.sparkon.tutti.system.ReportScreenshotAttachment
import cn.sparkon.tutti.system.ScreenshotPickerMode
import cn.sparkon.tutti.system.resolveScreenshotPickerMode
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.composer.formatAttachmentSize

/** Handle for launching the zero-permission Android system Photo Picker sized to remaining slots. */
internal class ReportScreenshotPickerHandle(
    val launch: (attachedCount: Int, loadingCount: Int) -> Unit,
)

/**
 * Registers stable zero-permission Photo Picker launchers (`PickVisualMedia` for 1 remaining slot,
 * and `PickMultipleVisualMedia(2..4)` for 2..4 remaining slots) so `maxItems` is always valid (`>= 2`)
 * and Activity Result callbacks remain stable across recompositions.
 */
@Composable
internal fun rememberReportScreenshotPicker(
    onUrisPicked: (List<Uri>) -> Unit,
    onPickerUnavailable: (String) -> Unit,
): ReportScreenshotPickerHandle {
    val currentOnPicked by rememberUpdatedState(onUrisPicked)
    val currentOnUnavailable by rememberUpdatedState(onPickerUnavailable)

    val singlePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        if (uri != null) currentOnPicked(listOf(uri))
    }
    val multi2Picker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickMultipleVisualMedia(maxItems = 2),
    ) { uris ->
        if (uris.isNotEmpty()) currentOnPicked(uris)
    }
    val multi3Picker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickMultipleVisualMedia(maxItems = 3),
    ) { uris ->
        if (uris.isNotEmpty()) currentOnPicked(uris)
    }
    val multi4Picker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickMultipleVisualMedia(maxItems = MAX_REPORT_SCREENSHOTS),
    ) { uris ->
        if (uris.isNotEmpty()) currentOnPicked(uris)
    }

    return remember(singlePicker, multi2Picker, multi3Picker, multi4Picker) {
        ReportScreenshotPickerHandle { attachedCount, loadingCount ->
            val request = PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)
            val result = runCatching {
                when (val mode = resolveScreenshotPickerMode(attachedCount, loadingCount)) {
                    ScreenshotPickerMode.None -> Unit
                    ScreenshotPickerMode.Single -> singlePicker.launch(request)
                    is ScreenshotPickerMode.Multiple -> when (mode.maxItems) {
                        2 -> multi2Picker.launch(request)
                        3 -> multi3Picker.launch(request)
                        else -> multi4Picker.launch(request)
                    }
                }
            }
            result.onFailure {
                currentOnUnavailable(KettuStrings.t("No photo picker is available on this device."))
            }
        }
    }
}

/**
 * Horizontal screenshot attachment section shown directly below "What happened" in the problem report flow.
 * Displays `count / 4`, thumbnail tiles with accessible remove buttons, tap-to-preview, and an `+ Add`
 * tile while fewer than 4 screenshots are attached.
 */
@Composable
internal fun ReportScreenshotsSection(
    screenshots: List<ReportScreenshotAttachment>,
    loadingCount: Int,
    noticeMessage: String?,
    disabled: Boolean,
    onAddClick: () -> Unit,
    onPreviewClick: (index: Int) -> Unit,
    onRemoveClick: (id: String) -> Unit,
    onDismissNotice: () -> Unit,
) {
    val colors = Palette.colors
    val showAddTile = screenshots.size + loadingCount < MAX_REPORT_SCREENSHOTS

    SettingsGroupSection(
        header = KettuStrings.t("Screenshots"),
        headerTrailing = {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (loadingCount > 0) {
                    DotMatrix(
                        size = 13.dp,
                        color = colors.control,
                    )
                }
                Text(
                    text = "${screenshots.size} / $MAX_REPORT_SCREENSHOTS",
                    style = KettuType.mono.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
                    color = if (screenshots.size >= MAX_REPORT_SCREENSHOTS) colors.ink2 else colors.ink3,
                )
            }
        },
        footer = KettuStrings.t(
            "Tap a thumbnail to preview before sending. Compressed screenshots are uploaded alongside logs.",
        ),
        contentPadding = PaddingValues(14.dp),
    ) {
        val screenshotKeys = remember(screenshots) {
            LazyListKeyUtils.uniqueScopedKeys("shot", screenshots) { it.id }
        }
        LazyRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            itemsIndexed(
                items = screenshots,
                key = { idx, _ -> screenshotKeys[idx] },
            ) { index, shot ->
                ReportScreenshotThumbnailCard(
                    attachment = shot,
                    index = index,
                    disabled = disabled,
                    onPreview = { onPreviewClick(index) },
                    onRemove = { onRemoveClick(shot.id) },
                )
            }

            if (loadingCount > 0) {
                items(
                    count = loadingCount,
                    key = { idx -> "screenshot-loading-$idx" },
                ) {
                    LoadingScreenshotTile()
                }
            }

            if (showAddTile) {
                item(key = "screenshot-add-tile") {
                    AddReportScreenshotTile(
                        enabled = !disabled,
                        onClick = onAddClick,
                    )
                }
            }

            if (screenshots.isEmpty() && loadingCount == 0) {
                item(key = "screenshot-empty-hint") {
                    Column(
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .clickable(enabled = !disabled, onClick = onAddClick)
                            .padding(horizontal = 4.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Add screenshots"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.tf("Up to %lld screenshots", MAX_REPORT_SCREENSHOTS),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }

        if (!noticeMessage.isNullOrBlank()) {
            Spacer(Modifier.height(10.dp))
            ScreenshotNoticeBanner(
                message = noticeMessage,
                onDismiss = onDismissNotice,
            )
        }
    }
}

@Composable
private fun ReportScreenshotThumbnailCard(
    attachment: ReportScreenshotAttachment,
    index: Int,
    disabled: Boolean,
    onPreview: () -> Unit,
    onRemove: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val density = LocalDensity.current
    val tileSize = 84.dp
    val targetPx = remember(tileSize, density) { with(density) { tileSize.roundToPx().coerceAtLeast(1) } }
    val cardShape = RoundedCornerShape(12.dp)
    val previewLabel = KettuStrings.tf("Preview screenshot %lld", index + 1)
    val removeLabel = KettuStrings.tf("Remove screenshot %lld", index + 1)
    val sizeBadge = remember(attachment.sizeBytes) { formatAttachmentSize(attachment.sizeBytes) }

    Box(modifier = Modifier.size(90.dp)) {
        Box(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .size(tileSize)
                .clip(cardShape)
                .background(colors.subtle)
                .border(0.5.dp, colors.line, cardShape)
                .semantics {
                    role = Role.Button
                    contentDescription = previewLabel
                }
                .clickable(enabled = !disabled, onClick = onPreview),
            contentAlignment = Alignment.Center,
        ) {
            val request = remember(context, attachment.id, attachment.thumbnailBytes, targetPx) {
                ImageRequest.Builder(context)
                    .data(attachment.thumbnailBytes)
                    .memoryCacheKey("report-screenshot-thumb:${attachment.id}")
                    .size(targetPx, targetPx)
                    .scale(Scale.FILL)
                    .crossfade(false)
                    .build()
            }
            AsyncImage(
                model = request,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
            if (sizeBadge != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(5.dp)
                        .clip(RoundedCornerShape(5.dp))
                        .background(Color.Black.copy(alpha = 0.62f))
                        .padding(horizontal = 5.dp, vertical = 1.5.dp),
                ) {
                    Text(
                        text = sizeBadge,
                        style = KettuType.tag.copy(fontSize = 9.5.sp, fontWeight = FontWeight.Medium),
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Clip,
                    )
                }
            }
        }

        Box(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .size(24.dp)
                .clip(CircleShape)
                .background(colors.ink.copy(alpha = 0.84f))
                .border(1.5.dp, colors.card, CircleShape)
                .semantics {
                    role = Role.Button
                    contentDescription = removeLabel
                }
                .clickable(enabled = !disabled, onClick = onRemove),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = KettuIcon.Close,
                size = 11.dp,
                tint = colors.card,
            )
        }
    }
}

@Composable
private fun LoadingScreenshotTile() {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    val loadingLabel = KettuStrings.t("Processing screenshot…")

    Box(
        modifier = Modifier
            .size(90.dp)
            .semantics { contentDescription = loadingLabel },
    ) {
        Box(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .size(84.dp)
                .clip(shape)
                .background(colors.subtle)
                .border(0.5.dp, colors.line, shape),
            contentAlignment = Alignment.Center,
        ) {
            DotMatrix(
                size = 18.dp,
                color = colors.control,
            )
        }
    }
}

@Composable
private fun AddReportScreenshotTile(
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    val addDescription = KettuStrings.t("Add screenshots")

    Box(modifier = Modifier.size(90.dp)) {
        Column(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .size(84.dp)
                .clip(shape)
                .background(colors.subtle)
                .border(0.5.dp, colors.lineStrong, shape)
                .semantics {
                    role = Role.Button
                    contentDescription = addDescription
                }
                .clickable(enabled = enabled, onClick = onClick),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
        ) {
            KettuIconView(
                icon = KettuIcon.Plus,
                size = 20.dp,
                tint = if (enabled) colors.control else colors.faint,
            )
            Text(
                text = KettuStrings.t("Add"),
                style = KettuType.buttonSmall.copy(fontSize = 12.5.sp),
                color = if (enabled) colors.ink2 else colors.faint,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun ScreenshotNoticeBanner(
    message: String,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.dangerTint)
            .border(0.5.dp, colors.dangerBorder, shape)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.AlertCircle,
            size = 15.dp,
            tint = colors.danger,
        )
        Box(modifier = Modifier.weight(1f)) {
            SelectionContainer {
                Text(
                    text = message,
                    style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                    color = colors.dangerStrong,
                )
            }
        }
        Box(
            modifier = Modifier
                .size(22.dp)
                .clip(CircleShape)
                .semantics {
                    role = Role.Button
                    contentDescription = KettuStrings.t("Dismiss")
                }
                .clickable(onClick = onDismiss),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = KettuIcon.Close,
                size = 12.dp,
                tint = colors.dangerStrong,
            )
        }
    }
}
