import KettuKit
import SwiftUI

// The Lock Screen's own widgets, which the system draws in one color: a round one shows one thing,
// a wide one says it in up to three lines, and the one above the clock is a line of text.

/// A plan window as an open ring with the agent's mark and the number under it.
struct LimitDial: View {
  let figure: LimitFigure
  var left = false

  var body: some View {
    let used = figure.tightest.map { $0.reached ? 100 : $0.percent } ?? 0
    let shown = left ? 100 - used : used
    GeometryReader { room in
      let side = min(room.size.width, room.size.height)
      let line = side * 0.09
      ZStack {
        arc(1, line).opacity(0.3)
        if shown > 0 { arc(Double(shown) / 100, line) }
        AgentMark(figure.account.markAgentId, size: side / 3, mono: true).offset(y: -side * 0.035)
        Text(verbatim: "\(shown)").font(.system(size: side * 0.19, weight: .semibold)).monospacedDigit()
          .frame(maxHeight: .infinity, alignment: .bottom)
          .padding(.bottom, side * 0.045)
      }
      .frame(width: side, height: side)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .foregroundStyle(.white)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(figure.account.agentName), \(used)% used"))
  }

  private func arc(_ share: Double, _ line: CGFloat) -> some View {
    Circle()
      .trim(from: 0, to: 0.75 * share)
      .stroke(.white, style: StrokeStyle(lineWidth: line, lineCap: .round))
      .rotationEffect(.degrees(135))
      .padding(line / 2)
  }
}

/// A Bot's face alone, its shape cut out of white.
struct BotRound: View {
  let bot: BotCard

  var body: some View {
    GeometryReader { room in
      let side = min(room.size.width, room.size.height)
      FaceView(key: bot.id, mood: bot.mood, size: side * 0.86)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
          let asks = bot.jobs.count(where: \.waits)
          if asks > 0 {
            Text(asks, format: .number)
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(.black)
              .blendMode(.destinationOut)
              .frame(width: 17, height: 17)
              .background(.white, in: Circle())
              .compositingGroup()
              // Inside the circle the system cuts the widget to.
              .padding(side * 0.1)
          }
        }
    }
    .environment(\.inks, CardInks(kind: .white))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: bot.name) + Text(verbatim: ", ") + bot.stateText)
  }
}

struct ProjectRound: View {
  let project: ProjectCard

  var body: some View {
    VStack(spacing: 3) {
      CardFolder(size: 28)
      HStack(spacing: 4) {
        if project.needs > 0 {
          WaitMark(size: 7).padding(-3)
          Text(project.needs, format: .number)
        } else if project.working > 0 {
          StillDots(size: 11)
          Text(project.working, format: .number)
        } else {
          Image(icon: .check)
        }
      }
      .font(.system(size: 14, weight: .semibold))
      .monospacedDigit()
    }
    .foregroundStyle(.white)
    .environment(\.inks, CardInks(kind: .white))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(project.name), \(project.needs) need you, \(project.working) working"))
  }
}

struct NeedRound: View {
  let snapshot: SessionsSnapshot

  var body: some View {
    let waits = snapshot.needs > 0
    VStack(spacing: 0) {
      if waits || snapshot.running > 0 {
        Text(waits ? snapshot.needs : snapshot.running, format: .number).font(.system(size: 25, weight: .semibold))
          .tracking(-0.6)
        (waits ? (snapshot.needs == 1 ? Text("needs you") : Text("need you")) : Text("working"))
          .font(.system(size: 11, weight: .semibold)).minimumScaleFactor(0.7).lineLimit(1)
      } else {
        Image(icon: .check).font(.system(size: 26, weight: .semibold))
        Text("All clear").font(.system(size: 11, weight: .semibold)).minimumScaleFactor(0.7).lineLimit(1)
      }
    }
    .foregroundStyle(.white)
    .padding(6)
    .accessibilityElement(children: .combine)
  }
}

struct NewRound: View {
  var body: some View {
    Image(icon: .newSession).font(.system(size: 28, weight: .medium)).foregroundStyle(.white)
      .accessibilityLabel(Text("New session"))
  }
}

/// Up to three lines: who, what, and where.
struct LockLines<Lead: View>: View {
  let title: Text
  let first: Text
  var second: Text?
  @ViewBuilder var lead: Lead

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 6) {
        lead
        title.font(.system(size: 15, weight: .semibold)).tracking(-0.2)
      }
      .frame(height: 19)
      first.font(.system(size: 14, weight: .medium)).tracking(-0.15)
      second?.font(.system(size: 14)).tracking(-0.15).opacity(0.72)
    }
    .lineLimit(1)
    .foregroundStyle(.white)
    .environment(\.inks, CardInks(kind: .white))
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

struct BotLines: View {
  let bot: BotCard
  @Environment(\.cardDate) private var now

  var body: some View {
    LockLines(
      title: title, first: bot.detail(now: now) ?? bot.stateText,
      second: [bot.hostName, bot.since.map { CardTime.ago($0, now: now) }].compactMap(\.self).nonEmpty.map {
        Text(verbatim: $0.joined(separator: " · "))
      }
    ) {
      FaceView(key: bot.id, mood: bot.mood, size: 24, badge: false).padding(.leading, -3)
    }
  }

  private var title: Text {
    switch bot.state {
    case .needsYou: Text("\(bot.name) needs you")
    case .done: Text("\(bot.name) is done")
    case .stopped: Text("\(bot.name) stopped")
    default: Text(verbatim: bot.name)
    }
  }
}

extension Array {
  fileprivate var nonEmpty: Self? { isEmpty ? nil : self }
}

struct ProjectLines: View {
  let project: ProjectCard
  @Environment(\.cardDate) private var now

  var body: some View {
    let rest = [
      project.working > 0 ? String(localized: "\(project.working) working") : nil,
      project.unread > 0 ? String(localized: "\(project.unread) to read") : nil,
    ].compactMap(\.self)
    let lines = (project.needs > 0 ? [String(localized: "\(project.needs) need you")] : rest)
    LockLines(
      title: Text(verbatim: project.name),
      first: lines.first.map { Text(verbatim: $0) }
        ?? project.updatedAt.map { Text("Quiet since \(CardTime.since($0, now: now))") } ?? Text("Quiet"),
      second: project.needs > 0 && !rest.isEmpty
        ? Text(verbatim: rest.joined(separator: ", ")) : lines.count > 1 ? Text(verbatim: lines[1]) : nil
    ) {
      CardFolder(size: 17)
    }
  }
}

struct SessionLines: View {
  let snapshot: SessionsSnapshot
  @Environment(\.cardDate) private var now

  var body: some View {
    if let row = snapshot.rows.first(where: \.waits) ?? snapshot.rows.first {
      let place = [
        row.projectName ?? row.hostName,
        row.waits && snapshot.needs > 1
          ? String(localized: "\(snapshot.needs) in all") : CardTime.ago(row.since, now: now),
      ].compactMap(\.self).joined(separator: " · ")
      LockLines(
        title: row.waits ? Text("Needs you") : Text(verbatim: row.title),
        first: row.waits ? Text(verbatim: row.heading) : (row.line.map { Text(verbatim: $0) } ?? Text("Working")),
        second: Text(verbatim: place)
      ) {
        RowLead(row: row, size: 16)
      }
    } else {
      LockLines(
        title: Text("All clear"),
        first: snapshot.finishedToday.map { Text("\($0) finished today") } ?? Text("Nothing is running"),
        second: (snapshot.recent?.count { $0.unread == true }).flatMap { $0 > 0 ? Text("\($0) to read") : nil }
      ) {
        Image(icon: .checkCircle).font(.system(size: 16, weight: .semibold))
      }
    }
  }
}

struct LimitLines: View {
  let figure: LimitFigure
  var left = false
  @Environment(\.cardDate) private var now

  var body: some View {
    let window = figure.tightest
    let used = window.map { $0.reached ? 100 : $0.percent } ?? 0
    let shown = left ? 100 - used : used
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        AgentMark(figure.account.markAgentId, size: 15, mono: true)
        Text(verbatim: figure.account.agentName).lineLimit(1)
        Spacer(minLength: 0)
        Text(verbatim: "\(shown)%").monospacedDigit()
      }
      .font(.system(size: 15, weight: .semibold))
      .frame(height: 19)
      Capsule().fill(.white.opacity(0.28))
        .overlay(alignment: .leading) {
          GeometryReader { room in
            Capsule().fill(.white).frame(width: max(shown > 0 ? 6 : 0, room.size.width * Double(shown) / 100))
          }
        }
        .frame(height: 6)
        .padding(.top, 5)
        .padding(.bottom, 4)
      if let limit = window?.limit {
        Text(verbatim: [limit.spanName, limit.resetText(now: now)].compactMap(\.self).joined(separator: " · "))
          .font(.system(size: 14)).opacity(0.72).lineLimit(1)
      }
    }
    .foregroundStyle(.white)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

/// What needs the user, without saying what it is.
struct HiddenLines: View {
  let needs: Int

  var body: some View {
    LockLines(title: Text("\(needs) need you"), first: Text("Unlock to see them")) {
      Image(icon: .lock).font(.system(size: 15, weight: .semibold))
    }
  }
}
