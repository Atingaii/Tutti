package cn.sparkon.tutti.ui.session

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.mutableStateOf
import sh.kettu.kit.model.SessionDisclosureStore

/**
 * Compose-observable wrapper around [SessionDisclosureStore] that isolates each entry, work group,
 * and changes-card key in its own [MutableState] cell so toggling a single disclosure row never
 * recomposes sibling rows in a scrolling `LazyColumn`.
 */
@Stable
class ComposeSessionDisclosures(
    val store: SessionDisclosureStore = SessionDisclosureStore(),
) {
    private val entryCells = HashMap<String, MutableState<Boolean>>()
    private val workGroupCells = HashMap<String, MutableState<Boolean>>()
    private val changesShowAllCells = HashMap<String, MutableState<Boolean>>()
    private val changesFileCells = HashMap<String, MutableState<Boolean>>()

    fun isEntryExpanded(id: String, defaultExpanded: Boolean = false): Boolean {
        val cell = entryCells.getOrPut(id) { mutableStateOf(store.isEntryExpanded(id, defaultExpanded)) }
        return cell.value
    }

    fun setEntryExpanded(id: String, expanded: Boolean) {
        store.setEntryExpanded(id, expanded)
        val cell = entryCells.getOrPut(id) { mutableStateOf(expanded) }
        cell.value = expanded
    }

    fun toggleEntry(id: String, defaultExpanded: Boolean = false): Boolean {
        val next = store.toggleEntry(id, defaultExpanded)
        val cell = entryCells.getOrPut(id) { mutableStateOf(next) }
        cell.value = next
        return next
    }

    fun isWorkGroupExpanded(groupId: String, defaultExpanded: Boolean = false): Boolean {
        val cell = workGroupCells.getOrPut(groupId) { mutableStateOf(store.isWorkGroupExpanded(groupId, defaultExpanded)) }
        return cell.value
    }

    fun setWorkGroupExpanded(groupId: String, expanded: Boolean) {
        store.setWorkGroupExpanded(groupId, expanded)
        val cell = workGroupCells.getOrPut(groupId) { mutableStateOf(expanded) }
        cell.value = expanded
    }

    fun toggleWorkGroup(groupId: String, defaultExpanded: Boolean = false): Boolean {
        val next = store.toggleWorkGroup(groupId, defaultExpanded)
        val cell = workGroupCells.getOrPut(groupId) { mutableStateOf(next) }
        cell.value = next
        return next
    }

    fun isChangesShowAll(cardId: String): Boolean {
        val cell = changesShowAllCells.getOrPut(cardId) { mutableStateOf(store.isChangesShowAll(cardId)) }
        return cell.value
    }

    fun toggleChangesShowAll(cardId: String): Boolean {
        val next = store.toggleChangesShowAll(cardId)
        val cell = changesShowAllCells.getOrPut(cardId) { mutableStateOf(next) }
        cell.value = next
        return next
    }

    fun isChangesFileExpanded(fileKey: String): Boolean {
        val cell = changesFileCells.getOrPut(fileKey) { mutableStateOf(store.isChangesFileExpanded(fileKey)) }
        return cell.value
    }

    fun toggleChangesFile(fileKey: String): Boolean {
        val next = store.toggleChangesFile(fileKey)
        val cell = changesFileCells.getOrPut(fileKey) { mutableStateOf(next) }
        cell.value = next
        return next
    }

    fun clear() {
        store.clear()
        entryCells.values.forEach { it.value = false }
        workGroupCells.values.forEach { it.value = false }
        changesShowAllCells.values.forEach { it.value = false }
        changesFileCells.values.forEach { it.value = false }
    }
}
