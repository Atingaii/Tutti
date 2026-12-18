#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// Three computers on fixtures for Usage, for what a test host cannot make: several accounts, a
  /// window for one model, reset credits, an offline computer read yesterday and a year of usage.
  /// A Debug build launched with `-KettuGallery usage` opens on them; `usage-states` shows the
  /// cards' other states (money alone, a failed read, a reading under way, a used-up model window,
  /// credits without expiries, four windows, a long model name) and `usage-fail` a reset whose
  /// spend fails once. None of it is in a Release build.
  enum UsageGallery {
    static var page: String? {
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return ["usage", "usage-states", "usage-fail"].contains(name) ? name : nil
    }

    static var isOn: Bool { page != nil }

    /// What the page sets up once it shows, launched with `-KettuUsageStage`: `scrolled`,
    /// `charts`, `range`, `filters`, `spend`, `account`, `reset`, `reset-failed` or `reset-done`.
    static var stage: String? { UserDefaults.standard.string(forKey: "KettuUsageStage") }

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      let states = page == "usage-states"
      let mac = HostModel(
        info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
        channel: Channel(
          base: base, agents: states ? stateAgents(now) : macAgents(now),
          usage: states ? Usage(shares: Usage.stateShares) : Usage(shares: Usage.macShares, scale: 0.74),
          failing: states ? ["claude-code~broken"] : [], waiting: states ? ["codex~reading"] : [],
          spendFails: page == "usage-fail", offline: false))
      guard !states else { return [mac] }
      let studio = HostModel(
        info: HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows", version: "0.2.4"),
        channel: Channel(
          base: base, agents: [], usage: Usage(shares: [:]), failing: [], waiting: [], spendFails: false, offline: true)
      )
      seedYesterday(studio, now: now)
      return [
        mac,
        HostModel(
          info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: Channel(
            base: base, agents: boxAgents(now), usage: Usage(shares: ["claude-code~work": 1], scale: 0.26),
            failing: [], waiting: [], spendFails: false, offline: false)),
        studio,
      ]
    }

    /// What this iPhone read of the offline computer yesterday at 18:20.
    private static func seedYesterday(_ host: HostModel, now: Double) {
      let calendar = UsageCalendar()
      let today = calendar.day(of: now)
      let yesterday = calendar.add(days: -1, to: today)
      let range = DayRange(from: yesterday, to: today)
      let summary = UsageSummary(
        days: [], models: [], projects: [], sources: [:], first: nil, agents: [], pricesAsOf: "2026-11-01")
      let page = UsagePage(
        calendar: calendar, today: yesterday, starts: calendar.dayStarts(range), range: range, summary: summary,
        hours: nil, clock: calendar.clockRange(range))
      let readAt = Date(timeIntervalSince1970: (yesterday + (18 * 60 + 20) * 60_000) / 1000)
      UsagePageModel.saved[host.id] = UsagePageModel.Saved(page: page, status: nil, readAt: readAt)
    }

    // MARK: Agents

    private static let minute = 60_000.0
    private static let hour = 3_600_000.0
    private static let day = 86_400_000.0

    private static func limit(
      _ window: String, _ label: String, _ used: Double?, in resetsIn: Double?, now: Double, read: Double = 0,
      reached: Bool = false
    ) -> JSONValue {
      [
        "window": .string(window), "label": .string(label), "usedPercent": used.map(JSONValue.double) ?? .null,
        "resetsAt": resetsIn.map { .double(now + $0) } ?? .null, "state": .string(reached ? "reached" : "ok"),
        "observedAt": .double(now - 2 * minute - read),
      ]
    }

    private static func agent(
      _ id: String, _ name: String, harness: String, account: JSONValue = .null, limits: [JSONValue] = [],
      extra: JSONObject = [:]
    ) -> JSONValue {
      var object: JSONObject = [
        "id": .string(id), "name": .string(name), "harnessId": .string(harness), "harnessName": .string(name),
        "state": "ready", "account": account, "limits": .array(limits), "signIn": "signed-in",
        "capabilities": ["reports": true, "account": true],
      ]
      object.merge(extra) { _, new in new }
      return .object(object)
    }

    private static func account(_ label: String, tier: String?, email: String) -> JSONValue {
      [
        "kind": "account", "label": .string(label), "tier": tier.map(JSONValue.string) ?? .null,
        "email": .string(email),
      ]
    }

    private static let claude = account("Claude Max", tier: "5x", email: "me@example.com")

    private static func claudeLimits(_ now: Double) -> [JSONValue] {
      [
        limit("seven_day", "Weekly", 72, in: 4 * day + 23 * hour, now: now),
        limit("seven_day_fable_5_2", "Weekly · Fable 5.2", 41, in: 4 * day + 23 * hour, now: now),
        limit("five_hour", "5-hour", 29, in: 2 * hour + 14 * minute, now: now),
      ]
    }

    private static func macAgents(_ now: Double) -> [JSONValue] {
      [
        agent("claude-code", "Claude Code", harness: "claude-code", account: claude, limits: claudeLimits(now)),
        // Turned off on the computer, so the page shows nothing of it, used up or not.
        agent(
          "claude-code~personal", "Personal", harness: "claude-code",
          account: account("Claude Max", tier: "20x", email: "personal@example.com"),
          limits: [limit("seven_day", "Weekly", 100, in: 3 * day + 8 * hour, now: now, reached: true)],
          extra: ["disabled": true]),
        agent(
          "codex", "Codex", harness: "codex", account: account("ChatGPT Pro", tier: nil, email: "me@example.com"),
          limits: [
            limit("seven_day", "Weekly", 46, in: 1 * day + 20 * hour, now: now),
            limit("five_hour", "5-hour", 93, in: 24 * minute, now: now),
          ],
          extra: [
            "resets": [
              "count": 2, "observedAt": .double(now - 2 * minute),
              "each": [
                ["id": "credit-soonest", "until": .double(now + 20 * day + 4 * hour)],
                ["id": "credit-later", "until": .double(now + 42 * day + 23 * hour)],
              ],
            ]
          ]),
        agent(
          "antigravity", "Antigravity", harness: "antigravity",
          account: account("Google AI Pro", tier: nil, email: "me@example.com"),
          limits: [
            limit("seven_day_gemini_models", "Weekly · Gemini Models", 23, in: 2 * day + 3 * hour, now: now),
            limit("five_hour_gemini_models", "5-hour · Gemini Models", 88, in: 2 * hour + 49 * minute, now: now),
            limit("seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", 10, in: 2 * day, now: now),
            limit("five_hour_claude_and_gpt_models", "5-hour · Claude and GPT models", 0, in: 5 * hour, now: now),
          ],
          extra: ["balances": [["label": "G1 credits", "amount": 0, "currency": "credits"]]]),
        agent(
          "opencode", "OpenCode", harness: "opencode",
          extra: [
            "providers": [
              [
                "id": "opencode-go", "name": "OpenCode Go",
                "usage": [
                  "state": "ready", "observedAt": .double(now - 15 * hour), "balances": [],
                  "limits": [
                    limit("monthly", "Monthly", 18, in: 11 * day, now: now, read: 15 * hour),
                    limit("seven_day", "Weekly", 31, in: 1 * day + 20 * hour, now: now, read: 15 * hour),
                    limit("rolling", "Rolling", 9, in: 3 * hour + 29 * minute, now: now, read: 15 * hour),
                  ],
                ],
              ]
            ]
          ]),
      ]
    }

    /// The same Claude account, signed in to an agent named work on another computer.
    private static func boxAgents(_ now: Double) -> [JSONValue] {
      [agent("claude-code~work", "work", harness: "claude-code", account: claude, limits: claudeLimits(now))]
    }

    /// The cards' other states, one each.
    private static func stateAgents(_ now: Double) -> [JSONValue] {
      [
        agent(
          "deepseek", "DeepSeek Harness", harness: "deepseek",
          account: ["kind": "api_key", "label": "API key"],
          extra: [
            "balances": [
              ["label": "Balance", "amount": 42.5, "currency": "CNY"],
              ["label": "Bonus", "amount": 10, "currency": "CNY"],
              ["label": "Balance", "amount": 3, "currency": "USD"],
            ]
          ]),
        agent(
          "claude-code~broken", "Claude Code", harness: "claude-code",
          account: account("Claude Pro", tier: nil, email: "home@example.com"),
          limits: [
            limit("seven_day", "Weekly", 64, in: 3 * day, now: now, read: 3 * hour),
            limit("five_hour", "5-hour", 12, in: 3 * hour, now: now, read: 3 * hour),
          ]),
        agent(
          "codex~reading", "Codex", harness: "codex",
          account: account("ChatGPT Plus", tier: nil, email: "side@example.com")),
        agent(
          "claude-code", "Claude Code", harness: "claude-code",
          account: account("Claude Max", tier: "20x", email: "me@example.com"),
          limits: [
            limit("seven_day", "Weekly", 58, in: 2 * day, now: now),
            limit("seven_day_fable_5_2", "Weekly · Fable 5.2", 100, in: 2 * day, now: now, reached: true),
            limit("seven_day_opus", "Weekly · Opus", 33, in: 2 * day, now: now),
            limit("five_hour", "5-hour", 0, in: nil, now: now),
          ]),
        agent(
          "antigravity", "Antigravity", harness: "antigravity",
          account: account("Google Starter Quota", tier: nil, email: "me@example.com"),
          limits: [
            limit("seven_day_gemini_models", "Weekly · Gemini Models", 1, in: 6 * day, now: now),
            limit("seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", 0, in: 6 * day, now: now),
          ]),
        agent(
          "codex", "Codex", harness: "codex", account: account("ChatGPT Pro", tier: nil, email: "me@example.com"),
          limits: [
            limit("seven_day", "Weekly", 46, in: 1 * day + 20 * hour, now: now),
            limit("five_hour", "5-hour", 93, in: 24 * minute, now: now),
          ],
          extra: [
            "resets": ["count": 3, "observedAt": .double(now - 2 * minute), "each": .null], "resetsError": "details",
          ]
        ),
        agent(
          "opencode", "OpenCode", harness: "opencode",
          extra: [
            "providers": [
              [
                "id": "zen", "name": "OpenCode Zen",
                "usage": ["state": "error", "observedAt": .double(now), "balances": [], "limits": []],
              ],
              [
                "id": "moonshot", "name": "Moonshot",
                "usage": [
                  "state": "ready", "observedAt": .double(now - 5 * minute), "limits": [],
                  "balances": [["label": "Balance", "amount": 128.4, "currency": "CNY"]],
                ],
              ],
            ]
          ]),
      ]
    }

    // MARK: Usage

    /// A year of usage made from the hour alone, so every range a page asks for adds up the same:
    /// today at 0:00, 1:00 and 7:00 to 9:00, and before it most days over the working hours.
    nonisolated struct Usage: Sendable {
      /// Each agent's part of an hour.
      let shares: [String: Double]
      /// The computer's part of the hours, which add up across the gallery's computers.
      var scale = 1.0

      static let macShares = ["claude-code": 0.62, "codex": 0.26, "opencode": 0.07, "antigravity": 0.05]
      /// Every agent of the states page has usage, so a card still being read shows.
      static let stateShares = [
        "claude-code": 0.5, "codex": 0.22, "codex~reading": 0.08, "claude-code~broken": 0.08, "opencode": 0.07,
        "deepseek": 0.05,
      ]
      private static let today: [Int: Double] = [0: 0.40e6, 1: 0.17e6, 7: 0.33e6, 8: 1.35e6, 9: 1.95e6]
      private static let weights: [Double] = [
        13, 7, 3, 0, 0, 0, 0, 12, 31, 68, 92, 80, 46, 58, 74, 83, 71, 53, 30, 21, 28, 36, 27, 19,
      ]
      private static let models: [String: [(String, Double)]] = [
        "claude-code": [("Fable 5.2", 0.73), ("Opus 5.5", 0.17), ("Sonnet 5.5", 0.07), ("Haiku 5", 0.03)],
        "codex": [("GPT-5.5", 0.92), ("GPT-5.5 mini", 0.08)],
        "opencode": [("Kimi K3", 0.6), ("GLM-5", 0.4)],
        "antigravity": [("Gemini 3.5 Pro", 1)],
      ]
      private static let projects: [(String?, Double)] = [
        ("/Users/me/Dev/habit-tracker", 0.52), ("/Users/me/Dev/habits-web", 0.27), ("/Users/me/Dev/notes-api", 0.16),
        (nil, 0.05),
      ]

      /// All agents' tokens in the hour starting at `start`.
      func tokens(_ start: Double, now: Double) -> Double {
        guard !shares.isEmpty, start <= now else { return 0 }
        let calendar = Calendar.current
        let date = Date(timeIntervalSince1970: start / 1000)
        let hour = calendar.component(.hour, from: date)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: .now).day ?? 0
        if days == 0 { return (Self.today[hour] ?? 0) * scale }
        let seed = Self.noise(days)
        // The last 12 days all have usage, then a gap; a 41-day run from 111 days ago; else about
        // three days in four.
        let run = days < 12 || (71...111).contains(days)
        guard run || (![12, 70, 112].contains(days) && seed > 0.24) else { return 0 }
        let weekend = [1, 7].contains(calendar.component(.weekday, from: date))
        let size = (weekend ? 0.9e6 : 2.4e6) * (0.4 + seed * 1.6) * (days < 60 ? 1.3 : 0.8)
        return size * Self.weights[hour] / 1000 * scale
      }

      private static func noise(_ n: Int) -> Double {
        var x = UInt64(n &* 2_654_435_761 &+ 97)
        x ^= x >> 13
        x = x &* 0x5bd1_e995
        x ^= x >> 15
        return Double(x % 10_000) / 10_000
      }

      /// Tokens as their parts, with the requests and the cost they come with.
      static func parts(_ tokens: Double) -> TokenParts {
        var parts = TokenParts()
        parts.cacheRead = Int(tokens * 0.80)
        parts.cacheWrite = Int(tokens * 0.09)
        parts.input = Int(tokens * 0.04)
        parts.output = Int(tokens * 0.06)
        parts.reasoning = Int(tokens * 0.01)
        parts.requests = Int((tokens / 3270).rounded())
        parts.turns = Int((tokens / 21_000).rounded())
        parts.cost = tokens * 0.62 / 1e6
        return parts
      }

      func summary(_ params: JSONValue, now: Double) throws -> JSONValue {
        let starts = (params["dayStarts"].flatMap { try? $0.decode(as: [Double].self) }) ?? []
        let from = params["from"]?.numberValue ?? 0
        let to = params["to"]?.numberValue ?? 0
        var days: [DayUsage] = []
        for index in 0..<max(0, starts.count - 1) {
          let span = sum(starts[index], starts[index + 1], now: now)
          guard span > 0 else { continue }
          for (agent, share) in shares where share > 0 {
            days.append(DayUsage(day: index, agentId: agent, parts: Self.parts(span * share)))
          }
        }
        var clock: [HourUsage] = []
        if let clockFrom = params["clock"]?["from"]?.numberValue, let clockTo = params["clock"]?["to"]?.numberValue {
          var byHour = [Double](repeating: 0, count: 24)
          var at = clockFrom
          while at < clockTo {
            byHour[Calendar.current.component(.hour, from: Date(timeIntervalSince1970: at / 1000))] += tokens(
              at, now: now)
            at += 3_600_000
          }
          for (hour, value) in byHour.enumerated() where value > 0 {
            for (agent, share) in shares {
              clock.append(HourUsage(hour: hour, agentId: agent, parts: Self.parts(value * share)))
            }
          }
        }
        let total = sum(from, to, now: now)
        let models = shares.flatMap { agent, share in
          (Self.models[agent] ?? Self.models[String(agent.prefix { $0 != "~" })] ?? []).map {
            ModelUsage(agentId: agent, model: $0.0, parts: Self.parts(total * share * $0.1))
          }
        }
        let projects = shares.flatMap { agent, share in
          Self.projects.map {
            ProjectUsage(agentId: agent, project: $0.0, scratch: $0.0 == nil, parts: Self.parts(total * share * $0.1))
          }
        }
        let summary = UsageSummary(
          days: days, clock: clock, models: total > 0 ? models : [], projects: total > 0 ? projects : [],
          sources: shares.mapValues { _ in UsageSource.log }, first: shares.isEmpty ? nil : now - 400 * 86_400_000,
          agents: shares.keys.sorted(), pricesAsOf: "2026-11-01")
        return try JSONValue(encoding: summary)
      }

      func total(_ params: JSONValue, now: Double) throws -> JSONValue {
        let span = sum(params["from"]?.numberValue ?? 0, params["to"]?.numberValue ?? 0, now: now)
        let parts = Self.parts(span)
        return try JSONValue(
          encoding: UsageTotal(
            total: parts.total, byAgent: shares.mapValues { Self.parts(span * $0).total }, requests: parts.requests,
            turns: parts.turns, cost: parts.cost, unpricedTokens: 0, cacheSaved: 0))
      }

      func status(now: Double) throws -> JSONValue {
        try JSONValue(
          encoding: UsageStatus(
            fromComputer: true, scanning: nil, recordSince: nil,
            logs: shares.keys.sorted().map {
              UsageLogStatus(
                agentId: $0, locations: [], found: true, rows: 4_200, first: now - 400 * 86_400_000, last: now,
                syncedAt: now - 2 * 60_000, error: nil)
            }, unavailable: false))
      }

      /// All agents' tokens over [from, to), hour by hour.
      private func sum(_ from: Double, _ to: Double, now: Double) -> Double {
        var at = from
        var total = 0.0
        while at < to {
          total += tokens(at, now: now)
          at += 3_600_000
        }
        return total
      }
    }

    // MARK: The channel

    /// The fixture answers, with the agents and usage of one computer, and a refresh or a spend
    /// that fails or waits where a state needs it.
    final class Channel: HostChannel {
      private let base: [String: JSONValue]
      private let agents: Mutex<[JSONValue]>
      private let usage: Usage
      private let failing: Set<String>
      private let waiting: Set<String>
      private let spendFails: Bool
      private let spends = Mutex(0)
      private let stream: AsyncStream<ChannelMessage>
      private let events: AsyncStream<ChannelMessage>.Continuation

      init(
        base: [String: JSONValue], agents: [JSONValue], usage: Usage, failing: Set<String>, waiting: Set<String>,
        spendFails: Bool, offline: Bool
      ) {
        self.base = base
        self.agents = Mutex(agents)
        self.usage = usage
        self.failing = failing
        self.waiting = waiting
        self.spendFails = spendFails
        let (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
        self.stream = stream
        self.events = events
        // An offline computer never answers here: what the page shows of it is this iPhone's.
        events.yield(.state(offline ? .hostOffline(since: Date(timeIntervalSinceNow: -20 * 3600)) : .connected))
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        let now = Date.now.timeIntervalSince1970 * 1000
        let agentId = params["agentId"]?.stringValue ?? ""
        switch method {
        case "agents.list": return .array(agents.withLock { $0 })
        case "sessions.list", "tasks.list", "artifacts.list": return []
        case "usage.summary": return try usage.summary(params, now: now)
        case "usage.total": return try usage.total(params, now: now)
        case "usage.status": return try usage.status(now: now)
        case "usage.sync": return .null
        case "agents.refreshLimits":
          if failing.contains(agentId) { throw HostRequestError(code: "failed", message: "The read timed out.") }
          if waiting.contains(agentId) { try await Task.sleep(for: .seconds(3600)) }
          return .null
        case "agents.spendReset":
          let tries = spends.withLock { count in
            count += 1
            return count
          }
          if spendFails && tries == 1 {
            throw HostRequestError(code: "failed", message: "The computer did not answer in time.")
          }
          let spent = agents.withLock { list in
            guard let index = list.firstIndex(where: { $0["id"]?.stringValue == agentId }) else {
              return JSONValue.null
            }
            list[index] = Self.spend(list[index], credit: params["creditId"]?.stringValue ?? "", now: now)
            return list[index]
          }
          events.yield(.event(["type": "agent.status", "status": spent]))
          return ["code": "reset"]
        default:
          if let answer = base[method] { return answer }
          throw HostRequestError(code: "unknown_method", message: method)
        }
      }

      func messages() -> AsyncStream<ChannelMessage> { stream }

      /// An agent as a host reports it once a reset is spent: its windows at 0% and the credit gone.
      private static func spend(_ agent: JSONValue, credit: String, now: Double) -> JSONValue {
        guard case .object(var object) = agent else { return agent }
        if case .array(let limits)? = object["limits"] {
          object["limits"] = .array(
            limits.map { limit in
              guard case .object(var each) = limit else { return limit }
              each["usedPercent"] = .double(0)
              each["observedAt"] = .double(now)
              return .object(each)
            })
        }
        if case .object(var resets)? = object["resets"] {
          resets["count"] = .int(max(0, Int(resets["count"]?.numberValue ?? 1) - 1))
          if case .array(let each)? = resets["each"] {
            resets["each"] = .array(each.filter { $0["id"]?.stringValue != credit })
          }
          resets["observedAt"] = .double(now)
          object["resets"] = .object(resets)
        }
        return .object(object)
      }
    }
  }
#endif
