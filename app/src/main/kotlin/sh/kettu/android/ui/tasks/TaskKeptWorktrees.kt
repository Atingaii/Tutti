package cn.sparkon.tutti.ui.tasks

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.WorktreeQuestions
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.kettuGlass
import sh.kettu.kit.model.TaskKeptWorktree

private fun keptWords(count: Int): String =
    KettuStrings.tf("%lld worktrees were kept", count)

/**
 * The worktrees of parallel branches an ended task left on disk, a row each: its branch, what
 * keeps it there, where it is, and Delete.
 */
@Composable
internal fun TaskKeptWorktrees(
    kept: List<TaskKeptWorktree>,
    connected: Boolean,
    onRemove: (TaskKeptWorktree) -> Unit,
) {
    val colors = Palette.colors
    KettuCard(modifier = Modifier.fillMaxWidth()) {
        Text(text = keptWords(kept.size), style = KettuType.section, color = colors.ink3)
        Spacer(Modifier.height(8.dp))
        kept.forEachIndexed { index, worktree ->
            if (index > 0) {
                HorizontalDivider(
                    modifier = Modifier.padding(vertical = 10.dp),
                    thickness = 0.5.dp,
                    color = colors.lineSubtle,
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(
                        text = worktree.branch,
                        style = KettuType.code.copy(fontSize = 13.5.sp),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis,
                    )
                    Text(
                        text = WorktreeQuestions.holdReasons(worktree.holds).joinToString(" · "),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    Text(
                        text = worktree.path,
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis,
                    )
                }
                // What could not be read is looked at again first; nothing there can be removed unseen.
                KettuButton(
                    text = KettuStrings.t(if (worktree.isUnchecked) "Check again" else "Delete…"),
                    onClick = { onRemove(worktree) },
                    style = if (worktree.isUnchecked) KettuButtonStyle.Subtle else KettuButtonStyle.Danger,
                    compact = true,
                    enabled = connected,
                )
            }
        }
    }
}

/** On the Flowchart of an ended task: how many worktrees it left, which opens them. */
@Composable
internal fun TaskKeptPill(count: Int, onOpen: () -> Unit, modifier: Modifier = Modifier) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .height(38.dp)
            .kettuGlass(shape = CircleShape, style = KettuGlassStyle.Surface)
            .clip(CircleShape)
            .clickable(onClick = onOpen)
            .padding(start = 13.dp, end = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        KettuIconView(icon = KettuIcon.Folder, size = 15.dp, tint = colors.ink2)
        Text(
            text = keptWords(count),
            style = KettuType.body.copy(fontSize = 14.5.sp),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.ink3)
    }
}
