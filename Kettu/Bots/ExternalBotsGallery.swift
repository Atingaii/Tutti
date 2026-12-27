#if DEBUG
  import Foundation
  import KettuKit

  // The made-up accounts at Muse, cue and dots of the Bots' gallery (`-KettuBotsExternal`).
  nonisolated extension BotsFixture {
    static var externalMode: String? {
      UserDefaults.standard.string(forKey: "KettuBotsExternal").flatMap { $0 == "NO" ? nil : $0 }
    }

    private func today(_ hour: Int, _ minute: Int) -> Double {
      let at = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
      return min(at.timeIntervalSince1970 * 1000, now)
    }

    mutating func addExternal() {
      guard let mode = Self.externalMode else { return }
      let away = mode == "away"
      let asks = mode == "ask"
      var muse = external(
        "b-muse", "Muse", .muse,
        chats: [
          BotChat(
            id: "main", kind: .main, sessionId: "s-muse", updatedAt: now - Self.minute,
            external: ExternalChatRef(id: "main")),
          BotChat(
            id: "c-fit", kind: .user, sessionId: "s-fit", title: "Workout plan", updatedAt: now - Self.hour,
            external: ExternalChatRef(id: "t-fit")),
          BotChat(
            id: "c-hotel", kind: .user, sessionId: "s-hotel", title: "Hotel near Hongqiao",
            updatedAt: now - 2 * Self.hour,
            external: ExternalChatRef(id: "t-hotel")),
        ])
      muse.external?.handoffAllowed = [.init(botId: "b-argus", at: today(9, 40))]
      muse.handoffs = [
        BotHandoffView(
          id: "h-m1", fromBotId: "b-dev", toBotId: "b-muse", title: "Book a hotel near Hongqiao", status: .completed,
          createdAt: today(9, 41), endedAt: today(9, 58), chatId: "c-hotel"),
        BotHandoffView(
          id: "h-m2", toBotId: "b-muse", title: "Find a train back on Saturday", status: .running,
          createdAt: today(10, 5),
          chatId: "c-hotel"),
      ]
      var work = external(
        "b-muse-work", "Muse Work", .muse, color: .violet,
        chats: [
          BotChat(id: "main", kind: .main, sessionId: "s-muse-work", updatedAt: now - Self.day)
        ])
      work.description = "The account for work"
      var dots = external(
        "b-dots", "dots", .dots,
        chats: [
          BotChat(id: "main", kind: .main, sessionId: "s-dots", updatedAt: now - 20 * Self.minute)
        ])
      var cue = external(
        "b-cue", "cue", .cue,
        chats: [
          BotChat(id: "main", kind: .main, sessionId: "s-cue", updatedAt: now - 3 * Self.hour)
        ])
      if away {
        muse.externalState?.state = .unreachable
        dots.externalState?.state = .signedOut
        cue.paused = true
        cue.status = .paused
      }
      if asks {
        muse.status = .needsYou
        muse.needsYouCount = 1
        dots.status = .needsYou
        dots.needsYouCount = 1
      }
      bots.insert(contentsOf: [muse, work, dots, cue], at: 1)

      let hotels: [JSONValue] = [
        said(
          "I’m in Shanghai on Friday. Find me a hotel close to Hongqiao.",
          ["external": ["provider": "muse"], "at": .double(today(9, 2))]),
        wrote("Three can be cancelled for free. The nearest is an 8 minute walk from the station, 680 yuan a night."),
      ]
      add(
        "s-muse", "Main chat", bot: muse, asks: asks,
        entries: asks
          ? hotels + [said("Book the nearest one."), payment]
          : hotels + [
            wrote(
              "The nearest one just dropped to 610 yuan, with two rooms left. Shall I book it now?",
              [
                "proactive": true, "at": .double(today(14, 20)),
              ])
          ])
      add(
        "s-fit", "Workout plan", bot: muse, unread: true,
        entries: [said("Three days a week, no gym."), wrote("Here is a first week. Tell me what hurts.")])
      add(
        "s-hotel", "Hotel near Hongqiao", bot: muse,
        entries: [
          said(
            "Book a hotel close to Hongqiao station, in on Friday, two nights, up to 800 yuan, free cancellation.",
            [
              "from": [
                "sessionId": "s-dev",
                "job": ["id": "h-m1", "botId": "b-dev", "name": "Dev", "agentId": "claude-code"],
              ], "at": .double(today(9, 41)),
            ]),
          wrote("I’ll book it and tell you when it is done."),
          wrote(
            "Booked: 610 yuan a night, and you can cancel for free until Thursday 18:00.",
            [
              "proactive": true, "at": .double(today(9, 58)),
            ]),
        ])
      add(
        "s-muse-work", "Main chat", bot: work,
        entries: [said("Update the weekly numbers."), wrote("The numbers are up to date.")])
      add(
        "s-dots", "Main chat", bot: dots,
        entries: asks
          ? [
            said("Sign me up for Saturday’s hike."),
            wrote("The form is filled in. You confirm it once before I send it."),
            [
              "kind": "notice", "id": "n-there", "severity": "warning", "title": "Send the form", "description": nil,
              "answerThere": ["provider": "dots"],
            ],
          ]
          : [
            said("I want to hike this weekend. Keep an eye on the weather."),
            wrote(
              "Here is the forecast:\n\n**Saturday**\n\nCloudy, 14 to 21 degrees, little wind.\n\n**Sunday**\n\nRain in the afternoon, so go in the morning.\n\nI’ll look again on Friday evening and tell you what changed."
            ),
            wrote(
              "Sunday’s rain now comes at noon. Better go on Saturday.",
              [
                "proactive": true, "at": .double(today(15, 10)),
              ]),
          ])
      add(
        "s-cue", "Main chat", bot: cue,
        entries: [
          said("Compare the quotes of these three suppliers."),
          wrote("I’ll look into it on the side and tell you here."),
          subtask("t-quotes", "Compare the quotes", status: "completed"),
          wrote("B is the cheapest, but takes 12 days longer. The prices and dates of all three are in the table."),
          subtask("t-dates", "Ask B for an earlier date", status: "in_progress"),
        ])
    }

    /// Dev asks before it hands Muse a job.
    func handingOver() -> [JSONValue] {
      [
        said("I have a meeting in Shanghai on Friday. Book the hotel too."),
        wrote("I’ll prepare the slides, and Muse can book the hotel."),
        [
          "kind": "bot_target_access", "id": "e-hand", "botId": "b-dev", "botName": "Dev", "botHandle": "dev",
          "hostName": "@muse", "platform": "darwin", "online": true, "alreadyAuthorizedHost": false,
          "availableProjects": [], "existingProjects": [], "reason": "", "level": "read",
          "handoff": [
            "botId": "b-muse", "name": "Muse", "handle": "muse",
            "text":
              "Book a hotel close to Hongqiao station, in on Friday, two nights, up to 800 yuan a night, with free cancellation.",
            "external": ["provider": "muse", "always": true],
          ],
          "expiresAt": .double(now + 24 * Self.minute), "outcome": nil,
        ],
      ]
    }

    // MARK: Answers

    mutating func external(_ method: String, _ params: JSONValue, at index: Int?) throws -> JSONValue? {
      switch method {
      case "bots.externalOptions":
        switch params["provider"]?.stringValue {
        case "muse": return ["muse": ["available": true, "installed": false, "version": "0.2.2"]]
        case "dots":
          let signedIn = computer == .mac
          return [
            "dots": [
              "codex": signedIn ? "signed_in" : "signed_out", "email": signedIn ? "me@example.com" : nil,
            ]
          ]
        default: return [:]
        }
      case "bots.externalConnectState": return signIns[params["connectId"]?.stringValue ?? ""] ?? .null
      case "bots.externalConnectCancel":
        signIns[params["connectId"]?.stringValue ?? ""] = nil
        return .null
      case "bots.externalConversations":
        let titles = [
          "Birthday presents", "Reading notes", "The lease", "Sourdough", "Trip to Kyoto", "Tax questions",
          "Podcast list",
        ]
        return [
          "conversations": .array(
            titles.enumerated().map { index, title in
              [
                "id": .string("t-\(index)"), "title": .string(title), "chatId": nil,
                "updatedAt": .double(now - Double(index * 2 + 1) * Self.day),
              ]
            })
        ]
      case "bots.externalOpen":
        guard let index, let id = params["conversation"]?.stringValue else { return .null }
        let chat = BotChat(
          id: "c-\(id)", kind: .user, sessionId: "s-fit", title: "Workout plan", updatedAt: now,
          external: ExternalChatRef(id: id))
        bots[index].chats?.append(chat)
        return ["chatId": .string(chat.id), "bot": try JSONValue(encoding: bots[index])]
      case "bots.externalUpdate":
        guard let index else { return .null }
        if let receive = params["receive"]?.boolValue { bots[index].external?.receiveOff = receive ? nil : true }
        if let color = params["color"], let provider = bots[index].external?.provider {
          let picked = color.stringValue.flatMap(ExternalColor.init(rawValue:))
          bots[index].external?.color = picked
          bots[index].avatar = BotView.externalAvatar(provider, color: picked)
        }
        if let other = params["revokeHandoff"]?.stringValue {
          bots[index].external?.handoffAllowed?.removeAll { $0.botId == other }
        }
        return try JSONValue(encoding: bots[index])
      case "bots.externalRetry":
        if let index { bots[index].externalState?.state = .ready }
        return .null
      default: return nil
      }
    }

    // MARK: A sign-in

    /// How long each step of a sign-in takes, and what it is called.
    static func signInSteps(_ params: JSONValue) -> [(seconds: Double, phase: String)] {
      let end = UserDefaults.standard.string(forKey: "KettuBotsConnect") ?? "connected"
      return params["provider"]?.stringValue == "muse"
        ? [(0.4, "preparing"), (1.2, "waiting"), (8, "checking"), (1.5, end)] : [(0.4, "checking"), (2, end)]
    }

    /// Takes a sign-in one step on; nil for one given up.
    mutating func signIn(_ id: String, _ phase: String, _ params: JSONValue) -> JSONValue? {
      if signIns[id] == nil { return nil }
      let provider = params["provider"]?.stringValue.flatMap(ExternalProvider.init(rawValue:)) ?? .muse
      var fields: [String: JSONValue] = ["connectId": .string(id), "phase": .string(phase)]
      switch phase {
      case "preparing": fields["percent"] = 40
      case "duplicate": fields["botId"] = .string(bots.first { $0.external?.provider == provider }?.id ?? "b-muse")
      case "failed":
        fields["reason"] = provider == .cue ? "wrong_key" : "no_browser"
        fields["message"] = ""
      case "connected":
        if let known = params["botId"]?.stringValue, let index = bots.firstIndex(where: { $0.id == known }) {
          bots[index].externalState?.state = .ready
          fields["botId"] = .string(known)
        } else {
          let new = external(
            "b-new\(bots.count)", params["name"]?.stringValue ?? provider.botName(taken: bots.map(\.name)), provider,
            color: params["color"]?.stringValue.flatMap(ExternalColor.init(rawValue:)),
            chats: [BotChat(id: "main", kind: .main, updatedAt: now)])
          bots.append(new)
          fields["botId"] = .string(new.id)
        }
      default: break
      }
      signIns[id] = .object(fields)
      return .object(fields)
    }

    func encoded(_ botId: String) -> JSONValue? {
      bots.first { $0.id == botId }.flatMap { try? JSONValue(encoding: $0) }
    }

    // MARK: Parts

    private func external(
      _ id: String, _ name: String, _ provider: ExternalProvider, color: ExternalColor? = nil, chats: [BotChat]
    ) -> BotView {
      var bot = BotView(
        id: id, name: name, handle: name.lowercased().replacingOccurrences(of: " ", with: "-"),
        avatar: BotView.externalAvatar(provider, color: color), agentId: "external~\(provider.rawValue)-0123456789ab",
        defaultChatId: "main", chats: chats, createdAt: now - 10 * Self.day, updatedAt: now - Self.hour,
        lastActivityAt: chats.first?.updatedAt ?? now)
      bot.external = ExternalBotAccount(provider: provider, color: color)
      bot.externalState = ExternalBotState(
        state: .ready, accountName: "me@example.com", syncedAt: now - 2 * Self.minute)
      return bot
    }

    private func said(_ text: String, _ more: [String: JSONValue]) -> JSONValue { said(text).with(more) }

    private func wrote(_ text: String, _ more: [String: JSONValue]) -> JSONValue { wrote(text).with(more) }

    private func subtask(_ id: String, _ title: String, status: String) -> JSONValue {
      let over = status == "completed"
      return [
        "kind": "tool", "id": .string(id), "title": .string(title), "toolKind": "other", "status": .string(status),
        "content": [], "locations": [],
        "subtask": [
          "title": .string(title), "at": .double(today(11, 42)),
          "steps": over
            ? [
              ["at": .double(today(11, 20)), "text": "Opened the three quotes"],
              ["at": .double(today(11, 31)), "text": "Turned the prices into the same unit"],
              ["at": .double(today(11, 42)), "text": "Put them in one table"],
            ] : [],
        ],
      ]
    }

    private var payment: JSONValue {
      [
        "kind": "tool", "id": "e-pay", "title": "Pay 1,220 yuan?", "toolKind": "other", "status": "pending",
        "content": [], "locations": [], "rawInput": "Hotel at Hongqiao station, in on Friday, two nights.",
        "description": "Muse wants to use the card you keep there",
        "permission": [
          "requestId": "r-pay",
          "options": [
            ["id": "allow-once", "name": "Allow once", "kind": "allow_once"],
            ["id": "reject-once", "name": "Deny", "kind": "reject_once"],
          ],
        ],
      ]
    }
  }

  extension JSONValue {
    fileprivate nonisolated func with(_ more: [String: JSONValue]) -> JSONValue {
      guard case .object(let fields) = self else { return self }
      return .object(fields.merging(more) { $1 })
    }
  }
#endif
