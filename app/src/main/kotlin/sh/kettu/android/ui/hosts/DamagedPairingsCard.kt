package cn.sparkon.tutti.ui.hosts

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import sh.kettu.kit.remote.KnownHostStore
import sh.kettu.kit.remote.PairingsReadout

/** How long a file that is out of reach is left alone. */
private const val REREAD_MS = 5_000L

/** Shown where the paired computers are listed as long as something of their file is damaged. */
@Composable
fun DamagedPairingsCard(store: KnownHostStore, modifier: Modifier = Modifier) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val readout by store.readout.collectAsState()
    when {
        !readout.opened -> ClosedListCard(readout, store, modifier)
        readout.damaged > 0 -> DamagedEntriesCard(readout.damaged, discard = store::discardDamaged, modifier = modifier)
    }
}

/** Nothing of the file could be read: it is out of reach for now, or damaged as a whole. */
@Composable
private fun ClosedListCard(readout: PairingsReadout, store: KnownHostStore, modifier: Modifier) {
    var triedAgain by rememberSaveable { mutableStateOf(false) }
    var confirming by rememberSaveable { mutableStateOf(false) }
    var problem by rememberSaveable { mutableStateOf<String?>(null) }
    if (!readout.fileDamaged) {
        LaunchedEffect(store) {
            do {
                delay(REREAD_MS)
            } while (!withContext(Dispatchers.IO) { store.open() })
        }
    }
    PairingsCard(
        title = KettuStrings.t("The list of paired computers can't be opened"),
        lines = listOfNotNull(
            when {
                !readout.fileDamaged ->
                    KettuStrings.t("This device doesn't give it out right now. Kettu tries again by itself. The file was not changed.")
                readout.copy != null ->
                    KettuStrings.t("The file is damaged. Kettu did not change it and saved a copy on this device.")
                else -> KettuStrings.t("The file is damaged. Kettu did not change it.")
            },
            readout.copyProblem?.let {
                KettuStrings.tf("You can start over once there is a copy of it. Saving the copy did not work: %@", it)
            },
            problem?.let { KettuStrings.tf("The list was not cleared: %@", it) },
            KettuStrings.t("Tried again just now, without success.").takeIf { triedAgain },
        ),
        action = KettuStrings.t("Try again"),
        onAction = { triedAgain = !store.open() },
        modifier = modifier,
        secondAction = KettuStrings.t("Start over…").takeIf { readout.canStartOver },
        onSecondAction = { confirming = true },
    )
    if (confirming && readout.canStartOver) {
        ConfirmDialog(
            title = KettuStrings.t("Start over with an empty list?"),
            text = KettuStrings.t(
                "This clears the list of computers on this device. You have to pair every computer again. The copy of the damaged file is kept.",
            ),
            confirm = KettuStrings.t("Clear the list"),
            onConfirm = {
                problem = runCatching(store::startOver).exceptionOrNull()?.let { it.localizedMessage ?: it.toString() }
            },
            onClose = { confirming = false },
        )
    }
}

/** Some computers are missing from the list, the others are there. */
@Composable
private fun DamagedEntriesCard(count: Int, discard: () -> Unit, modifier: Modifier) {
    var confirming by rememberSaveable { mutableStateOf(false) }
    var problem by rememberSaveable { mutableStateOf<String?>(null) }
    PairingsCard(
        title = KettuStrings.tf("%lld computers have to be paired again", count),
        lines = listOfNotNull(
            KettuStrings.t("Damaged entries stay on this device until you pair again or remove them."),
            problem?.let { KettuStrings.tf("Nothing was removed: %@", it) },
        ),
        action = KettuStrings.t("Remove…"),
        onAction = { confirming = true },
        modifier = modifier,
    )
    if (confirming) {
        ConfirmDialog(
            title = KettuStrings.t("Remove the damaged entries?"),
            text = KettuStrings.t("The computers that are listed stay. To use a removed one, pair it as a new computer."),
            confirm = KettuStrings.t("Remove"),
            onConfirm = {
                problem = runCatching(discard).exceptionOrNull()?.let { it.localizedMessage ?: it.toString() }
            },
            onClose = { confirming = false },
        )
    }
}

@Composable
private fun ConfirmDialog(title: String, text: String, confirm: String, onConfirm: () -> Unit, onClose: () -> Unit) {
    val colors = Palette.colors
    AlertDialog(
        onDismissRequest = onClose,
        containerColor = colors.card,
        title = { Text(title, style = KettuType.navTitle, color = colors.ink) },
        text = { Text(text, style = KettuType.facts, color = colors.ink2) },
        dismissButton = {
            TextButton(onClick = onClose) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    onClose()
                    onConfirm()
                },
            ) { Text(confirm, color = colors.dangerStrong) }
        },
    )
}

@Composable
private fun PairingsCard(
    title: String,
    lines: List<String>,
    action: String,
    onAction: () -> Unit,
    modifier: Modifier,
    secondAction: String? = null,
    onSecondAction: () -> Unit = {},
) {
    val colors = Palette.colors
    KettuCard(modifier = modifier.fillMaxWidth(), backgroundColor = colors.attTint, borderColor = colors.attRing) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            KettuIconView(icon = KettuIcon.AlertCircle, size = 18.dp, tint = colors.att)
            Text(title, style = KettuType.rowTitle, color = colors.ink, modifier = Modifier.padding(start = 8.dp))
        }
        for (line in lines) {
            Text(line, style = KettuType.facts, color = colors.ink2, modifier = Modifier.padding(top = 6.dp))
        }
        Spacer(Modifier.height(10.dp))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            KettuButton(text = action, onClick = onAction, style = KettuButtonStyle.Subtle, compact = true)
            if (secondAction != null) {
                KettuButton(text = secondAction, onClick = onSecondAction, style = KettuButtonStyle.Subtle, compact = true)
            }
        }
    }
}

/** Why a pairing did not work when it could not be stored. */
internal fun pairingNotStoredWords(): String =
    KettuStrings.t("The pairing could not be stored on this device. Computers says more if its list can't be opened.")
