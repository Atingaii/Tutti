#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// The Bots on made-up data: `-KettuGallery bots` is three computers with a Bot in each state a
  /// Bot can be in, `-KettuGallery bots-empty` none. The whole-app demo takes its Bots from here.
  /// `-KettuBotsAsk YES` has Dev ask for a project instead of working on, and `-KettuBotsAsk work`
  /// pass on what a work session of its asks, after a question answered before.
  /// `-KettuBotsLong YES` gives Dev's main chat earlier turns, so it scrolls.
  /// `-KettuBotsMany YES` gives Dev sixteen more chats, most with long names; with `asks`, an old
  /// one waits for the user.
  /// `-KettuBotsExternal YES` adds Bots whose assistants live in accounts at Muse, cue and dots, and
  /// `-KettuBotsExternal away` has those accounts signed out, out of reach and paused. With `ask` Muse
  /// waits for an approval and dots for one in its own app, and with `handoff` Dev asks to hand Muse
  /// a job. `-KettuBotsConnect duplicate` and `failed` end a sign-in that way.
  /// `-KettuBotsMacs YES` makes every computer a Mac, whose marks are told apart by dots.
  enum BotsGallery {
    static var page: String? {
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return ["bots", "bots-empty"].contains(name) ? name : nil
    }

    static var isOn: Bool { page != nil }

    static func hosts() -> [HostModel] {
      let empty = page == "bots-empty"
      let infos = [
        HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
        HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
        HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows", version: "0.2.3"),
      ]
      let macs = UserDefaults.standard.bool(forKey: "KettuBotsMacs")
      return zip(infos, BotsFixture.Computer.allCases).map { info, computer in
        var info = info
        if macs { info.system = "macOS" }
        return HostModel(
          info: info, channel: BotsGalleryChannel(computer: computer, empty: empty, base: ComputersGallery.answers()))
      }
    }
  }

  extension BotsGallery {
    /// What the offline computer had sent, for the demo that answers from one table.
    static var studio: [String: JSONValue] {
      var fixture = BotsFixture(computer: .studio, empty: false)
      var answers: [String: JSONValue] = [:]
      for method in ["bots.list", "sessions.list"] { answers[method] = try? fixture.answer(method, [:]) }
      for (id, thread) in fixture.threads { answers["sessions.open#\(id)"] = thread }
      return answers
    }
  }

  /// One computer's Bots, with what is changed on them kept while the app runs.
  private final class BotsGalleryChannel: HostChannel {
    private let base: [String: JSONValue]
    private let state: Mutex<BotsFixture>
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation

    init(computer: BotsFixture.Computer, empty: Bool, base: [String: JSONValue]) {
      self.base = base
      state = Mutex(BotsFixture(computer: computer, empty: empty))
      (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      events.yield(.state(.connected))
      if computer == .studio {
        // It keeps the lists it sent before it went away.
        Task { [events] in
          try? await Task.sleep(for: .seconds(1.5))
          events.yield(.state(.hostOffline(since: Date(timeIntervalSinceNow: -3 * 86_400))))
        }
      }
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      if method == "bots.externalConnect" { return signIn(params) }
      if let answer = try state.withLock({ try $0.answer(method, params) }) { return answer }
      if let answer = base[method] { return answer }
      throw HostRequestError(code: "unknown_method", message: method)
    }
  }

  extension BotsGalleryChannel {
    /// A sign-in that takes a few seconds, as if the user went to the computer for it.
    private func signIn(_ params: JSONValue) -> JSONValue {
      let id = "connect-\(UUID().uuidString)"
      state.withLock { $0.signIns[id] = ["connectId": .string(id), "phase": "preparing", "percent": nil] }
      Task { [self] in
        for (seconds, step) in BotsFixture.signInSteps(params) {
          try? await Task.sleep(for: .seconds(seconds))
          let phase = state.withLock { $0.signIn(id, step, params) }
          guard case .object(let fields) = phase else { return }
          events.yield(.event(["type": "bot.externalConnect", "state": .object(fields)]))
          if let botId = fields["botId"]?.stringValue, let bot = state.withLock({ $0.encoded(botId) }) {
            events.yield(.event(["type": "bot.changed", "bot": bot]))
          }
        }
      }
      return ["connectId": .string(id)]
    }
  }

  // Made-up people, projects and paths under /Users/me.
  nonisolated struct BotsFixture {
    nonisolated enum Computer: CaseIterable { case mac, box, studio }

    let now = Date.now.timeIntervalSince1970 * 1000
    static let minute = 60_000.0
    static let hour = 3_600_000.0
    static let day = 86_400_000.0
    static let telegram = "plugin:telegram-bot:telegram"
    static let discord = "plugin:discord-bot:discord"
    static let github = "plugin:github-bot:github"

    let computer: Computer
    var bots: [BotView] = []
    var requests: [BotRequest] = []
    var channels: [BotChannelView] = []
    var sessions: [JSONValue] = []
    var threads: [String: JSONValue] = [:]
    var asked: [String: JSONValue] = [:]
    var memories: [String: [MemoryEntry]] = [:]
    var proposals: [String: [BotMemoryProposal]] = [:]
    var routines: [JSONValue] = []
    var signIns: [String: JSONValue] = [:]

    init(computer: Computer, empty: Bool) {
      self.computer = computer
      channels = Self.channels(now)
      guard !empty else { return }
      switch computer {
      case .mac: mac()
      case .box: box()
      case .studio: studio()
      }
    }

    // MARK: Answers

    mutating func answer(_ method: String, _ params: JSONValue) throws -> JSONValue? {
      let botId = params["botId"]?.stringValue ?? ""
      let sessionId = params["sessionId"]?.stringValue ?? ""
      let index = bots.firstIndex { $0.id == botId }
      switch method {
      case "bots.list":
        return [
          "bots": try JSONValue(encoding: bots), "requests": try JSONValue(encoding: requests),
          "channels": try JSONValue(encoding: channels),
        ]
      case "bots.get":
        guard let index else { throw HostRequestError(code: "not_found", message: botId) }
        return try JSONValue(encoding: bots[index])
      case "bots.channelsList": return try JSONValue(encoding: channels)
      case "bots.externalOptions", "bots.externalConnectState", "bots.externalConnectCancel",
        "bots.externalConversations", "bots.externalOpen", "bots.externalUpdate", "bots.externalRetry":
        return try external(method, params, at: index)
      case "bots.listTargets": return ["targets": try JSONValue(encoding: Self.targets)]
      case "bots.readAvatar": return .null
      case "bots.checkFolder":
        // Folders under the home folder are there, any other is not.
        let path = params["path"]?.stringValue ?? ""
        guard path.hasPrefix("~/") else {
          return ["ok": false, "path": .string(path), "reason": "There is no folder at this path."]
        }
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return ["ok": true, "path": .string("/Users/me/\(path.dropFirst(2))"), "name": .string(name)]
      case "bots.setPaused":
        guard let index else { return .null }
        let paused = params["paused"]?.boolValue ?? false
        bots[index].paused = paused
        bots[index].status = paused ? .paused : bots[index].activeCount > 0 ? .running : .idle
        return try JSONValue(encoding: bots[index])
      case "bots.update":
        guard let index, case .object(let changes)? = params["changes"],
          case .object(var fields) = try JSONValue(encoding: bots[index])
        else { return .null }
        fields.merge(changes) { _, new in new }
        bots[index] = try JSONValue.object(fields).decode(as: BotView.self)
        return .object(fields)
      case "bots.create":
        var bot = BotView(
          id: "b-new\(bots.count)", name: params["name"]?.stringValue ?? "Bot",
          handle: params["handle"]?.stringValue ?? "bot")
        if case .object(var fields) = try JSONValue(encoding: bot), case .object(let given) = params {
          fields.merge(given) { _, new in new }
          bot = (try? JSONValue.object(fields).decode(as: BotView.self)) ?? bot
        }
        bot.createdAt = now
        bots.append(bot)
        return try JSONValue(encoding: bot)
      case "bots.delete":
        bots.removeAll { $0.id == botId }
        return ["ok": true]
      case "bots.newChat":
        guard let index else { return .null }
        let chat = BotChat(id: "c-new\(bots[index].chats?.count ?? 0)", kind: .user, createdAt: now, updatedAt: now)
        bots[index].chats?.append(chat)
        return try JSONValue(encoding: BotNewChatResult(chatId: chat.id, bot: bots[index]))
      case "bots.archiveChat", "bots.restoreChat", "bots.renameChat", "bots.setDefaultChat", "bots.deleteChat":
        guard let index, let id = params["chatId"]?.stringValue,
          let at = bots[index].chats?.firstIndex(where: { $0.id == id })
        else { return .null }
        switch method {
        case "bots.archiveChat": bots[index].chats?[at].archived = true
        case "bots.restoreChat": bots[index].chats?[at].archived = false
        case "bots.renameChat":
          let nextTitle = (params["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
          bots[index].chats?[at].title = nextTitle
          bots[index].chats?[at].titleManuallySet = nextTitle.isEmpty ? nil : true
        case "bots.setDefaultChat": bots[index].defaultChatId = id
        default: bots[index].chats?.remove(at: at)
        }
        return try JSONValue(encoding: bots[index])
      case "bots.spaceList": return try JSONValue(encoding: Self.space(botId, now))
      case "bots.workspaceRead":
        return [
          "path": params["path"] ?? "weekly-2026-49.md",
          "content": .string("# Week 49\n\n- The report prints CSV\n- The week view is ready to look at\n"),
          "truncated": false, "size": 74, "binary": false,
        ]
      case "bots.workspaceClean": return ["removed": 1]
      case "bots.memoryProposals": return try JSONValue(encoding: proposals[botId] ?? [])
      case "bots.answerMemoryProposal":
        proposals[botId] = []
        return ["ok": true]
      case "memory.overview":
        return ["enabled": true, "global": [], "projects": [], "importable": 0]
      case "memory.list", "memory.query":
        let id = params["scope"]?["botId"]?.stringValue ?? params["scope"]?["bot"]?.stringValue ?? "b-dev"
        let entries = memories[id] ?? []
        guard method == "memory.query" else { return try JSONValue(encoding: entries) }
        return try JSONValue(encoding: MemoryListResult(items: entries, total: entries.count))
      case "bots.channelPairStart":
        return ["code": "482917", "expiresAt": .double(now + 5 * Self.minute)]
      case "bots.channelTest": return ["ok": true, "label": "Connected"]
      case "bots.webhookUpdate":
        guard let index, let id = params["webhookId"]?.stringValue,
          let at = bots[index].webhooks?.firstIndex(where: { $0.id == id })
        else { return .null }
        if let on = params["changes"]?["enabled"]?.boolValue ?? params["enabled"]?.boolValue {
          bots[index].webhooks?[at].enabled = on
        }
        return try JSONValue(encoding: bots[index].webhooks?[at])
      case "bots.cancelRequest", "bots.moveToFront", "bots.retryPending", "bots.moveRequest":
        guard let at = requests.firstIndex(where: { $0.id == params["requestId"]?.stringValue }) else { return .null }
        if method == "bots.cancelRequest" { requests[at].status = .cancelled }
        return try JSONValue(encoding: requests[at])
      case "bots.archiveRequests", "bots.unarchiveRequests":
        guard case .array(let ids)? = params["requestIds"] else { return .null }
        let wanted = Set(ids.compactMap(\.stringValue))
        for at in requests.indices where wanted.contains(requests[at].id) {
          requests[at].archivedAt = method == "bots.archiveRequests" ? now : nil
        }
        return try JSONValue(encoding: requests.filter { wanted.contains($0.id) })
      case "bots.dispatch":
        let request = BotRequest(
          id: "q-new\(requests.count)", botId: botId, title: params["title"]?.stringValue ?? "",
          prompt: params["prompt"]?.stringValue ?? "", targetHostName: "MacBook Pro",
          projectPath: params["projectPath"]?.stringValue ?? "", projectName: "habit-tracker", status: .running,
          createdAt: now, updatedAt: now, startedAt: now)
        requests.append(request)
        return try JSONValue(encoding: request)
      case "sessions.list": return .array(sessions)
      case "sessions.open":
        guard let thread = threads[sessionId] else { return nil }
        return thread
      case "sessions.requests": return asked[sessionId]
      case "sessions.watch", "sessions.unwatch", "sessions.markRead":
        return threads[sessionId] == nil ? nil : .null
      case "routines.list": return ["routines": .array(routines), "problem": nil]
      case "projects.list":
        return .array(
          ["habit-tracker", "notes-api", "habits-ios"].map {
            [
              "path": .string("/Users/me/Dev/\($0)"), "name": .string($0), "missing": false,
              "lastOpenedAt": .double(now - Self.minute),
            ]
          })
      case "agents.options":
        return [
          [
            "agentId": "claude-code", "config": Self.config, "levels": [:], "remembered": [:], "defaults": [:],
            "observedAt": 0,
          ],
          [
            "agentId": "codex", "config": Self.codex, "levels": [:], "remembered": [:], "defaults": [:],
            "observedAt": 0,
          ],
        ]
      default: return nil
      }
    }

    // MARK: Computers

    private mutating func mac() {
      let asks = Self.passesOn || UserDefaults.standard.bool(forKey: "KettuBotsAsk")
      let projects: [BotGrant] = [
        .project(
          hostId: nil, hostName: nil, path: "/Users/me/Dev/habit-tracker", name: "habit-tracker", level: .commands),
        .project(hostId: nil, hostName: nil, path: "/Users/me/Dev/notes-api", name: "notes-api", level: .commands),
        .folder(hostId: nil, hostName: nil, path: "/Users/me/Documents/Research", name: "Research", level: .read),
        .computer(hostId: "gallery-box", hostName: "build-box", level: .read),
        .ssh(serverId: "staging", name: "staging", level: .read),
        .ssh(serverId: "prod-web", name: "prod-web", level: .exec),
        .mcpTool(server: "github", tool: "list_issues"),
      ]
      let chats = [
        BotChat(id: "main", kind: .main, sessionId: "s-dev", updatedAt: now - Self.minute),
        BotChat(id: "c-widget", kind: .user, sessionId: "s-widget", title: "Widget ideas", updatedAt: now - Self.hour),
        BotChat(
          id: "c-streak", kind: .user, sessionId: "s-streak", title: "Streak bug triage", updatedAt: now - Self.day),
        BotChat(
          id: "c-tg", kind: .channel, sessionId: "s-tg", updatedAt: now - 26 * Self.hour,
          channel: BotChatChannel(channelKey: Self.telegram, chatId: "42", chatTitle: "Sam", direct: true)),
        BotChat(
          id: "c-a1", kind: .user, sessionId: "s-a1", title: "Name the app", archived: true,
          updatedAt: now - 9 * Self.day),
        BotChat(
          id: "c-a2", kind: .user, sessionId: "s-a2", title: "0.3 checklist", archived: true,
          updatedAt: now - 15 * Self.day),
      ]
      let many = Self.many.enumerated().map { index, title in
        BotChat(
          id: "c-m\(index)", kind: .user, sessionId: "s-m\(index)", title: title,
          updatedAt: now - Double(index + 2) * 5 * Self.hour)
      }
      bots = [
        BotView(
          id: "b-dev", name: "Dev", handle: "dev", description: "Ships code",
          avatar: .preset(preset: .fox, palette: .fox), model: "claude-opus-5-5", effort: "high", grants: projects,
          limits: BotLimits(maxConcurrent: 3, maxDaily: 20, timeLimitMinutes: 60, maxUnattendedRounds: 3),
          channels: [
            Self.telegram: BotChannelBinding(enabled: true, replyMode: "auto", maxLevel: .commands),
            Self.discord: BotChannelBinding(enabled: true, replyMode: "review_first", maxLevel: .read),
          ],
          webhooks: [
            BotWebhook(
              id: "w-ci", name: "CI failed", instruction: "Find out why the build failed and fix it on a branch.",
              maxLevel: .commands, createdAt: now - 20 * Self.day),
            BotWebhook(
              id: "w-crash", name: "Crash report", instruction: "Group it with what we know and tell me if it is new.",
              maxLevel: .read, enabled: false, authMode: .token, createdAt: now - 6 * Self.day),
          ],
          defaultChatId: "main", chats: chats + many, chatLevel: .commands, notify: BotNotify(),
          collab: BotCollab(acceptHandoffs: true), roleChangedAt: now - 2 * Self.day, createdAt: now - 60 * Self.day,
          updatedAt: now,
          roleMarkdown: """
            # Role
            Split work into jobs, hand each to a session, and report back here in a few lines.

            ## Handing in code
            - Open every pull request to dev, never to main.
            - Run the tests before you say it is done.
            """,
          status: asks ? .needsYou : .running, activeCount: 2, needsYouCount: asks ? 1 : 0, todayCount: 3,
          memoryCount: 4, lastActivityAt: now, webhookBaseUrl: "https://hooks.example.com/dev",
          webhookDeliveries: [
            BotWebhookDelivery(
              id: "d-1", webhookId: "w-ci", at: now - 2 * Self.hour, status: .accepted, outcome: .opened),
            BotWebhookDelivery(
              id: "d-2", webhookId: "w-ci", at: now - 5 * Self.hour, status: .rateLimited, reason: "Too many calls"),
          ],
          handoffs: [
            BotHandoffView(
              id: "h-1", fromBotId: "b-dev", toBotId: "b-argus", title: "Read the week view", status: .completed,
              createdAt: now - 3 * Self.hour, endedAt: now - 2 * Self.hour)
          ],
          grantAsks: asks
            ? [
              BotGrantAsk(
                sessionId: "s-dev", entryId: "e-ask", projectName: "habits-web", hostName: "build-box",
                level: .commands,
                expiresAt: now + 24 * Self.minute)
            ] : nil),
        bot("b-argus", "Argus", .owl, .indigo, agent: "codex", model: "gpt-5.5", chat: "s-argus"),
        bot("b-atlas", "Atlas", .penguin, .cyan, chat: "s-atlas"),
        bot("b-nova", "Nova", .rabbit, .amber, chat: nil),
      ]
      addExternal()
      requests = Self.requests(now, asks: asks)
      proposals["b-dev"] = [
        BotMemoryProposal(
          sessionId: "s-tg", entryId: "p-1", title: "Keep group replies under 5 lines",
          description: "Alex asked in #habits. It came from someone else, so it waits for you.", createdAt: now)
      ]
      memories["b-dev"] = Self.memories(now)
      routines = Self.routines(now)
      let handsOver = Self.externalMode == "handoff"
      add(
        "s-dev", "Main chat", bot: bots[0], working: !handsOver, asks: asks || handsOver,
        entries: handsOver ? handingOver() : earlier() + dev(asks: asks))
      add(
        "s-widget", "Widget ideas", bot: bots[0], unread: true,
        entries: [
          said("Think about a home screen widget in here. Tell me when there’s something to look at."),
          wrote(
            "Three layouts are ready to look at:\n\n1. One habit, with its streak.\n2. Today’s habits, ticked off in place.\n3. The week as a grid.\n\nI’d start with the second: it saves opening the app. Which one do you want to try?"
          ),
        ])
      for (index, title) in Self.many.enumerated() {
        add(
          "s-m\(index)", title, bot: bots[0], unread: index == 8, asks: index == 11 && Self.manyAsks,
          entries: [said(title), wrote("That is done, and the notes are in the workspace.")])
      }
      add(
        "s-streak", "Streak bug triage", bot: bots[0],
        entries: [
          said("Why does the streak drop on Mondays?"),
          wrote("The week starts on Sunday in the count and on Monday in the view. I’d count days, not weeks."),
        ])
      add(
        "s-tg", "Sam", bot: bots[0],
        entries: [
          said("Is the build green?"), wrote("Yes, since 9:40."),
        ])
      add(
        "s-argus", "Main chat", bot: bots[1],
        entries: [
          wrote("Sunday’s sweep is green. Nothing for you to read."),
          said("Sweep the open pull requests every night. Only tell me what I have to read."),
          wrote("I will. It runs at 3:00, and the summary lands here."),
          wrote(
            "Nightly sweep is green. Two pull requests are ready for you to read:\n\n- [#208 Weekly habit grid view](https://github.com/acme/habit-tracker/pull/208)\n- [#211 Tidy the settings screen](https://github.com/acme/habit-tracker/pull/211)\n\n#208 changes what a week starts on, so read that one first.",
            after: 9 * Self.hour),
        ])
      add(
        "s-atlas", "Main chat", bot: bots[2],
        entries: [
          wrote(
            "I compared the three pricing layouts. The one with a single plan up front reads fastest; the other two make people compare before they know what the app is."
          ),
          said("Keep the pricing notes in memory, we will need them for the 0.4 page."),
          wrote("Kept. I’ll bring them up when you start on 0.4."),
        ])
      for (id, title, project, step) in [
        ("s-csv", "CSV output for the report", "habit-tracker", "Running the tests"),
        ("s-notes", "Draft the 0.0.11 release notes", "", "Reading the merged PRs"),
      ] {
        var row = summary(id, title, bot: bots[0], role: "work", working: true)
        row["projectPath"] = .string("/Users/me/Dev/\(project.isEmpty ? "habit-tracker" : project)")
        row["plan"] = [
          "done": id == "s-csv" ? 2 : 0, "total": id == "s-csv" ? 5 : 3,
          "current": ["index": id == "s-csv" ? 2 : 0, "text": .string(step)],
        ]
        sessions.append(.object(row))
      }
    }

    private mutating func box() {
      bots = [bot("b-ops", "Ops", .turtle, .slate, chat: "s-ops")]
      bots[0].status = .running
      bots[0].activeCount = 1
      add(
        "s-ops", "Main chat", bot: bots[0], working: true,
        entries: [
          said("Staging says its certificate has expired."),
          wrote(
            "It renewed at 18:02, but the API still serves the old one. I’m renewing it once more and restarting the staging API after that."
          ),
        ])
    }

    private mutating func studio() {
      bots = [bot("b-scout", "Scout", .lion, .rose, chat: "s-scout")]
      add(
        "s-scout", "Main chat", bot: bots[0],
        entries: [
          said("Look for a smaller charting library."),
          wrote("Two are worth a try. I’ll build the same chart with both and compare the size."),
        ])
    }

    private func bot(
      _ id: String, _ name: String, _ preset: BotAvatarPreset, _ palette: BotAvatarPalette,
      agent: String = "claude-code", model: String = "claude-opus-5-5", chat: String?
    ) -> BotView {
      BotView(
        id: id, name: name, handle: name.lowercased(), avatar: .preset(preset: preset, palette: palette),
        agentId: agent,
        model: model, effort: "high",
        grants: [
          .project(
            hostId: nil, hostName: nil, path: "/Users/me/Dev/habit-tracker", name: "habit-tracker", level: .commands)
        ],
        defaultChatId: "main", chats: [BotChat(id: "main", kind: .main, sessionId: chat, updatedAt: now - Self.hour)],
        createdAt: now - 30 * Self.day, updatedAt: now - Self.hour,
        roleMarkdown: "Split work into jobs, hand each to a session, and report back here.", lastActivityAt: now)
    }

    /// The names of the chats `-KettuBotsMany` adds.
    private static var many: [String] {
      guard manyAsks || UserDefaults.standard.bool(forKey: "KettuBotsMany") else { return [] }
      return [
        "Week view 2.1.1 | keep the grid aligned when a habit starts in the middle of the week",
        "CSV export, second try: one row for each day, with notes and time zones", "Sticker ideas",
        "Reminder sounds that fade in, and a quiet mode for the night (v1.4.2)",
        "Sync two phones over the local network without an account", "Year in review",
        "Compare the old and the new onboarding", "Move the settings page to the new form parts, one card at a time",
        "Crash on launch after a restore from a backup made on an older system", "DNS notes",
        "习惯小组件 v2.0.71 | 修复跨时区后连续天数与提醒时间不一致的问题", "Release notes for 0.3, short and long version",
        "Battery use of the widget while the screen is always on", "Icon colors", "把导出的表格改成每天一行，并带上备注",
        "Translate the store page and check every screenshot again",
      ]
    }

    private static var manyAsks: Bool { UserDefaults.standard.string(forKey: "KettuBotsMany") == "asks" }

    // MARK: Threads

    /// Turns before the ones on screen, so the chat has something to scroll.
    private func earlier() -> [JSONValue] {
      guard UserDefaults.standard.bool(forKey: "KettuBotsLong") else { return [] }
      return (180..<192).flatMap { number in
        [
          said("Take #\(number) next. Tell me what changed before you open a pull request."),
          wrote(
            "#\(number) is done on a branch of its own.\n\n- The streak counts days, not weeks, so a late Sunday no longer breaks it.\n- The export writes one row for each day, with the habit’s name first.\n- Two tests cover a change of time zone.\n\nNothing else in the app reads that count, so I left the widget as it is. Shall I open the pull request?"
          ),
        ]
      }
    }

    func said(_ text: String) -> JSONValue {
      ["kind": "user", "id": .string("u-\(text.hashValue)"), "content": [["type": "text", "text": .string(text)]]]
    }

    func wrote(_ text: String, after: Double = 0) -> JSONValue {
      [
        "kind": "agent", "id": .string("a-\(text.hashValue)"), "markdown": .string(text), "attachments": [],
        "streaming": false,
      ]
    }

    /// Dev's own chat, up to the work it handed out or to what it asks for first.
    private func dev(asks: Bool) -> [JSONValue] {
      let past: [JSONValue] = [
        said("Where are we with 0.4?"),
        wrote(
          "Four of six are in. Left: the CSV export and the week view. Both have a session on them, and I’ll have the release notes ready in the morning."
        ),
        said("Good. Don’t merge the week view before I’ve seen it."),
        wrote("I won’t. It waits for you with screenshots, light and dark."),
        wrote(
          "Morning. The release notes for 0.4 are drafted, and the CSV export is one test away from done."),
        said("What did the nightly run find?"),
        wrote(
          "Two things. notes-api had a lint error, which I fixed and pushed to `fix/lint-imports`. habits-web has a streak test that fails about one run in ten; it needs a closer look."
        ),
        said("Fix the flaky streak test in habits-web and open a PR to dev."),
      ]
      if Self.passesOn { return past + [work(answered: true), wrote("Mondays it is."), work(answered: false)] }
      guard !asks else {
        return past + [
          wrote("On it. habits-web is on build-box and I can’t change anything there yet, so I’m asking you first."),
          access(outcome: .null),
        ]
      }
      let jobs = [
        BotReceiptJob(
          requestId: "q-streak", title: "Fix the flaky streak test", targetHostId: "gallery-box",
          targetHostName: "build-box", projectPath: "/srv/habits-web", projectName: "habits-web", sessionId: "s-flaky"),
        BotReceiptJob(
          requestId: "q-csv", title: "CSV output for the report", targetHostName: "MacBook Pro",
          projectPath: "/Users/me/Dev/habit-tracker", projectName: "habit-tracker", sessionId: "s-csv"),
      ]
      return past + [
        access(outcome: ["decision": "allow_once", "level": "commands"]),
        wrote("On it. I’m running the test in a loop to catch the failure."),
        [
          "kind": "bot_receipt", "id": "r-1", "botId": "b-dev",
          "jobs": (try? JSONValue(encoding: jobs)) ?? [],
        ],
        wrote("Both report back here. You can keep giving me things in the meantime."),
      ]
    }

    private static var passesOn: Bool { UserDefaults.standard.string(forKey: "KettuBotsAsk") == "work" }

    /// What the work session on the streak test asks through Dev: a question, answered, or a command.
    private func work(answered: Bool) -> JSONValue {
      let asked: JSONObject =
        answered
        ? [
          "id": "e-week", "toolTitle": "Ask", "toolKind": "other",
          "permission": [
            "requestId": "r-week", "options": [],
            "questions": [
              [
                "header": "Week start", "question": "Which day should the week start on?", "multiSelect": false,
                "allowsText": true, "secret": false, "options": [["label": "Monday"], ["label": "Sunday"]],
              ]
            ],
          ],
          "permissionResult": [
            "outcome": "answered", "optionId": "answer", "kind": "allow_once",
            "questions": [
              ["question": "Which day should the week start on?", "answered": true, "answer": "Monday"]
            ],
          ],
        ]
        : [
          "id": "e-work", "toolTitle": "Run npm test", "toolKind": "execute",
          "rawInput":
            "npm test -- streak --runInBand --repeat 200\nnode scripts/report.mjs --out report.json\ngit add report.json\ngit push origin fix/flaky-streak",
          "reason": "Runs the streak test 200 times, then pushes the fix.",
          "permission": [
            "requestId": "r-work",
            "options": [
              ["id": "allow-once", "name": "Allow once", "kind": "allow_once"],
              ["id": "reject-once", "name": "Deny", "kind": "reject_once"],
            ],
          ],
        ]
      let from: JSONObject = [
        "kind": "bot_work_request", "workSessionId": "s-flaky", "workSessionTitle": "Fix the flaky streak test",
        "workAgentId": "claude-code", "workHostId": "gallery-box", "workHostName": "build-box", "locations": [],
      ]
      return .object(from.merging(asked) { $1 })
    }

    private func access(outcome: JSONValue) -> JSONValue {
      [
        "kind": "bot_target_access", "id": "e-ask", "botId": "b-dev", "botName": "Dev", "botHandle": "dev",
        "hostId": "gallery-box", "hostName": "build-box", "platform": "linux", "online": true,
        "alreadyAuthorizedHost": false, "requestedProjectPath": "/srv/habits-web", "requestedProjectName": "habits-web",
        "availableProjects": [["path": "/srv/habits-web", "name": "habits-web"]], "existingProjects": [],
        "reason": "I need to run the test in a loop and change `streak.test.ts`.", "level": "commands",
        "expiresAt": .double(now + 24 * Self.minute), "outcome": outcome,
      ]
    }

    mutating func add(
      _ id: String, _ title: String, bot: BotView, working: Bool = false, unread: Bool = false, asks: Bool = false,
      entries: [JSONValue]
    ) {
      var row = summary(id, title, bot: bot, role: "main", working: working)
      if unread { row["attention"] = "unread" }
      if bot.isExternal, let said = entries.last(where: { $0["kind"]?.stringValue == "agent" })?["markdown"] {
        row["lastTurn"] = ["reason": "end_turn", "endedAt": .double(bot.lastActivityAt ?? now), "summary": said]
      }
      if asks {
        row["attention"] = "permission"
        row["permissionCount"] = 1
        asked[id] = ["entries": .array(Array(entries.suffix(1))), "askedAt": [:], "suggestions": []]
      }
      sessions.append(.object(row))
      threads[id] = [
        "session": [
          "id": .string(id), "agentId": .string(bot.agentId), "projectPath": "/Users/me/.kettu/bots",
          "acpSessionId": nil, "status": "ready", "title": .string(title),
          "config": bot.agentId == "codex" ? Self.codex : Self.config,
          "usage": nil, "error": nil, "turnStartedAt": nil, "turnStartUsed": nil,
          "createdAt": .double(now - Self.day), "updatedAt": .double(now - Self.minute), "parentId": nil,
          "origin": "bot_main", "bot": row["bot"] ?? .null, "routine": nil, "subagent": nil, "queue": [],
          "queuePaused": false, "commands": [],
        ],
        "entries": .array(id == "s-dev" ? entries + [Self.plan] : entries), "seq": 1, "older": nil, "plan": nil,
      ]
    }

    private static let plan: JSONValue = [
      "kind": "plan", "id": "e-plan",
      "items": .array(
        [
          ("Read the open issues", "completed"), ("Hand out the CSV export", "completed"),
          ("Fix the flaky streak test", "in_progress"), ("Draft the release notes", "pending"),
        ].map { ["content": .string($0.0), "priority": "medium", "status": .string($0.1)] }),
    ]

    private func summary(
      _ id: String, _ title: String, bot: BotView, role: String, working: Bool
    ) -> [String: JSONValue] {
      [
        "id": .string(id), "agentId": .string(bot.agentId), "projectPath": "/Users/me/.kettu/bots", "scratch": false,
        "title": .string(title), "status": role == "work" && working ? "running" : "ready", "attention": "none",
        "permissionCount": 0, "createdAt": .double(now - Self.day), "updatedAt": .double(now - Self.minute),
        "parentId": nil, "origin": .string("bot_\(role)"),
        "bot": [
          "botId": .string(bot.id), "role": .string(role), "botName": .string(bot.name),
          "botHandle": .string(bot.handle),
        ],
        "routine": nil, "task": nil, "description": nil, "missing": false, "branch": nil, "pr": nil, "prs": [],
        "cache": nil, "model": .string(bot.model ?? ""), "pinnedAt": nil, "archivedAt": nil, "acpSessionId": nil,
        "plan": nil, "turnStartedAt": role == "work" && working ? .double(now - 2 * Self.minute) : nil,
        "activity": nil, "phase": nil, "lastTurn": nil,
      ]
    }

    // MARK: Lists

    private static let config: JSONValue = [
      [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "claude-opus-5-5",
        "choices": [
          ["value": "claude-opus-5-5", "name": "Opus 5.5"], ["value": "claude-sonnet-5-5", "name": "Sonnet 5.5"],
        ],
      ],
      [
        "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
        "choices": [
          ["value": "low", "name": "Low"], ["value": "medium", "name": "Medium"], ["value": "high", "name": "High"],
        ],
      ],
    ]

    private static let codex: JSONValue = [
      [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "gpt-5.5",
        "choices": [["value": "gpt-5.5", "name": "GPT-5.5"]],
      ],
      [
        "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
        "choices": [["value": "medium", "name": "Medium"], ["value": "high", "name": "High"]],
      ],
    ]

    private static let targets = [
      BotHostTarget(
        name: "MacBook Pro", isSelf: true,
        projects: ["habit-tracker", "notes-api", "habits-ios", "pricing-site"].map {
          BotHostProject(path: "/Users/me/Dev/\($0)", name: $0)
        }),
      BotHostTarget(
        hostId: "gallery-box", name: "build-box", platform: "linux",
        projects: ["habits-web", "relay-node"].map { BotHostProject(path: "/srv/\($0)", name: $0) }),
      BotHostTarget(hostId: "gallery-studio", name: "Studio PC", platform: "win32", online: false),
    ]

    private static func channels(_ now: Double) -> [BotChannelView] {
      func channel(_ key: String, _ title: String, connections: [BotChannelConnectionView]? = nil) -> BotChannelView {
        let id = key.split(separator: ":").last.map(String.init) ?? key
        return BotChannelView(
          channelKey: key, pluginId: "\(id)-bot", pluginTitle: title, channelId: id, title: ["en": title],
          capabilities: BotChannelCapabilities(
            direct: true, group: true, pairing: true, replyModes: ["review_first", "auto", "kettu_only"]),
          state: connections == nil ? .off : .connected, mode: .connections,
          connection: BotChannelConnectionSpec(noun: ["en": "bot"]), connections: connections)
      }
      return [
        channel(
          telegram, "Telegram",
          connections: [
            BotChannelConnectionView(
              id: "k-tg", botId: "b-dev", identity: BotChannelIdentity(id: "1", label: "@dev_habits_bot"), active: true,
              state: .connected, connectedAt: now - 9 * day,
              owners: [BotChannelOwner(id: "42", label: "Sam", pairedAt: now - 9 * day)])
          ]),
        channel(
          discord, "Discord",
          connections: [
            BotChannelConnectionView(
              id: "k-dc", botId: "b-dev", identity: BotChannelIdentity(id: "2", label: "Dev#4821"), active: true,
              state: .connected, connectedAt: now - 4 * day,
              owners: [BotChannelOwner(id: "77", label: "sam", pairedAt: now - 4 * day)],
              groups: [
                BotChannelGroupView(chatId: "g1", title: "#habits", state: .joined, at: now - 4 * day, lastAt: now)
              ])
          ]),
        channel(github, "GitHub"),
        channel("plugin:wechat-bot:wechat", "WeChat"),
      ]
    }

    private static func requests(_ now: Double, asks: Bool) -> [BotRequest] {
      func job(
        _ id: String, _ title: String, _ status: BotRequestStatus, project: String = "habit-tracker", ago: Double = 1
      ) -> BotRequest {
        var request = BotRequest(id: id, botId: "b-dev", title: title, targetHostName: "MacBook Pro", status: status)
        request.projectPath = "/Users/me/Dev/\(project)"
        request.projectName = project
        request.createdAt = now - (ago + 1) * minute
        request.updatedAt = now - ago * minute
        if status == .running { request.startedAt = now - ago * minute }
        if status.isTerminal { request.endedAt = now - ago * minute }
        return request
      }
      var streak = job(
        "q-streak", "Fix the flaky streak test", asks ? .waitingUser : .running, project: "habits-web", ago: 0)
      streak.targetHostId = "gallery-box"
      streak.targetHostName = "build-box"
      if asks {
        streak.waitingTitle = "Wants to run npm test -- streak on build-box."
        streak.askedAt = now - 6 * minute
      }
      var csv = job("q-csv", "CSV output for the report", .running, ago: 2)
      csv.sessionId = "s-csv"
      csv.branch = "feat/report-csv"
      var notes = job("q-notes", "Draft the 0.0.11 release notes", .running)
      notes.sessionId = "s-notes"
      notes.workspace = true
      var triage = job("q-triage", "Morning triage", .queued)
      triage.source = BotRequestSource(kind: .routine)
      triage.waitsFor = "q-csv"
      var installer = job("q-win", "Rebuild the Windows installer", .waitingHost)
      installer.targetHostId = "gallery-studio"
      installer.targetHostName = "Studio PC"
      installer.targetPlatform = "win32"
      installer.waitingSince = now - hour
      var imports = job("q-imports", "Fix the import order in notes-api", .delivered, project: "notes-api", ago: 9)
      imports.delivery = BotDelivery(
        summary: "Sorted", steps: [BotDeliveryStep(kind: .merge, state: .done, pr: 212)], choice: .merge)
      var weekly = job("q-week", "Summarize this week’s changes", .delivered, ago: 14)
      weekly.summary = "Saved weekly-2026-49.md in Dev’s workspace"
      var streaks = job("q-what", "What changed in streaks?", .delivered, ago: 22)
      streaks.source = BotRequestSource(
        kind: .channel, channelKey: discord, channelTitle: "#habits", repliedAt: now - 22 * minute)
      var lint = job("q-lint", "Move the lint rules", .failed, project: "notes-api", ago: 40)
      lint.error = "The agent stopped: the branch is gone"
      let older = (1...5).map { index in
        job("q-old\(index)", "Older job \(index)", .delivered, ago: Double(index) * 24 * 60)
      }
      return [streak, csv, notes, triage, installer, imports, weekly, streaks, lint] + older
    }

    private static func memories(_ now: Double) -> [MemoryEntry] {
      func entry(
        _ id: String, _ title: String, _ words: String, days: Double, source: MemorySource = MemorySource()
      ) -> MemoryEntry {
        MemoryEntry(
          id: id, title: title, description: words, body: words, createdAt: now - days * day,
          updatedAt: now - days * day, source: source)
      }
      return [
        entry(
          "m-1", "Release notes format",
          "Flat bilingual notes, English first, then Chinese. One line per change, link the PR.",
          days: 2),
        entry(
          "m-2", "PRs always target dev", "Open every PR with --base dev; squash-merge once CI passes.", days: 3,
          source: MemorySource(sessionId: "s-dev")),
        entry(
          "m-3", "Streaks follow the user’s time zone",
          "A day ends at local midnight, never UTC; tests pin TZ to Asia/Tokyo and America/Denver.", days: 4,
          source: MemorySource(sessionId: "s-streak")),
        entry(
          "m-4", "Nightly run summary goes to Telegram",
          "Send the 3:00 run’s findings as one short message, links to PRs only.",
          days: 8, source: MemorySource(sessionId: "s-tg")),
        entry(
          "m-5", "One heavy build at a time", "Typecheck, build and test runs on MacBook Pro wait for each other.",
          days: 12,
          source: MemorySource(agentId: "claude-code")),
      ]
    }

    private static func space(_ botId: String, _ now: Double) -> BotSpaceList {
      func file(_ name: String, _ folder: String, _ size: Int64, days: Double) -> BotWorkspaceEntry {
        BotWorkspaceEntry(
          name: name, path: folder.isEmpty ? name : "\(folder)/\(name)", kind: .file, size: size,
          updatedAt: now - days * day)
      }
      guard botId == "b-dev" else { return BotSpaceList(botId: botId) }
      return BotSpaceList(
        botId: botId, displayPath: "~/.kettu/bots/dev", totalBytes: 1_530_000,
        notes: [
          file("weekly-2026-49.md", "", 4_100, days: 0), file("release-flow.md", "", 7_200, days: 2),
          file("module-map.md", "", 12_300, days: 5),
        ],
        inbox: [
          file("streak-bug.png", "inbox", 1_200_000, days: 0), file("crash-log-1206.txt", "inbox", 86_000, days: 2),
        ],
        temp: [file("bench-report.json", "tmp", 220_000, days: 0)])
    }

    private static func routines(_ now: Double) -> [JSONValue] {
      func routine(_ id: String, _ name: String, _ time: String, days: [Int], on: Bool, last: String?) -> JSONValue {
        [
          "id": .string(id), "name": .string(name), "prompt": .string(name), "agentId": "claude-code",
          "projectPath": "/Users/me/Dev/habit-tracker", "botId": "b-dev", "options": [],
          "trigger": [
            "kind": "schedule",
            "schedule": ["kind": "weekly", "days": .array(days.map(JSONValue.int)), "time": .string(time)],
          ],
          "scope": ["level": "read", "web": false], "timeLimitMinutes": 60, "enabled": .bool(on), "createdAt": 0,
          "updatedAt": 0, "checkedThrough": 0, "state": on ? "on" : "off",
          "nextRunAt": on ? .double(now + 11 * hour) : nil, "pause": nil, "activeRun": nil,
          "lastRun": last.map {
            [
              "id": .string("run-\(id)"), "routineId": .string(id), "trigger": "schedule",
              "scheduledFor": .double(now - 13 * hour), "count": 1, "status": .string($0), "reason": nil,
              "sessionId": nil, "startedAt": .double(now - 13 * hour), "endedAt": .double(now - 13 * hour + 4 * minute),
              "workingMs": .double(4 * minute), "stopReason": nil, "error": nil, "output": nil, "usage": nil,
              "changedFiles": [], "seen": true,
            ]
          } ?? .null,
          "unseen": ["failed": 0, "ended": 0], "sessions": 12,
        ]
      }
      return [
        routine("rt-1", "Nightly test sweep", "03:00", days: [0, 1, 2, 3, 4, 5, 6], on: true, last: "succeeded"),
        routine("rt-2", "Morning triage", "09:00", days: [1, 2, 3, 4, 5], on: true, last: "succeeded"),
        routine("rt-3", "Weekly summary", "17:00", days: [5], on: false, last: "failed"),
      ]
    }
  }
#endif
