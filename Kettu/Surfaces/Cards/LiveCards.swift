import ActivityKit
import AppIntents
import KettuKit
import SwiftUI
import WidgetKit
import os

/// A Live Activity's state, opened, with where a tap on it goes.
struct LiveShown {
  private static let logger = Logger(subsystem: "cn.sparkon.tutti.ios.widgets", category: "live-activity")

  var shown: LiveActivityShown
  var url: URL?
  var host: PushHosts.Host?
  var localPlatform: String?
  var isStale: Bool

  init(_ state: WaitingRequestsAttributes.ContentState, isStale: Bool = false) {
    self.isStale = isStale
    if let marker = LocalActivitySnapshot.parseStateMarker(state.sealed) {
      let matched = AppGroup.container.flatMap {
        AppGroupFile.liveActivity(in: $0).read()?.entry(hostId: marker.hostId, token: marker.token)
      }
      let content = matched.flatMap { PushContent(localJSON: $0.payload) }
      if content == nil {
        Self.logger.info("Local Live Activity token missing from snapshot; rendering sync-paused state")
      }
      shown = LiveActivityShown(content)
      host = nil
      localPlatform = matched?.platform
      url = Self.link(shown, appId: matched?.appHostId, isStale: isStale)
      return
    }
    let content = Self.open(state.sealed)
    shown = LiveActivityShown(content)
    host = content.flatMap { content in
      AppGroup.container.flatMap { AppGroupFile.pushHosts(in: $0).read()?.host(content.host) }
    }
    // The host sealed its own time; the app's own cards, above, have this device's already.
    shown.facts.turnStartedAt = shown.facts.turnStartedAt.map { host?.local($0) ?? $0 }
    localPlatform = nil
    url = Self.link(shown, appId: host?.appId, isStale: isStale)
  }

  init(shown: LiveActivityShown, host: PushHosts.Host? = nil, isStale: Bool = false) {
    self.shown = shown
    self.host = host
    self.localPlatform = nil
    self.isStale = isStale
    url = Self.link(shown, appId: host?.appId, isStale: isStale)
  }

  private static func open(_ sealed: String) -> PushContent? {
    #if DEBUG
      if sealed.hasPrefix("gallery:"), let data = Data(base64Encoded: String(sealed.dropFirst(8))),
        let json = try? JSONDecoder().decode(JSONValue.self, from: data)
      {
        return PushContent.unsealed(json)
      }
    #endif
    return PushOpener.sharedForLiveActivity()?.open(sealed)
  }

  /// Where a tap goes: the usage page for a limit, the session for what is about one, else Home.
  private static func link(_ shown: LiveActivityShown, appId: String?, isStale: Bool) -> URL? {
    if isStale || shown.kind == .unavailable || shown.kind == .paused {
      return URL(string: "kettu://home")
    }
    guard let appId else { return URL(string: "kettu://home") }
    var link = URLComponents()
    link.scheme = "kettu"
    if shown.kind == .limit {
      link.host = "usage"
      link.queryItems = [URLQueryItem(name: "host", value: appId)]
    } else if let sessionId = shown.sessionId {
      link.host = "session"
      link.queryItems = [URLQueryItem(name: "host", value: appId), URLQueryItem(name: "id", value: sessionId)]
    } else {
      link.host = "home"
    }
    return link.url
  }

  /// What to draw: a state that is out of date, empty or cannot be opened says that the computer
  /// went quiet, except an expired confirmation which stays `.feedback` instead of claiming half an
  /// hour without news.
  var effectiveKind: LiveActivityShown.Kind {
    shown.resolvedKind(isStale: isStale)
  }

  /// How many requests still wait once a confirmation expires without a follow-up push.
  var staleWaitingCount: Int? {
    shown.staleWaitingCount(isStale: isStale)
  }

  /// Whether the state says only that something waits: the user keeps details off the Lock Screen.
  var isHidden: Bool {
    if shown.facts.redacted { return true }
    switch effectiveKind {
    case .requests: return shown.text == nil && shown.title == nil
    case .running, .error, .ended: return shown.title == nil && shown.text == nil && shown.facts.agentId == nil
    case .background, .limit, .feedback, .paused, .unavailable: return false
    }
  }

  var platform: String? { localPlatform ?? host?.platform }

  /// How many sessions run, when it is more than the one it names.
  var manyRunning: Int? {
    guard effectiveKind == .running, let count = shown.facts.runningCount, count > 1 else { return nil }
    return count
  }

  /// How a Bot looks whose session it is.
  var mood: BotMood {
    switch effectiveKind {
    case .requests, .error: .needs
    case .running: .working
    case .ended: .done
    default: .idle
    }
  }

  /// What it asks, in words: the agent's, the question, or what kind of thing it wants to do.
  var heading: String {
    shown.requestHeading(
      runCommand: String(localized: "Run a command"),
      changeFile: String(localized: "Change a file"),
      waitingForYou: String(localized: "Waiting for you"))
  }

  /// The line under the heading is a command or a file, not the agent's words.
  var isCode: Bool { shown.isCodeRequest }

  /// A question whose answers take the room the folder and the computer have elsewhere.
  var hasOptions: Bool { shown.hasQuestionOptions }

  /// The command or the file under the heading.
  var command: String? { shown.requestCommand(heading: heading) }

  /// Layout fit for a command or file path in either the expanded Dynamic Island or the Lock Screen card.
  func commandFit(inIsland: Bool) -> AskedSubject.CardCommandFit {
    shown.commandFit(heading: heading, inIsland: inIsland)
  }

  /// Whether all of a command or file path is drawn at a readable size, so Allow may be offered.
  func isShownWhole(inIsland: Bool) -> Bool {
    shown.isShownWhole(heading: heading, inIsland: inIsland)
  }

  /// Primary action offered beside Deny on the Lock Screen card or expanded Dynamic Island.
  func primaryAction(inIsland: Bool) -> LiveActivityPrimaryAction {
    shown.primaryAction(heading: heading, inIsland: inIsland)
  }

  var isDestructive: Bool { shown.isDestructiveRequest }

  /// What to know before allowing.
  var caution: String? {
    isDestructive ? String(localized: "This can't be undone") : shown.facts.caution
  }
}

// MARK: Lock Screen

/// A card on the Lock Screen: who it is about, what it asks or says, and at most two buttons. The
/// system cuts it at 160 points.
struct LiveCard: View {
  let shown: LiveShown
  @Environment(\.inks) private var inks
  @Environment(\.faces) private var faces

  /// The Bot whose session it is.
  private var bot: (key: String, face: BotFace)? { shown.shown.sessionId.flatMap { faces.index.face(forSession: $0) } }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch shown.effectiveKind {
      case .requests: request
      case .error: failed
      case .running: running
      case .background: background
      case .ended: ended
      case .limit: limit
      case .feedback: answered
      case .paused, .unavailable: quiet
      }
    }
    .foregroundStyle(inks.ink)
    .frame(maxWidth: .infinity, alignment: .leading)
    .dynamicTypeSize(.large)
  }

  @ViewBuilder private var request: some View {
    let facts = shown.shown.facts
    let count = shown.shown.count ?? 1
    if shown.isHidden {
      LiveWho(title: Text("\(count) need you"), line: Text("Unlock to see them")) {
        FoxMark(size: 38)
      } end: {
        WaitMark()
      }
    } else if let bot {
      // A command takes a line of its own under a smaller face, within the system's 160 points.
      LiveWho(title: Text(verbatim: shown.heading), line: Text(verbatim: bot.face.name)) {
        FaceView(key: bot.key, mood: .needs, size: shown.command == nil ? 58 : 42)
      } end: {
        NeedCount(count: count)
      }
      asked
    } else {
      // With nothing said about the request the title stands below, so the agent's name stands here.
      LiveHead(
        agentId: facts.agentId,
        title: shown.heading == shown.shown.title ? facts.agentId.map(LiveNames.agent) : shown.shown.title
      ) {
        NeedCount(count: count)
      }
      Text(verbatim: shown.heading).liveTitle().lineLimit(
        facts.actionKind == "question" && facts.quickOptions == nil ? 2 : 1
      )
      .padding(.top, 7)
      asked
    }
  }

  /// What a request would do, what to know before allowing it, and its answers.
  @ViewBuilder private var asked: some View {
    if let command = shown.command {
      let fit = shown.commandFit(inIsland: false)
      HStack(spacing: 8) {
        CodeLine(text: command, isCode: shown.isCode, maxLines: 1, fitsWhole: fit.fitsWhole)
        CardLineCounts(added: shown.shown.facts.diffAdded, removed: shown.shown.facts.diffRemoved)
      }
      .padding(.top, 1)
    }
    if let caution = shown.caution {
      Text(verbatim: caution).font(.system(size: 13, weight: .medium)).lineLimit(1)
        .foregroundStyle(shown.isDestructive ? inks.danger : inks.caution)
        .padding(.top, 1)
    } else if !shown.hasOptions {
      place.padding(.top, 3)
    }
    LiveAnswers.Buttons(shown: shown).padding(.top, 10)
  }

  private var place: some View {
    HStack(spacing: 10) {
      if let project = shown.shown.facts.projectName {
        FolderName(name: project, repo: shown.shown.facts.projectIsRepo)
      }
      if let computer = shown.shown.hostName { ComputerName(name: computer, platform: shown.platform) }
    }
  }

  @ViewBuilder private var answered: some View {
    if let waiting = shown.staleWaitingCount {
      VStack(alignment: .leading, spacing: 10) {
        LiveWho(
          title: Text("\(waiting) need you"),
          line: shown.shown.hostName.flatMap { $0.isEmpty ? nil : Text(verbatim: $0) }
        ) {
          FoxMark(size: 38)
        } end: {
          WaitMark()
        }
        HStack(spacing: 8) {
          Button(intent: DismissActivityIntent()) { CardButtonLabel("Close", role: .plain) }.buttonStyle(.plain)
          Link(destination: CardLink.home) { CardButtonLabel("Open Tutti", role: .open) }
        }
      }
    } else {
      let tone = shown.shown.resolvedFeedbackTone
      let headingColor: Color =
        switch tone {
        case .deny: inks.danger
        case .allow, .option: inks.allowInk
        case .sending, .gone: inks.second
        }
      HStack(spacing: 8) {
        switch tone {
        case .sending:
          StillDots(size: 14)
        case .gone:
          Image(icon: .info).font(.system(size: 17, weight: .semibold))
        case .deny:
          Image(icon: .close).font(.system(size: 17, weight: .semibold))
        case .allow, .option:
          Image(icon: .checkCircle).font(.system(size: 17, weight: .semibold))
        }
        Text(verbatim: shown.shown.title ?? "").font(.system(size: 14, weight: .semibold)).lineLimit(2)
        Spacer(minLength: 0)
        if !shown.isStale, let pill = shown.shown.facts.feedbackPill {
          Text(verbatim: pill).font(.system(size: 13)).foregroundStyle(inks.third)
        }
      }
      .foregroundStyle(headingColor)
      .frame(minHeight: 20)
      if let text = shown.shown.text {
        Text(verbatim: text).font(.system(size: 13, design: .monospaced)).tracking(-0.25).foregroundStyle(inks.second)
          .lineLimit(1).padding(.top, 7)
      } else if let hostName = shown.shown.hostName, !hostName.isEmpty {
        Text(verbatim: hostName).liveNote().lineLimit(1).padding(.top, 7)
      }
      if !shown.isStale, let note = shown.shown.facts.feedbackSubnote {
        Text(verbatim: note).liveNote().padding(.top, 3)
      }
      if shown.isStale {
        HStack(spacing: 8) {
          Button(intent: DismissActivityIntent()) { CardButtonLabel("Close", role: .plain) }.buttonStyle(.plain)
        }
        .padding(.top, 10)
      }
    }
  }

  @ViewBuilder private var failed: some View {
    LiveHead(agentId: shown.shown.facts.agentId, title: shown.shown.title ?? String(localized: "A session")) {
      Image(icon: .alert).font(.system(size: 16, weight: .medium)).foregroundStyle(inks.danger)
    }
    (shown.shown.text.map { Text("It stopped: \($0)") } ?? Text("It stopped")).liveTitle().lineLimit(2).padding(.top, 7)
    place.padding(.top, 3)
    HStack(spacing: 8) {
      Button(intent: DismissActivityIntent(dismissKey: shown.shown.facts.dismissKey)) {
        CardButtonLabel("Close", role: .plain)
      }
      .buttonStyle(.plain)
      if let url = shown.url { Link(destination: url) { CardButtonLabel("Open", role: .open) } }
    }
    .padding(.top, 10)
  }

  @ViewBuilder private var ended: some View {
    let facts = shown.shown.facts
    if let bot {
      LiveWho(
        title: Text("\(bot.face.name) is done"), line: shown.shown.text.map { Text(verbatim: $0) }, lines: 2
      ) {
        FaceView(key: bot.key, mood: .done, size: 58)
      } end: {
        EmptyView()
      }
      BotDoneLinks(shown: shown, bot: bot.key).padding(.top, 9)
    } else {
      HStack(spacing: 8) {
        Image(icon: .checkCircle).font(.system(size: 17, weight: .semibold)).foregroundStyle(inks.done)
        Text(verbatim: shown.shown.title ?? String(localized: "A session")).font(.system(size: 14, weight: .medium))
          .foregroundStyle(inks.second).lineLimit(1)
        Spacer(minLength: 0)
        if let worked = facts.worked {
          Text(verbatim: LiveTime.length(worked)).font(.system(size: 14, weight: .medium)).foregroundStyle(inks.second)
        }
      }
      .frame(height: 20)
      (shown.shown.text.map { Text(verbatim: $0) } ?? Text("Done")).liveTitle().lineLimit(2).padding(.top, 7)
      HStack(spacing: 8) {
        if let project = facts.projectName { FolderName(name: project, repo: facts.projectIsRepo) }
        if let files = facts.changedFiles { Text("\(files) files") }
        if let number = facts.pullRequest { PullRequestMark(number: number) }
      }
      .liveNote()
      .padding(.top, 3)
    }
  }

  /// It replied, and what it left running goes on: not done, and not at work either.
  @ViewBuilder private var background: some View {
    let facts = shown.shown.facts
    let words = BackgroundWords.replied(tasks: facts.backgroundTasks)
    if shown.isHidden {
      LiveWho(title: Text(verbatim: "Tutti"), line: Text(verbatim: words), lines: 2) {
        FoxMark(size: 38)
      } end: {
        BackgroundDots()
      }
    } else if let bot {
      LiveWho(title: Text(verbatim: bot.face.name), line: Text(verbatim: words), lines: 2) {
        FaceView(key: bot.key, mood: .idle, size: 58)
      } end: {
        BackgroundDots()
      }
    } else {
      LiveHead(agentId: facts.agentId, title: shown.shown.title ?? String(localized: "A session")) {
        BackgroundDots()
      }
      Text(verbatim: words).liveTitle().lineLimit(2).padding(.top, 7)
      if let text = shown.shown.text {
        Text(verbatim: text).font(.system(size: 14)).foregroundStyle(inks.second).lineLimit(1).padding(.top, 1)
      }
      place.padding(.top, 3)
    }
  }

  @ViewBuilder private var running: some View {
    let facts = shown.shown.facts
    if shown.isHidden {
      LiveWho(title: Text("\(facts.runningCount ?? 1) working"), line: nil) {
        FoxMark(size: 38)
      } end: {
        StillDots()
      }
    } else {
      if let bot {
        LiveWho(
          title: Text(verbatim: bot.face.name),
          line: (facts.plan?.current ?? shown.shown.text).map { Text(verbatim: $0) } ?? Text("Working")
        ) {
          FaceView(key: bot.key, mood: .working, size: 58)
        } end: {
          LiveClock(since: facts.turnStartedAt, size: 13).foregroundStyle(inks.third)
        }
      } else {
        LiveHead(agentId: facts.agentId, title: shown.shown.title) { LiveClock(since: facts.turnStartedAt) }
        PlanLine(line: facts.plan?.current ?? shown.shown.text, done: facts.plan?.done, total: facts.plan?.total)
      }
      HStack(spacing: 10) {
        place
        if let many = shown.manyRunning {
          Spacer(minLength: 0)
          HStack(spacing: 5) {
            StillDots(size: 12)
            Text("\(many - 1) more working")
          }
          .liveNote()
          .fixedSize()
        }
      }
      .padding(.top, bot == nil ? 9 : 5)
    }
  }

  @ViewBuilder private var limit: some View {
    let facts = shown.shown.facts
    HStack(spacing: 12) {
      ZStack {
        ShareRing(share: 1, color: Palette.limitBad, size: 46, width: 4.5)
        if let agent = facts.agentId { AgentIcon(agentId: agent, size: 18) }
      }
      VStack(alignment: .leading, spacing: 1) {
        Text("\(facts.planLabel ?? shown.shown.title ?? "") is used up").liveTitle().lineLimit(1)
        HStack(spacing: 4) {
          if let window = facts.window { Text(verbatim: window) }
          if let waiting = facts.pausedSessions {
            if facts.window != nil { Text(verbatim: "·") }
            Text("\(waiting) sessions wait")
          }
        }
        .liveNote()
      }
      Spacer(minLength: 0)
      if let at = facts.resetsAt, at > .now {
        Text(timerInterval: Date.now...at, countsDown: true, showsHours: at.timeIntervalSinceNow > 3600)
          .font(.system(size: 20, weight: .semibold)).monospacedDigit().multilineTextAlignment(.trailing)
          .frame(maxWidth: 92, alignment: .trailing)
      }
    }
  }

  private var quiet: some View {
    VStack(alignment: .leading, spacing: 10) {
      LiveWho(
        title: Text("\(shown.shown.hostName ?? String(localized: "Your computer")) went quiet"),
        line: Text("Nothing heard for half an hour")
      ) {
        Image(icon: .wifiOff).font(.system(size: 26)).foregroundStyle(inks.third).padding(.horizontal, 4)
      } end: {
        EmptyView()
      }
      HStack(spacing: 8) {
        Button(intent: DismissActivityIntent()) { CardButtonLabel("Close", role: .plain) }.buttonStyle(.plain)
        Link(destination: CardLink.home) { CardButtonLabel("Open Tutti", role: .open) }
      }
    }
  }
}

enum LiveTime {
  /// "45s", "18 min", "1h 12m".
  static func length(_ seconds: TimeInterval) -> String {
    let units: Set<Duration.UnitsFormatStyle.Unit> =
      seconds < 60 ? [.seconds] : seconds < 3600 ? [.minutes] : [.hours, .minutes]
    return Duration.seconds(seconds.rounded()).formatted(.units(allowed: units, width: .narrow))
  }
}

extension View {
  fileprivate func liveTitle() -> some View { font(.system(size: 16.5, weight: .semibold)).tracking(-0.33) }
  fileprivate func liveNote() -> some View { modifier(LiveNote()) }
}

private struct LiveNote: ViewModifier {
  @Environment(\.inks) private var inks
  func body(content: Content) -> some View { content.font(.system(size: 13)).foregroundStyle(inks.third) }
}

private struct CodeLine: View {
  let text: String
  let isCode: Bool
  var maxLines: Int = 1
  var fitsWhole: Bool = false
  @Environment(\.inks) private var inks

  var body: some View {
    Text(verbatim: text)
      .font(.system(size: AskedSubject.CardCommandFit.fontSize, design: isCode ? .monospaced : .default))
      .tracking(isCode ? AskedSubject.CardCommandFit.tracking : 0)
      .foregroundStyle(inks.second)
      .lineLimit(isCode ? (fitsWhole ? maxLines : 1) : 1)
      // A command short enough to allow from here stays readable (at least 11pt), never shrinking to ~8pt.
      .minimumScaleFactor(isCode && fitsWhole ? AskedSubject.CardCommandFit.minScaleFactor : 1)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// The first line: the agent's mark, the session, and a count or a time.
private struct LiveHead<End: View>: View {
  let agentId: String?
  let title: String?
  @ViewBuilder var end: End
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 8) {
      if let agentId { AgentIcon(agentId: agentId, size: 18) } else { FoxMark(size: 20) }
      Text(verbatim: title ?? "Tutti").font(.system(size: 14, weight: .medium)).lineLimit(1)
      Spacer(minLength: 0)
      end
    }
    .foregroundStyle(inks.second)
    .frame(height: 20)
  }
}

/// A picture with two lines beside it.
private struct LiveWho<Lead: View, End: View>: View {
  let title: Text
  let line: Text?
  var lines = 1
  @ViewBuilder var lead: Lead
  @ViewBuilder var end: End

  var body: some View {
    HStack(spacing: 10) {
      lead
      VStack(alignment: .leading, spacing: 1) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          title.liveTitle().lineLimit(1)
          Spacer(minLength: 0)
          end
        }
        line?.liveNote().lineLimit(lines)
      }
    }
  }
}

/// What to do with what a Bot finished: read its pull request, or write back.
private struct BotDoneLinks: View {
  let shown: LiveShown
  let bot: String
  var height: CGFloat = 38

  var body: some View {
    HStack(spacing: 8) {
      if let url = shown.url {
        Link(destination: url) {
          if let number = shown.shown.facts.pullRequest {
            CardButtonLabel("Open #\(String(number))", icon: .pr, role: .plain, height: height)
          } else {
            CardButtonLabel("Open", role: .plain, height: height)
          }
        }
      }
      if let url = CardLink.write(toBot: bot) {
        Link(destination: url) { CardButtonLabel("Reply", role: .plain, height: height) }
      }
    }
  }
}

/// The running clock, which counts by itself.
struct LiveClock: View {
  let since: Date?
  var size: CGFloat = 14

  var body: some View {
    if let since {
      Text(timerInterval: since...since.addingTimeInterval(8 * 3600), countsDown: false)
        .font(.system(size: size, weight: .medium)).monospacedDigit().multilineTextAlignment(.trailing)
        .frame(maxWidth: size * 4, alignment: .trailing)
    } else {
      StillDots()
    }
  }
}

/// The step at work with its place in the plan, and the plan as bars.
private struct PlanLine: View {
  let line: String?
  let done: Int?
  let total: Int?
  /// Under a title that is larger, as in the opened island.
  var isNote = false
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 8) {
      let words = line.map { Text(verbatim: $0) } ?? Text("Working")
      if isNote { words.liveNote().lineLimit(1) } else { words.liveTitle().lineLimit(1) }
      Spacer(minLength: 0)
      if let done, let total { Text("\(min(done + 1, total)) of \(total)").liveNote() }
    }
    .padding(.top, isNote ? 1 : 7)
    if let done, let total, total <= 20 {
      HStack(spacing: 4) {
        ForEach(0..<total, id: \.self) { index in
          Capsule()
            .fill(index < done ? inks.unread : index == done ? inks.unread.opacity(0.55) : Color.white.opacity(0.18))
        }
      }
      .frame(height: 5)
      .padding(.top, 10)
      .accessibilityHidden(true)
    }
  }
}

private struct CardLineCounts: View {
  let added: Int?
  let removed: Int?
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 6) {
      if let added { Text(verbatim: "+\(added)").foregroundStyle(inks.added) }
      if let removed { Text(verbatim: "−\(removed)").foregroundStyle(inks.removed) }
    }
    .font(.system(size: 13, design: .monospaced))
    .fixedSize()
  }
}

extension LiveAnswers {
  /// How a request is answered from the Lock Screen or the island: in place, or in the app when it
  /// cannot be undone or the app asks for Face ID first.
  struct Buttons: View {
    let shown: LiveShown
    var height: CGFloat = 38
    /// The island has room for one row of answers, or two low ones.
    var inIsland = false

    var body: some View {
      let facts = shown.shown.facts
      if let answer = shown.shown.answer {
        if let quick = facts.quickOptions, quick.target == .question, quick.questionCount == 1, !quick.multiSelect,
          let url = shown.url
        {
          OptionButtons(
            options: quick.items.map { .init(id: $0.id, name: $0.label) },
            more: max(0, quick.total - quick.items.count),
            notice: answer, url: url, height: height - 4, inIsland: inIsland)
        } else {
          let primary = shown.primaryAction(inIsland: inIsland)
          HStack(spacing: 8) {
            if answer.deny != nil {
              Button(intent: DenyRequestIntent(answer)) {
                CardButtonLabel("Deny", icon: .close, role: .deny, height: height)
              }
            }
            switch primary {
            case .allowOnce:
              Button(intent: AllowRequestIntent(answer)) {
                CardButtonLabel("Allow once", icon: .check, role: .allow, height: height)
              }
            case .allowOnceWithFaceID:
              if let url = shown.url {
                Link(destination: url) {
                  CardButtonLabel("Allow once", icon: .face, role: .allow, height: height)
                }
              }
            case .open:
              if let url = shown.url {
                Link(destination: url) { open }
              }
            }
          }
          .buttonStyle(.plain)
        }
      } else if let url = shown.url {
        Link(destination: url) { open }
      }
    }

    private var open: CardButtonLabel {
      switch shown.shown.facts.actionKind {
      case "question": CardButtonLabel("Answer in Tutti", role: .open, height: height)
      case "review": CardButtonLabel("Review", role: .open, height: height)
      default: CardButtonLabel("Open", role: .plain, height: height)
      }
    }
  }
}

// MARK: Dynamic Island

/// What the opened island adds to the system's own 18 points at the sides and 13 at the bottom: 24
/// all round, so what stands in its corners follows their curve.
enum IslandRoom {
  static let side: CGFloat = 6
  static let bottom: CGFloat = 11
  /// Two lines of text. With less the island is as low as its corners are round, and reads as a pill.
  static let leastBody: CGFloat = 38
}

/// Who it is about, on the left of the island.
struct IslandWho: View {
  let shown: LiveShown
  var size: CGFloat = 22
  /// The opened island is about its first request; closed, several at once are the fox's.
  var opened = false
  @Environment(\.faces) private var faces

  var body: some View {
    if shown.effectiveKind == .limit {
      ShareRing(share: 1, color: Palette.limitBad, size: size, width: 2.6)
    } else if !opened && (shown.shown.count ?? 1) > 1 || shown.manyRunning != nil || shown.isHidden
      || shown.effectiveKind == .paused || shown.staleWaitingCount != nil
    {
      FoxMark(size: size)
    } else if let id = shown.shown.sessionId, let bot = faces.index.face(forSession: id) {
      IslandFace(key: bot.key, mood: shown.mood, size: size * 1.5).padding(-size * 0.16)
    } else if let agent = shown.shown.facts.agentId {
      AgentIcon(agentId: agent, size: size * 0.9)
    } else {
      FoxMark(size: size)
    }
  }
}

/// How it goes, on the right. One short thing: an upright island is only 40 points wide.
struct IslandHow: View {
  let shown: LiveShown
  /// There is room for a session without a plan to count its time.
  var counts = false
  @Environment(\.inks) private var inks

  var body: some View {
    Group {
      switch shown.effectiveKind {
      case .requests:
        if let count = shown.shown.count, count > 1 {
          IslandCount(count: count) { WaitMark() }.foregroundStyle(inks.hot)
        } else {
          WaitMark()
        }
      case .running:
        if let many = shown.manyRunning {
          IslandCount(count: many) { IslandDots(size: 14) }
        } else if let plan = shown.shown.facts.plan {
          IslandCount(text: "\(min(plan.done + 1, plan.total))/\(plan.total)") {
            PlanRing(done: plan.done, total: plan.total)
          }
        } else if counts, let since = shown.shown.facts.turnStartedAt {
          IslandClock(since: since)
        } else {
          IslandDots(size: 14)
        }
      case .background: BackgroundDots(size: 16)
      case .ended: Image(icon: .check).font(.system(size: 17, weight: .bold)).foregroundStyle(inks.done)
      case .error: Image(icon: .alert).font(.system(size: 16, weight: .semibold)).foregroundStyle(inks.danger)
      case .feedback:
        if let waiting = shown.staleWaitingCount {
          if waiting > 1 {
            IslandCount(count: waiting) { WaitMark() }.foregroundStyle(inks.hot)
          } else {
            WaitMark()
          }
        } else {
          switch shown.shown.resolvedFeedbackTone {
          case .sending:
            IslandDots(size: 14)
          case .gone:
            Image(icon: .info).font(.system(size: 16, weight: .semibold)).foregroundStyle(inks.second)
          case .deny:
            Image(icon: .close).font(.system(size: 17, weight: .bold)).foregroundStyle(inks.danger)
          case .allow, .option:
            Image(icon: .check).font(.system(size: 17, weight: .bold)).foregroundStyle(inks.done)
          }
        }
      case .limit:
        if let at = shown.shown.facts.resetsAt, at > .now {
          if at.timeIntervalSinceNow < 3600 {
            IslandWidth { isNarrow in
              if !isNarrow {
                Text(timerInterval: Date.now...at, countsDown: true, showsHours: false).monospacedDigit()
                  .multilineTextAlignment(.trailing).frame(maxWidth: 44, alignment: .trailing)
              }
              Text(verbatim: "\(Int((at.timeIntervalSinceNow / 60).rounded(.up)))m").monospacedDigit().fixedSize()
              Image(icon: .timer).font(.system(size: 16, weight: .semibold))
            }
          } else {
            IslandWidth { _ in
              Text(verbatim: LiveTime.brief(until: at)).monospacedDigit().fixedSize()
              Image(icon: .timer).font(.system(size: 16, weight: .semibold))
            }
          }
        } else {
          Image(icon: .timer).font(.system(size: 16, weight: .semibold))
        }
      case .paused, .unavailable:
        Image(icon: .wifiOff).font(.system(size: 15, weight: .medium)).foregroundStyle(inks.third)
      }
    }
    .font(.system(size: 14, weight: .semibold))
    .dynamicTypeSize(.large)
  }
}

extension LiveTime {
  /// An hour or more in a few characters: "3h", "2d". Less than that counts down by itself.
  static func brief(until date: Date) -> String {
    let hours = max(1, Int((date.timeIntervalSinceNow / 3600).rounded()))
    return hours < 48 ? "\(hours)h" : "\(hours / 24)d"
  }
}

/// Draws the first of its views that the closed island has room for, widest first, so none is cut
/// off: the upright island of iPhone Duo has about 35 points. Where iOS says that the island is
/// narrow the content leaves out what is known to be too wide; the measuring stands for where iOS
/// does not say so.
struct IslandWidth<Content: View>: View {
  @ViewBuilder let content: (_ isNarrow: Bool) -> Content

  var body: some View {
    #if compiler(>=6.4)
      if #available(iOS 27.0, *) { Reader(content: content) } else { Self.fitted(content(false)) }
    #else
      Self.fitted(content(false))
    #endif
  }

  #if compiler(>=6.4)
    @available(iOS 27.0, *)
    private struct Reader: View {
      let content: (Bool) -> Content
      @Environment(\.isDynamicIslandLimitedInWidth) private var isNarrow

      var body: some View { IslandWidth.fitted(content(isNarrow)) }
    }
  #endif

  private static func fitted(_ choices: Content) -> some View {
    IslandSlot { ViewThatFits(in: .horizontal) { choices } }
  }
}

/// The island first asks for the least width its content can take, which would get the narrowest
/// view and a slot of that size. Less than any slot is answered with the widest view instead; a
/// real slot goes on to the content as it is.
private struct IslandSlot: Layout {
  private static let leastSlot: CGFloat = 16

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    subviews.first?.sizeThatFits(asked(proposal)) ?? .zero
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(
      at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
  }

  private func asked(_ proposal: ProposedViewSize) -> ProposedViewSize {
    guard let width = proposal.width, width < Self.leastSlot else { return proposal }
    return ProposedViewSize(width: nil, height: proposal.height)
  }
}

/// How long one session has worked, or that it works where a clock has no room.
private struct IslandClock: View {
  let since: Date
  @Environment(\.inks) private var inks

  var body: some View {
    IslandWidth { isNarrow in
      if !isNarrow { LiveClock(since: since).foregroundStyle(inks.hot) }
      IslandDots(size: 14)
    }
  }
}

/// A mark and a number where there is room for both, the mark alone where there is not, and at the
/// least a dot.
struct IslandCount<Mark: View>: View {
  let text: String
  private let markLast: Bool
  @ViewBuilder let mark: Mark

  init(count: Int, @ViewBuilder mark: () -> Mark) {
    text = "\(count)"
    markLast = false
    self.mark = mark()
  }

  init(text: String, @ViewBuilder mark: () -> Mark) {
    self.text = text
    markLast = true
    self.mark = mark()
  }

  var body: some View {
    IslandWidth { isNarrow in
      if !isNarrow || text.count == 1 {
        HStack(spacing: 5) {
          if markLast { number }
          mark
          if !markLast { number }
        }
      }
      mark
      Circle().frame(width: 8, height: 8).accessibilityHidden(true)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: text))
  }

  private var number: some View {
    Text(verbatim: text).font(.system(size: 14, weight: .semibold)).monospacedDigit().fixedSize()
  }
}

/// The whole of it when another app shares the island: a face or a state, never both.
struct IslandMinimal: View {
  let shown: LiveShown
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks

  var body: some View {
    if shown.effectiveKind == .requests {
      if let count = shown.shown.count, count > 1 {
        Text(count, format: .number).font(.system(size: 14, weight: .semibold)).foregroundStyle(inks.hot)
      } else if let id = shown.shown.sessionId, let bot = faces.index.face(forSession: id) {
        FaceView(key: bot.key, mood: .needs, size: 32, badge: false)
      } else {
        WaitMark()
      }
    } else if shown.effectiveKind == .limit {
      ShareRing(share: 1, color: Palette.limitBad, size: 20, width: 2.6)
    } else if let waiting = shown.staleWaitingCount {
      if waiting > 1 {
        Text(waiting, format: .number).font(.system(size: 14, weight: .semibold)).foregroundStyle(inks.hot)
      } else {
        WaitMark()
      }
    } else if shown.manyRunning != nil {
      IslandDots(size: 16)
    } else if shown.effectiveKind == .running, let plan = shown.shown.facts.plan {
      PlanRing(done: plan.done, total: plan.total, size: 20)
    } else {
      IslandHow(shown: shown)
    }
  }
}

/// The opened island's two corners.
struct IslandCorner: View {
  let shown: LiveShown
  let trailing: Bool
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 7) {
      if trailing {
        switch shown.effectiveKind {
        case .requests: NeedCount(count: shown.shown.count ?? 1)
        case .running:
          if let many = shown.manyRunning {
            Text("\(many) working")
          } else {
            LiveClock(since: shown.shown.facts.turnStartedAt, size: 13)
          }
        case .ended:
          Image(icon: .check).font(.system(size: 15, weight: .bold)).foregroundStyle(inks.done)
          Text("Done").foregroundStyle(inks.done)
        case .feedback:
          if let waiting = shown.staleWaitingCount {
            NeedCount(count: waiting)
          } else {
            IslandHow(shown: shown)
          }
        default: IslandHow(shown: shown)
        }
      } else if shown.manyRunning != nil || shown.staleWaitingCount != nil {
        FoxMark(size: 21)
        Text(verbatim: "Tutti")
      } else if let id = shown.shown.sessionId, let bot = faces.index.face(forSession: id) {
        FaceView(key: bot.key, mood: shown.mood, size: 40, badge: false)
          .padding(EdgeInsets(top: -6, leading: -5, bottom: -6, trailing: -2))
        Text(verbatim: bot.face.name)
      } else {
        IslandWho(shown: shown, size: 21, opened: true)
        Text(verbatim: shown.shown.facts.agentId.map(LiveNames.agent) ?? "Tutti")
      }
    }
    .font(.system(size: 14, weight: .semibold))
    .lineLimit(1)
    .foregroundStyle(inks.ink)
    .frame(height: 28)
    .dynamicTypeSize(.large)
  }
}

enum LiveNames {
  /// An agent's short name, where there is no room for its account.
  static func agent(_ id: String) -> String {
    switch AgentMark.harness(id) {
    case "claude-code": "Claude"
    case "codex": "Codex"
    case "antigravity": "Antigravity"
    case let other:
      other.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
  }
}

/// The folder and the computer beside a heading, as much of them as there is room for.
private struct IslandPlace: View {
  let shown: LiveShown

  var body: some View {
    let facts = shown.shown.facts
    let folder = facts.projectName.map { FolderName(name: $0, repo: facts.projectIsRepo) }
    let computer = shown.shown.hostName.map { ComputerName(name: $0, platform: shown.platform) }
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        folder
        computer
      }
      if computer != nil { computer } else { folder }
      Color.clear.frame(width: 0, height: 0)
    }
  }
}

/// What the opened island says under its corners.
struct IslandBody: View {
  let shown: LiveShown
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks

  var body: some View {
    let facts = shown.shown.facts
    VStack(alignment: .leading, spacing: 0) {
      switch shown.effectiveKind {
      case .requests:
        if shown.isHidden {
          Text("\(shown.shown.count ?? 1) need you").liveTitle()
          Text("Unlock to see them").liveNote()
        } else {
          // The system shows 160 points: where it runs stands beside the heading, and only what to
          // know before allowing takes a line of its own, over lower buttons. Without a caution, a
          // readable command may use two lines over the same lower buttons.
          let caution = shown.hasOptions ? nil : shown.caution
          let fit = shown.commandFit(inIsland: true)
          let compactButtons = caution != nil || (fit.fitsWhole && fit.lines > 1)
          HStack(spacing: 10) {
            Text(verbatim: shown.heading).liveTitle().lineLimit(1).layoutPriority(1)
            if !shown.hasOptions && caution == nil {
              Spacer(minLength: 0)
              IslandPlace(shown: shown)
            }
          }
          if let command = shown.command {
            CodeLine(text: command, isCode: shown.isCode, maxLines: caution == nil ? 2 : 1, fitsWhole: fit.fitsWhole)
          }
          if let caution {
            HStack(spacing: 8) {
              if let project = facts.projectName { FolderName(name: project, repo: facts.projectIsRepo) }
              Text(verbatim: caution).font(.system(size: 13, weight: .medium)).lineLimit(1)
                .foregroundStyle(shown.isDestructive ? inks.danger : inks.caution)
                .layoutPriority(1)
            }
            .padding(.top, 2)
          }
          LiveAnswers.Buttons(shown: shown, height: compactButtons ? 32 : 36, inIsland: true)
            .padding(.top, compactButtons || shown.hasOptions ? 8 : 10)
        }
      case .running:
        // A Bot is named above it, and what it does says more than the name of its chat.
        let isNamed =
          shown.manyRunning == nil && shown.shown.sessionId.flatMap { faces.index.face(forSession: $0) } != nil
        if !isNamed {
          HStack(spacing: 7) {
            if shown.manyRunning != nil, let agent = facts.agentId { AgentIcon(agentId: agent, size: 18) }
            Text(verbatim: shown.shown.title ?? "Tutti").liveTitle().lineLimit(1)
          }
        }
        PlanLine(
          line: facts.plan?.current ?? shown.shown.text, done: facts.plan?.done, total: facts.plan?.total,
          isNote: !isNamed)
      case .background:
        Text(verbatim: BackgroundWords.replied(tasks: facts.backgroundTasks)).liveTitle().lineLimit(2)
        if !shown.isHidden {
          (shown.shown.text ?? shown.shown.title).map { Text(verbatim: $0) }?.liveNote().lineLimit(1)
        }
      case .ended:
        let bot = shown.shown.sessionId.flatMap { faces.index.face(forSession: $0) }
        (shown.shown.text ?? shown.shown.title).map { Text(verbatim: $0) }?.font(.system(size: 15))
          .lineLimit(bot == nil ? 3 : 2)
        if let bot { BotDoneLinks(shown: shown, bot: bot.key, height: 36).padding(.top, 9) }
      case .error:
        (shown.shown.text.map { Text("It stopped: \($0)") } ?? Text("It stopped")).liveTitle().lineLimit(2)
        if let url = shown.url {
          Link(destination: url) { CardButtonLabel("Open", role: .plain, height: 36) }.padding(.top, 9)
        }
      case .limit:
        Text("\(facts.planLabel ?? shown.shown.title ?? "") is used up").liveTitle().lineLimit(1)
        if let at = facts.resetsAt {
          Text("Back at \(PlanLimit.moment(at.timeIntervalSince1970 * 1000, now: .now))").liveNote()
        }
      case .feedback:
        if let waiting = shown.staleWaitingCount {
          Text("\(waiting) need you").liveTitle().lineLimit(1)
          if let host = shown.shown.hostName, !host.isEmpty { Text(verbatim: host).liveNote().lineLimit(1) }
        } else {
          Text(verbatim: shown.shown.title ?? "").liveTitle()
            .lineLimit(shown.shown.resolvedFeedbackTone == .gone ? 2 : 1)
          if let text = shown.shown.text {
            Text(verbatim: text).liveNote().lineLimit(1)
          } else if let host = shown.shown.hostName, !host.isEmpty {
            Text(verbatim: host).liveNote().lineLimit(1)
          }
        }
      case .paused, .unavailable:
        Text("\(shown.shown.hostName ?? String(localized: "Your computer")) went quiet").liveTitle().lineLimit(1)
        Text("Nothing heard for half an hour").liveNote()
      }
    }
    .frame(maxWidth: .infinity, minHeight: IslandRoom.leastBody, alignment: .leading)
    .foregroundStyle(inks.ink)
    .dynamicTypeSize(.large)
  }
}

// MARK: Background tasks

enum BackgroundWords {
  /// What stands where "Done" would, while tasks the reply left still run.
  static func replied(tasks: Int?) -> String {
    tasks.map { String(localized: "Replied, \($0) background tasks still running") }
      ?? String(localized: "Replied, still waiting on background tasks")
  }
}

/// Three gray dots in a row: work goes on that is not the agent's own.
struct BackgroundDots: View {
  var size: CGFloat = 15
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: size * 0.14) {
      ForEach(0..<3, id: \.self) { _ in Circle().frame(width: size * 0.24, height: size * 0.24) }
    }
    .frame(width: size, height: size)
    .foregroundStyle(inks.second)
    .accessibilityHidden(true)
  }
}

// MARK: Following

/// A followed Bot, project or session on the Lock Screen.
struct FollowCard: View {
  let what: FollowAttributes
  let state: FollowState
  @Environment(\.inks) private var inks

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch what.subject {
      case .bot(let hostId, let botId): bot(BotCard.key(hostId: hostId, botId: botId))
      case .project: project
      case .session, .task: session
      }
    }
    .foregroundStyle(inks.ink)
    .frame(maxWidth: .infinity, alignment: .leading)
    .dynamicTypeSize(.large)
  }

  @ViewBuilder private func bot(_ key: String) -> some View {
    LiveWho(
      title: state.phase == .done ? Text("\(what.name) is done") : Text(verbatim: what.name), line: words, lines: 2
    ) {
      FaceView(key: key, mood: state.mood, size: 58)
    } end: {
      if state.phase == .working { LiveClock(since: state.since, size: 13).foregroundStyle(inks.third) }
      if state.phase == .needsYou { WaitMark() }
      if state.phase == .background { BackgroundDots() }
    }
    if state.phase != .done { FollowLines(lines: Array(state.lines.prefix(2))).padding(.top, 4) }
  }

  @ViewBuilder private var project: some View {
    HStack(spacing: 9) {
      CardFolder(size: 26, repo: what.isRepo == true)
      Text(verbatim: what.name).liveTitle().lineLimit(1)
      Spacer(minLength: 0)
      switch state.phase {
      case .done: Image(icon: .checkCircle).font(.system(size: 18, weight: .semibold)).foregroundStyle(inks.done)
      case .needsYou: NeedCount(count: max(1, state.count))
      case .working: Text("\(state.count) working").liveNote()
      case .background: BackgroundDots()
      default: EmptyView()
      }
    }
    .frame(height: 28)
    if state.phase == .done || state.lines.isEmpty {
      words?.font(.system(size: 14)).foregroundStyle(inks.second).lineLimit(2).padding(.top, 2)
    } else {
      FollowLines(lines: Array(state.lines.prefix(3))).padding(.top, 2)
    }
  }

  @ViewBuilder private var session: some View {
    HStack(spacing: 8) {
      switch state.phase {
      case .done: Image(icon: .checkCircle).font(.system(size: 17, weight: .semibold)).foregroundStyle(inks.done)
      default:
        if let steps = state.steps {
          StepsRing(states: steps, size: 18)
        } else {
          AgentIcon(agentId: what.agentId, size: 18)
        }
      }
      Text(verbatim: what.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
      Spacer(minLength: 0)
      switch state.phase {
      case .working: LiveClock(since: state.since)
      case .needsYou: WaitMark()
      case .background: BackgroundDots()
      case .failed: Image(icon: .alert).font(.system(size: 16, weight: .medium)).foregroundStyle(inks.danger)
      default: EmptyView()
      }
    }
    .foregroundStyle(inks.second)
    .frame(height: 20)
    if state.phase == .working {
      PlanLine(line: state.line, done: state.done, total: state.total)
    } else {
      words?.liveTitle().lineLimit(2).padding(.top, 7)
    }
    HStack(spacing: 8) {
      if let project = what.projectName { FolderName(name: project, repo: what.isRepo == true) }
      if state.phase == .done {
        if let files = state.files, files > 0 { Text("\(files) files").liveNote() }
        CardLineCounts(added: state.added, removed: state.removed)
        if let number = state.pullRequest { PullRequestMark(number: number) }
      } else if let computer = what.hostName {
        ComputerName(name: computer, platform: what.platform)
      }
    }
    .padding(.top, state.phase == .working && state.total != nil ? 9 : 4)
  }

  private var words: Text? { state.words(for: what) }
}

extension FollowState {
  var mood: BotMood {
    switch phase {
    case .working: .working
    case .needsYou, .failed: .needs
    case .done: .done
    case .background, .resting, .quiet: .idle
    }
  }

  func words(for what: FollowAttributes) -> Text? {
    if phase == .quiet { return Text("Nothing heard for half an hour") }
    if let line, !line.isEmpty { return Text(verbatim: line) }
    switch phase {
    case .working: return count > 1 ? Text("Working on \(count)") : Text("Working")
    case .needsYou: return Text("Needs you")
    case .background: return Text(verbatim: BackgroundWords.replied(tasks: count > 0 ? count : nil))
    case .done: return Text("Done")
    case .failed: return Text("It stopped")
    case .resting: return Text("Nothing running")
    case .quiet: return nil
    }
  }
}

private struct FollowLines: View {
  let lines: [FollowState.Line]
  @Environment(\.inks) private var inks

  var body: some View {
    VStack(spacing: 0) {
      ForEach(lines) { line in
        HStack(spacing: 9) {
          Group {
            if let key = line.faceKey {
              FaceView(key: key, mood: line.waits ? .needs : .working, size: 28, badge: false).padding(-5)
            } else if let steps = line.steps {
              StepsRing(states: steps, size: 18)
            } else {
              AgentIcon(agentId: line.agentId, size: 18)
            }
          }
          .frame(width: 20)
          Text(verbatim: line.title).font(.system(size: 15, weight: .medium)).tracking(-0.2).lineLimit(1)
          Spacer(minLength: 0)
          HStack(spacing: 6) {
            if line.waits {
              WaitMark()
            } else if let steps = line.steps, !steps.isEmpty {
              Text(verbatim: "\(min(steps.count { $0 == .done } + 1, steps.count))/\(steps.count)")
            } else if let done = line.done, let total = line.total, total > 0 {
              Text(verbatim: "\(done)/\(total)")
              PlanRing(done: done, total: total, size: 16)
            } else {
              if let detail = line.detail { Text(verbatim: detail).lineLimit(1) }
              StillDots(size: 12)
            }
          }
          .font(.system(size: 13.5))
          .monospacedDigit()
          .foregroundStyle(inks.second)
        }
        .frame(height: 30)
      }
    }
  }
}

struct FollowWho: View {
  let what: FollowAttributes
  let state: FollowState
  var size: CGFloat = 22

  var body: some View {
    switch what.subject {
    case .bot(let hostId, let botId):
      IslandFace(key: BotCard.key(hostId: hostId, botId: botId), mood: state.mood, size: size * 1.5)
        .padding(-size * 0.16)
    case .project: CardFolder(size: size, repo: what.isRepo == true)
    case .session, .task:
      if let steps = state.steps {
        StepsRing(states: steps, size: size * 0.9)
      } else {
        AgentIcon(agentId: what.agentId, size: size * 0.9)
      }
    }
  }
}

struct FollowHow: View {
  let state: FollowState
  /// One session without a plan counts its time.
  var isSession = false
  @Environment(\.inks) private var inks

  var body: some View {
    Group {
      switch state.phase {
      case .needsYou:
        if state.count > 1 {
          IslandCount(count: state.count) { WaitMark() }.foregroundStyle(inks.hot)
        } else {
          WaitMark()
        }
      case .working:
        if let steps = state.steps, !steps.isEmpty {
          IslandWidth { _ in
            Text(verbatim: "\(min(steps.count { $0 == .done } + 1, steps.count))/\(steps.count)").fixedSize()
            StepsRing(states: steps, size: 16)
          }
        } else if let done = state.done, let total = state.total, total > 0 {
          IslandCount(text: "\(min(done + 1, total))/\(total)") { PlanRing(done: done, total: total) }
        } else if state.count > 1 {
          IslandCount(count: state.count) { IslandDots(size: 14) }
        } else if isSession, let since = state.since {
          IslandClock(since: since)
        } else {
          IslandDots(size: 14)
        }
      case .background: BackgroundDots(size: 16)
      case .done: Image(icon: .check).font(.system(size: 17, weight: .bold)).foregroundStyle(inks.done)
      case .failed: Image(icon: .alert).font(.system(size: 16, weight: .semibold)).foregroundStyle(inks.danger)
      case .resting: Image(icon: .pause).font(.system(size: 14, weight: .semibold)).foregroundStyle(inks.third)
      case .quiet: Image(icon: .wifiOff).font(.system(size: 15, weight: .medium)).foregroundStyle(inks.third)
      }
    }
    .font(.system(size: 14, weight: .semibold))
    .monospacedDigit()
    .dynamicTypeSize(.large)
  }
}

/// The whole of it when another app shares the island: a face or a state, never a number beside it.
struct FollowMinimal: View {
  let what: FollowAttributes
  let state: FollowState

  var body: some View {
    if case .bot = what.subject {
      FollowWho(what: what, state: state)
    } else if state.phase == .working {
      if let steps = state.steps, !steps.isEmpty {
        StepsRing(states: steps, size: 20)
      } else if let done = state.done, let total = state.total, total > 0 {
        PlanRing(done: done, total: total, size: 20)
      } else {
        IslandDots(size: 16)
      }
    } else if state.phase == .needsYou {
      WaitMark()
    } else {
      FollowHow(state: state)
    }
  }
}

struct FollowIslandBody: View {
  let what: FollowAttributes
  let state: FollowState
  @Environment(\.inks) private var inks

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      switch what.subject {
      case .session, .task:
        Text(verbatim: what.name).liveTitle().lineLimit(1)
        if state.phase == .working {
          HStack {
            state.words(for: what).liveNote().lineLimit(1)
            Spacer(minLength: 0)
            if let done = state.done, let total = state.total { Text("\(min(done + 1, total)) of \(total)").liveNote() }
          }
        } else {
          state.words(for: what).liveNote().lineLimit(2)
        }
      default:
        if state.lines.isEmpty || state.phase == .done {
          state.words(for: what).font(.system(size: 15)).lineLimit(3)
        } else {
          FollowLines(lines: Array(state.lines.prefix(3)))
        }
      }
    }
    .foregroundStyle(inks.ink)
    .frame(maxWidth: .infinity, minHeight: IslandRoom.leastBody, alignment: .leading)
    .dynamicTypeSize(.large)
  }
}

extension FollowAttributes {
  var isSession: Bool { if case .session = subject { true } else { false } }

  var url: URL {
    switch subject {
    case .bot(let hostId, let botId): CardLink.bot(hostId: hostId, botId: botId)
    case .project(let hostId, let path): CardLink.project(hostId: hostId, path: path)
    case .session(let hostId, let id): CardLink.make("session", ["host": hostId, "id": id])
    case .task(let hostId, let id): CardLink.make("task", ["host": hostId, "id": id])
    }
  }
}
