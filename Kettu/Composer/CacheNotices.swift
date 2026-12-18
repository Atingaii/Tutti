import KettuKit
import SwiftUI

/// Drives a low-overhead live clock for prompt cache countdowns: zero timers when there is no
/// fixed expiry or once it has expired, coarse ticks above 5 minutes, and 1-second ticks during
/// the final 5-minute countdown.
struct PromptCacheClock<Content: View>: View {
  let expiry: CacheExpiry?
  @ViewBuilder let content: (Double) -> Content
  @State private var nowMs = Date.now.timeIntervalSince1970 * 1000

  var body: some View {
    content(nowMs)
      .task(id: expiry) {
        nowMs = Date.now.timeIntervalSince1970 * 1000
        guard let expiry else { return }
        while !Task.isCancelled {
          let current = Date.now.timeIntervalSince1970 * 1000
          nowMs = current
          guard let waitMs = expiry.nextTickDelayMs(now: current) else { break }
          do {
            try await Task.sleep(for: .milliseconds(Int64(waitMs.rounded(.up))))
          } catch {
            break
          }
        }
      }
  }
}

struct CacheTrayIndicator: View {
  let snapshot: PromptCacheSnapshot
  let running: Bool
  let nowMs: Double
  let openInfo: () -> Void

  static func showsAlert(snapshot: PromptCacheSnapshot, running: Bool, nowMs: Double) -> Bool {
    guard !running else { return false }
    if let phase = snapshot.expiry?.phase(now: nowMs), phase == .ending || phase == .expired {
      return true
    }
    return snapshot.drop != nil
  }

  var body: some View {
    if Self.showsAlert(snapshot: snapshot, running: running, nowMs: nowMs) {
      let expiry = snapshot.expiry
      let phase = expiry?.phase(now: nowMs)
      let isExpiryAlert = phase == .ending || phase == .expired
      let icon: ImageResource = isExpiryAlert ? .timer : .database

      Button(action: openInfo) {
        HStack(spacing: 3.5) {
          Image(icon: icon)
            .font(Typography.icon(12))
          alertText(expiry: expiry, phase: phase)
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
        }
        .foregroundStyle(Palette.warning)
        .fixedSize()
        .frame(minHeight: 34)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(accessibilityLabel)
      .accessibilityHint(Text("Opens prompt cache and context details"))
    }
  }

  @ViewBuilder
  private func alertText(expiry: CacheExpiry?, phase: CacheExpiry.Phase?) -> some View {
    if let expiry, phase == .expired {
      Text("Expired")
    } else if let expiry, phase == .ending {
      let rawTime = PromptCacheFormatting.countdown(expiry.remainingMs(now: nowMs))
      Text(verbatim: expiry.estimate ? "~\(rawTime)" : rawTime)
    } else if let hit = snapshot.hit {
      Text(verbatim: "\(hit.percent)%")
    } else if let drop = snapshot.drop {
      Text(verbatim: "\(min(100, max(0, Int((drop.currentShare * 100).rounded()))))%")
    }
  }

  private var accessibilityLabel: Text {
    if let expiry = snapshot.expiry {
      let phase = expiry.phase(now: nowMs)
      if phase == .expired {
        let status = expiry.estimate ? String(localized: "Probably expired") : String(localized: "Expired")
        return Text("Prompt cache: \(status)")
      }
      let rawTime = PromptCacheFormatting.countdown(expiry.remainingMs(now: nowMs))
      let timeText = expiry.estimate ? "~\(rawTime)" : rawTime
      if let hit = snapshot.hit {
        let hitAndTime = String(localized: "\(hit.percent)% hit \u{00B7} \(timeText)")
        return Text("Prompt cache: \(hitAndTime)")
      }
      return Text("Prompt cache: \(timeText)")
    }
    if let hit = snapshot.hit {
      return Text("Prompt cache: \(hit.percent)% hit")
    }
    if let drop = snapshot.drop {
      let percent = min(100, max(0, Int((drop.currentShare * 100).rounded())))
      return Text("Prompt cache: \(percent)% hit")
    }
    return Text("Prompt cache")
  }
}

/// Over the composer once a message is typed on an expired cache: what the next message costs,
/// an optional Summarize-first switch to compact before sending, and a cross that puts it away.
struct CacheExpiredPop: View {
  let tokens: Int
  var estimate = false
  var summarizeFirst: Binding<Bool>? = nil
  let close: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 10) {
        Image(icon: .timer).font(Typography.icon(17)).foregroundStyle(Palette.warning).padding(.top, 1)
        VStack(alignment: .leading, spacing: 2) {
          (estimate ? Text("Prompt cache probably expired") : Text("Prompt cache expired"))
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Palette.ink)
          (estimate
            ? Text(
              "If it has expired, the next message reads about \(UsageFormat.count(tokens)) tokens again at full price."
            )
            : Text("The next message reads about \(UsageFormat.count(tokens)) tokens again at full price."))
            .font(.system(size: 13.5))
            .foregroundStyle(Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Button(action: close) {
          Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .padding(-6)
      }
      if let summarizeFirst {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 1) {
            Text("Summarize first")
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(Palette.ink)
            Text("Compacts the conversation before sending")
              .font(.system(size: 12))
              .foregroundStyle(Palette.ink3)
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 6)
          Toggle("Summarize first", isOn: summarizeFirst)
            .labelsHidden()
            .toggleStyle(.soft)
        }
        .padding(.leading, 27)
      }
    }
    .padding(14)
    .frame(maxWidth: 330, alignment: .leading)
    .raised(.popover, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .frame(maxWidth: .infinity, alignment: .trailing)
    .padding(.horizontal, 16)
    .accessibilityElement(children: .contain)
  }
}

/// A note over the bottom of a session's page: an icon in its color, a title and a line, and a
/// cross that puts it away.
struct ComposerPop: View {
  let icon: ImageResource
  let tint: Color
  var title: Text?
  let text: Text
  let close: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(icon: icon).font(Typography.icon(17)).foregroundStyle(tint).padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        if let title { title.font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink) }
        text
          .font(.system(size: 13.5))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 4)
      Button(action: close) {
        Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close")
      .padding(-6)
    }
    .padding(14)
    .frame(maxWidth: 300, alignment: .leading)
    .raised(.popover, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .frame(maxWidth: .infinity, alignment: .trailing)
    .padding(.horizontal, 16)
    .accessibilityElement(children: .contain)
  }
}

/// A request of the session's that failed, over the composer or the dock where it was made: why,
/// and for a message that did not go, that it is back in the box.
struct FailurePop: View {
  let failure: ActionFailure
  let close: () -> Void

  var body: some View {
    ComposerPop(
      icon: .alert, tint: Palette.dangerStrong, title: failure.notSent ? Text("Message not sent") : nil,
      text: Text(verbatim: failure.words), close: close
    )
    .task(id: failure.id) {
      AccessibilityNotification.Announcement(
        failure.notSent ? String(localized: "Message not sent. \(failure.words)") : failure.words
      ).post()
    }
  }
}
