import KettuKit
import SwiftUI

/// The routines a Bot runs: each with its switch, when it runs next and how its last runs went.
struct BotRoutinesPage: View {
  let host: HostModel
  let bot: BotView

  @State private var routines: [Routine]?
  @State private var runs: [String: [RoutineRun]] = [:]

  private var online: Bool { host.state.isConnected }

  var body: some View {
    Form {
      Section {
        if let routines {
          if routines.isEmpty {
            Text("No routines yet").foregroundStyle(Palette.ink3)
          } else {
            ForEach(routines) { routine in card(routine) }
          }
        } else if online {
          FormLoadingRow()
        } else {
          Text("Shown when \(host.displayName) is back").foregroundStyle(Palette.ink3)
        }
      } footer: {
        FormFootnoteMark {
          Text(
            "They are also in the Routines tab. A routine \(bot.name) runs stays inside what you granted it.")
        }
      }
      Section {
        NavigationLink(value: AppRoute.routines(hostId: host.id)) { Label("All routines", image: .routines) }
      }
    }
    .botPage(Text("Routines"), bot: bot, on: host)
    .task(id: online) { await read() }
    .refreshable { await read() }
  }

  private func card(_ routine: Routine) -> some View {
    NavigationLink(value: AppRoute.routine(hostId: host.id, routineId: routine.id)) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text(verbatim: routine.name).font(Typography.rowTitle).foregroundStyle(Palette.ink).lineLimit(1)
          Spacer(minLength: 8)
          SoftSwitch(on: Binding(get: { routine.enabled }, set: { turn(routine, $0) }))
            .disabled(!online)
            .accessibilityLabel(Text(verbatim: routine.name))
        }
        Text(verbatim: when(routine))
          .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).padding(.top, 2)
        if let runs = runs[routine.id], !runs.isEmpty { BotRunStrip(runs: runs).padding(.top, 10) }
      }
      .padding(.vertical, 3)
    }
  }

  /// "Weekdays at 9:00 · next in 23 h"
  private func when(_ routine: Routine) -> String {
    let words = RoutineFormat.words(routine.schedule, short: true)
    guard routine.enabled else { return "\(words) · \(String(localized: "off"))" }
    if case .owed(let wait, _) = routine.activity { return "\(words) · \(RoutineFormat.waitingTitle(wait))" }
    guard let next = routine.nextRunAt else { return words }
    return "\(words) · \(String(localized: "next \(RoutineFormat.away(next, now: host.clock.hostTime(.now)))"))"
  }

  private func turn(_ routine: Routine, _ on: Bool) {
    guard let index = routines?.firstIndex(where: { $0.id == routine.id }) else { return }
    routines?[index].enabled = on
    Task {
      do {
        let saved = try await host.client.updateRoutine(routine.id, [.enabled(on)])
        if let index = routines?.firstIndex(where: { $0.id == saved.id }) { routines?[index] = saved }
      } catch {
        if let index = routines?.firstIndex(where: { $0.id == routine.id }) { routines?[index].enabled = !on }
        host.actionError = host.words(for: error)
      }
    }
  }

  private func read() async {
    guard online, let list = try? await host.client.routines() else { return }
    let mine = list.routines.filter { $0.botId == bot.id }
    routines = mine
    for routine in mine {
      if let page = try? await host.client.runs(routine.id) { runs[routine.id] = Array(page.runs.prefix(20)) }
    }
  }
}

/// A routine's last twenty runs as bars, the newest at the end (`.strip`): green done, red not,
/// gray skipped or stopped.
struct BotRunStrip: View {
  let runs: [RoutineRun]

  private func color(_ run: RoutineRun) -> Color {
    switch run.status {
    case .succeeded: Palette.success.opacity(0.62)
    case .failed, .timedOut: Palette.limitBad
    case .waiting: Palette.attDot
    case .running, .starting, .queued: Palette.fox.opacity(0.55)
    default: Palette.ringTrack
    }
  }

  var body: some View {
    let done = runs.count { $0.status == .succeeded }
    let failed = runs.count { $0.status == .failed || $0.status == .timedOut }
    VStack(spacing: 6) {
      HStack(spacing: 3) {
        ForEach(runs.reversed()) { run in
          RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(color(run)).frame(maxWidth: 24)
        }
        if runs.count < 12 { Spacer(minLength: 0) }
      }
      .frame(height: 22)
      HStack {
        Text("Last ^[\(runs.count) run](inflect: true)")
        Spacer(minLength: 8)
        Text(
          failed > 0 ? String(localized: "\(done) done · \(failed) failed") : String(localized: "\(done) done"))
      }
      .font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.faint)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Last ^[\(runs.count) run](inflect: true): \(done) done, \(failed) failed"))
  }
}
