#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// Three computers on fixtures for Usage: several accounts, windows for one model, extra usage,
  /// reset credits, two API providers, an offline computer and a year of usage that adds up over
  /// every filter. A Debug build launched with `-KettuGallery usage` opens on them; `usage-out`,
  /// `usage-workspaces` (one email in two workspaces),
  /// `usage-states`, `usage-calm`, `usage-none`, `usage-first`, `usage-fail` (a reset that fails
  /// once) and `usage-old` (a computer without the newer methods) show the other states. None of
  /// it is in a Release build.
  enum UsageGallery {
    nonisolated static var page: String? {
      if UserDefaults.standard.string(forKey: "KettuBench") == "usage" { return "usage" }
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return name == "usage" || name?.hasPrefix("usage-") == true ? name : nil
    }

    static var isOn: Bool { page != nil }

    /// What the page sets up once it shows, launched with `-KettuUsageStage`: `stats`,
    /// `stats-dates`, or `limit`, as a limit's notice opens it.
    static var stage: String? {
      SessionBench.isUsage ? "stats" : UserDefaults.standard.string(forKey: "KettuUsageStage")
    }
    /// The first computer's, through which the usage bench sends events.
    private(set) static var channel: Channel?
    /// Holds the page to a width, launched with `-KettuUsageWidth`, to see it in a narrow window.
    static var width: CGFloat? {
      let width = UserDefaults.standard.double(forKey: "KettuUsageWidth")
      return width > 0 ? width : nil
    }

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      let none = page == "usage-none"
      let macChannel = Channel(
        base: base, agents: none ? [] : agents(now, box: false), usage: Usage(host: "mac"), offline: false)
      channel = macChannel
      let mac = HostModel(
        info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
        channel: macChannel)
      let box = HostModel(
        info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
        channel: Channel(
          base: base, agents: none ? [] : agents(now, box: true), usage: Usage(host: "box"), offline: false))
      let studio = HostModel(
        info: HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows", version: "0.2.4"),
        channel: Channel(base: base, agents: [], usage: Usage(host: "pc"), offline: true))
      return [mac, box, studio]
    }

    // MARK: Agents

    nonisolated private static let minute = 60_000.0
    nonisolated private static let hour = 3_600_000.0
    nonisolated private static let day = 86_400_000.0

    nonisolated private static func limit(
      _ window: String, _ label: String, _ used: Double, in resetsIn: Double?, now: Double, read: Double = 2 * minute,
      extra: JSONObject = [:]
    ) -> JSONValue {
      var object: JSONObject = [
        "window": .string(window), "label": .string(label), "usedPercent": .double(used),
        "resetsAt": resetsIn.map { .double(now + $0) } ?? .null, "state": .string(used >= 100 ? "reached" : "ok"),
        "observedAt": .double(now - read),
      ]
      object.merge(extra) { _, new in new }
      return .object(object)
    }

    private static func agent(
      _ id: String, _ name: String, account: JSONValue = .null, limits: [JSONValue] = [], extra: JSONObject = [:]
    ) -> JSONValue {
      let harness = String(id.prefix { $0 != "~" })
      var object: JSONObject = [
        "id": .string(id), "name": .string(name), "harnessId": .string(harness), "harnessName": .string(name),
        "state": "ready", "account": account, "limits": .array(limits), "signIn": "signed-in",
        "capabilities": ["reports": true, "account": true],
      ]
      object.merge(extra) { _, new in new }
      return .object(object)
    }

    private static func account(_ label: String, tier: String? = nil, email: String, id: String? = nil) -> JSONValue {
      [
        "id": id.map(JSONValue.string) ?? .null, "kind": "account", "label": .string(label),
        "tier": tier.map(JSONValue.string) ?? .null,
        "email": .string(email),
      ]
    }

    /// The agents of one of the two computers; the same accounts are signed in on both.
    private static func agents(_ now: Double, box: Bool) -> [JSONValue] {
      let out = page == "usage-out"
      let calm = page == "usage-calm"
      let states = page == "usage-states"
      let week = 59 * hour + 19 * minute
      let old = states ? 26 * minute : 2 * minute
      let claude = agent(
        "claude-code", "Claude Code", account: account("Claude Max", tier: "5x", email: "me@example.com"),
        limits: [
          limit(
            "seven_day", "Weekly", out ? 100 : calm ? 48 : 72, in: week, now: now, read: old,
            extra: out ? ["extraUsage": true] : [:]),
          limit("five_hour", "5-hour", 29, in: 99 * minute, now: now, read: old),
          limit("seven_day_fable_5_2", "Weekly · Fable 5.2", 41, in: week, now: now, read: old),
          limit(
            "overage", "Extra usage", 25, in: 230 * hour, now: now, read: old,
            extra: ["amount": ["used": 12.4, "total": 50, "unit": "USD"]]),
        ], extra: states ? ["limitsError": "connect ECONNREFUSED 127.0.0.1:7890"] : [:])
      var resets: JSONObject = [
        "resets": [
          "count": 2, "observedAt": .double(now - 2 * minute),
          "each": [
            ["id": "credit-soonest", "until": .double(now + 9 * day + 4 * hour + 24 * minute)],
            ["id": "credit-later", "until": .double(now + 22 * day + 23 * hour)],
          ],
        ]
      ]
      if !out { resets["balances"] = [["label": "Credits", "amount": 1240, "currency": "credits"]] }
      let codex =
        states
        ? agent("codex", "Codex", account: account("ChatGPT Pro", email: "me@example.com"))
        : agent(
          "codex", "Codex", account: account("ChatGPT Pro", email: "me@example.com"),
          limits: [
            limit("seven_day", "Weekly", 46, in: 76 * hour + 19 * minute, now: now),
            limit("five_hour", "5-hour", out ? 100 : calm ? 31 : 64, in: 24 * minute, now: now),
          ], extra: resets)
      let work = agent(
        "claude-code~work", "Work", account: account("Claude Team", email: "work@example.com"),
        limits: [
          limit(
            "seven_day", "Weekly", calm ? 52 : 64, in: 23 * hour + 19 * minute, now: now, read: states ? 3 * hour : old),
          limit("five_hour", "5-hour", 35, in: 126 * minute, now: now, read: states ? 3 * hour : old),
        ], extra: states ? ["limitsError": "401 Unauthorized: OAuth token has expired"] : [:])
      let antigravity = agent(
        "antigravity", "Antigravity", account: account("Google AI Ultra", email: "me@example.com"),
        limits: states
          ? []
          : [
            limit("seven_day_gemini_models", "Weekly · Gemini Models", 38, in: 74 * hour + 19 * minute, now: now),
            limit("five_hour_gemini_models", "5-hour · Gemini Models", 12, in: 192 * minute, now: now),
            limit(
              "seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", out ? 93 : 55,
              in: 49 * hour + 19 * minute, now: now),
            limit("five_hour_claude_and_gpt_models", "5-hour · Claude and GPT models", 0, in: nil, now: now),
          ])
      if page == "usage-workspaces" {
        return [("codex", "Codex", "a1", 18.0), ("codex~work", "Codex Work", "b2", 91.0)].map {
          id, name, workspace, used in
          agent(
            id, name, account: account("ChatGPT Business", email: "me@example.com", id: workspace),
            limits: [limit("seven_day", "Weekly", used, in: week, now: now, read: used < 50 ? 2 * minute : minute)])
        }
      }
      let opencode = agent("opencode", "OpenCode", extra: ["capabilities": ["reports": false]])
      return box ? [claude, codex, antigravity, work] : [claude, codex, work, opencode]
    }

    /// What the MacBook reads of its two API providers.
    nonisolated private static func external(_ now: Double) -> JSONValue {
      func source(_ id: String, _ title: String) -> JSONValue {
        [
          "sourceKey": .string("provider:\(id)"), "kind": "provider", "providerId": .string(id),
          "title": .string(title),
          "state": "ready",
        ]
      }
      func card(_ id: String, _ title: String, brand: JSONValue, limits: [JSONValue], balances: [JSONValue])
        -> JSONValue
      {
        [
          "key": .string("provider:\(id):account"), "sourceKey": .string("provider:\(id)"), "sourceKind": "provider",
          "sourceTitle": .string(title), "title": .string(title), "brand": brand, "tier": .null,
          "accountIdentityHash": .null, "limits": .array(limits), "balances": .array(balances), "state": "ready",
          "error": .null, "observedAt": .double(now - 3 * minute),
        ]
      }
      return [
        "sources": [source("openrouter", "OpenRouter"), source("deepseek", "DeepSeek")],
        "cards": [
          card(
            "openrouter", "OpenRouter", brand: .null,
            limits: [
              limit(
                "monthly", "Monthly", 62, in: 230 * hour, now: now,
                extra: ["amount": ["used": 24.8, "total": 40, "unit": "USD"]])
            ], balances: []),
          card(
            "deepseek", "DeepSeek", brand: "deepseek", limits: [],
            balances: [["label": "", "amount": 82.4, "currency": "CNY"]]),
        ],
      ]
    }

    // MARK: Usage

    /// One made-up table of days, agents, models and projects, so every range and filter a page
    /// asks for adds up: today through 9 AM, and most days since 414 days ago.
    nonisolated struct Usage: Sendable {
      struct Agent: Sendable {
        let id: String
        /// Tokens on a full day, and those of one request.
        let base: Double
        let each: Double
        /// The part that ran in Kettu.
        let kettu: Double
        let hosts: [String: Double]
        /// Each model's part and its dollars for a billion tokens.
        let models: [(id: String, share: Double, price: Double)]
        let projects: [Double]
        /// Cache read, cache write, input, output and reasoning.
        let kinds: [Double]
      }

      let host: String
      static let since = 414
      private static let agents = [
        Agent(
          id: "claude-code", base: 88e6, each: 231e3, kettu: 0.74, hosts: ["mac": 0.61, "box": 0.39],
          models: [
            ("claude-fable-5-2", 0.46, 742), ("claude-opus-5-6", 0.31, 598), ("claude-sonnet-5-6", 0.18, 214),
            ("claude-haiku-5-5", 0.05, 61),
          ], projects: [0.34, 0.27, 0.13, 0.12, 0.05, 0.07, 0.02], kinds: [0.921, 0.048, 0.006, 0.021, 0.004]),
        Agent(
          id: "codex", base: 51e6, each: 188e3, kettu: 0.66, hosts: ["mac": 0.44, "box": 0.56],
          models: [("gpt-5.5", 0.63, 336), ("gpt-5.3-codex", 0.28, 241), ("gpt-5.5-mini", 0.09, 72)],
          projects: [0.22, 0.12, 0.31, 0.08, 0.21, 0.04, 0.02], kinds: [0.902, 0, 0.061, 0.024, 0.013]),
        Agent(
          id: "antigravity", base: 27e6, each: 263e3, kettu: 0.58, hosts: ["box": 1],
          models: [("gemini-4-neon", 0.78, 188), ("gemini-4-flash", 0.22, 44)],
          projects: [0.3, 0.09, 0.1, 0.36, 0.05, 0.08, 0.02], kinds: [0.934, 0, 0.044, 0.014, 0.008]),
        Agent(
          id: "claude-code~work", base: 16e6, each: 219e3, kettu: 0.92, hosts: ["mac": 0.24, "box": 0.76],
          models: [("claude-opus-5-6", 0.7, 598), ("claude-sonnet-5-6", 0.3, 214)],
          projects: [0, 0, 0.72, 0.2, 0.08, 0, 0], kinds: [0.916, 0.051, 0.007, 0.022, 0.004]),
        Agent(
          id: "opencode", base: 6.5e6, each: 96e3, kettu: 0.41, hosts: ["mac": 0.7, "pc": 0.3],
          models: [("deepseek-chat", 1, 31)], projects: [0.5, 0.05, 0.05, 0.1, 0.05, 0.15, 0.1],
          kinds: [0.862, 0, 0.112, 0.026, 0]),
      ]
      private static let projects: [String?] =
        ["habit-tracker", "kettu-ios", "kettu-web", "website", "relay-node", "habits-web"].map { "/Users/me/Dev/\($0)" }
        + [nil]
      private static let week = [0.52, 1.02, 1.2, 1.06, 1.1, 0.96, 0.6]
      private static let hours = [
        0.9, 0.5, 0.3, 0.2, 0.15, 0.1, 0.2, 0.6, 1.6, 3.1, 4.6, 5.4, 4.2, 4.9, 6.3, 6, 5.6, 5.1, 3.9, 3.2, 3.6, 3.4,
        2.6,
        1.7,
      ]
      private static let today: [Double] = [7, 9, 12, 6, 4, 3, 3, 8, 21, 27]

      private static func hash(_ a: Int, _ b: Int) -> Double {
        var t = Int32(truncatingIfNeeded: a &* 374_761_393 &+ b &* 668_265_263 &+ 1_274_126_177)
        t = (t ^ Int32(bitPattern: UInt32(bitPattern: t) >> 13)) &* 1_274_126_177
        t ^= Int32(bitPattern: UInt32(bitPattern: t) >> 16)
        return Double(UInt32(bitPattern: t)) / 4_294_967_296
      }

      /// An agent's tokens on the day `ago` days before today, on every computer.
      private static func tokens(_ k: Int, ago: Int, weekday: Int) -> Double {
        let off = ago == 46 || (ago > 46 && hash(ago, 91) < (weekday % 6 == 0 ? 0.66 : 0.2))
        if off || ago < 0 || ago > since || (k > 2 && hash(ago, k + 40) < 0.16) || (k == 2 && ago > 210)
          || (k == 3 && ago > 120)
        {
          return 0
        }
        let grow = ago < 50 ? 1 - Double(ago) * 0.004 : ago < 130 ? 0.74 : ago < 240 ? 0.5 : 0.3
        return agents[k].base * week[weekday] * grow * (0.62 + hash(ago, k + 7) * 0.76) * (ago == 5 ? 1.62 : 1)
          * (ago == 0 ? 0.53 : 1)
      }

      /// An hour's part of its day.
      private static func part(_ hour: Int, ago: Int) -> Double {
        ago == 0
          ? (today.indices.contains(hour) ? today[hour] : 0) / today.reduce(0, +)
          : hours[hour] / hours.reduce(0, +)
      }

      /// Every agent's tokens over [from, to), and by hour of the day.
      private func tokens(_ from: Double, _ to: Double, now: Double) -> [(all: Double, hours: [Double])] {
        let calendar = UsageCalendar()
        let today = calendar.day(of: now)
        var sums = Self.agents.map { _ in (all: 0.0, hours: [Double](repeating: 0, count: 24)) }
        var day = max(calendar.day(of: from), calendar.add(days: -Self.since, to: today))
        while day < min(to, today + 1) {
          let next = calendar.add(days: 1, to: day)
          let ago = calendar.days(from: day, to: today)
          let weekday = calendar.calendar.component(.weekday, from: Date(timeIntervalSince1970: day / 1000)) - 1
          let whole = from <= day && to >= next
          for k in Self.agents.indices {
            let total = Self.tokens(k, ago: ago, weekday: weekday)
            guard total > 0 else { continue }
            for hour in 0..<24 {
              let start = day + Double(hour) * 3_600_000
              guard start <= now else { break }
              let share = whole ? 1 : max(0, min(to, start + 3_600_000) - max(from, start)) / 3_600_000
              let value = total * Self.part(hour, ago: ago) * share
              sums[k].all += value
              sums[k].hours[hour] += value
            }
          }
          day = next
        }
        return sums
      }

      /// The parts of `tokens` of an agent, of one model or of all.
      private static func parts(_ agent: Agent, _ tokens: Double, model: String?) -> TokenParts {
        var parts = TokenParts()
        parts.cacheRead = Int(tokens * agent.kinds[0])
        parts.cacheWrite = Int(tokens * agent.kinds[1])
        parts.input = Int(tokens * agent.kinds[2])
        parts.output = Int(tokens * agent.kinds[3])
        parts.reasoning = Int(tokens * agent.kinds[4])
        parts.requests = Int((tokens / agent.each).rounded(.up))
        parts.turns = Int((tokens / agent.each / 14).rounded(.up))
        let models = agent.models.filter { model == nil || $0.id == model }
        let share = models.reduce(0) { $0 + $1.share }
        let price = share > 0 ? models.reduce(0) { $0 + $1.share * $1.price } / share : 0
        parts.cost = tokens * price / 1e9
        parts.cacheSaved = tokens * price / 1e9 * 9.4
        return parts
      }

      func summary(_ params: JSONValue, now: Double, filters: Bool) throws -> JSONValue {
        let starts = (params["dayStarts"].flatMap { try? $0.decode(as: [Double].self) }) ?? []
        let from = params["from"]?.numberValue ?? 0
        let to = params["to"]?.numberValue ?? 0
        let model = filters ? params["model"]?.stringValue : nil
        let project = filters ? params["project"]?.stringValue : nil
        let kettu = params["scope"]?.stringValue == "kettu"
        let kept = Self.agents.map { agent in
          (agent.hosts[host] ?? 0) * (kettu ? agent.kettu : 1)
            * (model.map { id in agent.models.first { $0.id == id }?.share ?? 0 } ?? 1)
            * (project.map { path in agent.projects[Self.projects.firstIndex(of: path.isEmpty ? nil : path) ?? 6] } ?? 1)
        }
        var days: [DayUsage] = []
        for index in 0..<max(0, starts.count - 1) {
          for (k, sum) in tokens(starts[index], starts[index + 1], now: now).enumerated() where sum.all * kept[k] > 0 {
            days.append(
              DayUsage(
                day: index, agentId: Self.agents[k].id,
                parts: Self.parts(Self.agents[k], sum.all * kept[k], model: model)))
          }
        }
        var clock: [HourUsage] = []
        if let clockFrom = params["clock"]?["from"]?.numberValue, let clockTo = params["clock"]?["to"]?.numberValue {
          for (k, sum) in tokens(clockFrom, clockTo, now: now).enumerated() {
            for (hour, value) in sum.hours.enumerated() where value * kept[k] > 0 {
              clock.append(
                HourUsage(
                  hour: hour, agentId: Self.agents[k].id,
                  parts: Self.parts(Self.agents[k], value * kept[k], model: model)))
            }
          }
        }
        var models: [ModelUsage] = []
        var projects: [ProjectUsage] = []
        for (k, sum) in tokens(from, to, now: now).enumerated() where sum.all * kept[k] > 0 {
          let agent = Self.agents[k]
          let total = sum.all * kept[k]
          for each in agent.models where model == nil || each.id == model {
            models.append(
              ModelUsage(
                agentId: agent.id, model: each.id,
                parts: Self.parts(agent, total * (model == nil ? each.share : 1), model: each.id)))
          }
          for (index, share) in agent.projects.enumerated() where share > 0 {
            let path = Self.projects[index]
            guard project == nil || project == path ?? "" else { continue }
            projects.append(
              ProjectUsage(
                agentId: agent.id, project: path, scratch: false,
                parts: Self.parts(agent, total * (project == nil ? share : 1), model: model)))
          }
        }
        let ids = Self.agents.filter { ($0.hosts[host] ?? 0) > 0 }.map(\.id)
        let calendar = UsageCalendar()
        return try JSONValue(
          encoding: UsageSummary(
            days: days, clock: clock, models: models, projects: projects,
            sources: Dictionary(
              uniqueKeysWithValues: ids.map { ($0, $0 == "claude-code" || $0 == "codex" ? .log : .kettu) }),
            first: calendar.add(days: -Self.since, to: calendar.day(of: now)), agents: ids,
            pricesAsOf: Date(timeIntervalSince1970: now / 1000).formatted(.iso8601.year().month().day())))
      }

      static let empty = UsageSummary(
        days: [], models: [], projects: [], sources: [:], first: nil, agents: [], pricesAsOf: "2026-12-22")

      func status(now: Double, page: String?) throws -> JSONValue {
        let first = page == "usage-first"
        let since = now - Double(Self.since) * 86_400_000
        return try JSONValue(
          encoding: UsageStatus(
            fromComputer: page != "usage-none",
            scanning: first
              ? try? (["files": 5, "bytes": 1000, "doneFiles": 3, "doneBytes": 600] as JSONValue).decode() : nil,
            recordSince: nil,
            logs: page == "usage-none"
              ? []
              : ["claude-code", "codex", "opencode"].map {
                UsageLogStatus(
                  agentId: $0, locations: [], found: true, rows: 4_200, first: since, last: now,
                  syncedAt: first ? nil : now - 2 * 60_000, error: nil)
              }, unavailable: false))
      }
    }

    // MARK: The channel

    /// The fixture answers, with the agents and usage of one computer, and a refresh or a spend
    /// that fails or waits where a state needs it.
    final class Channel: HostChannel {
      private let base: [String: JSONValue]
      private let agents: Mutex<[JSONValue]>
      private let usage: Usage
      private let page: String?
      private let spends = Mutex(0)
      private let stream: AsyncStream<ChannelMessage>
      private let events: AsyncStream<ChannelMessage>.Continuation

      init(base: [String: JSONValue], agents: [JSONValue], usage: Usage, offline: Bool) {
        self.base = base
        self.agents = Mutex(agents)
        self.usage = usage
        page = UsageGallery.page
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
        case "usage.summary":
          if page == "usage-first" { try await Task.sleep(for: .seconds(3600)) }
          return page == "usage-none"
            ? try JSONValue(encoding: Usage.empty) : try usage.summary(params, now: now, filters: page != "usage-old")
        case "usage.status": return try usage.status(now: now, page: page)
        case "usage.sync": return .null
        case "usage.externalQuotas" where page != "usage-old", "usage.refreshExternalQuotas" where page != "usage-old":
          return usage.host == "mac" && page != "usage-none"
            ? UsageGallery.external(now) : ["sources": [], "cards": []]
        case "agents.refreshLimits":
          if page == "usage-states", agentId == "codex" { try await Task.sleep(for: .seconds(3600)) }
          return .null
        case "agents.spendReset":
          let tries = spends.withLock { count in
            count += 1
            return count
          }
          if page == "usage-fail" && tries == 1 {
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

      func emit(_ event: JSONValue) { events.yield(.event(event)) }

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
