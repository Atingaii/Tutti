package cn.sparkon.tutti.app

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test

/** English for a count of one (#610). */
class CountFormsTest {
    private var before = "system"

    @BeforeEach
    fun english() {
        before = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun restore() {
        KettuStrings.currentLocale = before
    }

    @Test
    fun `texts say one and several`() {
        listOf(
            Triple("%lld files", "1 file", "2 files"),
            Triple("%lld branches", "1 branch", "2 branches"),
            Triple("%lld uncommitted files", "1 uncommitted file", "2 uncommitted files"),
            Triple("Rewound %lld turns", "Rewound 1 turn", "Rewound 2 turns"),
            Triple("Merge conflicts in %lld files", "Merge conflicts in 1 file", "Merge conflicts in 2 files"),
            Triple(
                "%lld files conflict. Resolve them in the task's worktree, then retry.",
                "1 file conflicts. Resolve it in the task's worktree, then retry.",
                "2 files conflict. Resolve them in the task's worktree, then retry.",
            ),
            Triple("Review %lld tool changes", "Review 1 tool change", "Review 2 tool changes"),
            Triple("%lld turns are running", "1 turn is running", "2 turns are running"),
            Triple("%lld files (overview)", "1 file", "2 files"),
            Triple("%d need you (swarm)", "1 needs you", "2 need you"),
            Triple("%lld session", "1 session", "2 sessions"),
            Triple("%lld Bot working", "1 Bot working", "2 Bots working"),
            Triple("^[%lld running](inflect: true)", "1 running", "2 running"),
            Triple("^[%lld sub-agent](inflect: true) running", "1 sub-agent running", "2 sub-agents running"),
        ).forEach { (key, one, several) ->
            assertEquals(one, KettuStrings.tf(key, 1), key)
            assertEquals(several, KettuStrings.tf(key, 2), key)
            assertEquals(one, KettuStrings.tf(key, 1L), key)
        }
        assertEquals("0 files", KettuStrings.tf("%lld files", 0))
    }

    @Test
    fun `each word goes by its own count`() {
        val matches = "%lld {match|matches} in %lld {file|files}"
        assertEquals("1 match in 1 file", CountForms.english(matches, 1, 1))
        assertEquals("1 match in 2 files", CountForms.english(matches, 1, 2))
        assertEquals("3 matches in 1 file", CountForms.english(matches, 3, 1))
    }

    @Test
    fun `a word before every count goes by the first`() {
        assertEquals("Its file: 1", CountForms.english("Its {file|files}: %lld", 1))
        assertEquals("a needs 1 file", CountForms.english("%@ needs %lld {file|files}", "a", 1))
        assertEquals("1 file in a", CountForms.english("%2\$lld {file|files} in %1\$@", "a", 1))
    }

    @Test
    fun `Chinese stays as it is`() {
        val english = KettuStrings.tf("%lld files", 1)
        KettuStrings.currentLocale = "zh-CN"
        assertEquals(KettuStrings.t("%lld files").replace("%lld", "1"), KettuStrings.tf("%lld files", 1))
        assertEquals("1 file", english)
    }

    @Test
    fun `product labels survive English count inflection`() {
        assertEquals("1 entry changed outside Tutti", KettuStrings.tf("%lld entries changed outside Kettu", 1))
        assertEquals("2 entries changed outside Tutti", KettuStrings.tf("%lld entries changed outside Kettu", 2))
    }

    @Test
    fun `every form reads as its own text for several`() {
        // These keys are singular, or bend the word themselves.
        val singular = setOf("%lld Bot", "%lld session", "%lld routine", "%lld workflow", "^[%lld running](inflect: true)")
        val words = Regex("""\{([^{}|]*)\|([^{}|]*)\}""")
        COUNT_FORMS.filterKeys { it !in singular }.forEach { (key, form) ->
            assertEquals(KettuStrings.t(key), words.replace(form) { it.groupValues[2] })
        }
    }
}
