package cn.sparkon.tutti.ui.requests

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind

/** A user has to be able to tell a single rejection from one that rejects for good. */
class PermissionOptionsTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun option(kind: PermissionKind, name: String) =
        PendingPermission.Option(id = kind.rawValue, name = name, kind = kind)

    private fun labels(vararg names: String): List<String> =
        PermissionKind.entries.zip(names.toList()) { kind, name -> localizedPermissionOptionLabel(option(kind, name)) }

    @Test
    fun `the four answers have four names in both languages`() {
        val expected = mapOf(
            "en" to listOf("Allow once", "Always allow", "Deny", "Always deny"),
            "zh" to listOf("允许一次", "始终允许", "拒绝", "始终拒绝"),
        )
        for ((locale, words) in expected) {
            KettuStrings.currentLocale = locale
            assertEquals(words, labels("", "", "", ""))
            assertEquals(words, labels("Allow once", "Always allow", "Reject once", "Always reject"))
            assertEquals(words, labels("Allow", "Allow", "Reject", "Reject"))
        }
    }

    @Test
    fun `rejecting for good comes last and has a role of its own`() {
        val ordered = orderPermissionOptions(
            listOf(
                option(PermissionKind.REJECT_ALWAYS, "Always reject"),
                option(PermissionKind.REJECT_ONCE, "Reject"),
                option(PermissionKind.ALLOW_ALWAYS, "Always allow"),
                option(PermissionKind.ALLOW_ONCE, "Allow"),
            ),
        )
        assertEquals(
            listOf(
                PermissionKind.ALLOW_ONCE to PermissionActionRole.Primary,
                PermissionKind.ALLOW_ALWAYS to PermissionActionRole.Secondary,
                PermissionKind.REJECT_ONCE to PermissionActionRole.Destructive,
                PermissionKind.REJECT_ALWAYS to PermissionActionRole.DestructiveAlways,
            ),
            ordered.map { it.option.kind to it.role },
        )
    }

    @Test
    fun `hidden characters in option names are marked while emoji joiners stay`() {
        KettuStrings.currentLocale = "en"
        val cases = listOf(
            "Always allow `rm \u202Etxt.sh`" to "Always allow `rm [U+202E]txt.sh`",
            "Always allow rm \u202Etxt.sh" to "Always allow rm [U+202E]txt.sh",
            "Always allow `git\u200D push`" to "Always allow `git[U+200D] push`",
            "Always allow `git\u200B push`" to "Always allow `git[U+200B] push`",
            "Al\u200Blow all\u200D" to "Al[U+200B]low all[U+200D]",
            "\u0008Always allow" to "[U+0008]Always allow",
            "Always allow\nrm -rf /" to "Always allow \u21B5 rm -rf /",
            "Always allow" + " ".repeat(20) + "rm -rf /" to "Always allow[U+0020 \u00D720]rm -rf /",
            "Allow \uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67" to
                "Allow \uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67",
        )
        for ((sent, drawn) in cases) {
            for (kind in PermissionKind.entries) {
                assertEquals(drawn, localizedPermissionOptionLabel(option(kind, sent)), "$kind: $sent")
            }
        }
    }
}
