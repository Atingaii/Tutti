package sh.kettu.kit.terminal

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTimeoutPreemptively
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.time.Duration

/** The cases of the desktop app's `console-transcript.test.ts`, so that both take the same commands. */
class ShellBlockTest {

    private fun run(vararg lines: String): String? =
        transcriptCommands(lines.joinToString("\n"))?.takeIf { it.complete }?.text

    @Test
    fun `a console block copies and runs its commands without prompts and output`() {
        for (language in listOf("console", "shellsession", "shell-session", "Console")) {
            assertTrue(ShellBlock.isCommand(language))
            assertEquals(
                ShellBlock(copy = "git status --short\npwd", run = "git status --short\npwd"),
                ShellBlock.of("$ git status --short\n M README.md\n$ pwd\n/work/demo\n", language),
            )
        }
    }

    @Test
    fun `a console block whose commands cannot be told is copied as it is and does not run`() {
        for (block in listOf("npm test", "$", "$ pnpm test\n> app@1.0.0 test", "$ sudo -i\n# rm -rf build")) {
            assertEquals(ShellBlock(copy = block, run = null), ShellBlock.of(block, "console"), block)
        }
        // Cut off: Copy has what is there, and it does not run.
        assertEquals(ShellBlock(copy = "rm -r build &&", run = null), ShellBlock.of("$ rm -r build &&", "console"))
    }

    @Test
    fun `any other shell block is a command as a whole`() {
        for (language in listOf("sh", "bash", "zsh", "shell")) {
            assertTrue(ShellBlock.isCommand(language))
            assertEquals("$ a\nb", ShellBlock.of("$ a\nb", language).run)
        }
        assertFalse(ShellBlock.isCommand("kotlin"))
        assertFalse(ShellBlock.isCommand(""))
    }

    @Test
    fun `takes a command with the lines that carry it on, their indent kept`() {
        assertEquals("git log \\\n  --oneline -5", run("$ git log \\", "  --oneline -5"))
        assertEquals(
            "git log \\\n  --oneline \\\n-5",
            run("$ git log \\", ">   --oneline \\", "> -5", "abc123 first"),
        )
        assertEquals(
            "for f in a b; do\n  echo \"\$f\"\ndone",
            run("$ for f in a b; do", ">   echo \"\$f\"", "> done", "a", "b"),
        )
        assertEquals(
            "cat <<EOF | sort\nb\n$ a\nEOF",
            run("$ cat <<EOF | sort", "> b", "> $ a", "> EOF", "b"),
        )
        assertEquals("echo \"one\ntwo\"", run("$ echo \"one", "> two\"", "one", "two"))
    }

    @Test
    fun `takes several commands from between their output`() {
        assertEquals(
            "cd app\npnpm test\ngit status",
            run("Last login: today", "$ cd app", "$ pnpm test", "", "> app@1.0.0 test", "$ git status"),
        )
    }

    @Test
    fun `reads Windows line ends`() {
        assertEquals(
            "git log \\\n  --oneline\nls",
            run("$ git log \\\r", ">   --oneline\r", "abc123\r", "$ ls\r", ""),
        )
    }

    @Test
    fun `finds nothing without a prompt it knows`() {
        for (block in listOf("pnpm install\npnpm test", "# apt update", "$", "% ls", "> ls", "")) {
            assertNull(transcriptCommands(block), block)
        }
    }

    @Test
    fun `gives up when a line may be a command or output`() {
        for (block in listOf(
            // Output that starts like a line that goes on.
            listOf("$ pnpm test", "> app@1.0.0 test"),
            // A comment, or root's prompt.
            listOf("$ sudo -i", "# rm -rf build"),
            listOf("$ cd app", "~/app $ ls"),
            listOf("$ ssh box", "me@box:~$ ls"),
            listOf("$ python -m venv v", "(v) $ ls"),
            listOf("  $ ls", "$ pwd"),
            // Goes on, but the next line does not say that it is part of it.
            listOf("$ for f in a b; do", "  echo \"\$f\"", "done"),
            listOf("$ cat <<EOF", "text", "EOF"),
            listOf("$ echo \"one", "two\""),
            listOf("$ make &&", "done"),
            listOf("$ git log \\", "", "abc123"),
            listOf("$ git log \\ ", "  --oneline"),
            listOf("$ docker run", "  --rm box"),
            listOf("$ git log \\", "$ ls"),
            listOf("$ echo \"$(cat \"a\")\"", "text"),
            listOf("$ yarn test", "yarn run v1.22.22", "$ vitest run"),
        )) {
            assertNull(transcriptCommands(block.joinToString("\n")), block.joinToString(" / "))
        }
    }

    @Test
    fun `does not let a command run that is cut off`() {
        for (block in listOf(
            listOf("$ git log \\"),
            listOf("$ git log \\", ""),
            listOf("$ ls", "a", "$ rm -r build &&"),
            listOf("$ while true; do", "> date"),
            listOf("$ cat <<EOF", "> text"),
            listOf("$ echo 'one", ">"),
        )) {
            val found = requireNotNull(transcriptCommands(block.joinToString("\n")))
            assertFalse(found.complete, block.joinToString(" / "))
            assertTrue(found.text.isNotBlank())
        }
    }

    @Test
    fun `a long line of output takes no time`() {
        assertTimeoutPreemptively(Duration.ofSeconds(5)) {
            assertEquals("make", run("$ make", "/".repeat(10_000)))
            assertNull(run("$ make", "/".repeat(10_000) + "$ ls"))
        }
    }

    @Test
    fun `knows what ends a command`() {
        for (command in listOf(
            "echo \"$(date)\" \${HOME} `pwd`",
            "git commit -m 'if (a' # and \"`",
            "echo $'it\\'s' \\\\",
            "if [ -f a ]; then cat a; else echo no; fi",
            "case $1 in a|b) echo 1;; *) echo 2;; esac",
            "build() { make; } && build",
            "(cd a && ls) 2>&1 | tail > done",
            "echo done for if { }",
            "curl https://a.test/x#y?a=1",
            "cat <<-\"END\"\n\ttext (\n\tEND",
            "cat <<<word",
            "sleep 5 &",
        )) {
            assertEquals(ShellEnd.COMPLETE, shellEnd(command), command)
        }
    }

    @Test
    fun `knows what goes on`() {
        assertEquals(ShellEnd.LINE, shellEnd("ls \\"))
        for (command in listOf(
            "ls |",
            "ls |&",
            "ls && # then",
            "a ||",
            "echo \"a \\",
            "echo $(ls",
            "if true; then ls",
            "f()",
            "f() {",
            "cat <<A <<B\nA\n",
        )) {
            assertEquals(ShellEnd.OPEN, shellEnd(command), command)
        }
        for (command in listOf(
            "echo )",
            "fi",
            "$(ls)# a",
            "whi\\\nle true",
            "echo \${a:-\"b\"}",
            "echo \"$(cat \"a\")\"",
        )) {
            assertEquals(ShellEnd.UNSURE, shellEnd(command), command)
        }
    }
}
