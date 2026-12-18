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
      line.trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(\*\*|__|`)(.+?)\1"#, with: "$2", options: .regularExpression)
    }
    .filter { !$0.isEmpty }
  }
}
