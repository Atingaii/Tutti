import KettuKit
import SwiftUI

extension SessionsSnapshot.Row {
  /// What a request is about: the agent's words, the question, else what it does.
  var heading: String {
    requestHeading(
      runCommand: String(localized: "Run a command"),
      waitingForYou: String(localized: "Waiting for you"))
  }

  /// The command or file under the heading; nil when the heading says it all.
  var command: String? { requestCommand(heading: heading) }

  /// Layout fit for a command or file path in a Home Screen widget slot.
  func commandFit(maxLines: Int, availableWidth: Double) -> AskedSubject.CardCommandFit {
    commandFit(heading: heading, maxLines: maxLines, availableWidth: availableWidth)
  }

  /// Readable scale floor used only when the whole command fits cleanly in its widget slot.
  func commandScale(fitsWhole: Bool) -> CGFloat {
    isCodeRequest && fitsWhole ? AskedSubject.CardCommandFit.widgetMinScaleFactor : 1
  }
}

/// Who a row is about: a Bot's face, a Workflow's ring or the agent's mark.
struct RowLead: View {
  let row: SessionsSnapshot.Row
  var size: CGFloat = 19

  var body: some View {
    if row.isBot == true, let key = row.faceKey {
      let face = size * 1.42
      FaceView(key: key, mood: row.waits ? .needs : row.endedAt != nil ? .done : .working, size: face)
        .padding((size - face) / 2)
    } else if row.isTask, let steps = row.steps {
      StepsRing(states: steps, size: size)
    } else {
      AgentIcon(agentId: row.agentId, size: size)
    }
  }
}

/// How a session goes: the waiting dot, its plan, its Workflow's steps, its pull request, or when
/// it ended.
struct RowEnd: View {
  let row: SessionsSnapshot.Row
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    HStack(spacing: 5) {
      if row.waits {
        WaitMark()
      } else if let ended = row.endedAt {
        if row.failed == true {
          Image(icon: .alert).font(.system(size: 15, weight: .medium)).foregroundStyle(inks.danger)
        } else if let number = row.pullRequest {
          PullRequestMark(number: number)
        } else if row.unread != true {
          Text(verbatim: CardTime.clock(ended, now: now))
        }
        if row.unread == true, row.failed != true { ReadMark() }
      } else if let steps = row.steps, !steps.isEmpty {
        Text(verbatim: "\(steps.count { $0 == .done } + 1)/\(steps.count)")
      } else if let done = row.planDone, let total = row.planTotal, total > 0 {
        PlanRing(done: done, total: total)
        Text(verbatim: "\(done)/\(total)")
      } else {
        StillDots()
      }
    }
    .font(.system(size: 13))
    .monospacedDigit()
    .foregroundStyle(inks.third)
  }
}

/// One session in a list.
struct CardSessionRow: View {
  let row: SessionsSnapshot.Row
  var height: CGFloat = 38
  @Environment(\.inks) private var inks

  var body: some View {
    Link(destination: row.url) {
      HStack(spacing: 8) {
        RowLead(row: row).frame(width: 20)
        Text(verbatim: row.title).font(.system(size: 15, weight: .medium)).tracking(-0.25).foregroundStyle(inks.ink)
          .lineLimit(1)
        Spacer(minLength: 0)
        RowEnd(row: row).layoutPriority(1)
      }
      .frame(height: height)
      .contentShape(Rectangle())
    }
    .accessibilityElement(children: .combine)
  }
}

/// A request in the list under the first: what it asks and where.
private struct WaitingRow: View {
  let row: SessionsSnapshot.Row
  @Environment(\.inks) private var inks

  var body: some View {
    Link(destination: row.url) {
      HStack(spacing: 9) {
        RowLead(row: row, size: 20).frame(width: 26)
        VStack(alignment: .leading, spacing: 0) {
          Text(verbatim: row.isTask ? row.title : row.heading)
            .font(.system(size: 15, weight: .medium)).tracking(-0.25).foregroundStyle(inks.ink).lineLimit(1)
          if let project = row.projectName {
            FolderName(name: project, repo: row.projectIsRepo == true, mark: 13, font: 12)
          } else if let computer = row.hostName {
            ComputerName(name: computer, platform: row.platform, font: 12)
          }
        }
        Spacer(minLength: 0)
        WaitMark()
      }
      .frame(height: 38)
      .contentShape(Rectangle())
    }
  }
}

/// The first request in full: whose it is, what it asks, what comes of it, and the answer.
struct RequestHead: View {
  let row: SessionsSnapshot.Row
  /// How many wait in all, shown when more than this one; else how long it waits.
  var count = 0
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    HStack(spacing: 8) {
      RowLead(row: row)
      Text(verbatim: row.title).font(.system(size: 14, weight: .medium)).tracking(-0.15).foregroundStyle(inks.second)
        .lineLimit(1)
      Spacer(minLength: 0)
      if count > 1 {
        NeedCount(count: count)
      } else {
        Text(verbatim: CardTime.ago(row.since, now: now)).cardText(.faint)
      }
    }
    .frame(height: 20)
  }
}

struct RequestBox: View {
  let row: SessionsSnapshot.Row
  var count = 0
  var caution = true
  @Environment(\.inks) private var inks

  var body: some View {
    let fit = row.commandFit(maxLines: 1, availableWidth: AskedSubject.CardCommandFit.widgetRequestBoxWidth)
    VStack(alignment: .leading, spacing: 0) {
      RequestHead(row: row, count: count)
      Text(verbatim: row.heading).cardText(.title).lineLimit(row.command == nil ? 2 : 1).padding(.top, 7)
      if let command = row.command {
        Text(verbatim: command).cardText(row.isCodeRequest ? .code : .small).lineLimit(1)
          .minimumScaleFactor(row.commandScale(fitsWhole: fit.fitsWhole)).padding(.top, 1)
      }
      if caution, let words = row.caution {
        Text(verbatim: words).cardText(.caution).lineLimit(1).padding(.top, 2)
      }
      InlineAnswers(row: row, allowsInline: fit.fitsWhole).padding(.top, 9)
    }
    .padding(EdgeInsets(top: 11, leading: 12, bottom: 12, trailing: 12))
    .background(inks.request, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
  }
}

/// Several at once: the marks of who waits or works, overlapping.
struct MarkStack: View {
  let rows: [SessionsSnapshot.Row]
  /// How many there are in all.
  let count: Int
  var size: CGFloat = 36
  @Environment(\.inks) private var inks

  /// Each agent and each Bot once.
  private var leads: [SessionsSnapshot.Row] {
    var seen: Set<String> = []
    return rows.filter { row in
      seen.insert(row.isBot == true ? row.faceKey ?? "bot" : row.isTask ? "task/\(row.id)" : row.agentId ?? "").inserted
    }
  }

  var body: some View {
    let shown = Array(leads.prefix(count > 3 && leads.count > 3 ? 2 : 3))
    let left = count - shown.count
    HStack(spacing: -size * 0.14) {
      ForEach(shown) { row in
        disc {
          if row.isBot == true, let key = row.faceKey {
            FaceView(key: key, mood: row.waits ? .needs : .working, size: size * 1.05, badge: false).offset(
              y: size * 0.08)
          } else {
            RowLead(row: row, size: (size * 0.58).rounded())
          }
        }
      }
      if left > 0 {
        disc {
          Text(verbatim: "+\(left)").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(inks.second)
        }
      }
    }
    .accessibilityHidden(true)
  }

  private func disc(@ViewBuilder _ content: () -> some View) -> some View {
    content()
      .frame(width: size, height: size)
      .background(
        inks.isWhite ? AnyShapeStyle(.white.opacity(0.2)) : AnyShapeStyle(Color(light: 0xFFFFFF, dark: 0x2A2A2D))
      )
      .clipShape(Circle())
      .overlay {
        Circle().strokeBorder(inks.isWhite ? .clear : Color.primary.opacity(0.13), lineWidth: 0.5)
      }
  }
}

/// "5 need you" in the size a glance needs.
struct NeedNumber: View {
  let snapshot: SessionsSnapshot
  @Environment(\.inks) private var inks

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      if snapshot.needs > 0 {
        HStack(alignment: .bottom, spacing: 7) {
          Text(snapshot.needs, format: .number).cardText(.huge, ink: inks.hot).frame(height: 42)
          Text(snapshot.needs == 1 ? "needs\nyou" : "need\nyou").cardText(.title).lineSpacing(-2)
            .multilineTextAlignment(.leading).fixedSize().padding(.bottom, 2)
        }
        HStack(spacing: 5) {
          if snapshot.running > 0 {
            StillDots(size: 12)
            Text("\(snapshot.running) working")
          } else {
            Text("Nothing running")
          }
        }
        .cardText(.small, size: 13.5)
      } else {
        HStack(alignment: .bottom, spacing: 8) {
          Text(snapshot.running, format: .number).cardText(.huge).frame(height: 42)
          Text("working").cardText(.title).padding(.bottom, 4)
        }
        Text("Nothing needs you").cardText(.small, size: 13.5)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

struct SessionsSmallCard: View {
  let snapshot: SessionsSnapshot
  @Environment(\.inks) private var inks

  var body: some View {
    CardCanvas(size: .small) {
      VStack(alignment: .leading, spacing: 0) {
        if snapshot.needs + snapshot.running == 0 {
          Image(icon: .checkCircle).font(.system(size: 36, weight: .medium)).foregroundStyle(inks.done)
          Spacer(minLength: 0)
          Text("All clear").cardText(.name)
          finished.cardText(.small).padding(.top, 1)
        } else {
          let rows = snapshot.rows.filter { $0.waits == (snapshot.needs > 0) }
          MarkStack(rows: rows, count: snapshot.needs > 0 ? snapshot.needs : snapshot.running)
          Spacer(minLength: 0)
          NeedNumber(snapshot: snapshot)
        }
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private var finished: Text {
    snapshot.finishedToday.map { Text("\($0) finished today") } ?? Text("Nothing is running")
  }
}

struct SessionsMediumCard: View {
  let snapshot: SessionsSnapshot
  /// What was just answered on this card, shown above the next request.
  var answered: Bool?
  @Environment(\.inks) private var inks

  var body: some View {
    CardCanvas(size: .medium) {
      VStack(alignment: .leading, spacing: 0) {
        if let request = snapshot.rows.first(where: \.waits) {
          asking(request)
        } else {
          HStack(spacing: 8) {
            (snapshot.running > 0 ? Text("\(snapshot.running) working") : Text("All clear")).cardText(.title)
            Spacer(minLength: 0)
            PlusLink(url: CardLink.newSession)
          }
          .frame(height: 20)
          let rows = Array((snapshot.rows + (snapshot.recent ?? [])).prefix(3))
          VStack(spacing: 0) {
            ForEach(rows) { CardSessionRow(row: $0) }
          }
          .padding(.top, 5)
          if rows.isEmpty {
            Text("Sessions you start show here.").cardText(.small).padding(.top, 8)
          }
        }
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  @ViewBuilder private func asking(_ request: SessionsSnapshot.Row) -> some View {
    let fit = request.commandFit(maxLines: 1, availableWidth: AskedSubject.CardCommandFit.widgetMediumWidth)
    if request.isBot == true {
      HStack(spacing: 3) {
        FaceView(key: request.faceKey, mood: .needs, size: 54)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: request.heading).cardText(.title, size: 17).lineLimit(1)
          if let name = request.botName {
            Text(verbatim: name).cardText(.small).lineLimit(1)
          }
        }
        Spacer(minLength: 0)
        if snapshot.needs > 1 { NeedCount(count: snapshot.needs).padding(.trailing, 0) }
      }
      .padding(.top, -7)
      .padding(.leading, -7)
      if let command = request.command {
        Text(verbatim: command).cardText(request.isCodeRequest ? .code : .small).lineLimit(1)
          .minimumScaleFactor(request.commandScale(fitsWhole: fit.fitsWhole))
      }
      HStack(spacing: 8) {
        if let project = request.projectName { FolderName(name: project, repo: request.projectIsRepo == true) }
        if let computer = request.hostName { ComputerName(name: computer, platform: request.platform) }
      }
      .padding(.top, 5)
    } else {
      RequestHead(row: request, count: snapshot.needs)
      Text(verbatim: request.heading).cardText(.title, size: 17).lineLimit(request.command == nil ? 2 : 1).padding(
        .top, 8)
      if let command = request.command {
        Text(verbatim: command).cardText(request.isCodeRequest ? .code : .small).lineLimit(1)
          .minimumScaleFactor(request.commandScale(fitsWhole: fit.fitsWhole)).padding(.top, 2)
      }
      HStack(spacing: 8) {
        if let project = request.projectName { FolderName(name: project, repo: request.projectIsRepo == true) }
        if let caution = request.caution { Text(verbatim: caution).cardText(.caution).lineLimit(1) }
      }
      .padding(.top, 4)
    }
    Spacer(minLength: 4)
    if request.options != nil, (request.optionsCount ?? 0) > 2 {
      Link(destination: request.url) { CardButtonLabel("Answer", role: .open) }
    } else {
      InlineAnswers(row: request, allowsInline: fit.fitsWhole)
    }
  }
}

struct SessionsLargeCard: View {
  let snapshot: SessionsSnapshot
  @Environment(\.inks) private var inks

  var body: some View {
    CardCanvas(size: .large) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          title
          Spacer(minLength: 0)
          PlusLink(url: CardLink.newSession)
        }
        .frame(height: 22)
        if let request = snapshot.rows.first(where: \.waits) {
          RequestBox(row: request, caution: false).padding(.top, 11)
          let others = Array(snapshot.rows.filter { $0.waits && $0.id != request.id }.prefix(4))
          VStack(spacing: 0) {
            ForEach(others) { WaitingRow(row: $0) }
            ForEach(rest(after: others.count)) { CardSessionRow(row: $0) }
          }
          .padding(.top, 4)
        } else {
          let rows = Array((snapshot.rows + (snapshot.recent ?? [])).prefix(8))
          VStack(spacing: 0) {
            ForEach(rows) { CardSessionRow(row: $0) }
          }
          .padding(.top, 8)
          if rows.isEmpty {
            Text("Sessions you start show here.").cardText(.small).padding(.top, 8)
          }
        }
        Spacer(minLength: 0)
        footer
      }
      .padding(16)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  @ViewBuilder private var title: some View {
    if snapshot.needs > 0 {
      Text("\(snapshot.needs) need you").cardText(.name, size: 19, ink: inks.hot)
    } else if snapshot.running > 0 {
      Text("\(snapshot.running) working").cardText(.name, size: 19)
    } else {
      Text("All clear").cardText(.name, size: 19)
    }
  }

  /// Running and ended sessions fill the lines the requests leave.
  private func rest(after count: Int) -> [SessionsSnapshot.Row] {
    Array((snapshot.rows.filter { !$0.waits } + (snapshot.recent ?? [])).prefix(max(0, 4 - count)))
  }

  @ViewBuilder private var footer: some View {
    if snapshot.needs > 0, snapshot.running > 0 {
      Hairline().padding(.bottom, 7)
      HStack(spacing: 6) {
        StillDots(size: 12)
        Text("\(snapshot.running) working").cardText(.small)
        Spacer(minLength: 0)
        ForEach(snapshot.rows.filter { !$0.waits && ($0.planTotal ?? $0.steps?.count ?? 0) > 0 }.prefix(2)) { row in
          HStack(spacing: 5) {
            if row.isTask, let steps = row.steps { StepsRing(states: steps, size: 16) }
            RowEnd(row: row)
          }
          .padding(.leading, 6)
        }
      }
    }
  }
}

/// A computer the card is about that cannot be reached: what it was doing, faded.
struct OfflineCard: View {
  let name: String
  let since: Double?
  let rows: [SessionsSnapshot.Row]
  @Environment(\.cardDate) private var now

  var body: some View {
    CardCanvas(size: .medium) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          Text("\(name) is offline").cardText(.title).lineLimit(1)
          Spacer(minLength: 0)
          if let since, since > 0 { Text("since \(CardTime.since(since, now: now))").cardText(.faint) }
        }
        .frame(height: 20)
        VStack(spacing: 0) {
          ForEach(rows.prefix(3)) { CardSessionRow(row: $0) }
        }
        .padding(.top, 5)
        .opacity(0.5)
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// What a locked phone shows of a card with requests on it.
struct HiddenCard: View {
  let needs: Int
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 14) {
      Text(needs, format: .number).cardText(.huge)
      VStack(alignment: .leading, spacing: 1) {
        Text(needs == 1 ? "needs you" : "need you").cardText(.title, size: 17)
        Text("Unlock to see them").cardText(.small)
      }
      Spacer(minLength: 0)
      Image(icon: .lock).font(.system(size: 22)).foregroundStyle(inks.third)
    }
    .padding(16)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityElement(children: .combine)
  }
}

/// A card with nothing to show yet, and what to do about it.
struct EmptyCard: View {
  let title: LocalizedStringKey
  let line: LocalizedStringKey

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      FoxMark(size: 40)
      Spacer(minLength: 0)
      Text(title).cardText(.name)
      Text(line).cardText(.small).lineLimit(2).padding(.top, 1)
    }
    .padding(.horizontal, 15)
    .padding(.vertical, 14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}
