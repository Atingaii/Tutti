import AppIntents
import KettuKit
import SwiftUI

/// What a snippet has at its foot: a tap opens Kettu there.
private struct OpenButton: View {
  let intent: OpenKettuFromSnippetIntent

  var body: some View {
    Button(intent: intent) {
      CardButtonLabel("Open in Tutti", role: .open)
    }
    .buttonStyle(.plain)
    .padding(.top, 4)
  }
}

extension View {
  fileprivate func snippet() -> some View {
    padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .environment(\.faces, .open())
      .dynamicTypeSize(.large)
  }
}

/// A Bot with what it said, and the way to say more.
struct BotSnippetView: View {
  let key: String
  let name: String
  let sent: String
  let answer: String?

  private var open: OpenKettuFromSnippetIntent {
    let place = key.split(separator: "/", maxSplits: 1).map(String.init)
    return OpenKettuFromSnippetIntent(
      destination: "bot", hostId: place.first ?? "", itemId: place.count == 2 ? place[1] : "")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        FaceView(key: key, mood: answer == nil ? .working : .done, size: 66)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.ink)
          Text(answer == nil ? "Working on it" : "Main chat").font(.system(size: 14)).foregroundStyle(Palette.ink3)
        }
      }
      Text(verbatim: answer ?? sent)
        .font(.system(size: 17))
        .lineSpacing(2)
        .foregroundStyle(answer == nil ? Palette.ink2 : Palette.ink)
        .lineLimit(8)
      Button(intent: open) {
        Text("Message \(name)…")
          .font(.system(size: 15))
          .foregroundStyle(Palette.ink3)
          .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
          .padding(.horizontal, 14)
          .background(Palette.subtle, in: Capsule())
      }
      .buttonStyle(.plain)
    }
    .snippet()
  }
}

/// A project's sessions, what waits first.
struct ProjectSnippetView: View {
  let project: ProjectCard

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        CardFolder(size: 24, repo: project.isRepo == true)
        Text(verbatim: project.name).font(.system(size: 19, weight: .semibold)).foregroundStyle(Palette.ink)
      }
      if project.rows.isEmpty {
        Text("No sessions yet").font(.system(size: 15)).foregroundStyle(Palette.ink3)
      }
      ForEach(project.rows.prefix(4)) { SnippetRow(row: $0, namesProject: false) }
      OpenButton(
        intent: OpenKettuFromSnippetIntent(destination: "project", hostId: project.hostId, itemId: project.path))
    }
    .snippet()
  }
}

/// The requests that wait, the first ones by name.
struct NeedsSnippetView: View {
  let snapshot: SessionsSnapshot

  var body: some View {
    let waiting = Array(snapshot.rows.filter(\.waits).prefix(4))
    VStack(alignment: .leading, spacing: 8) {
      Group {
        if snapshot.needs == 0 { Text("All clear") } else { Text("\(snapshot.needs) need you") }
      }
      .font(.system(size: 19, weight: .semibold))
      .foregroundStyle(snapshot.needs == 0 ? Palette.ink : Palette.att)
      if waiting.isEmpty {
        HStack(spacing: 8) {
          Image(icon: .checkCircle).font(.system(size: 20)).foregroundStyle(Palette.ok)
          Text(snapshot.running > 0 ? "\(snapshot.running) working" : "Nothing running")
            .font(.system(size: 15))
            .foregroundStyle(Palette.ink2)
        }
      }
      ForEach(waiting) { SnippetRow(row: $0) }
      if let first = waiting.first {
        OpenButton(intent: first.openIntent)
      } else {
        OpenButton(intent: OpenKettuFromSnippetIntent(destination: "home"))
      }
    }
    .snippet()
  }
}

private struct SnippetRow: View {
  let row: SessionsSnapshot.Row
  /// Leaves the project out where the snippet's title already says it.
  var namesProject = true

  var body: some View {
    Button(intent: row.openIntent) {
      HStack(spacing: 10) {
        RowLead(row: row, size: 21).frame(width: 24)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: row.waits ? row.heading : row.title)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Palette.ink)
          if let detail = row.waits && row.heading != row.title
            ? row.title : namesProject ? row.projectName : row.hostName
          {
            Text(verbatim: detail).font(.system(size: 13)).foregroundStyle(Palette.ink3)
          }
        }
        .lineLimit(1)
        Spacer(minLength: 0)
        RowEnd(row: row)
      }
      .frame(minHeight: 40)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

extension SessionsSnapshot.Row {
  fileprivate var openIntent: OpenKettuFromSnippetIntent {
    OpenKettuFromSnippetIntent(destination: isTask ? "task" : "session", hostId: hostId, itemId: itemId)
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

      OpenButton(intent: OpenKettuFromSnippetIntent(destination: "usage", hostId: accounts.first?.hostId ?? ""))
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
        if let tier = account.badge, !tier.isEmpty {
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

  /// The title with what tells its workspace, where no badge shows beside it.
  static func spokenTitle(_ account: UsageSnapshot.Account) -> String {
    [accountTitle(account), account.workspace].compactMap(\.self).joined(separator: " · ")
  }

  static func windowLabel(_ limit: PlanLimit) -> String {
    if limit.isFiveHourWindow { return String(localized: "5-hour") }
    if limit.isWeeklyWindow { return String(localized: "7-day") }
    return limit.label
  }

  static func resetText(_ limit: PlanLimit, now: Date) -> String? {
    guard let ms = limit.resetsAt else { return nil }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let apart = date.timeIntervalSince(now)
    if apart <= 0 { return String(localized: "Reset") }
    let when: String
    if apart < 86_400 {
      when = date.formatted(date: .omitted, time: .shortened)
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
