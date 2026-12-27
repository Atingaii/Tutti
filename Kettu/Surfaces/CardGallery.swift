#if DEBUG
  import KettuKit
  import SwiftUI
  import WidgetKit

  /// Every widget, Lock Screen widget, Live Activity and island as the extension draws them, on a
  /// wallpaper: `-KettuGallery cards -KettuCards <page>`, with `-KettuCardLook clear` or `tinted`
  /// for the Home Screen's one-color looks. The faces are drawn and stored by the same code the app
  /// uses. Debug builds only.
  struct CardGallery: View {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "cards" }

    private let page = UserDefaults.standard.string(forKey: "KettuCards") ?? "bot"
    private let look = Look(rawValue: UserDefaults.standard.string(forKey: "KettuCardLook") ?? "") ?? .full
    @State private var faces: FaceShelf?
    @Environment(\.colorScheme) private var scheme

    enum Look: String { case full, clear, tinted }

    var body: some View {
      ZStack {
        Wallpaper(dark: scheme == .dark || look == .tinted).ignoresSafeArea()
        if let faces {
          ScrollView {
            VStack(spacing: 14) { content }
              .padding(.vertical, 8)
              .frame(maxWidth: .infinity)
          }
          .environment(\.faces, faces)
        }
      }
      .task { faces = await CardFixtures.shelf() }
    }

    private let now = Date.now
    private var snapshot: SessionsSnapshot { .sample(now: now) }
    private var figures: [LimitFigure] {
      UsageSnapshot.sample(now: now).leading(nil, now: now).map { LimitFigure($0, now: now) }
    }

    private var working: SessionsSnapshot {
      var other = snapshot
      other.rows.removeAll(where: \.waits)
      other.needs = 0
      return other
    }

    private var calm: SessionsSnapshot {
      var other = working
      other.rows = []
      other.running = 0
      return other
    }

    /// A Bot that asks to run a command, with the answers the app would give the widget.
    private func asking(_ command: String) -> SessionsSnapshot {
      var other = snapshot.filtered(bot: dev.id)
      guard let index = other.rows.firstIndex(where: \.waits) else { return other }
      other.rows[index].ask = nil
      other.rows[index].line = command
      other.rows[index].isCommand = true
      if !AskedSubject(command: command).isWholeInLine {
        (other.rows[index].requestId, other.rows[index].allowOptionId, other.rows[index].denyOptionId) = (nil, nil, nil)
      }
      return other
    }

    private func bot(_ id: String) -> BotCard { snapshot.bots!.first { $0.botId == id }! }

    private var dev: BotCard { bot("dev") }

    private var busy: BotCard {
      var bot = dev
      bot.state = .working
      bot.line = "Back in a few minutes"
      bot.said =
        "On it. I'm running the test in a loop to catch the failure. Both report back here."
      bot.jobs = self.bot("ops").jobs
      return bot
    }

    private func own(_ id: String, _ name: String, _ state: BotCard.State, _ line: String?) -> BotCard {
      BotCard(
        hostId: "sample-mac", botId: id, name: name, state: state, line: line, since: now.timeIntervalSince1970 * 1000)
    }

    @ViewBuilder private var content: some View {
      switch page {
      case "bot":
        pair {
          BotSmallCard(bot: dev)
        } _: {
          BotSmallCard(bot: busy)
        }
        pair {
          BotSmallCard(bot: bot("argus"))
        } _: {
          BotSmallCard(bot: bot("atlas"))
        }
        pair {
          BotSmallCard(bot: bot("ops"))
        } _: {
          BotSmallCard(
            bot: BotCard(
              hostId: "sample-mac", botId: "scout", name: "Scout", state: .offline,
              since: now.addingTimeInterval(-4 * 86400).timeIntervalSince1970 * 1000, hostName: "Studio PC"))
        }
        home(.medium) { BotsMediumCard(bots: BotCard.ordered(snapshot.bots!)) }
      case "bot-medium":
        home(.medium, bot: dev) { BotMediumCard(bot: dev) }
        home(.medium, bot: busy) { BotMediumCard(bot: busy) }
        home(.medium, bot: bot("argus")) { BotMediumCard(bot: bot("argus")) }
      case "bot-large":
        home(.large, bot: busy) { BotLargeCard(bot: busy) }
        home(.large, bot: dev) { BotLargeCard(bot: dev) }
      case "bots-large":
        home(.large) { BotsLargeCard(bots: BotCard.ordered(snapshot.bots!)) }
      case "own":
        pair {
          BotSmallCard(bot: own("release", "Release", .needsYou, "Approve the notes"))
        } _: {
          BotSmallCard(bot: own("release", "Release", .working, "Packaging 0.1.97"))
        }
        pair {
          BotSmallCard(bot: own("harbor", "Harbor", .done, "All links work"))
        } _: {
          BotSmallCard(bot: own("harbor", "Harbor", .paused, "Until Monday"))
        }
        pair {
          BotSmallCard(bot: own("cut", "Clay", .needsYou, "Review the plan"))
        } _: {
          BotSmallCard(bot: own("whole", "Maya", .done, nil))
        }
        home(.medium) {
          BotsMediumCard(bots: [
            own("release", "Release", .needsYou, nil), own("harbor", "Harbor", .done, nil),
            own("cut", "Clay", .working, nil), own("whole", "Maya", .free, nil),
          ])
        }
      case "project":
        pair {
          ProjectSmallCard(project: snapshot.projects![0])
        } _: {
          ProjectSmallCard(project: snapshot.projects![3])
        }
        home(.medium) { ProjectMediumCard(project: snapshot.projects![0]) }
        home(.medium) { ProjectsCard(projects: snapshot.projects!, size: .medium) }
        pair {
          ProjectSmallCard(
            project: ProjectCard(
              hostId: "", path: "", name: "notes-api",
              updatedAt: now.addingTimeInterval(-90000).timeIntervalSince1970 * 1000,
              hostName: "MacBook Pro", platform: "macOS"))
        } _: {
          SessionsSmallCard(snapshot: calm)
        }
      case "project-large":
        home(.large) { ProjectLargeCard(project: snapshot.projects![0]) }
        home(.large) { SessionsLargeCard(snapshot: snapshot) }
      case "sessions":
        pair {
          SessionsSmallCard(snapshot: snapshot)
        } _: {
          SessionsSmallCard(snapshot: working)
        }
        home(.medium) { SessionsMediumCard(snapshot: snapshot) }
        home(.medium) { SessionsMediumCard(snapshot: snapshot.filtered(bot: dev.id)) }
        home(.medium) { SessionsMediumCard(snapshot: working) }
      case "sessions-calm":
        home(.medium) { SessionsMediumCard(snapshot: calm) }
        home(.medium) {
          OfflineCard(
            name: "MacBook Pro", since: now.addingTimeInterval(-30000).timeIntervalSince1970 * 1000,
            rows: working.rows)
        }
        home(.medium) { HiddenCard(needs: 5) }
        pair {
          EmptyCard(title: "Open Kettu", line: "Connect a computer to begin.")
        } _: {
          SessionsSmallCard(snapshot: calm)
        }
      case "limits":
        pair {
          LimitSmallCard(figure: figures.last)
        } _: {
          LimitSmallCard(figure: figures.last, left: true)
        }
        pair {
          LimitSmallCard(figure: figures.first)
        } _: {
          LimitSmallCard(figure: signedOut)
        }
        home(.medium) { LimitsMediumCard(figures: figures) }
        home(.medium) { LimitMediumCard(figure: figures[2]) }
      case "limits-large":
        home(.large) { LimitsLargeCard(figures: figures) }
        pair {
          SpendSmallCard(spend: UsageSnapshot.sample(now: now).spend!)
        } _: {
          LimitSmallCard(figure: nil)
        }
        home(.medium) { SpendMediumCard(spend: UsageSnapshot.sample(now: now).spend!) }
      case "overview":
        home(.large) { OverviewLargeCard(snapshot: snapshot, figures: figures) }
        home(.medium) { OverviewMediumCard(snapshot: snapshot, figures: figures) }
      case "lock": lock
      case "live": live(["push", "bot", "question", "destructive"])
      case "live-commands": live(CardFixtures.commands.indices.map { "command-\($0)" })
      case "island-commands":
        ForEach(CardFixtures.commands.indices, id: \.self) { index in openIsland("command-\(index)") }
      case "live-feedback": live(["feedback-sending", "feedback", "feedback-gone"])
      case "island-feedback":
        ForEach(["feedback-sending", "feedback", "feedback-gone", "command-60-clear"], id: \.self) { state in
          openIsland(state)
        }
      case "sessions-commands":
        ForEach(CardFixtures.commands, id: \.self) { command in
          home(.medium) { SessionsMediumCard(snapshot: asking(command)) }
        }
      case "live-more": live(["face", "error", "ended", "feedback", "limit"])
      case "live-rest": live(["bot-ended", "hidden", "paused", "review"])
      case "live-background": live(["background", "background-bot", "background-open", "background-hidden"])
      case "live-running": live(["running", "running-plain", "running-many", "running-bot", "running-hidden"])
      case "siri":
        snippet {
          BotSnippetView(
            key: dev.id, name: "Dev", sent: "Where are we with 0.4?",
            answer: "Four of six are in. Left: the CSV export and the week view. Both have a session on them.")
        }
        snippet { NeedsSnippetView(snapshot: snapshot) }
      case "siri-more":
        snippet { ProjectSnippetView(project: snapshot.projects![0]) }
        snippet { PlanLimitsSnippetView(snapshot: .sample(now: now), now: now) }
      case "follow": follows
      case "island": islands
      case "island-open": openIslands
      default: Text(verbatim: "No page \(page)")
      }
    }

    private var signedOut: LimitFigure {
      var account = UsageSnapshot.sample(now: now).accounts[2]
      account.signedOut = true
      return LimitFigure(account, now: now)
    }

    // MARK: Frames

    private func pair(@ViewBuilder _ a: () -> some View, @ViewBuilder _ b: () -> some View) -> some View {
      HStack(spacing: 24) {
        home(.small, content: a)
        home(.small, content: b)
      }
    }

    private func home(_ size: CardSize, bot: BotCard? = nil, @ViewBuilder content: () -> some View) -> some View {
      let card = content()
      let shown = bot ?? (card as? BotSmallCard)?.bot
      return
        card
        .frame(width: size.design.width, height: size.design.height)
        .environment(\.inks, CardInks(kind: look == .full ? .plain : .white))
        .environment(\.cardDate, now)
        .background {
          switch look {
          case .full: if let shown { BotGround(bot: shown) } else { Color(light: 0xFFFFFF, dark: 0x1C1C1E) }
          case .clear: Color.white.opacity(0.15)
          case .tinted: Color(red: 12 / 255, green: 22 / 255, blue: 48 / 255).opacity(0.62)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
        .colorMultiply(look == .tinted ? Color(hex: 0xCFE0FF) : .white)
    }

    private func snippet(@ViewBuilder _ content: () -> some View) -> some View {
      content().frame(width: 370)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func round(@ViewBuilder _ content: () -> some View, plain: Bool = false) -> some View {
      content()
        .frame(width: 72, height: 72)
        .background(plain ? .clear : .white.opacity(0.18), in: Circle())
        .clipShape(Circle())
        .environment(\.inks, CardInks(kind: .white))
        .environment(\.cardDate, now)
    }

    private func wide(@ViewBuilder _ content: () -> some View) -> some View {
      content().frame(width: 168, height: 72)
        .environment(\.inks, CardInks(kind: .white))
        .environment(\.cardDate, now)
    }

    @ViewBuilder private var lock: some View {
      HStack(spacing: 12) {
        round { BotRound(bot: dev) }
        round { BotRound(bot: bot("ops")) }
        round { BotRound(bot: bot("argus")) }
        round({ LimitDial(figure: figures.last!) }, plain: true)
      }
      HStack(spacing: 12) {
        round { ProjectRound(project: snapshot.projects![0]) }
        round { ProjectRound(project: snapshot.projects![3]) }
        round { NeedRound(snapshot: snapshot) }
        round { NewRound() }
      }
      HStack(spacing: 12) {
        wide { BotLines(bot: dev) }
        wide { ProjectLines(project: snapshot.projects![0]) }
      }
      HStack(spacing: 12) {
        wide { SessionLines(snapshot: snapshot) }
        wide { LimitLines(figure: figures.last!) }
      }
      HStack(spacing: 12) {
        wide { SessionLines(snapshot: calm) }
        wide { HiddenLines(needs: 5) }
      }
      HStack(spacing: 12) {
        wide { BotLines(bot: bot("argus")) }
        wide { ProjectLines(project: snapshot.projects![3]) }
      }
      HStack(spacing: 12) {
        round { BotRound(bot: own("release", "Release", .needsYou, nil)) }
        round { BotRound(bot: own("harbor", "Harbor", .done, nil)) }
        round { BotRound(bot: own("cut", "Clay", .working, nil)) }
        round { BotRound(bot: own("whole", "Maya", .free, nil)) }
      }
    }

    private func onDark(@ViewBuilder _ content: () -> some View) -> some View {
      content()
        .environment(\.colorScheme, .dark)
        .environment(\.inks, CardInks())
    }

    private func live(_ states: [String]) -> some View {
      ForEach(states, id: \.self) { state in
        if let shown = CardFixtures.live(state) {
          onDark { LiveCard(shown: shown).padding(.horizontal, 16).padding(.vertical, 13) }
            .frame(width: 370)
            .background(Color(red: 18 / 255, green: 19 / 255, blue: 25 / 255).opacity(0.78))
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(alignment: .bottomTrailing) { Height() }
        }
      }
    }

    private var follows: some View {
      ForEach(CardFixtures.follows, id: \.0.name) { what, state in
        onDark { FollowCard(what: what, state: state).padding(.horizontal, 16).padding(.vertical, 13) }
          .frame(width: 370)
          .background(Color(red: 18 / 255, green: 19 / 255, blue: 25 / 255).opacity(0.78))
          .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
          .overlay(alignment: .bottomTrailing) { Height() }
      }
    }

    private func compact(@ViewBuilder _ left: () -> some View, @ViewBuilder _ right: () -> some View) -> some View {
      onDark {
        HStack(spacing: 0) {
          left().padding(.leading, 9).frame(width: 48, alignment: .leading)
          Spacer(minLength: 0)
          right().padding(.trailing, 11).frame(width: 58, alignment: .trailing)
        }
      }
      .foregroundStyle(.white)
      .frame(width: 226, height: 37)
      .background(.black, in: Capsule())
    }

    @ViewBuilder private var islands: some View {
      ForEach(
        [
          "one", "one-bot", "push", "running", "running-plain", "running-many", "running-bot", "background",
          "background-bot",
          "ended", "bot-ended", "error", "limit", "paused",
        ],
        id: \.self
      ) { state in
        if let shown = CardFixtures.live(state) {
          HStack(spacing: 14) {
            compact {
              IslandWho(shown: shown)
            } _: {
              IslandHow(shown: shown, counts: true)
            }
            onDark { IslandMinimal(shown: shown) }.foregroundStyle(.white).frame(width: 37, height: 37).background(
              .black, in: Circle())
            onDark { IslandHow(shown: shown, counts: true) }.foregroundStyle(.white).frame(width: 64, height: 37)
              .background(.black)
            // The upright island of iPhone Duo, where iOS does not say that it is narrow.
            onDark { IslandHow(shown: shown, counts: true) }.foregroundStyle(.white).frame(width: 35, height: 37)
              .background(.black)
          }
        }
      }
      ForEach(CardFixtures.follows, id: \.0.name) { what, state in
        HStack(spacing: 14) {
          compact {
            FollowWho(what: what, state: state)
          } _: {
            FollowHow(state: state, isSession: what.isSession)
          }
          onDark { FollowMinimal(what: what, state: state) }.foregroundStyle(.white).frame(width: 37, height: 37)
            .background(.black, in: Circle())
          onDark { FollowHow(state: state, isSession: what.isSession) }.foregroundStyle(.white)
            .frame(width: 35, height: 37).background(.black)
        }
      }
    }

    @ViewBuilder private var openIslands: some View {
      ForEach(
        ["push", "background", "bot", "question", "running", "running-many", "running-bot", "bot-ended"], id: \.self
      ) { state in openIsland(state) }
      let (what, state) = CardFixtures.follows[1]
      opened {
        HStack(spacing: 7) {
          FollowWho(what: what, state: state, size: 21); Text(verbatim: what.name)
        }
      } _: {
        Text("\(state.count) working")
      } _: {
        FollowIslandBody(what: what, state: state)
      }
    }

    @ViewBuilder private func openIsland(_ state: String) -> some View {
      if let shown = CardFixtures.live(state) {
        opened {
          IslandCorner(shown: shown, trailing: false)
        } _: {
          IslandCorner(shown: shown, trailing: true)
        } _: {
          IslandBody(shown: shown)
        }
      }
    }

    private func opened(
      @ViewBuilder _ left: () -> some View, @ViewBuilder _ right: () -> some View, @ViewBuilder _ body: () -> some View
    ) -> some View {
      onDark {
        VStack(spacing: 0) {
          HStack {
            left()
            Spacer()
            right()
          }
          .font(.system(size: 14, weight: .semibold))
          .frame(height: 28)
          .padding(.bottom, 6)
          body()
        }
        .padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24))
      }
      .foregroundStyle(.white)
      .frame(width: 371)
      .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
      .overlay(alignment: .bottomTrailing) { Height(most: 160 + IslandRoom.bottom) }
    }
  }

  /// A card's height in red when it is past what the system shows. The opened island gives up the
  /// space it adds at the bottom first.
  private struct Height: View {
    var most: CGFloat = 160

    var body: some View {
      GeometryReader { room in
        if room.size.height > most {
          Text(verbatim: "\(Int(room.size.height))").font(.caption.bold()).foregroundStyle(.red)
        }
      }
    }
  }

  private struct Wallpaper: View {
    let dark: Bool

    var body: some View {
      LinearGradient(
        colors: dark
          ? [Color(hex: 0x16233F), Color(hex: 0x1B1A34), Color(hex: 0x2A1A26)]
          : [Color(hex: 0x7BA0DA), Color(hex: 0x8F8FC6), Color(hex: 0xC98F9A)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    }
  }

  @MainActor
  enum CardFixtures {
    /// Draws the sample Bots' faces with the app's own writer and opens them as a widget does.
    static func shelf() async -> FaceShelf {
      guard let container = AppGroup.container else { return FaceShelf() }
      func subject(_ id: String, _ name: String, _ avatar: BotAvatar, sessions: [String] = [], _ image: UIImage? = nil)
        -> BotFaceWriter.Subject
      {
        BotFaceWriter.Subject(
          key: BotCard.key(hostId: "sample-mac", botId: id), name: name, avatar: avatar, updatedAt: 0,
          sessions: sessions,
          load: { _ in image })
      }
      var ops = subject("ops", "Ops", .preset(preset: .elephant, palette: .sage))
      ops.key = BotCard.key(hostId: "sample-box", botId: "ops")
      let pack = { (id: String) in BotAvatar.pack(.init(packId: "sample", avatarId: id, file: "idle.png")) }
      let faces = await BotFaceWriter.refresh(
        [
          subject("dev", "Dev", .preset(preset: .whale, palette: .plum), sessions: ["bot"]),
          subject("argus", "Argus", .preset(preset: .owl, palette: .indigo)),
          subject("atlas", "Atlas", .preset(preset: .rabbit, palette: .rose)), ops,
          subject("scout", "Scout", .preset(preset: .turtle, palette: .slate)),
          subject("release", "Release", .monogram(text: "RE", palette: .plum)),
          subject("harbor", "Harbor", .image(file: "photo.png", crop: nil), photo),
          subject("cut", "Clay", pack("cut"), figure), subject("whole", "Maya", pack("whole"), photo),
        ], projects: [:], previous: nil, in: container)
      try? AppGroupFile.faces(in: container).write(faces)
      return .open()
    }

    private static func picture(_ view: some View) -> UIImage? {
      let renderer = ImageRenderer(content: view.frame(width: 256, height: 256))
      renderer.isOpaque = true
      return renderer.uiImage
    }

    private static var photo: UIImage? {
      picture(
        ZStack {
          LinearGradient(colors: [Color(hex: 0x274B6B), Color(hex: 0xE58E5A)], startPoint: .top, endPoint: .bottom)
          Circle().fill(Color(hex: 0xFFD9A0)).frame(width: 90).offset(x: 34, y: 8)
          Ellipse().fill(Color(hex: 0x1D2B3A)).frame(width: 340, height: 120).offset(y: 108)
        })
    }

    private static var figure: UIImage? {
      picture(
        ZStack {
          Color(hex: 0xBFE3D0)
          Capsule().fill(Color(hex: 0x2F8F6B)).frame(width: 150, height: 210).offset(y: 40)
          HStack(spacing: 26) {
            Circle().fill(.white).frame(width: 26)
            Circle().fill(.white).frame(width: 26)
          }
          .offset(y: 10)
        })
    }

    /// Commands at the edge of what one line may allow, and a short one.
    static let commands = [
      "cp -R build/web ../shop-live/public --remove-destination -v2",
      "备份今天的数据并把旧的报告移到归档目录然后通知值班的同事们查",
      "备份今天的数据并把旧的报告移到归档目录然后通知值班的同事们查看",
      "npm test",
    ]

    static func live(_ state: String) -> LiveShown? {
      let now = Date.now.timeIntervalSince1970 * 1000
      var json: [String: JSONValue] = [
        "v": 1, "host": .string(Relay.hostId(publicKey: Data("gallery".utf8))), "hostName": "MacBook Pro",
        "at": .double(now), "tag": "gallery",
        "sessionId": "session",
        "title": "Fix midnight streak reset", "agentId": "claude-code", "project": "habit-tracker", "repo": true,
      ]
      let answers: JSONValue = [
        "allow": ["optionId": "allow", "label": "Allow"], "deny": ["optionId": "deny", "label": "Deny"],
      ]
      func add(_ more: [String: JSONValue]) { json.merge(more) { _, new in new } }
      if let index = state.split(separator: "command-").first.flatMap({ Int($0) }) {
        add([
          "kind": "waiting", "count": 1, "sessionId": "bot", "body": .string("Run " + commands[index]),
          "actionKind": "execute", "requestId": "r", "actions": answers,
        ])
        if index == 0 { add(["caution": "Everyone in the repository will see it"]) }
      }
      switch state {
      case "push", "one":
        add([
          "kind": "waiting", "count": state == "push" ? 5 : 1, "ask": "The agent says: Push a branch to GitHub",
          "body": "Run git push -u origin fix/streak-reset", "actionKind": "execute", "requestId": "r",
          "actions": answers,
          "caution": "Everyone in the repository will see it",
        ])
      case "bot", "one-bot":
        add([
          "kind": "waiting", "count": state == "bot" ? 5 : 1, "sessionId": "bot", "ask": "Let Dev change habits-web?",
          "body": "To run the flaky test in a loop and fix it", "requestId": "r", "actions": answers, "project": .null,
        ])
      case "question":
        add([
          "kind": "waiting", "count": 1, "title": "Weekly habit grid view", "body": "What should a week start on?",
          "actionKind": "question", "requestId": "r",
          "quickOptions": [
            "target": "question", "total": 5, "questionCount": 1, "multiSelect": false,
            "items": [
              ["id": "0", "label": "Monday"], ["id": "1", "label": "Sunday"],
              ["id": "2", "label": "Follow the region"],
            ],
          ],
        ])
      case "destructive":
        add([
          "kind": "waiting", "count": 1, "title": "Free up space for the build", "agentId": "codex",
          "ask": "The agent says: Delete old build caches", "body": "Run rm -rf ~/builds/cache/2026-1[01]-*",
          "actionKind": "execute",
          "requestId": "r", "risk": "destructive", "denyOnly": ["optionId": "deny", "label": "Deny"],
        ])
      case "face":
        add([
          "kind": "waiting", "count": 2, "ask": "The agent says: Push a branch to GitHub",
          "body": "Run git push -u origin fix/streak-reset",
          "actionKind": "execute", "requestId": "r", "requireFaceIDToAllow": true,
          "denyOnly": ["optionId": "deny", "label": "Deny"],
        ])
      case "review":
        add([
          "kind": "waiting", "count": 1, "title": "Fix the reminder drift", "body": "The design is ready for you",
          "actionKind": "review",
        ])
      case "hidden":
        json = json.filter { ["v", "host", "hostName", "at", "tag"].contains($0.key) };
        add(["kind": "waiting", "count": 5, "redacted": true])
      case "feedback":
        add([
          "kind": "feedback", "tone": "allow", "title": "Allowed once", "body": "git push -u origin fix/streak-reset",
          "feedbackPill": "Sent", "feedbackSubnote": "4 more waiting…",
        ])
      case "feedback-sending":
        add([
          "kind": "feedback", "tone": "sending", "title": "Allowing…", "body": "git push -u origin fix/streak-reset",
        ])
      case "feedback-gone":
        add([
          "kind": "feedback", "tone": "gone", "title": "Already answered or withdrawn",
          "body": "git push -u origin fix/streak-reset",
        ])
      case "command-60-clear":
        add([
          "kind": "waiting", "count": 1, "sessionId": "bot", "body": .string("Run " + commands[0]),
          "actionKind": "execute", "requestId": "r", "actions": answers,
        ])
      case "running":
        add([
          "kind": "running", "title": "JSON flag for habits report", "turnStartedAt": .double(now - 728_000),
          "plan": ["done": 2, "total": 5, "current": "Run the test suite"],
        ])
      case "running-plain": add(["kind": "running", "turnStartedAt": .double(now - 728_000)])
      case "running-many":
        add([
          "kind": "running", "title": "JSON flag for habits report", "turnStartedAt": .double(now - 728_000),
          "body": "pnpm test streak", "runningCount": 4,
        ])
      case "running-bot":
        add([
          "kind": "running", "sessionId": "bot", "turnStartedAt": .double(now - 728_000), "project": .null,
          "body": "Reading the failing run",
        ])
      case "running-hidden":
        json = json.filter { ["v", "host", "hostName", "at", "tag", "sessionId"].contains($0.key) };
        add(["kind": "running", "runningCount": 2, "redacted": true])
      case "ended", "bot-ended":
        add([
          "kind": "turn-ended", "title": "JSON flag for habits report", "body": "The report prints JSON now",
          "workedMs": 1_080_000, "changedFiles": 4, "pullRequest": 215,
        ])
        if state == "bot-ended" {
          add(["sessionId": "bot", "body": "The flaky test is fixed. It ran 200 times without failing."])
        }
      case "background", "background-bot":
        add([
          "kind": "turn-ended", "title": "JSON flag for habits report", "body": "The report prints JSON now",
          "backgroundTasks": 2,
        ])
        if state == "background-bot" { add(["sessionId": "bot", "backgroundTasks": 1]) }
      case "background-open": add(["kind": "turn-ended", "waitsOnBackground": true])
      case "background-hidden":
        json = json.filter { ["v", "host", "hostName", "at", "tag", "sessionId"].contains($0.key) };
        add(["kind": "turn-ended", "backgroundTasks": 2, "redacted": true])
      case "error":
        add(["kind": "error", "title": "Speed up the sync job", "agentId": "codex", "body": "the disk is full"])
      case "limit":
        add([
          "kind": "limit", "agentId": "codex", "planLabel": "Codex", "label": "5 hours", "pausedSessions": 2,
          "resetsAt": .double(now + 1_440_000),
        ])
      case "paused": add(["kind": "running"])
      default: if !state.hasPrefix("command-") { return nil }
      }
      var shown = LiveShown(
        shown: LiveActivityShown(PushContent.unsealed(.object(json))), isStale: state == "paused")
      shown.localPlatform = "macOS"
      if shown.url == nil { shown.url = CardLink.home }
      return shown
    }

    static let follows: [(FollowAttributes, FollowState)] = {
      let since = Date.now.addingTimeInterval(-728)
      return [
        (
          FollowAttributes(subject: .bot(hostId: "sample-mac", botId: "dev"), name: "Dev", hostName: "MacBook Pro"),
          FollowState(
            phase: .working, count: 2, since: since,
            lines: [
              .init(id: "1", title: "Fix the flaky streak test", detail: "habits-web", agentId: "claude-code"),
              .init(id: "2", title: "CSV output for the report", detail: "habit-tracker", agentId: "claude-code"),
            ])
        ),
        (
          FollowAttributes(
            subject: .project(hostId: "sample-mac", path: "~/habit-tracker"), name: "habit-tracker", isRepo: true),
          FollowState(
            phase: .working, count: 3, since: since,
            lines: [
              .init(id: "1", title: "JSON flag for habits report", agentId: "claude-code", done: 3, total: 5),
              .init(
                id: "2", title: "Export shortcut", steps: [.done, .done, .done, .running, .notReached, .notReached]),
              .init(id: "3", title: "CSV output for the report", faceKey: "sample-mac/dev"),
            ])
        ),
        (
          FollowAttributes(
            subject: .session(hostId: "sample-mac", sessionId: "s"), name: "JSON flag for habits report",
            agentId: "claude-code", projectName: "habit-tracker", isRepo: true, hostName: "MacBook Pro",
            platform: "macOS"),
          FollowState(phase: .working, line: "Run the test suite", count: 1, since: since, done: 2, total: 5)
        ),
        (
          FollowAttributes(
            subject: .session(hostId: "sample-mac", sessionId: "d"), name: "Weekly habit grid view", agentId: "codex",
            projectName: "habit-tracker", isRepo: true),
          FollowState(
            phase: .done, line: "Done. The report prints JSON now", files: 4, added: 86, removed: 19, pullRequest: 208)
        ),
        (
          FollowAttributes(
            subject: .session(hostId: "sample-mac", sessionId: "b"), name: "Speed up the sync job", agentId: "codex",
            projectName: "notes-api", isRepo: true, hostName: "MacBook Pro", platform: "macOS"),
          FollowState(phase: .background, count: 2)
        ),
        (
          FollowAttributes(subject: .project(hostId: "sample-mac", path: "~/relay-node"), name: "relay-node"),
          FollowState(phase: .done, line: "All 3 are done. 2 pull requests to read.")
        ),
      ]
    }()
  }
#endif
