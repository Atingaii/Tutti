import KettuKit
import SwiftUI

extension HostModel {

  /// What runs and how many requests wait on this computer, as Home counts them: running is what
  /// Running lists, so a session that waits for the user counts only under need you.
  var homeCounts: (running: Int, needs: Int) {
    let nodes = homeTree
    return (nodes.count { HomeGroup($0) == .running }, nodes.reduce(0) { $0 + $1.requests })
  }
}

/// How a session's last turn ended, when a Home row says so: one mark and one line per state.
enum RowEnding {
  /// A used-up plan limit window refused it; nil on hosts that do not say which.
  case limit(LastTurn.Limit?)
  /// The error's first line, when the host sent one.
  case failed(String?)
  case cancelled

  init?(_ summary: SessionSummary) {
    guard !summary.working else { return nil }
    switch summary.lastTurn?.reason {
    case .limit?: self = .limit(summary.lastTurn?.limit)
    case .failed?: self = .failed(summary.lastTurn?.error)
    case .cancelled?: self = .cancelled
    case nil where summary.attention == .error || summary.status == .failed: self = .failed(nil)
    default: return nil
    }
  }

  /// The mark on the row's disc.
  @ViewBuilder var mark: some View {
    switch self {
    case .limit:
      LimitRing(percent: 100, size: 17, width: 2.6).accessibilityLabel("Limit reached")
    case .failed:
      Image(icon: .alert).font(Typography.icon(15)).foregroundStyle(Palette.dangerStrong)
        .accessibilityLabel("Failed")
    case .cancelled:
      Image(icon: .stop).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
        .accessibilityLabel("Cancelled")
    }
  }

  /// The line in the branch's place: "5-hour limit reached", the error, "Cancelled".
  var line: Text {
    switch self {
    case .limit(let limit?): Text("\(limit.label) limit reached").foregroundStyle(Palette.danger)
    case .limit(nil): Text("Limit reached").foregroundStyle(Palette.danger)
    case .failed(let error?): Text(verbatim: error).foregroundStyle(Palette.danger)
    case .failed(nil): Text("Failed").foregroundStyle(Palette.danger)
    case .cancelled: Text("Cancelled").foregroundStyle(Palette.ink2)
    }
  }

  /// "resets 11:20" in the time's place while the window has not reset yet.
  func time(now: Date) -> Text? {
    guard case .limit(let limit?) = self, let resetsAt = limit.resetsAt, resetsAt > now.timeIntervalSince1970 * 1000
    else { return nil }
    return Text("resets \(RelativeTime.clock(resetsAt))")
  }
}
