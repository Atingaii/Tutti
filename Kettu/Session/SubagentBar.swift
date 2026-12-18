import KettuKit
import SwiftUI

/// Where the composer goes on a sub-agent's page, which takes no messages: its name and the session
/// it works for, how long it has run and its tool calls, and Stop while it runs; once it ended, its
/// own context, as the desktop shows it.
struct SubagentBar: View {
  let model: SessionModel
  let session: SessionView
  @State private var showingContext = false

  private var modelName: String {
    session.config.first { $0.category == .model }?.valueName ?? model.host.agentName(session.agentId)
  }

  private var parentTitle: String? {
    session.parentId.flatMap { model.host.summary($0) }?.shownTitle
  }

  private var name: String {
    sessionTitle(summary: model.host.summary(model.id), session: session) ?? modelName
  }

  /// Tool calls in the thread read so far.
  private var toolCalls: Int {
    model.entries.count { if case .tool = $0 { true } else { false } }
  }

  var body: some View {
    let connected = model.host.state.isConnected
    NoComposerBar {
      OnlineMark(agentId: session.agentId, size: 18, online: connected)
    } message: {
      VStack(alignment: .leading, spacing: 1) {
        Group {
          if let parentTitle {
            Text(
              "\(Text(verbatim: name).fontWeight(.medium).foregroundStyle(Palette.ink)) · sub-agent of \(parentTitle)")
          } else {
            Text(verbatim: name).fontWeight(.medium).foregroundStyle(Palette.ink)
          }
        }
        .lineLimit(1)
        // Only run a periodic timeline while the sub-agent is actively running with a start time,
        // using a stable anchor date so schedule identity does not churn on every render pass.
        if session.status.isRunning, let startedAt = session.turnStartedAt {
          TimelineView(.periodic(from: Date(timeIntervalSince1970: startedAt / 1000), by: 1)) { context in
            statusText(at: context.date)
          }
        } else {
          statusText(at: .now)
        }
      }
    } action: {
      if session.status.isRunning && session.subagent?.canCancel != false {
        Button(action: model.stop) {
          Label("Stop", image: .stop)
        }
        .buttonStyle(.danger(.small, pill: true))
        .contentShape(Capsule().inset(by: -5))
        .disabled(!connected)
      } else if let usage = session.usage, usage.size > 0 {
        context(usage).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
      }
    }
  }

  private func statusText(at date: Date) -> some View {
    Text(verbatim: state(at: date))
      .font(.system(size: 13))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
  }

  /// "Running · 1m 12s · 14 tool calls · Read-only".
  private func state(at date: Date) -> String {
    var parts: [String] = []
    if session.status.isRunning {
      parts.append(String(localized: "Running"))
      if let start = session.turnStartedAt { parts.append(Elapsed.text(date.timeIntervalSince1970 - start / 1000)) }
    } else {
      parts.append(session.status == .failed ? String(localized: "Failed") : String(localized: "Done"))
    }
    if toolCalls > 0 { parts.append(String(localized: "\(toolCalls) tool calls")) }
    parts.append(String(localized: "Read-only"))
    return parts.joined(separator: " · ")
  }

  private func context(_ usage: SessionUsage) -> some View {
    let share = Double(usage.used) / Double(usage.size)
    let percent = Int((share * 100).rounded())
    return Button {
      showingContext = true
    } label: {
      HStack(spacing: 5) {
        ContextPie(share: share)
        Text(verbatim: "\(percent)%").monospacedDigit().lineLimit(1)
      }
      .frame(minHeight: 34)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("Context \(percent)% used"))
    .popover(isPresented: $showingContext, arrowEdge: .bottom) {
      SubagentContext(usage: usage).presentationCompactAdaptation(.popover)
    }
  }
}

/// A sub-agent's context, used and left of its model's window, which is all a sub-agent reports.
private struct SubagentContext: View {
  let usage: SessionUsage

  var body: some View {
    let share = Double(usage.used) / Double(usage.size)
    let left = max(0, usage.size - usage.used)
    VStack(alignment: .leading, spacing: 10) {
      Text("Context").font(.headline).foregroundStyle(Palette.ink)
      ContextBar(rows: nil, buffer: 0, used: usage.used, size: usage.size)
      line(Text("Used"), tokens: usage.used, share: share, color: ContextPie.color(share))
      line(Text("Remaining"), tokens: left, share: 1 - min(1, share), color: Palette.selected)
    }
    .padding(16)
    .frame(width: 260)
  }

  private func line(_ name: Text, tokens: Int, share: Double, color: Color) -> some View {
    HStack(spacing: 8) {
      Circle().fill(color).frame(width: 8, height: 8)
      name.foregroundStyle(Palette.ink)
      Spacer(minLength: 8)
      Text(verbatim: UsageFormat.count(tokens)).foregroundStyle(.secondary).monospacedDigit()
      Text(verbatim: UsageFormat.wholePercent(share * 100)).foregroundStyle(Palette.ink).monospacedDigit()
        .frame(minWidth: 40, alignment: .trailing)
    }
    .font(.subheadline)
    .accessibilityElement(children: .combine)
  }
}
