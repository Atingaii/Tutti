import KettuKit
import SwiftUI

/// A routine's row (`.row` with `.rtop`, `.rprompt` and `.facts`): the agent's mark, the name and
/// its switch, the prompt's first line, then the schedule in words with the most pressing state
/// always at the row's end. Off, all but the switch fades.
struct RoutineRow: View {
  let routine: Routine
  let readOnly: Bool
  let toggle: (Bool) -> Void
  /// Opens a waiting run's session, from the row's Open run.
  var openRun: (() -> Void)?

  private var off: Bool { !routine.enabled || routine.state == .off || routine.state == .done }

  private var running: Bool {
    switch routine.rowStatus {
    case .running, .starting, .queued: true
    default: false
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Bubble { AgentMark(routine.agentId, size: 17) }
        .overlay(alignment: .bottomTrailing) {
          if running { TypingBadge(live: !readOnly).offset(x: 5, y: 4) }
        }
        .padding(.top, 2)
        .opacity(off ? 0.5 : 1)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 10) {
          Text(verbatim: routine.name)
            .font(Typography.rowTitle)
            .tracking(-0.24)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(off ? 0.5 : 1)
          Toggle(isOn: Binding(get: { routine.enabled }, set: { toggle($0) })) {
            Text(routine.enabled ? "Turn off \(routine.name)" : "Turn on \(routine.name)")
          }
          .labelsHidden()
          .disabled(
            readOnly
              || routine.state == .done
                && routine.schedule.nextRuns(after: Date.now.timeIntervalSince1970 * 1000).isEmpty
          )
        }
        .frame(minHeight: 26)
        Text(verbatim: firstLine)
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
          .padding(.top, 1)
          .padding(.vertical, 1.35)
          .opacity(off ? 0.5 : 1)
        HStack(spacing: 10) {
          Text(RoutineFormat.words(routine.schedule, short: true)).lineLimit(1)
          Spacer(minLength: 0)
          TimelineView(.periodic(from: .now, by: 30)) { context in
            RoutineStatusLine(routine: routine, now: context.date, openRun: openRun)
          }
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .padding(.top, 3)
        .padding(.vertical, 1.2)
        .opacity(off ? 0.5 : 1)
      }
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 9)
    .contentShape(Rectangle())
  }

  private var firstLine: String {
    routine.prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? routine.prompt
  }
}

/// The one thing a routine's row says about it (`.rstat`): a run waiting for the user with Open run,
/// one at work, a failure nobody saw, a pause near a plan limit, else the next or the last run.
struct RoutineStatusLine: View {
  let routine: Routine
  let now: Date
  var openRun: (() -> Void)?

  var body: some View {
    HStack(spacing: 6) {
      switch routine.rowStatus {
      case .waiting(let since):
        WaitDot(size: 8, still: true).frame(width: 8, height: 8)
        Group {
          if let since {
            Text("Waiting since \(RoutineFormat.clock(since))")
          } else {
            Text("Waiting for you")
          }
        }
        .foregroundStyle(Palette.att)
        if let openRun {
          Button(action: openRun) {
            Text("Open run").fontWeight(.medium).foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
          .padding(.leading, 2)
        }
      case .starting:
        DotMatrix(phase: .think, size: 12).foregroundStyle(Palette.fox)
        Text("Starting").foregroundStyle(Palette.ink2)
      case .queued:
        DotMatrix(phase: .think, size: 12).foregroundStyle(Palette.fox)
        Text("Queued").foregroundStyle(Palette.ink2)
      case .running(let since):
        DotMatrix(phase: .chase, size: 12).foregroundStyle(Palette.fox)
        Group {
          if let since { Text("Running · \(RoutineFormat.waited(since, now: now))") } else { Text("Running") }
        }
        .foregroundStyle(Palette.ink2)
      case .failed(let at):
        Image(icon: .alertCircle).font(Typography.icon(13))
        Group {
          if let at { Text("Failed · \(RoutineFormat.weekday(at, now: now))") } else { Text("Failed") }
        }
      case .paused(let reached):
        Image(icon: .pause).font(Typography.icon(13))
        reached ? Text("Paused · plan limit reached") : Text("Paused · near plan limit")
      case .next(let at):
        Text(verbatim: RoutineFormat.rowWhen(at, now: now))
        Text(verbatim: "· \(RoutineFormat.away(at, now: now))").foregroundStyle(Palette.faint)
      case .last(let at):
        if routine.state == .done {
          Text("Done")
        } else if let at {
          Text("Last ran \(RoutineFormat.rowWhen(at, now: now))")
        } else {
          Text("Never run")
        }
      }
    }
    .foregroundStyle(tint)
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
  }

  private var tint: Color {
    switch routine.rowStatus {
    case .failed: Palette.danger
    case .paused: Palette.warning
    default: Palette.ink3
    }
  }
}
