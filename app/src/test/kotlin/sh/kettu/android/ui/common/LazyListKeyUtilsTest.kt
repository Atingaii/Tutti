package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.ImportableSession

class LazyListKeyUtilsTest {

    @Test
    fun `deduplicateImportableSessions removes duplicate codex session IDs in initial page`() {
        val dupId = "codex_0196a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
        val first = ImportableSession(
            acpSessionId = dupId,
            title = "First copy",
            updatedAt = "2026-12-15T10:00:00Z",
            imported = false,
        )
        val second = ImportableSession(
            acpSessionId = dupId,
            title = "Duplicate copy",
            updatedAt = "2026-12-15T09:00:00Z",
            imported = false,
        )
        val other = ImportableSession(
            acpSessionId = "codex_99999999-aaaa-7bbb-8ccc-dddddddddddd",
            title = "Another session",
            updatedAt = "2026-12-15T08:00:00Z",
            imported = false,
        )

        val deduped = LazyListKeyUtils.deduplicateImportableSessions(listOf(first, second, other))
        assertEquals(2, deduped.size)
        assertEquals("First copy", deduped[0].title)
        assertEquals(other.acpSessionId, deduped[1].acpSessionId)

        val keys = deduped.map { LazyListKeyUtils.scopedKey("import_codex", it.acpSessionId) }
        assertEquals(keys.size, keys.toSet().size)
    }

    @Test
    fun `deduplicateImportableSessions handles overlapping cursor pagination pages`() {
        val page1 = listOf(
            ImportableSession(acpSessionId = "codex_1", title = "One", imported = false),
            ImportableSession(acpSessionId = "codex_2", title = "Two", imported = false),
        )
        val page2 = listOf(
            ImportableSession(acpSessionId = "codex_2", title = "Two overlap", imported = false),
            ImportableSession(acpSessionId = "codex_3", title = "Three", imported = true),
            ImportableSession(acpSessionId = "codex_3", title = "Three dup", imported = true),
        )

        val merged = LazyListKeyUtils.deduplicateImportableSessions(page1, page2)
        assertEquals(listOf("codex_1", "codex_2", "codex_3"), merged.map { it.acpSessionId })
        assertEquals("Two", merged[1].title)
    }

    @Test
    fun `deduplicateByKey preserves first occurrence order for duplicate session IDs`() {
        val raw = listOf("codex_aaa" to 1, "claude_bbb" to 2, "codex_aaa" to 3, "codex_ccc" to 4)
        val unique = LazyListKeyUtils.deduplicateByKey(raw) { it.first }
        assertEquals(listOf("codex_aaa" to 1, "claude_bbb" to 2, "codex_ccc" to 4), unique)
    }

    @Test
    fun `deduplicateAcrossSections prevents same session ID from colliding across groups`() {
        val sections = listOf(
            "Pinned" to listOf("codex_1", "codex_2", "codex_1"),
            "Today" to listOf("codex_2", "codex_3"),
            "Yesterday" to listOf("codex_1"),
        )

        val result = LazyListKeyUtils.deduplicateAcrossSections(sections) { it }
        assertEquals(2, result.size)
        assertEquals("Pinned" to listOf("codex_1", "codex_2"), result[0])
        assertEquals("Today" to listOf("codex_3"), result[1])
    }

    @Test
    fun `scopedKey separates identical raw IDs across distinct sections or sources`() {
        val rawId = "codex_0196a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
        val homeNeedsKey = LazyListKeyUtils.scopedKey("home_needs_session", rawId)
        val homeBotKey = LazyListKeyUtils.scopedKey("home_needs_bot", rawId)
        val recentKey = LazyListKeyUtils.scopedKey("recent", rawId)

        assertNotEquals(homeNeedsKey, homeBotKey)
        assertNotEquals(homeNeedsKey, recentKey)
        assertNotEquals(homeBotKey, recentKey)
    }

    @Test
    fun `uniqueScopedKeys namespaces dynamic IDs away from static section keys`() {
        val staticKeys = setOf(
            "section:brief",
            "section:deliverables",
            "section:steps_head",
            "section:notes_head",
            "section:bottom_spacer",
            "note:0",
        )
        val rawIds = listOf(
            "brief",
            "deliverables",
            "steps_head",
            "notes_head",
            "note_0",
            "section:brief",
            "note:0",
        )

        val keys = LazyListKeyUtils.uniqueScopedKeys("step", rawIds) { it }
        assertEquals(rawIds.size, keys.size)
        assertEquals(keys.size, keys.toSet().size)
        assertEquals(0, keys.count { it in staticKeys })
        assertEquals("step:brief", keys[0])
    }

    @Test
    fun `uniqueScopedKeys disambiguates duplicate and adversarial IDs without dropping items`() {
        val rawIds = listOf("brief", "build", "brief", "brief#2", "brief")
        val keys = LazyListKeyUtils.uniqueScopedKeys("step", rawIds) { it }
        assertEquals(
            listOf("step:brief", "step:build", "step:brief#2", "step:brief#2#2", "step:brief#3"),
            keys,
        )
        assertEquals(keys.size, keys.toSet().size)

        val preExistingSuffix = LazyListKeyUtils.uniqueScopedKeys("step", listOf("a", "a#2", "a")) { it }
        assertEquals(listOf("step:a", "step:a#2", "step:a#3"), preExistingSuffix)
        assertEquals(preExistingSuffix.size, preExistingSuffix.toSet().size)

        val blanks = LazyListKeyUtils.uniqueScopedKeys("row", listOf("", "")) { it }
        assertEquals(listOf("row:", "row:#2"), blanks)
        assertEquals(blanks.size, blanks.toSet().size)
    }
}
