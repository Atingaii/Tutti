package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.requests.CompactDiffPreview
import sh.kettu.kit.model.ContentDigest
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry

/**
 * Aggregated per-file edit summary collected from a single settled user turn
 * (1:1 parity with iOS `ChangesCard.swift`).
 */
internal data class TurnFileChange(
    val path: String,
    val added: Int,
    val removed: Int,
    val diffs: List<ToolContent.Diff>,
    val digestedToolIds: List<String>,
) {
    val churn: Int get() = added + removed
}

/**
 * Collects edited files across all tool entries in a turn, summing line additions/deletions,
 * preserving inline diffs and digested tool IDs for lazy expansion, and ranking by churn descending.
 */
internal fun collectTurnFileChanges(tools: List<ToolEntry>): List<TurnFileChange> {
    if (tools.isEmpty()) return emptyList()

    data class Accumulator(
        val path: String,
        var added: Int = 0,
        var removed: Int = 0,
        val diffs: MutableList<ToolContent.Diff> = ArrayList(),
        val digestedToolIds: LinkedHashSet<String> = LinkedHashSet(),
    )

    val byPath = LinkedHashMap<String, Accumulator>()
    for (tool in tools) {
        if (tool.status == ToolEntry.Status.FAILED || tool.status == ToolEntry.Status.CANCELLED) continue
        for (block in tool.content) {
            when (block) {
                is ToolContent.Diff -> {
                    val cleanPath = block.path.trim()
                    if (cleanPath.isEmpty()) continue
                    val diff = block.computeLineDiff()
                    val acc = byPath.getOrPut(cleanPath) { Accumulator(cleanPath) }
                    acc.added += diff.insertions
                    acc.removed += diff.deletions
                    acc.diffs.add(block)
                }
                is ToolContent.Digest -> {
                    val digest = block.digest
                    if (digest.of != ContentDigest.Of.DIFF) continue
                    val cleanPath = digest.path?.trim().orEmpty()
                    if (cleanPath.isEmpty()) continue
                    val acc = byPath.getOrPut(cleanPath) { Accumulator(cleanPath) }
                    acc.added += (digest.added ?: 0).coerceAtLeast(0)
                    acc.removed += (digest.removed ?: 0).coerceAtLeast(0)
                    acc.digestedToolIds.add(tool.id)
                }
                else -> Unit
            }
        }
    }

    return byPath.values
        .map { acc ->
            TurnFileChange(
                path = acc.path,
                added = acc.added,
                removed = acc.removed,
                diffs = acc.diffs.toList(),
                digestedToolIds = acc.digestedToolIds.toList(),
            )
        }
        .sortedWith(compareByDescending<TurnFileChange> { it.churn }.thenBy { it.path })
}

/**
 * Inline per-turn file changes summary card rendered once a turn settles
 * (1:1 parity with iOS `ChangesCard.swift`):
 * - Header shows `N files changed` with total `+A −R` tabular line counts.
 * - Shows top 3 files by churn with `"Show N more files"` / `"Show less"` toggle.
 * - Tapping any file expands its compact inline diff instantaneously via [ComposeSessionDisclosures],
 *   lazily fetching full digested tool entries on demand.
 */
@Composable
internal fun ChangesCard(
    item: SessionTimelineItem.Changes,
    projectFolder: String,
    disclosures: ComposeSessionDisclosures,
    expandedTools: Map<String, ToolEntry>,
    loadingToolIds: Set<String>,
    onFetchFullTool: (String) -> Unit,
    onOpenFile: (String, Int?) -> Unit,
    projectRoots: List<String> = emptyList(),
) {
    if (item.files.isEmpty()) return
    val colors = Palette.colors
    val shape = RoundedCornerShape(14.dp)
    val totalAdded = remember(item.files) { item.files.sumOf { it.added } }
    val totalRemoved = remember(item.files) { item.files.sumOf { it.removed } }
    val showAll = disclosures.isChangesShowAll(item.id)
    val previewLimit = 3
    val visibleFiles = if (showAll || item.files.size <= previewLimit) {
        item.files
    } else {
        item.files.take(previewLimit)
    }
    val hiddenCount = (item.files.size - previewLimit).coerceAtLeast(0)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 6.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape),
    ) {
        // Header: icon + "N files changed" + "+A −R"
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.FileEdit, size = 15.dp, tint = colors.ink2)
            Text(
                text = KettuStrings.tf("^[%lld file](inflect: true) changed", item.files.size),
                style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            LineChangeCounts(added = totalAdded, removed = totalRemoved)
        }

        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)

        visibleFiles.forEachIndexed { idx, file ->
            if (idx > 0) {
                HorizontalDivider(
                    color = colors.lineSubtle,
                    thickness = 0.5.dp,
                    modifier = Modifier.padding(horizontal = 12.dp),
                )
            }
            val fileKey = "${item.id}:${file.path}"
            val expanded = disclosures.isChangesFileExpanded(fileKey)
            ChangesFileRow(
                file = file,
                projectFolder = projectFolder,
                projectRoots = projectRoots,
                expanded = expanded,
                expandedTools = expandedTools,
                loadingToolIds = loadingToolIds,
                onToggle = { disclosures.toggleChangesFile(fileKey) },
                onFetchFullTool = onFetchFullTool,
                onOpenFile = onOpenFile,
            )
        }

        if (hiddenCount > 0) {
            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { disclosures.toggleChangesShowAll(item.id) }
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                KettuIconView(
                    icon = if (showAll) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                    size = 12.dp,
                    tint = colors.ink3,
                )
                Text(
                    text = if (showAll) {
                        KettuStrings.t("Show less")
                    } else {
                        KettuStrings.tf("Show ^[%lld more file](inflect: true)", hiddenCount)
                    },
                    style = KettuType.tag.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                )
            }
        }
    }
}

@Composable
private fun ChangesFileRow(
    file: TurnFileChange,
    projectFolder: String,
    projectRoots: List<String>,
    expanded: Boolean,
    expandedTools: Map<String, ToolEntry>,
    loadingToolIds: Set<String>,
    onToggle: () -> Unit,
    onFetchFullTool: (String) -> Unit,
    onOpenFile: (String, Int?) -> Unit,
) {
    val colors = Palette.colors
    val displayPath = remember(file.path, projectFolder, projectRoots) {
        displayPathRelativeToProject(file.path, projectFolder, projectRoots)
    }
    val (fileName, parentDir) = remember(displayPath) {
        splitDisplayFileNameAndParent(displayPath)
    }

    // Resolve any digested edits once the user expands this file row.
    val missingToolIds = remember(file.digestedToolIds, expandedTools) {
        file.digestedToolIds.filter { it !in expandedTools }
    }
    val loadingAny = remember(missingToolIds, loadingToolIds) {
        missingToolIds.any { it in loadingToolIds }
    }

    LaunchedEffect(expanded, missingToolIds) {
        if (expanded && missingToolIds.isNotEmpty()) {
            missingToolIds.forEach { toolId ->
                if (toolId !in loadingToolIds) {
                    onFetchFullTool(toolId)
                }
            }
        }
    }

    val resolvedDiffs = remember(file, expandedTools) {
        if (file.digestedToolIds.isEmpty()) {
            file.diffs
        } else {
            val fromExpanded = file.digestedToolIds.flatMap { id ->
                expandedTools[id]?.content
                    ?.filterIsInstance<ToolContent.Diff>()
                    ?.filter { it.path.trim() == file.path }
                    .orEmpty()
            }
            (file.diffs + fromExpanded)
        }
    }

    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onToggle)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(
                icon = if (expanded) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                size = 12.dp,
                tint = colors.threadFaint,
            )
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(
                    text = fileName,
                    style = KettuType.code.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (parentDir.isNotEmpty()) {
                    Text(
                        text = parentDir,
                        style = KettuType.tag.copy(fontSize = 11.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            LineChangeCounts(added = file.added, removed = file.removed)
        }

        // Instant per-ID disclosure without AnimatedVisibility to eliminate LazyColumn scroll jitter.
        if (expanded) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 12.dp, end = 12.dp, bottom = 10.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                when {
                    resolvedDiffs.isNotEmpty() -> {
                        resolvedDiffs.forEach { diffBlock ->
                            val computed = remember(diffBlock) {
                                diffBlock.computeLineDiff()
                            }
                            CompactDiffPreview(diff = computed, maxLines = 24)
                        }
                    }
                    loadingAny || missingToolIds.isNotEmpty() -> {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.subtle)
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            DotMatrix(size = 11.dp, color = colors.control, animated = true)
                            Text(
                                text = KettuStrings.t("Loading diff…"),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                    }
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                ) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable { onOpenFile(file.path, null) }
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.File, size = 12.dp, tint = colors.control)
                        Text(
                            text = KettuStrings.t("Open file"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.control,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LineChangeCounts(
    added: Int,
    removed: Int,
) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (added > 0) {
            Text(
                text = "+$added",
                style = KettuType.code.copy(
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    fontFeatureSettings = "tnum",
                ),
                color = colors.added,
                maxLines = 1,
            )
        }
        if (removed > 0) {
            Text(
                text = "\u2212$removed",
                style = KettuType.code.copy(
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    fontFeatureSettings = "tnum",
                ),
                color = colors.removed,
                maxLines = 1,
            )
        }
    }
}
