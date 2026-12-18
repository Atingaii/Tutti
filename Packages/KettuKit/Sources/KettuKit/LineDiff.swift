import Foundation

/// A text's lines as the preview and diffs number them: split at each `\n` alone, so a `\r`
/// before it is dropped, and a final newline ends the last line instead of starting another.
public enum TextLines {
  public static func split(_ text: String) -> [String] {
    if text.isEmpty { return [] }
    var lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map {
      $0.last == "\r" ? String($0.dropLast()) : String($0)
    }
    if text.unicodeScalars.last == "\n" { lines.removeLast() }
    return lines
  }
}

public struct DiffLine: Hashable, Sendable {
  public enum Kind: Hashable, Sendable { case context, added, removed }

  public var kind: Kind
  public var text: String
  /// 1-based; nil on an added line.
  public var oldNumber: Int?
  /// 1-based; nil on a removed line.
  public var newNumber: Int?
}

/// One file's change, line by line, grouped into hunks with a few lines of context around each
/// change; the lines between hunks are kept so a viewer can reveal them.
public struct LineDiff: Hashable, Sendable {
  public struct Hunk: Hashable, Sendable {
    /// Into `lines`.
    public var range: Range<Int>
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int

    /// `@@ -10,8 +10,12 @@`, as git writes it.
    public var header: String { "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@" }
  }

  /// Every line of both sides, in order, removed lines before the lines that replace them.
  public let lines: [DiffLine]
  public let hunks: [Hunk]
  public let insertions: Int
  public let deletions: Int

  /// A nil side is a file that does not exist there, as on either end of an added or deleted file.
  public init(old: String?, new: String?, context: Int = 3, oldStart: Int = 1, newStart: Int = 1) {
    let oldLines = TextLines.split(old ?? "")
    let newLines = TextLines.split(new ?? "")
    let oldBase = max(1, oldStart)
    let newBase = max(1, newStart)
    var removed = Set<Int>()
    var inserted = Set<Int>()
    for change in newLines.difference(from: oldLines) {
      switch change {
      case .remove(let offset, _, _): removed.insert(offset)
      case .insert(let offset, _, _): inserted.insert(offset)
      }
    }
    var lines: [DiffLine] = []
    var i = 0
    var j = 0
    while i < oldLines.count || j < newLines.count {
      if i < oldLines.count, removed.contains(i) {
        lines.append(DiffLine(kind: .removed, text: oldLines[i], oldNumber: oldBase + i, newNumber: nil))
        i += 1
      } else if j < newLines.count, inserted.contains(j) {
        lines.append(DiffLine(kind: .added, text: newLines[j], oldNumber: nil, newNumber: newBase + j))
        j += 1
      } else {
        lines.append(DiffLine(kind: .context, text: newLines[j], oldNumber: oldBase + i, newNumber: newBase + j))
        i += 1
        j += 1
      }
    }
    self.lines = lines
    insertions = inserted.count
    deletions = removed.count
    hunks = Self.hunks(lines, context: context, oldStart: oldBase, newStart: newBase)
  }

  private static func hunks(_ lines: [DiffLine], context: Int, oldStart: Int, newStart: Int) -> [Hunk] {
    var ranges: [Range<Int>] = []
    for (index, line) in lines.enumerated() where line.kind != .context {
      let window = max(0, index - context)..<min(lines.count, index + context + 1)
      if let last = ranges.last, window.lowerBound <= last.upperBound {
        ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, window.upperBound)
      } else {
        ranges.append(window)
      }
    }
    return ranges.map { range in
      let slice = lines[range]
      let oldCount = slice.filter { $0.oldNumber != nil }.count
      let newCount = slice.filter { $0.newNumber != nil }.count
      // A side with no lines in the hunk starts at the line before it, as git numbers it.
      let oldBefore = lines[..<range.lowerBound].last { $0.oldNumber != nil }?.oldNumber ?? (oldStart - 1)
      let newBefore = lines[..<range.lowerBound].last { $0.newNumber != nil }?.newNumber ?? (newStart - 1)
      return Hunk(
        range: range, oldStart: oldCount == 0 ? oldBefore : oldBefore + 1, oldCount: oldCount,
        newStart: newCount == 0 ? newBefore : newBefore + 1, newCount: newCount)
    }
  }

  /// The unchanged lines hidden above a hunk: between it and the one before, or the file's start.
  public func gap(before hunk: Int) -> Range<Int> {
    (hunk == 0 ? 0 : hunks[hunk - 1].range.upperBound)..<hunks[hunk].range.lowerBound
  }

  /// The unchanged lines hidden below the last hunk.
  public var trailingGap: Range<Int> {
    (hunks.last?.range.upperBound ?? lines.count)..<lines.count
  }
}
