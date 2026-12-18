import AppIntents
import KettuKit
import SwiftUI

/// Siri / Spotlight snippet showing up to 3 waiting requests and an "Open in Tutti" action,
/// matching the g13-system Siri hi-fi card.
struct WhatNeedsMeSnippetView: View {
  let snapshot: SessionsSnapshot
  let now: Date

  private var waitingRows: [SessionsSnapshot.Row] {
    Array(snapshot.rows.filter(\.waits).prefix(3))
  }

  private var heading: LocalizedStringKey {
    switch snapshot.needs {
    case 0: "All clear"
    case 1: "1 needs you"
    default: "\(snapshot.needs) need you"
    }
  }

  private var primaryOpenIntent: OpenKettuFromSnippetIntent {
    if let first = waitingRows.first, !first.hostId.isEmpty {
      return OpenKettuFromSnippetIntent(
        destination: first.isTask ? "task" : "session",
        hostId: first.hostId,
        itemId: first.itemId
      )
    }
    return OpenKettuFromSnippetIntent(destination: "home")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(heading)
        .font(.system(size: 20, weight: .bold))
        .tracking(-0.3)
        .foregroundStyle(Palette.ink)

      if waitingRows.isEmpty {
        HStack(spacing: 10) {
          Image(icon: .checkCircle)
            .font(.system(size: 20))
            .foregroundStyle(Palette.ok)
          VStack(alignment: .leading, spacing: 2) {
            Text("Nothing needs you right now.")
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(Palette.ink)
            if snapshot.running > 0 {
              Text("\(snapshot.running) running")
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.ink3)
            }
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      } else {
        VStack(spacing: 7) {
          ForEach(waitingRows) { row in
            Button(
              intent: OpenKettuFromSnippetIntent(
                destination: row.isTask ? "task" : "session",
                hostId: row.hostId,
                itemId: row.itemId
              )
            ) {
              SiriRequestRow(row: row, now: now)
            }
            .buttonStyle(.plain)
          }
        }
      }

      Button(intent: primaryOpenIntent) {
        Text("Open in Tutti")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(Palette.primaryInk)
          .frame(maxWidth: .infinity)
          .frame(height: 40)
          .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      .buttonStyle(.plain)
      .padding(.top, 2)
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct SiriRequestRow: View {
  let row: SessionsSnapshot.Row
  let now: Date

  var body: some View {
    HStack(spacing: 10) {
      if let steps = row.steps {
        TaskRing(states: steps, size: 24, line: 2.6)
          .frame(width: 28, height: 28)
      } else {
        AgentMark(row.agentId ?? "", size: 16)
          .frame(width: 28, height: 28)
          .background(Palette.card, in: Circle())
          .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
      }

      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: row.title)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)

        subtitleView
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      Text(verbatim: SiriSnippetFormat.relativeAge(row.since, now: now))
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  @ViewBuilder private var subtitleView: some View {
    let rawLine = row.line ?? String(localized: "Waiting for you")
    let hostSuffix = row.hostName.map { " · \($0)" } ?? ""
    if row.isCommand == true {
      let command = rawLine.hasPrefix("Run ") ? String(rawLine.dropFirst(4)) : rawLine
      Text(
        "Wants to run \(Text(verbatim: command).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink))\(Text(verbatim: hostSuffix))"
      )
      .font(.system(size: 12.5))
      .foregroundStyle(Palette.ink2)
    } else {
      Text(verbatim: "\(rawLine)\(hostSuffix)")
        .font(.system(size: 12.5))
        .foregroundStyle(Palette.ink2)
    }
  }
}

/// Siri / Spotlight snippet showing up to 3 subscription plan limits and their reset times.
struct PlanLimitsSnippetView: View {
  let snapshot: UsageSnapshot
  let now: Date

  private var accounts: [UsageSnapshot.Account] {
    Array(snapshot.leading(nil, now: now).prefix(3))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text("Plan limits")
          .font(.system(size: 20, weight: .bold))
          .tracking(-0.3)
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if let first = accounts.first {
          Text(verbatim: SiriSnippetFormat.readAt(first, now: now))
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Palette.ink3)
        }
      }

      if accounts.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          Text("No plan limits yet")
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(Palette.ink)
          Text("Open Tutti once an agent on your computer reports its limits.")
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      } else {
        VStack(spacing: 7) {
          ForEach(accounts, id: \.key) { account in
            SiriLimitRow(account: account, now: now)
          }
        }
      }

      Button(
        intent: OpenKettuFromSnippetIntent(
          destination: "usage",
          hostId: accounts.first?.hostId ?? ""
        )
      ) {
        Text("Open in Tutti")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(Palette.primaryInk)
          .frame(maxWidth: .infinity)
          .frame(height: 40)
          .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      .buttonStyle(.plain)
      .padding(.top, 2)
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct SiriLimitRow: View {
  let account: UsageSnapshot.Account
  let now: Date

  var body: some View {
    let nowMs = now.timeIntervalSince1970 * 1000
    let tight = account.allLimits.tightest(now: nowMs)
    let percent = tight.map { $0.reached ? 100 : min(100, max(0, $0.percent)) } ?? 0
    let fillColor: Color =
      if let tight {
        if tight.reached || tight.level == .bad {
          Palette.limitBad
        } else if tight.level == .warn {
          Palette.limitWarn
        } else {
          Palette.limitOk
        }
      } else {
        Palette.limitOk
      }
    let textColor: Color =
      if let tight {
        if tight.reached || tight.level == .bad {
          Palette.limitBad
        } else if tight.level == .warn {
          Palette.planWarnText
        } else {
          Palette.ink
        }
      } else {
        Palette.ink
      }

    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 7) {
        AgentMark(account.markAgentId, size: 15)
        Text(verbatim: SiriSnippetFormat.accountTitle(account))
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if let tier = account.tier, !tier.isEmpty {
          Text(verbatim: tier)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        Spacer(minLength: 4)
        Text(verbatim: "\(percent)%")
          .font(.system(size: 14, weight: .bold).monospacedDigit())
          .foregroundStyle(textColor)
      }

      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(Palette.ringTrack)
          if percent > 0 {
            Capsule()
              .fill(fillColor)
              .frame(width: max(5, geo.size.width * Double(percent) / 100))
          }
        }
      }
      .frame(height: 5)

      if let tight {
        HStack {
          Text("\(SiriSnippetFormat.windowLabel(tight.limit)) used")
            .foregroundStyle(Palette.ink3)
          Spacer(minLength: 4)
          if let reset = SiriSnippetFormat.resetText(tight.limit, now: now) {
            Text(verbatim: reset)
              .foregroundStyle(Palette.ink3)
          }
        }
        .font(.system(size: 11.5).monospacedDigit())
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }
}

enum SiriSnippetFormat {
  static func accountTitle(_ account: UsageSnapshot.Account) -> String {
    if let label = account.account, !label.isEmpty, !label.contains("@") { return label }
    if account.agentName == "Google Antigravity" { return "Antigravity" }
    if account.agentName == "Claude Code" { return "Claude" }
    return account.agentName
  }

  static func windowLabel(_ limit: PlanLimit) -> String {
    if limit.isFiveHourWindow { return String(localized: "5-hour") }
    if limit.isWeeklyWindow { return String(localized: "7-day") }
    return limit.label
  }

  static func relativeAge(_ ms: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let seconds = now.timeIntervalSince(date)
    if seconds < 60 { return String(localized: "Now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) min") }
    if Calendar.current.isDate(date, inSameDayAs: now) { return String(localized: "\(Int(seconds / 3600)) h") }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  static func resetText(_ limit: PlanLimit, now: Date) -> String? {
    guard let ms = limit.resetsAt else { return nil }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let apart = date.timeIntervalSince(now)
    if apart <= 0 { return String(localized: "Reset") }
    let when: String
    if apart < 86_400 {
      when = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
    } else if apart < 7 * 86_400 {
      when = date.formatted(.dateTime.weekday(.abbreviated))
    } else {
      when = date.formatted(.dateTime.month(.abbreviated).day())
    }
    return String(localized: "Resets \(when)")
  }

  static func readAt(_ account: UsageSnapshot.Account, now: Date) -> String {
    let observed = account.allLimits.map(\.observedAt).max() ?? account.limit.observedAt
    let date = Date(timeIntervalSince1970: observed / 1000)
    let when =
      Calendar.current.isDate(date, inSameDayAs: now)
      ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(.dateTime.month(.abbreviated).day())
    return String(localized: "Read \(when)")
  }
}
