import Foundation
import Testing

@testable import KettuKit

/// The cases of the desktop app's `console-transcript.test.ts`, so that both take the same commands.
struct BlockCommandTests {
  private func commands(_ lines: [String]) -> TranscriptCommands? {
    TranscriptCommands(lines.joined(separator: "\n"))
  }

  private func run(_ lines: String...) -> String? {
    commands(lines).flatMap { $0.complete ? $0.text : nil }
  }

  @Test(arguments: ["console", "shellsession", "shell-session", "Console"])
  func aTranscriptGivesItsCommandsWithoutPromptsAndOutput(language: String) {
    let block = BlockCommand("$ git status --short\n M README.md\n$ pwd\n/work/demo\n", language: language)
    #expect(block == BlockCommand(copy: "git status --short\npwd", run: "git status --short\npwd"))
  }

  @Test(arguments: ["npm test", "$", "$ pnpm test\n> app@1.0.0 test", "$ sudo -i\n# rm -rf build"])
  func aTranscriptThatCannotBeToldApartIsCopiedAsItIsAndDoesNotRun(block: String) {
    #expect(BlockCommand(block + "\n", language: "console") == BlockCommand(copy: block, run: nil))
  }

  @Test func aCommandOverSeveralLinesRunsWholeOrNotAtAll() {
    let whole = BlockCommand("$ npm run build -- \\\n>   --mode staging\nDone.\n", language: "console")
    #expect(whole.run == "npm run build -- \\\n  --mode staging")
    // Cut off: Copy has what is there, and it does not run.
    #expect(
      BlockCommand("$ rm -r build &&", language: "console") == BlockCommand(copy: "rm -r build &&", run: nil))
  }

  @Test func anyOtherShellBlockIsACommandAsAWhole() {
    #expect(BlockCommand("$ a\nb\n", language: "sh") == BlockCommand(copy: "$ a\nb", run: "$ a\nb"))
    #expect(BlockCommand("a\r\nb\r\n", language: "bash") == BlockCommand(copy: "a\r\nb", run: nil))
  }

  /// What the block draws for the lines it runs, without the prompts.
  private func drawn(_ code: String, _ language: String) -> [String] {
    BlockCommand.lines(code, language: language).filter(\.isPrompted).map(\.text)
  }

  @Test(arguments: [
    "npm test", "git log \\\n  --oneline \\\n  -5\n", "$ a\n> b\n", "cat <<EOF\n\ttext  \n\nEOF\n",
    "echo '\u{26A0}\u{FE0F} caf\u{E9} \u{4E2D}\u{6587} \u{1F44D}\u{1F3FD}'", " ls  -l\n\n",
  ])
  func aBlockRunsJustWhatItDraws(code: String) {
    #expect(BlockCommand(code, language: "sh").run == drawn(code, "sh").joined(separator: "\n"))
  }

  @Test func aTranscriptRunsJustWhatItDraws() {
    let code = "$ git log \\\r\n>   --oneline\r\nabc123 $ no\r\n$  ls\r\n"
    let lines = BlockCommand.lines(code, language: "console")
    #expect(lines.map(\.text) == ["git log \\", ">   --oneline", "abc123 $ no", " ls"])
    #expect(lines.map(\.isPrompted) == [true, false, false, true])
    #expect(BlockCommand(code, language: "console").run == "git log \\\n  --oneline\n ls")
    // A line that goes on without a prompt of its own is drawn, and runs, as it is.
    #expect(BlockCommand("$ a \\\n  -b\nout\n", language: "console").run == "a \\\n  -b")
  }

  @Test(arguments: [
    ("rm a\u{A0}b", "rm a\u{27E8}U+00A0\u{27E9}b"),
    ("rm a\u{3000}b", "rm a\u{27E8}U+3000\u{27E9}b"),
    ("rm a\u{200B}b", "rm a\u{27E8}U+200B\u{27E9}b"),
    ("rm \u{202E}b", "rm \u{27E8}U+202E\u{27E9}b"),
    ("rm a\u{3164}", "rm a\u{27E8}U+3164\u{27E9}"),
    ("rm a\u{FEFF}", "rm a\u{27E8}U+FEFF\u{27E9}"),
    ("rm 1\u{FE0F}", "rm 1\u{27E8}U+FE0F\u{27E9}"),
    ("rm a\u{1B}[8mb", "rm a\u{27E8}U+001B\u{27E9}[8mb"),
    ("rm a\rls", "rm a\u{27E8}U+000D\u{27E9}ls"),
    ("rm \u{1F468}\u{200D}\u{1F469}", "rm \u{1F468}\u{27E8}U+200D\u{27E9}\u{1F469}"),
  ])
  func whatOneCannotSeeIsMarkedAndDoesNotRun(command: String, marked: String) {
    #expect(drawn(command, "sh") == [marked])
    #expect(BlockCommand(command, language: "sh").run == nil)
    #expect(drawn("$ \(command)\n", "console") == [marked])
    #expect(BlockCommand("$ \(command)\n", language: "console").run == nil)
    // Nor when it is in the output, which may hide where a command begins.
    #expect(BlockCommand("$ ls\n\(command)\n", language: "console").run == nil)
    // What is copied stays as it was written.
    #expect(BlockCommand(command, language: "sh").copy == command)
  }

  @Test func aBackslashWithASpaceAfterItDoesNotRun() {
    for code in ["rm a \\ \n  b", "rm a \\\t\n  b"] {
      #expect(BlockCommand(code, language: "sh").run == nil)
      #expect(BlockCommand("$ ls\n$ \(code.replacing("\n  b", with: "\n$ b"))", language: "console").run == nil)
    }
    #expect(BlockCommand("rm a\\ b", language: "sh").run == "rm a\\ b")
  }

  @Test func nothingAndTooMuchDoNotRun() {
    #expect(BlockCommand(" \n", language: "sh").run == nil)
    #expect(BlockCommand(String(repeating: "a", count: 16 * 1024), language: "sh").run != nil)
    #expect(BlockCommand(String(repeating: "a", count: 16 * 1024 + 1), language: "sh").run == nil)
  }

  @Test func takesACommandWithTheLinesThatCarryItOnTheirIndentKept() {
    #expect(run("$ git log \\", "  --oneline -5") == "git log \\\n  --oneline -5")
    #expect(
      run("$ git log \\", ">   --oneline \\", "> -5", "abc123 first") == "git log \\\n  --oneline \\\n-5")
    #expect(
      run("$ for f in a b; do", ">   echo \"$f\"", "> done", "a", "b") == "for f in a b; do\n  echo \"$f\"\ndone")
    #expect(run("$ cat <<EOF | sort", "> b", "> $ a", "> EOF", "b") == "cat <<EOF | sort\nb\n$ a\nEOF")
    #expect(run("$ echo \"one", "> two\"", "one", "two") == "echo \"one\ntwo\"")
  }

  @Test func takesSeveralCommandsFromBetweenTheirOutput() {
    #expect(
      run("Last login: today", "$ cd app", "$ pnpm test", "", "> app@1.0.0 test", "$ git status")
        == "cd app\npnpm test\ngit status")
  }

  @Test func readsWindowsLineEnds() {
    #expect(
      run("$ git log \\\r", ">   --oneline\r", "abc123\r", "$ ls\r", "") == "git log \\\n  --oneline\nls")
  }

  @Test(arguments: ["pnpm install\npnpm test", "# apt update", "$", "% ls", "> ls", ""])
  func findsNothingWithoutAPromptItKnows(block: String) {
    #expect(TranscriptCommands(block) == nil)
  }

  @Test(arguments: [
    // Output that starts like a line that goes on.
    ["$ pnpm test", "> app@1.0.0 test"],
    // A comment, or root's prompt.
    ["$ sudo -i", "# rm -rf build"],
    ["$ cd app", "~/app $ ls"],
    ["$ ssh box", "me@box:~$ ls"],
    ["$ python -m venv v", "(v) $ ls"],
    ["  $ ls", "$ pwd"],
    // Goes on, but the next line does not say that it is part of it.
    ["$ for f in a b; do", "  echo \"$f\"", "done"],
    ["$ cat <<EOF", "text", "EOF"],
    ["$ echo \"one", "two\""],
    ["$ make &&", "done"],
    ["$ git log \\", "", "abc123"],
    ["$ git log \\ ", "  --oneline"],
    ["$ docker run", "  --rm box"],
    ["$ git log \\", "$ ls"],
    ["$ echo \"$(cat \"a\")\"", "text"],
    ["$ yarn test", "yarn run v1.22.22", "$ vitest run"],
  ])
  func givesUpWhenALineMayBeACommandOrOutput(block: [String]) {
    #expect(commands(block) == nil)
  }

  @Test func readsAVeryLongLineOfOutputAtOnce() {
    let n = 100_000
    func times(_ text: String) -> String { String(repeating: text, count: n) }
    let lines = [
      times("/"), times("/folder"), times("~"), times("a@b"), times("a@b "), times("(x)"), times("[x] "),
      "/" + times("("), "/" + times("([") + ")" + times(" "), times(" ") + ".",
    ]
    for line in lines {
      let took = ContinuousClock().measure { #expect(run("$ ls", line, "done") == "ls") }
      #expect(took < .seconds(5), "\(line.prefix(12))")
      // One that ends in a prompt's sign is told apart all the same.
      if !line.hasPrefix(" ") { #expect(commands(["$ ls", "/\(line)$ pwd"]) == nil) }
    }
  }

  @Test(arguments: [
    ["$ git log \\"],
    ["$ git log \\", ""],
    ["$ ls", "a", "$ rm -r build &&"],
    ["$ while true; do", "> date"],
    ["$ cat <<EOF", "> text"],
    ["$ echo 'one", ">"],
  ])
  func doesNotLetACommandRunThatIsCutOff(block: [String]) {
    let found = commands(block)
    #expect(found?.complete == false)
    #expect(found?.text.isEmpty == false)
  }

  @Test(arguments: [
    "echo \"$(date)\" ${HOME} `pwd`",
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
  ])
  func knowsWhatEndsACommand(command: String) {
    #expect(ShellEnd.of(command) == .complete)
  }

  @Test func knowsWhatGoesOn() {
    #expect(ShellEnd.of("ls \\") == .line)
    for command in [
      "ls |", "ls |&", "ls && # then", "a ||", "echo \"a \\", "echo $(ls", "if true; then ls", "f()", "f() {",
      "cat <<A <<B\nA\n", "cat <<- >a",
    ] {
      #expect(ShellEnd.of(command) == .open, "\(command)")
    }
    for command in ["echo )", "fi", "$(ls)# a", "whi\\\nle true", "echo ${a:-\"b\"}", "echo \"$(cat \"a\")\""] {
      #expect(ShellEnd.of(command) == .unsure, "\(command)")
    }
  }
}
