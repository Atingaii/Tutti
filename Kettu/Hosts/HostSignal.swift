import KettuKit
import SwiftUI

/// Where a computer stands for the person looking at it: one mark, color and wording per state,
/// the same wherever a computer shows.
enum HostSignal: Hashable {
  case online
  case connecting
  case reconnecting
  /// The computer's Kettu is not running or not signed in; nothing is wrong on this side.
  case offline
  /// No route reached the computer, or it ended the connection.
  case failed

  var color: Color {
    switch self {
    case .online: Palette.online
    case .connecting: Palette.control
    case .reconnecting: Palette.limitWarn
    case .offline: Palette.faint
    case .failed: Palette.limitBad
    }
  }

  /// Still being reached, which is the only time the mark moves.
  var isBusy: Bool { self == .connecting || self == .reconnecting }

  var name: String {
    switch self {
    case .online: String(localized: "Online")
    case .connecting: String(localized: "Connecting")
    case .reconnecting: String(localized: "Reconnecting")
    case .offline: String(localized: "Offline")
    case .failed: String(localized: "Can't connect")
    }
  }
}

extension HostModel {
  var signal: HostSignal {
    // 主机正在为安装更新重启时，预期断连期间柔和展示为重连中，不误报红色连接失败或离线。
    if state != .connected && isRestartingForUpdate { return .reconnecting }
    if closing != nil && state != .connected && !isConnecting { return .failed }
    switch state {
    case .connected: return .online
    case .connecting: return .connecting
    case .reconnecting: return .reconnecting
    case .hostOffline: return .offline
    case .unreachable: return remote == nil ? .offline : .failed
    }
  }

  /// What the state adds in words: the route once online, which try comes when while the computer
  /// is being reached, why it was not, or when it was last seen.
  func signalDetail(at now: Date = .now) -> String? {
    if state != .connected && isRestartingForUpdate {
      return String(localized: "Installing update")
    }
    switch signal {
    case .online:
      return reachLabel
    case .connecting, .reconnecting:
      return tryText(at: now)
    case .failed:
      return [failure, tryText(at: now)].compactMap(\.self).joined(separator: " · ")
    case .offline:
      let since: Date? = if case .hostOffline(let date?) = state { date } else { cachedAt }
      return since.map { String(localized: "last seen \(Self.seen($0))") }
    }
  }

  /// Why the computer was not reached, when the host or the relay said: nil when no route answered.
  private var failure: String? {
    if let closing { return closing.notice }
    if case .missed(let relay?) = reach { return relay.notice }
    return nil
  }

  /// "Try 2 · next in 4s" while the channel waits before its next round.
  private func tryText(at now: Date) -> String? {
    guard let nextTry else { return nil }
    let left = Int(nextTry.until.timeIntervalSince(now).rounded(.up))
    guard left > 0 else { return String(localized: "Try \(nextTry.attempt)") }
    return String(localized: "Try \(nextTry.attempt) · next in \(left)s")
  }

  /// "Connecting to MacBook Pro", "Can't reach MacBook Pro", "MacBook Pro is offline".
  var signalSentence: String {
    if state != .connected && isRestartingForUpdate {
      return String(localized: "Restarting \(displayName) to update")
    }
    return switch signal {
    case .online: String(localized: "\(displayName) is online")
    case .connecting: String(localized: "Connecting to \(displayName)")
    case .reconnecting: String(localized: "Reconnecting to \(displayName)")
    case .offline: String(localized: "\(displayName) is offline")
    case .failed: String(localized: "Can't reach \(displayName)")
    }
  }
}

/// The mark of a computer's state: a dot when settled, a pulse around it while it is being reached.
struct ConnectionMark: View {
  let signal: HostSignal
  var size: CGFloat = 7
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    mark.accessibilityHidden(true)
  }

  @ViewBuilder private var mark: some View {
    switch signal {
    case .online, .failed:
      Circle().fill(signal.color).frame(width: size, height: size)
    case .offline:
      Circle().strokeBorder(signal.color, lineWidth: max(1.2, size * 0.2)).frame(width: size, height: size)
    case .connecting, .reconnecting:
      if reduceMotion {
        ZStack {
          Circle().stroke(signal.color.opacity(0.4), lineWidth: 1.2)
            .scaleEffect(1.5)
          Circle().fill(signal.color).frame(width: size * 0.72, height: size * 0.72)
        }
        .frame(width: size, height: size)
      } else {
        // 20fps 脉动指示（处于 30fps 上限内），减弱动态效果时静态绘制零定时重建
        TimelineView(.periodic(from: .now, by: 0.05)) { context in
          let beat = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
          ZStack {
            Circle().stroke(signal.color.opacity(1 - beat), lineWidth: 1.2)
              .scaleEffect(0.7 + beat * 1.1)
            Circle().fill(signal.color).frame(width: size * 0.72, height: size * 0.72)
          }
          .frame(width: size, height: size)
        }
      }
    }
  }
}

/// A line on a computer's state: the mark, what is happening in the state's color, then the detail
/// in gray, counting down while the next try waits.
struct ConnectionLine: View {
  let host: HostModel

  var body: some View {
    let signal = host.signal
    Group {
      // 仅在存在重连倒计时时启用每秒 TimelineView，在线或静置离线状态零定时重建。
      if host.nextTry != nil {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          line(signal: signal, at: context.date)
        }
      } else {
        line(signal: signal, at: .now)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func line(signal: HostSignal, at date: Date) -> some View {
    HStack(spacing: 7) {
      ConnectionMark(signal: signal).frame(width: 12)
      Text(verbatim: host.signalSentence).foregroundStyle(
        signal == .offline ? AnyShapeStyle(.secondary) : AnyShapeStyle(signal.color)
      )
      .layoutPriority(1)
      if let detail = host.signalDetail(at: date), !detail.isEmpty {
        Text(verbatim: detail).foregroundStyle(.secondary)
      }
    }
    .lineLimit(1)
  }
}

/// Under a session's title while its computer is not connected, and for a moment once it is back.
struct ConnectionCapsule: View {
  let host: HostModel
  /// Shown just after the connection came back.
  var back = false

  var body: some View {
    let signal: HostSignal = back ? .online : host.signal
    Group {
      if !back && host.nextTry != nil {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          row(signal: signal, at: context.date)
        }
      } else {
        row(signal: signal, at: .now)
      }
    }
    .font(.footnote)
    .lineLimit(1)
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .kettuGlass(in: Capsule())
    .padding(.horizontal, 16)
  }

  private func row(signal: HostSignal, at date: Date) -> some View {
    HStack(spacing: 7) {
      ConnectionMark(signal: signal)
      Text(verbatim: text(signal, at: date)).fontWeight(.medium)
      if signal == .failed {
        Button("Retry") { host.retry() }
          .fontWeight(.semibold)
          .buttonStyle(.plain)
          .foregroundStyle(Palette.primaryInk)
      }
    }
  }

  private func text(_ signal: HostSignal, at now: Date) -> String {
    if back {
      guard let route = host.reachLabel else { return String(localized: "Back online") }
      return String(localized: "Back online · \(route)")
    }
    guard signal.isBusy, let detail = host.signalDetail(at: now), !detail.isEmpty else { return host.signalSentence }
    return "\(host.signalSentence) · \(detail)"
  }
}
