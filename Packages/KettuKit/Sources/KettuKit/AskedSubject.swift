import CoreText
import Foundation

#if canImport(UIKit)
  import UIKit
#elseif canImport(AppKit)
  import AppKit
#endif

/// What a permission request asks about, as the computer sent it: the command to run, the file to
/// change, the address to open or the input of a tool. Every place that shows a request takes it
/// from here, so the agent's own words never stand where the command belongs, a cut is always
/// marked, and nothing else stands in for a command the computer did not send.
public struct AskedSubject: Codable, Hashable, Sendable, Identifiable {
  public enum Kind: String, Codable, Hashable, Sendable {
    case command, file, address, input
  }

  /// The widest text a place with one line offers to allow, in columns of a terminal.
  public static let lineLength = 60
  /// Where a preview ends at the latest; its line cuts it sooner.
  static let previewLength = 240
  /// So many spaces in a row push the rest of a line out of sight, so a line ends before them.
  private static let gap = String(repeating: " ", count: 16)

  public let kind: Kind
  /// The text as the computer sent it, several files on a line each; nil when it sent none.
  public let text: String?
  /// Its size, when the computer sent only that.
  public let digest: ToolEntry.InputDigest?
  /// The agent's own name for the call; nil when it only repeats the command.
  public let agentTitle: String?
  /// The agent's own words about it.
  public let agentNote: String?
  /// Why it is asked at all, when that says more than the agent's note.
  public let reason: String?

  public init(_ tool: ToolEntry, folder: String? = nil) {
    let sent = Self.filled(tool.rawInput)
    switch tool.toolKind {
    case .execute:
      kind = .command
      text = sent
    case .read, .edit, .delete, .move:
      kind = .file
      text = Self.files(tool, folder: folder) ?? sent
    case .fetch:
      kind = .address
      text = ToolStepTarget.semanticInput(for: tool) ?? sent
    case .search, .think:
      kind = .input
      text = ToolStepTarget.semanticInput(for: tool) ?? sent
    case .switchMode, .other:
      kind = .input
      text = sent
    }
    digest = text == nil ? tool.rawInputDigest : nil
    let title = Self.filled(tool.title)?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let title, let command = text?.trimmingCharacters(in: .whitespacesAndNewlines),
      title.contains(command.prefix(24))
    {
      agentTitle = nil
    } else {
      agentTitle = title
    }
    agentNote = Self.filled(tool.description)
    let why = Self.filled(tool.permission?.reason)
    reason = why == agentNote ? nil : why
  }

  /// A command that is no tool call, such as one over SSH.
  public init(command: String) {
    kind = .command
    text = Self.filled(command)
    digest = nil
    agentTitle = nil
    agentNote = nil
    reason = nil
  }

  public var id: Self { self }

  /// The computer did not send the command, the file or the address, which the app says instead of
  /// showing something else. A tool that takes no input is told by its name.
  public var isMissing: Bool { text == nil && kind != .input }

  /// The text, or the name of a tool that takes no input.
  private var told: String? { text ?? (kind == .input ? agentTitle : nil) }

  /// One line of it, with "…" wherever something is left out. Comments and empty lines before the
  /// first line that does something are left out first. What draws nothing stands as a mark.
  public var preview: String? {
    guard let text else { return nil }
    let lines = text.split(whereSeparator: \.isNewline)
      // Marked first, since trimming takes some characters that draw nothing for spaces.
      .map { VisibleText.marked(String($0)).trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    guard !lines.isEmpty else { return nil }
    // An input laid out over several lines reads as one, with nothing left out.
    if kind == .input { return Self.cut(lines.joined(separator: " ")) }
    let index = kind == .command ? lines.firstIndex { !$0.hasPrefix("#") } ?? 0 : 0
    let line = Self.cut(lines[index])
    let more = index < lines.count - 1 && !line.hasSuffix(" …")
    return (index > 0 ? "… " : "") + line + (more ? " …" : "")
  }

  /// A command by its name alone, `git push …` or `rm -rf …`, where all of it is a tap away.
  public var name: String? {
    guard kind == .command, let text, let preview else { return nil }
    let shown = preview.hasPrefix("… ") ? String(preview.dropFirst(2)) : preview
    let words = shown.split(whereSeparator: \.isWhitespace)
    guard let first = words.first else { return nil }
    // A second word with a mark in it is named too, or the line would leave out the odd part.
    let named = words.count > 1 && (words[1].allSatisfy { $0.isLetter || $0 == "-" } || words[1].contains("⟨U+"))
    let name = Self.cut(named ? "\(first) \(words[1])" : String(first))
    let whole = name == VisibleText.marked(text).trimmingCharacters(in: .whitespacesAndNewlines)
    return whole || name.hasSuffix("…") ? name : name + " …"
  }

  /// How a command or file path fits on a Lock Screen or expanded Dynamic Island card while
  /// staying readable (never shrinking below `minFontSize`).
  public struct CardCommandFit: Equatable, Sendable {
    /// Base monospaced point size on Live Activity cards.
    public static let fontSize: Double = 13
    /// Base monospaced point size on Home Screen widget cards (`CardText.code`).
    public static let widgetFontSize: Double = 12.5
    /// Tracking applied to monospaced card lines.
    public static let tracking: Double = -0.25
    /// Smallest readable point size allowed when fitting a command whole.
    public static let minFontSize: Double = 11
    /// Corresponding SwiftUI `minimumScaleFactor`.
    public static let minScaleFactor: Double = minFontSize / fontSize
    /// Corresponding SwiftUI `minimumScaleFactor` on Home Screen widget cards.
    public static let widgetMinScaleFactor: Double = minFontSize / widgetFontSize
    /// Conservative text column width in the expanded Dynamic Island (371pt minus margins and safety slack).
    public static let expandedIslandWidth: Double = 315
    /// Conservative text column width in a Lock Screen Live Activity card.
    public static let lockScreenWidth: Double = 315
    /// Conservative text column width in `SessionsMediumCard` (364pt minus padding and safety slack).
    public static let widgetMediumWidth: Double = 326
    /// Conservative text column width in `RequestBox` (364pt minus card/box padding and safety slack).
    public static let widgetRequestBoxWidth: Double = 300
    /// Conservative text column width in `BotMediumCard` (364pt minus avatar/trailing padding and slack).
    public static let widgetBotMediumWidth: Double = 211
    /// Conservative text column width in `BotLargeCard` (364pt minus card/sheet padding and safety slack).
    public static let widgetBotLargeWidth: Double = 296

    /// Whether every character fits within `maxLines` at `>= minFontSize` with no hidden characters.
    public let fitsWhole: Bool
    /// Number of lines (`1` or `2`) needed to show the text when `fitsWhole` is true.
    public let lines: Int

    public init(fitsWhole: Bool, lines: Int) {
      self.fitsWhole = fitsWhole
      self.lines = lines
    }
  }

  /// Measures whether `text` fits wholly within `maxLines` and `availableWidth` at a readable
  /// monospaced size (`>= CardCommandFit.minFontSize`). Allow is offered only when `fitsWhole` is
  /// true; otherwise cards show Open instead of shrinking text down to an unreadable size.
  public static func cardCommandFit(
    _ text: String,
    maxLines: Int,
    availableWidth: Double,
    isCommand: Bool = true,
    fontSize: Double = CardCommandFit.fontSize
  ) -> CardCommandFit {
    let lineCap = max(1, maxLines)
    let baseSize = max(fontSize, CardCommandFit.minFontSize)
    let minSize = min(baseSize, CardCommandFit.minFontSize)
    guard availableWidth > 0, availableWidth.isFinite, VisibleText.marked(text) == text else {
      return CardCommandFit(fitsWhole: false, lines: 1)
    }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
      fitsLine(trimmed),
      !trimmed.contains(where: \.isNewline),
      !trimmed.contains(gap)
    else {
      return CardCommandFit(fitsWhole: false, lines: 1)
    }
    let hasHidden = trimmed.unicodeScalars.contains {
      $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
    }
    guard !hasHidden else { return CardCommandFit(fitsWhole: false, lines: 1) }
    if isCommand && ["&&", "||", ";", "|"].contains(where: { trimmed.contains($0) }) {
      return CardCommandFit(fitsWhole: false, lines: 1)
    }

    let oneAtBase = measureCardLines(trimmed, size: baseSize, width: availableWidth, maxLines: 1)
    if oneAtBase.fits {
      return CardCommandFit(fitsWhole: true, lines: 1)
    }
    if lineCap > 1 {
      let multiAtBase = measureCardLines(
        trimmed, size: baseSize, width: availableWidth, maxLines: lineCap)
      if multiAtBase.fits {
        return CardCommandFit(fitsWhole: true, lines: max(1, multiAtBase.lineCount))
      }
      let multiAtMin = measureCardLines(
        trimmed, size: minSize, width: availableWidth, maxLines: lineCap)
      if multiAtMin.fits {
        return CardCommandFit(fitsWhole: true, lines: max(1, multiAtMin.lineCount))
      }
      return CardCommandFit(fitsWhole: false, lines: 1)
    }
    let oneAtMin = measureCardLines(trimmed, size: minSize, width: availableWidth, maxLines: 1)
    return CardCommandFit(fitsWhole: oneAtMin.fits, lines: 1)
  }

  private static func monospacedCardFont(size: Double) -> CTFont {
    #if canImport(UIKit)
      UIFont.monospacedSystemFont(ofSize: size, weight: .regular) as CTFont
    #elseif canImport(AppKit)
      NSFont.monospacedSystemFont(ofSize: size, weight: .regular) as CTFont
    #else
      CTFontCreateUIFontForLanguage(.userFixedPitch, size, nil) ?? CTFontCreateWithName("Menlo" as CFString, size, nil)
    #endif
  }

  private static func measureCardLines(
    _ text: String, size: Double, width: Double, maxLines: Int
  ) -> (fits: Bool, lineCount: Int) {
    let font = monospacedCardFont(size: size)
    let attrs: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTKernAttributeName as String): CardCommandFit.tracking,
    ]
    let attributed = NSAttributedString(string: text, attributes: attrs)
    let framesetter = CTFramesetterCreateWithAttributedString(attributed)
    let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 10_000), transform: nil)
    let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
    let lines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
    let visible = CTFrameGetVisibleStringRange(frame)
    guard !lines.isEmpty, lines.count <= maxLines, visible.length == attributed.length else {
      return (false, lines.count)
    }
    for line in lines {
      let typographic = CTLineGetTypographicBounds(line, nil, nil, nil)
      let glyphMaxX = Double(CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).maxX)
      if max(typographic, glyphMaxX) > width + 0.5 {
        return (false, lines.count)
      }
    }
    return (true, lines.count)
  }

  /// Whether a line has room for all of the text: a full-width character or an emoji takes two
  /// columns, a mark on the character before it none, and any other as many as it is drawn wide.
  public static func fitsLine(_ text: String) -> Bool {
    // The narrowest text there is has a column to a character.
    text.count <= lineLength && text.reduce(0) { $0 + drawnColumns($1) } <= Double(lineLength)
  }

  /// A few characters are drawn far wider than a terminal counts them, such as U+2E3B, a dash of
  /// five columns, or U+FDFD, a whole phrase, and push what follows out of the line.
  private static func drawnColumns(_ character: Character) -> Double {
    let counted = columns(character)
    guard !character.isASCII, counted == 1 else { return Double(counted) }
    let drawn = width(of: String(character)) / digitWidth
    // What a font rounds is no column.
    return drawn > 1.05 ? drawn : 1
  }

  private static let digitWidth = width(of: "0")

  /// In the fixed-width font of a command, or the font the system falls back to.
  private static func width(of text: String) -> Double {
    let font =
      CTFontCreateUIFontForLanguage(.userFixedPitch, 13, nil) ?? CTFontCreateWithName("Menlo" as CFString, 13, nil)
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    // The ink may reach further than the advance.
    return max(
      CTLineGetTypographicBounds(line, nil, nil, nil),
      Double(CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).width))
  }

  private static func columns(_ character: Character) -> Int {
    let scalars = character.unicodeScalars
    // An emoji of several parts is drawn as one. Digits are emoji too, unless a selector says so.
    if scalars.contains(where: { $0.value == 0xFE0F || $0.properties.isEmoji && $0.value > 0xFF }) { return 2 }
    return scalars.reduce(0) { sum, scalar in
      switch scalar.properties.generalCategory {
      case .nonspacingMark, .enclosingMark, .format: return sum
      default: break
      }
      switch scalar.value {
      // The vowels and finals of a syllable spelled out in Hangul letters.
      case 0x1160...0x11FF, 0xD7B0...0xD7FF: return sum
      case 0x1100...0x115F, 0x2E80...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3, 0xF900...0xFAFF,
        0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF01...0xFF60, 0xFFE0...0xFFE6, 0x16FE0...0x18DFF,
        0x1AFF0...0x1B2FF, 0x1F200...0x1F2FF, 0x20000...0x3FFFD:
        return sum + 2
      default: return sum + 1
      }
    }
  }

  /// Whether one line shows all of it, so a place with no more room may offer to allow it. The rule
  /// is the desktop's for its notifications: a command of one step, no longer than the line.
  public var isWholeInLine: Bool {
    // Checked before trimming, which takes some characters that draw nothing for spaces.
    guard let told, VisibleText.marked(told) == told else { return false }
    let text = told.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return false }
    guard Self.fitsLine(text), !text.contains(where: \.isNewline), !text.contains(Self.gap) else {
      return false
    }
    // Characters that draw nothing, or turn the direction of what follows, do not show.
    let hidden = text.unicodeScalars.contains {
      $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
    }
    guard !hidden else { return false }
    return kind != .command || !["&&", "||", ";", "|"].contains { text.contains($0) }
  }

  /// Whether Allow on the line above the composer allows at once, rather than first opening all of
  /// it: when the user can see what it allows, on the line or on the request's card. The line shows a
  /// command by its name, and `lineFits` says that its width cuts none of that. `cardShown` is nil
  /// when nobody can tell, which counts as not shown. A tool that takes no input has no more to show.
  public func allowsInOneStep(lineFits: Bool, cardShown: Bool?) -> Bool {
    guard let text else { return kind == .input || cardShown == true }
    if cardShown == true { return true }
    let line = name ?? preview
    return lineFits && isWholeInLine && VisibleText.marked(text) == text
      && line == text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Whether more than half of a card's text shows in the room its thread has for it; nil when either
  /// has no height yet.
  public static func isMostlyShown(top: Double, bottom: Double, roomTop: Double, roomBottom: Double) -> Bool? {
    guard [top, bottom, roomTop, roomBottom].allSatisfy(\.isFinite), bottom > top, roomBottom > roomTop else {
      return nil
    }
    return min(bottom, roomBottom) - max(top, roomTop) > (bottom - top) / 2
  }

  /// Says that the computer did not send it.
  public var missingWords: String {
    switch kind {
    case .command:
      guard let digest else {
        return t("The computer didn't send the command")
      }
      let size = ByteCountFormatter.string(fromByteCount: Int64(digest.size), countStyle: .file)
      return t("The computer sent only the size of the command, \(size)")
    case .file: return t("The computer didn't say which file")
    case .address: return t("The computer didn't send the address")
    case .input: return t("The computer didn't send the input")
    }
  }

  /// One line for a list: the preview, a tool's name, or that there is nothing to preview.
  public var line: String { preview ?? told ?? missingWords }

  /// What the agent says, never in the subject's place. Its title is among it when the computer
  /// sent nothing else to tell the request by.
  public var agentWords: [String] {
    var words = [isMissing ? agentTitle : nil, agentNote].compactMap { $0 }
    if words.count == 2, words[0] == words[1] { words.removeLast() }
    return words
  }

  private static func filled(_ text: String?) -> String? {
    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return text
  }

  private static func cut(_ line: String) -> String {
    if let gap = line.range(of: gap) { return cut(String(line[..<gap.lowerBound])) + " …" }
    return line.count > previewLength ? line.prefix(previewLength) + " …" : line
  }

  /// The files it touches, each once, named within the project.
  private static func files(_ tool: ToolEntry, folder: String?) -> String? {
    var paths = tool.locations.map(\.path)
    for case .diff(let diff) in tool.content { paths.append(diff.path) }
    var names: [String] = []
    for path in paths where !path.isEmpty {
      let name = name(path, in: folder)
      if !names.contains(name) { names.append(name) }
    }
    return names.isEmpty ? nil : names.joined(separator: "\n")
  }

  /// A file by its path within the project, or its whole path outside of it.
  fileprivate static func name(_ path: String, in folder: String?) -> String {
    // macOS reports /tmp as /private/tmp on one side or the other.
    func unprivate(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path }
    let root = unprivate(folder ?? "")
    let file = unprivate(path)
    return !root.isEmpty && file.hasPrefix(root + "/") ? String(file.dropFirst(root.count + 1)) : path
  }
}

extension ToolEntry {
  /// What a call would change in one file.
  public struct FileDiff: Hashable, Sendable, Identifiable {
    public let name: String
    public internal(set) var segments: [ToolDiff.Segment]

    public var id: String { name }
  }

  /// Every change the call would make, by file, each file named as its request names it.
  public func fileDiffs(folder: String? = nil) -> [FileDiff] {
    var files: [FileDiff] = []
    for case .diff(let diff) in content {
      let name = AskedSubject.name(diff.path, in: folder)
      if let index = files.firstIndex(where: { $0.name == name }) {
        files[index].segments += diff.segments
      } else {
        files.append(FileDiff(name: name, segments: diff.segments))
      }
    }
    return files
  }
}

extension SwarmPendingApproval {
  /// A member's plain permission, its own or that of a Bot's work session; nil for a question, a
  /// plan or a form. It has an answer that approves only when the popover's line shows all of what
  /// it would run, so a longer one is opened instead.
  public init?(
    entry: ThreadEntry, memberName: String, sessionId: String, requestedAt: Double, fallbackTitle: String
  ) {
    let tool: ToolEntry
    switch entry {
    case .tool(let asked): tool = asked
    case .botWorkRequest(let work) where work.waits: tool = work.syntheticToolEntry
    default: return nil
    }
    guard let permission = tool.permission, permission.plan == nil, permission.elicitation == nil,
      permission.questions == nil, tool.question == nil
    else { return nil }
    func option(_ first: PermissionKind, _ second: PermissionKind) -> String? {
      (permission.options.first { $0.kind == first } ?? permission.options.first { $0.kind == second })?.id
    }
    let subject = AskedSubject(tool)
    self.init(
      memberName: memberName, sessionId: sessionId, entryId: tool.id, requestId: permission.requestId,
      title: tool.toolKind == .execute ? subject.line : subject.agentTitle ?? subject.preview ?? fallbackTitle,
      requestedAt: requestedAt,
      approveOptionId: subject.isWholeInLine ? option(.allowOnce, .allowAlways) : nil,
      rejectOptionId: option(.rejectOnce, .rejectAlways), subject: subject)
  }
}
