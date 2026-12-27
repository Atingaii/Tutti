/// What a shell block of a reply copies and runs, by the desktop app's rule (`command.ts` and
/// `console-transcript.ts`). A `console` block shows a terminal: what follows a `$ ` prompt was
/// typed, with the lines that carry it on, and the rest is output. A line that could be either makes
/// the whole block one that is not told apart.
public struct BlockCommand: Hashable, Sendable {
  /// What Copy takes: a transcript's commands, else the whole block.
  public let copy: String
  /// What Run and Put in terminal take, or nil when they are not offered.
  public let run: String?

  init(copy: String, run: String?) {
    self.copy = copy
    self.run = run
  }

  /// A line as the block draws it, with a mark for each character one could not see.
  public struct Line: Hashable, Sendable {
    /// The `$` before it is a prompt, and no part of what runs.
    public let isPrompted: Bool
    public let text: String
  }

  /// The block's lines, all of them. A transcript writes its own prompts, and its output has none; any
  /// other block is a command on each line.
  public static func lines(_ code: String, language: String) -> [Line] {
    let transcript = isTranscript(language)
    var lines = code.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
    if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
    return lines.map { line in
      let units = ShellText(String(line))
      let prompted = transcript && TranscriptCommands.hasPrompt(units, "$")
      let text = prompted ? units.dropFirst(2).string : String(line)
      return Line(isPrompted: prompted || !transcript, text: VisibleText.marked(text, strict: true))
    }
  }

  /// Whether `command` may run: it is not empty or too long, and the block that has it draws all of
  /// it. A character that shows as nothing or as another, or a space that keeps a backslash from
  /// carrying its line on, would run something else than what was read.
  private static func isAsDrawn(_ command: String, in block: String, transcript: Bool) -> Bool {
    guard !command.utf16.allSatisfy(\.isShellSpace), command.utf16.count <= 16 * 1024 else { return false }
    // A transcript's commands leave out the `\r` of its lines' ends; any other block runs with them.
    let drawn = transcript ? block.replacing("\r\n", with: "\n") : block
    guard VisibleText.marked(drawn, strict: true).utf16.elementsEqual(drawn.utf16) else { return false }
    return !command.split(separator: "\n").contains { line in
      let end = line.utf16.last { !$0.isOne(of: " \t") }
      return end == UInt16(ascii: "\\") && line.utf16.last?.isOne(of: " \t") == true
    }
  }

  public init(_ code: String, language: String) {
    // `\r\n` is one character.
    let text = code.hasSuffix("\n") || code.hasSuffix("\r\n") ? String(code.dropLast()) : code
    guard Self.isTranscript(language) else {
      self.init(copy: text, run: Self.isAsDrawn(text, in: text, transcript: false) ? text : nil)
      return
    }
    guard let commands = TranscriptCommands(text), !commands.text.utf16.allSatisfy(\.isShellSpace) else {
      self.init(copy: text, run: nil)
      return
    }
    let runs = commands.complete && Self.isAsDrawn(commands.text, in: text, transcript: true)
    self.init(copy: commands.text, run: runs ? commands.text : nil)
  }

  /// Whether a fence of this language is a transcript, whose `$ ` lines are the commands and the rest
  /// output.
  public static func isTranscript(_ language: String) -> Bool {
    ["console", "shell-session", "shellsession"].contains(language.lowercased())
  }
}

/// The commands of a transcript; nil when there are none or they cannot be told from output.
struct TranscriptCommands: Hashable {
  /// The commands without their prompts, a line each and more for one that goes on.
  let text: String
  /// Whether every command is there to its end, so that it may run.
  let complete: Bool

  init?(_ code: String) {
    var commands: [String] = []
    /// The command the line before belongs to; nil once its output began.
    var typed: String?
    var printsPrompts = false
    for line in Self.lines(code) {
      if Self.hasPrompt(line, "$") {
        if let typed {
          guard ShellEnd.of(typed) == .complete else { return nil }
          commands.append(typed)
        }
        if printsPrompts { return nil }
        let command = line.dropFirst(2)
        typed = command.allSatisfy(\.isShellSpace) ? nil : command.string
        continue
      }
      if let before = typed {
        let end = ShellEnd.of(before)
        let continued = Self.hasPrompt(line, ">")
        if end == .unsure || Self.isSpoiled(before) { return nil }
        if end == .complete, continued || Self.looksContinued(line) { return nil }
        if end != .complete {
          // Without its `> `, only a backslash tells that a line goes on.
          if !continued, end != .line || line.allSatisfy(\.isShellSpace) { return nil }
          typed = before + "\n" + (continued ? line.dropFirst(2) : line).string
          continue
        }
        commands.append(before)
        typed = nil
      }
      if Self.hasOtherPrompt(line) { return nil }
      printsPrompts = printsPrompts || Self.printsPrompts(line)
    }
    // The last command may be cut off, with nothing after it that could be output.
    complete = typed.map { ShellEnd.of($0) == .complete } ?? true
    if let typed { commands.append(typed) }
    if commands.isEmpty { return nil }
    text = commands.joined(separator: "\n")
  }

  /// The lines without their ends, each counted from 0, and without the space after the last.
  private static func lines(_ code: String) -> [ShellText] {
    let units = Array(code.utf16)
    let length = (units.lastIndex { !$0.isShellSpace } ?? -1) + 1
    let parts = units[..<length].split(separator: UInt16(ascii: "\n"), omittingEmptySubsequences: false)
    return parts.enumerated().map { index, part in
      // A `\r` belongs to the end that follows it, which the last line has none of.
      let ended = index < parts.count - 1 && part.last == UInt16(ascii: "\r")
      return Array(ended ? part.dropLast() : part)[...]
    }
  }

  static func hasPrompt(_ line: ShellText, _ sign: Unicode.Scalar) -> Bool {
    line.first == UInt16(ascii: sign) && (line.count == 1 || line[1] == UInt16(ascii: " "))
  }

  /// A backslash that a space after it keeps from carrying the line on, as it was meant to.
  private static func isSpoiled(_ command: String) -> Bool {
    guard command.utf16.last?.isOne(of: " \t") == true else { return false }
    return command.utf16.last { !$0.isOne(of: " \t") } == UInt16(ascii: "\\")
  }

  /// An option, a pipe or an operator that starts a line belongs to a command, not to output.
  private static func looksContinued(_ line: ShellText) -> Bool {
    let start = line.skip(from: 0, while: \.isShellSpace)
    if start == 0 { return false }
    if line.holds("|", at: start) || line.holds("&&", at: start) { return true }
    let option = line.holds("--", at: start) ? start + 2 : start + 1
    return line.holds("-", at: start) && line.at(option)?.isShellWord == true
  }

  /// Yarn 1 prints the script it runs after a `$ ` of its own.
  private static func printsPrompts(_ line: ShellText) -> Bool {
    line.holds("yarn run v", at: 0) && line.at(10)?.isShellDigit == true
  }

  /// Other prompts, whose commands would be taken for output: root's `# `, which a comment looks like
  /// too, an indented one, and one that names an environment, a user or a folder. Read in one pass,
  /// as a regular expression for it takes twice as long with each `/` of a line.
  private static func hasOtherPrompt(_ line: ShellText) -> Bool {
    if line.first == UInt16(ascii: "#"), line.at(1)?.isShellSpace == true { return true }
    let start = line.skip(from: 0, while: \.isShellSpace)
    if start > 0 { return line.holds("$ ", at: start) }
    /// The places where a part of the prompt can end, and so the next one or its sign can start.
    var ends = [Bool](repeating: false, count: line.count + 1)
    ends[0] = true
    func mark(_ from: Int, _ through: Int) {
      for place in from..<(through + 1) { ends[place] = true }
    }
    /// Up to here every place is one already, after a user or a folder, which end anywhere.
    var filled = 0
    /// Where the next `)` and `]` are, looked for again only once they are passed.
    var round = -1
    var square = -1
    for i in line.indices where ends[i] {
      let unit = line[i]
      if i > 0, unit.isOne(of: "$#%"), line.at(i + 1) == UInt16(ascii: " ") { return true }
      if unit.isOne(of: "([") {
        let close: Int
        if unit == UInt16(ascii: "(") {
          if round <= i { round = line.find(")", from: i + 1) ?? line.count }
          close = round
        } else {
          if square <= i { square = line.find("]", from: i + 1) ?? line.count }
          close = square
        }
        // Marked places after it are those of an earlier bracket that it closes too.
        if close > i + 1, close < line.count, !ends[close + 1] {
          mark(close + 1, line.skip(from: close + 1, while: \.isShellSpace))
        }
      } else if i >= filled {
        var from = i + 1
        if !unit.isOne(of: "~/") {
          let at = line.skip(from: i, while: \.isShellName)
          guard at > i, line.at(at) == UInt16(ascii: "@"), line.at(at + 1)?.isShellName == true else { continue }
          from = at + 2
        }
        let end = line.skip(from: from) { !$0.isShellSpace }
        filled = line.skip(from: end, while: \.isShellSpace)
        mark(from, filled)
      }
    }
    return false
  }
}
