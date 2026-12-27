import Foundation

/// What changed between two versions of a plan, line by line, as the desktop's plan card shows it.
public enum PlanLine: Hashable, Sendable {
  case same(count: Int)
  case removed(String)
  case added(String)
}

public enum PlanDiff {
  /// The lines of `next` against `previous`: the removed and added ones in order, with each run of
  /// unchanged lines folded into a count. A longest common subsequence keeps it minimal.
  public static func lines(from previous: String, to next: String) -> [PlanLine] {
    let a = plain(previous)
    let b = plain(next)
    let width = b.count + 1
    var table = [Int](repeating: 0, count: (a.count + 1) * width)
    for i in stride(from: a.count - 1, through: 0, by: -1) {
      for j in stride(from: b.count - 1, through: 0, by: -1) {
        table[i * width + j] =
          a[i] == b[j]
          ? table[(i + 1) * width + j + 1] + 1
          : max(table[(i + 1) * width + j], table[i * width + j + 1])
      }
    }
    var out: [PlanLine] = []
    func same() {
      if case .same(let count) = out.last {
        out[out.count - 1] = .same(count: count + 1)
      } else {
        out.append(.same(count: 1))
      }
    }
    var i = 0
    var j = 0
    while i < a.count && j < b.count {
      if a[i] == b[j] {
        same()
        i += 1
        j += 1
      } else if table[(i + 1) * width + j] >= table[i * width + j + 1] {
        out.append(.removed(a[i]))
        i += 1
      } else {
        out.append(.added(b[j]))
        j += 1
      }
    }
    while i < a.count {
      out.append(.removed(a[i]))
      i += 1
    }
    while j < b.count {
      out.append(.added(b[j]))
      j += 1
    }
    return out
  }

  /// The plan's lines as they read, without blank ones: no heading marks, emphasis or code ticks,
  /// which would only clutter a line-by-line comparison.
  static func plain(_ markdown: String) -> [String] {
    markdown.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      stripInlineMarks(stripHeadingPrefix(line.trimmingCharacters(in: .whitespaces)))
    }
    .filter { !$0.isEmpty }
  }

  /// Removes a leading ATX heading prefix (`#`..`######` followed by whitespace) in O(1).
  private static func stripHeadingPrefix(_ line: String) -> String {
    var i = line.startIndex
    var hashes = 0
    while i < line.endIndex, line[i] == "#", hashes < 6 {
      i = line.index(after: i)
      hashes += 1
    }
    guard hashes > 0, i < line.endIndex, line[i].isWhitespace else { return line }
    while i < line.endIndex, line[i].isWhitespace {
      i = line.index(after: i)
    }
    return String(line[i...])
  }

  /// Strips matched inline `**...**`, `__...__`, and `` `...` `` pairs in strictly O(N) time
  /// without regex backtracking on unclosed delimiters.
  private static func stripInlineMarks(_ line: String) -> String {
    guard line.contains("*") || line.contains("_") || line.contains("`") else { return line }
    var out = ""
    out.reserveCapacity(line.count)
    var i = line.startIndex
    var noMoreDoubleStar = false
    var noMoreDoubleUnderscore = false
    var noMoreBacktick = false

    while i < line.endIndex {
      let ch = line[i]
      if ch == "`", !noMoreBacktick {
        let contentStart = line.index(after: i)
        if contentStart < line.endIndex,
          let close = line[contentStart...].firstIndex(of: "`")
        {
          if close > contentStart {
            out.append(contentsOf: line[contentStart..<close])
            i = line.index(after: close)
            continue
          }
        } else {
          noMoreBacktick = true
        }
      } else if (ch == "*" && !noMoreDoubleStar) || (ch == "_" && !noMoreDoubleUnderscore) {
        let second = line.index(after: i)
        if second < line.endIndex, line[second] == ch {
          let contentStart = line.index(after: second)
          if contentStart < line.endIndex {
            let delimiter = ch == "*" ? "**" : "__"
            if let closeRange = line.range(of: delimiter, range: contentStart..<line.endIndex) {
              if closeRange.lowerBound > contentStart {
                out.append(contentsOf: line[contentStart..<closeRange.lowerBound])
                i = closeRange.upperBound
                continue
              }
            } else {
              if ch == "*" {
                noMoreDoubleStar = true
              } else {
                noMoreDoubleUnderscore = true
              }
            }
          }
        }
      }
      out.append(ch)
      i = line.index(after: i)
    }
    return out
  }
}
