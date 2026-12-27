import KettuKit
import SwiftUI

/// Drives a low-overhead live clock for prompt cache countdowns: zero timers when there is no
/// fixed expiry or once it has expired, coarse ticks above 5 minutes, and 1-second ticks during
/// the final 5-minute countdown. The content gets now on the host's clock, as the host said when the
/// last request was.
struct PromptCacheClock<Content: View>: View {
  let expiry: CacheExpiry?
  let clock: HostClock
  @ViewBuilder let content: (Double) -> Content
  @State private var now = Date.now

  var body: some View {
    content(clock.hostMs(now))
      .task(id: CacheWait(expiry: expiry, offset: clock.offset)) {
        now = .now
        guard let expiry else { return }
        while !Task.isCancelled {
          now = .now
          guard let waitMs = expiry.nextTickDelayMs(now: clock.hostMs(now)) else { break }
          do {
            try await Task.sleep(for: .milliseconds(Int64(waitMs.rounded(.up))))
          } catch {
            break
          }
        }
      }
  }
}

/// What a wait for the cache's end starts again for: another request, or another reading of the
/// host's clock.
struct CacheWait: Equatable {
  let expiry: CacheExpiry?
  let offset: Double
}

struct CacheTrayIndicator: View {
  let snapshot: PromptCacheSnapshot
  let running: Bool
  let nowMs: Double
  let openInfo: () -> Void

  static func showsAlert(snapshot: PromptCacheSnapshot, running: Bool, nowMs: Double) -> Bool {
    guard !running else { return false }
    if let phase = snapshot.reportedExpiry?.phase(now: nowMs), phase == .ending || phase == .expired {
      return true
    }
    return snapshot.drop != nil
  }

  var body: some View {
    if Self.showsAlert(snapshot: snapshot, running: running, nowMs: nowMs) {
      let expiry = snapshot.reportedExpiry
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
    if phase == .expired {
      Text("Expired")
    } else if let expiry, phase == .ending {
      Text(verbatim: PromptCacheFormatting.countdown(expiry.remainingMs(now: nowMs)))
    } else if let hit = snapshot.hit {
      Text(verbatim: "\(hit.percent)%")
    } else if let drop = snapshot.drop {
      Text(verbatim: "\(min(100, max(0, Int((drop.currentShare * 100).rounded()))))%")
    }
  }

  private var accessibilityLabel: Text {
    if let expiry = snapshot.reportedExpiry {
      if expiry.phase(now: nowMs) == .expired {
        return Text("Prompt cache: \(String(localized: "Expired"))")
      }
      let timeText = PromptCacheFormatting.countdown(expiry.remainingMs(now: nowMs))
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

/// What the composer's tray says about the prompt cache while no turn runs.
enum CacheNotice: Equatable {
  /// A message is started on an expired cache: about how many tokens it reads again, and whether
  /// the expiry is the provider's documented minimum rather than the agent's own.
  case expired(tokens: Int, estimate: Bool)
  /// The last turn's cache hits fell sharply against the turn before it.
  case dropped(PromptCacheDrop)
}

/// A prompt cache notice as the tray's row right over the box: it is a state of the message being
/// written, so it sits with it instead of over the thread. One line says what happened and what it
/// costs, shorter where the tray is narrow, and on two lines before a number would be cut off.
struct CacheNoticeRow: View {
  let notice: CacheNotice
  /// Turns the reminder off for good, as its switch in settings does.
  var disable: (() -> Void)?
  let close: () -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      line(detail(short: false), disable: disable)
      line(detail(short: true), disable: disable)
      line(detail(short: true), disable: nil)
      HStack(spacing: 8) {
        mark
        VStack(alignment: .leading, spacing: 1) {
          title
          detail(short: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 7)
        Spacer(minLength: 0)
        closeButton
      }
      .padding(.leading, 13)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink2)
    .monospacedDigit()
    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    .background(Palette.warningTint)
    .contentShape(Rectangle())
    .contextMenu {
      if let disable {
        Button(action: disable) { Label("Don’t show again", image: .bellOff) }
      }
    }
    .accessibilityElement(children: .contain)
    .task { AccessibilityNotification.Announcement(spoken).post() }
  }

  private func line(_ detail: Text, disable: (() -> Void)?) -> some View {
    HStack(spacing: 8) {
      mark
      Text("\(title) \(Text(verbatim: "\u{00B7}").foregroundStyle(Palette.faint)) \(detail)").lineLimit(1)
      Spacer(minLength: 0)
      HStack(spacing: 0) {
        if let disable {
          Button(action: disable) {
            Text("Don’t show again")
              .fontWeight(.medium)
              .lineLimit(1)
              .padding(.horizontal, 8)
              .frame(minHeight: 36)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        closeButton
      }
    }
    .padding(.leading, 13)
  }

  private var mark: some View {
    Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.warning).accessibilityHidden(true)
  }

  private var closeButton: some View {
    Button(action: close) {
      Image(icon: .close).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
        .frame(width: 38, height: 36)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Close")
  }

  private var icon: ImageResource {
    if case .dropped(let drop) = notice, drop.reason != .expired { .database } else { .timer }
  }

  private var title: Text {
    let words: LocalizedStringResource =
      switch notice {
      case .expired(_, true): "Prompt cache probably expired"
      case .expired(_, false): "Prompt cache expired"
      case .dropped: "Prompt cache hit dropped"
      }
    return Text(words).fontWeight(.medium).foregroundStyle(Palette.ink)
  }

  private func detail(short: Bool) -> Text {
    switch notice {
    case .expired(let tokens, let estimate):
      let amount = Text(verbatim: UsageFormat.tokens(tokens)).fontWeight(.medium).foregroundStyle(Palette.ink)
      if short { return Text("Next message rereads ~\(amount)") }
      return estimate
        ? Text("If it has expired, the next message reads about \(amount) tokens again at full price")
        : Text("The next message reads about \(amount) tokens again at full price")
    case .dropped(let drop):
      return Text(verbatim: drop.words(short: short))
    }
  }

  /// The whole of it, for VoiceOver.
  private var spoken: String {
    switch notice {
    case .expired(let tokens, true):
      String(localized: "Prompt cache probably expired") + ". "
        + String(
          localized:
            "If it has expired, the next message reads about \(UsageFormat.tokens(tokens)) tokens again at full price.")
    case .expired(let tokens, false):
      String(localized: "Prompt cache expired") + ". "
        + String(localized: "The next message reads about \(UsageFormat.tokens(tokens)) tokens again at full price.")
    case .dropped(let drop):
      String(localized: "Prompt cache hit dropped") + ". " + drop.words(short: false)
    }
  }
}

extension PromptCacheDrop {
  /// The hit rate before and after, then why and what it cost where that is known.
  func words(short: Bool) -> String {
    func percent(_ share: Double) -> Int { min(100, max(0, Int((share * 100).rounded()))) }
    let change = "\(percent(baselineShare))% \u{2192} \(percent(currentShare))%"
    var parts = [change]
    if !short, currentTotalInput > 0 {
      let (cached, total) = (UsageFormat.tokens(currentCacheRead), UsageFormat.tokens(currentTotalInput))
      parts = [String(localized: "\(change) (\(cached) of \(total) input tokens cached)")]
    }
    switch reason {
    case .modelChanged: parts.append(String(localized: "Model changed"))
    case .compacted: parts.append(String(localized: "Context compacted"))
    case .expired: parts.append(String(localized: "Cache expired mid-turn"))
    case .other, nil: break
    }
    if !short, let extraCostUsd, extraCostUsd >= 0.01 {
      parts.append(String(localized: "~\(UsageFormat.usd(extraCostUsd)) extra at API prices"))
    }
    return parts.joined(separator: " \u{00B7} ")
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
/// and for a message that did not go, or that may have, that it is back in the box.
struct FailurePop: View {
  let failure: ActionFailure
  let close: () -> Void

  var body: some View {
    ComposerPop(
      icon: .alert, tint: failure.unsure ? Palette.att : Palette.dangerStrong,
      title: failure.unsure ? Text("Not sure it arrived") : failure.notSent ? Text("Message not sent") : nil,
      text: Text(verbatim: failure.words), close: close
    )
    .task(id: failure.id) {
      AccessibilityNotification.Announcement(
        failure.unsure
          ? String(localized: "Not sure it arrived. \(failure.words)")
          : failure.notSent ? String(localized: "Message not sent. \(failure.words)") : failure.words
      ).post()
    }
  }
}
