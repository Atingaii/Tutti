package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class HomeDisplayOrderTest {

    @Test
    fun `custom sort keeps No project first, pinned among pinned, and unpinned after`() {
        val items = listOf(
            HomeSortableProject(id = "u1", isNoProject = false, name = "Unpinned A", updatedAt = 10.0, isPinned = false),
            HomeSortableProject(id = "p1", isNoProject = false, name = "Pinned B", updatedAt = 20.0, isPinned = true),
            HomeSortableProject(id = "none", isNoProject = true, name = "", updatedAt = 5.0, isPinned = false),
            HomeSortableProject(id = "u2", isNoProject = false, name = "Unpinned C", updatedAt = 30.0, isPinned = false),
            HomeSortableProject(id = "p2", isNoProject = false, name = "Pinned A", updatedAt = 15.0, isPinned = true),
        )

        val custom = HomeProjectSorter.sortProjects(items, HomeProjectSort.CUSTOM, keepNoProjectFirstInCustom = true) { it }
        assertEquals(listOf("none", "p1", "p2", "u1", "u2"), custom.map { it.id })

        val recent = HomeProjectSorter.sortProjects(items, HomeProjectSort.RECENT, keepNoProjectFirstInCustom = true) { it }
        assertEquals(listOf("none", "p1", "p2", "u2", "u1"), recent.map { it.id })

        val byName = HomeProjectSorter.sortProjects(items, HomeProjectSort.NAME, keepNoProjectFirstInCustom = true) { it }
        assertEquals(listOf("none", "p2", "p1", "u1", "u2"), byName.map { it.id })
    }

    @Test
    fun `default Home display preferences match Project list + By computer + Custom`() {
        assertEquals(HomeProjectStyle.DRILLDOWN, HomeProjectStyle.fromRawValue(null))
        assertEquals(HomeProjectLayout.COMPUTER, HomeProjectLayout.fromRawValue(null))
        assertEquals(HomeProjectSort.CUSTOM, HomeProjectSort.fromRawValue(null))
        assertEquals("section:bots", HOME_BOTS_FOLD_KEY)
    }
}
