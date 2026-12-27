#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// Three computers on fixtures for Routines, for what a test host cannot make: a run waiting on a
  /// command, one at work, routines paused near and at a plan limit, a failure nobody saw, a queued
  /// run, a finished one-time routine, an offline computer, and a run history with a catch-up and a
  /// failure. A Debug build launched with `-KettuGallery routines` opens the Routines tab on the
  /// first computer, `routines-all` on all three and `routines-empty` on one with none yet. None of
  /// it is in a Release build.
  enum RoutinesGallery {
    static var page: String? {
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return ["routines", "routines-all", "routines-empty"].contains(name) ? name : nil
    }

    static var isOn: Bool { page != nil }

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      let empty = page == "routines-empty"
      let mac = HostModel(
        info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
        channel: Channel(base: base, fixtures: empty ? Fixtures() : macFixtures(now), offline: false))
      guard page == "routines-all" else { return [mac] }
      return [
        mac,
        HostModel(
          info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: Channel(base: base, fixtures: boxFixtures(now), offline: false)),
        HostModel(
          info: HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows", version: "0.2.4"),
          channel: Channel(base: base, fixtures: Fixtures(), offline: true)),
      ]
    }

    // MARK: Times

    private static let minute = 60_000.0
    private static let hour = 3_600_000.0
    private static let day = 86_400_000.0

    /// Today's `hour`:`minute` plus `days`, in local time.
    private static func at(_ hour: Int, _ minute: Int = 0, days: Int = 0) -> Double {
      let calendar = Calendar.current
      let today = calendar.startOfDay(for: .now)
      let date = calendar.date(byAdding: .day, value: days, to: today) ?? today
      return (calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date).timeIntervalSince1970
        * 1000
    }

    /// The next local `hour`:`minute` after now.
    private static func next(_ hour: Int, _ minute: Int = 0, now: Double) -> Double {
      let today = at(hour, minute)
      return today > now ? today : at(hour, minute, days: 1)
    }

    private static func clock(_ ms: Double) -> String {
      let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: ms / 1000))
      return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    // MARK: Fixtures

    struct Fixtures: Sendable {
      var routines: [JSONValue] = []
      var runs: [String: JSONValue] = [:]
      var requests: [String: JSONValue] = [:]
      var sessions: [JSONValue] = []
    }

    private static let tracker = "/Users/me/Dev/habit-tracker"
    private static let web = "/Users/me/Dev/habits-web"
    private static let notes = "/Users/me/Dev/notes-api"

    private static func schedule(daily time: String) -> JSONValue {
      ["kind": "weekly", "days": [0, 1, 2, 3, 4, 5, 6], "time": .string(time)]
    }

    private static func weekly(_ days: [Int], _ time: String) -> JSONValue {
      ["kind": "weekly", "days": .array(days.map { .int($0) }), "time": .string(time)]
    }

    private static func run(
      _ id: String, routine: String, status: String, trigger: String = "schedule", scheduledFor: Double?,
      startedAt: Double?, workingMs: Double, ended: Bool = true, output: String? = nil, error: String? = nil,
      session: String? = nil
    ) -> JSONValue {
      [
        "id": .string(id), "routineId": .string(routine), "trigger": .string(trigger),
        "scheduledFor": scheduledFor.map(JSONValue.double) ?? .null, "count": 1, "status": .string(status),
        "reason": nil, "sessionId": session.map(JSONValue.string) ?? .string("s-\(id)"),
        "startedAt": startedAt.map(JSONValue.double) ?? .null,
        "endedAt": ended ? startedAt.map { .double($0 + workingMs) } ?? .null : .null,
        "workingMs": .double(workingMs), "stopReason": nil,
        "error": error.map { ["message": .string($0)] } ?? .null, "output": output.map(JSONValue.string) ?? .null,
        "usage": nil, "changedFiles": [], "seen": true,
      ]
    }

    private static func routine(
      _ id: String, _ name: String, prompt: String, agent: String = "claude-code", project: String? = tracker,
      model: String? = "claude-sonnet-5-5", schedule: JSONValue, level: String = "read", web: Bool = false,
      enabled: Bool = true, state: String = "on", next: Double? = nil, pause: JSONValue = .null,
      active: JSONValue = .null, last: JSONValue = .null, failed: Int = 0
    ) -> JSONValue {
      [
        "id": .string(id), "name": .string(name), "prompt": .string(prompt), "agentId": .string(agent),
        "projectPath": project.map(JSONValue.string) ?? .null,
        "options": .array(model.map { [["id": "model", "value": .string($0)]] } ?? []),
        "trigger": ["kind": "schedule", "schedule": schedule],
        "scope": ["level": .string(level), "web": .bool(web)], "timeLimitMinutes": 60, "enabled": .bool(enabled),
        "createdAt": 0, "updatedAt": 0, "checkedThrough": 0, "state": .string(state),
        "nextRunAt": next.map(JSONValue.double) ?? .null, "pause": pause, "activeRun": active, "lastRun": last,
        "unseen": ["failed": .int(failed), "ended": 0], "sessions": 12,
      ]
    }

    /// A run session's summary, so the computer says it reports run state and requests are read
    /// with `sessions.requests`; routine runs are listed under their routines, not on Home.
    private static func session(_ id: String, title: String, now: Double) -> JSONValue {
      [
        "id": .string(id), "agentId": "claude-code", "projectPath": .string(tracker), "scratch": false,
        "title": .string(title), "status": "awaiting_permission", "attention": "permission", "permissionCount": 1,
        "createdAt": .double(now - hour), "updatedAt": .double(now - 12 * minute), "parentId": nil,
        "origin": "routine", "routine": nil, "task": nil, "description": nil, "missing": false, "branch": nil,
        "pr": nil, "prs": [], "cache": nil, "model": nil, "pinnedAt": nil, "archivedAt": nil, "acpSessionId": nil,
        "plan": nil, "turnStartedAt": .double(now - 15 * minute), "activity": nil, "phase": nil, "lastTurn": nil,
      ]
    }

    private static func macFixtures(_ now: Double) -> Fixtures {
      var out = Fixtures()
      // The waiting run was due on the half hour before the last quarter, so it waited minutes.
      let due = ((now - 15 * minute) / (30 * minute)).rounded(.down) * 30 * minute
      let waitingSince = due + 3 * minute
      let sweepRun = run(
        "run-sweep", routine: "r-sweep", status: "waiting", scheduledFor: due, startedAt: due, workingMs: 3 * minute,
        ended: false, session: "s-sweep")
      let sweepLast = run(
        "run-sweep-1", routine: "r-sweep", status: "succeeded", scheduledFor: due - day, startedAt: due - day,
        workingMs: 4 * minute, output: "All 412 tests passed; the two flaky sync tests passed on the second try.")
      let linksRun = run(
        "run-links", routine: "r-links", status: "running", scheduledFor: now - 2 * minute,
        startedAt: now - 2 * minute, workingMs: 0, ended: false)
      let changelogRuns: [JSONValue] = [
        run(
          "run-cl-1", routine: "r-changelog", status: "succeeded", scheduledFor: at(17, days: -1),
          startedAt: at(17, days: -1), workingMs: 2 * minute,
          output:
            "3 entries under Unreleased: the JSON flag for reports, the streak reset fix and a faster sync job."),
        run(
          "run-cl-2", routine: "r-changelog", status: "succeeded", trigger: "catch-up", scheduledFor: at(17, days: -3),
          startedAt: at(17, 12, days: -3), workingMs: 48_000, output: "Nothing was merged since Wednesday."),
        run(
          "run-cl-3", routine: "r-changelog", status: "failed", scheduledFor: at(17, days: -4),
          startedAt: at(17, days: -4), workingMs: 6_000, error: "weekly limit reached, back Thu"),
      ]
      out.routines = [
        routine(
          "r-sweep", "Nightly test sweep",
          prompt: "Run the full test suite and explain each failure with its likely cause.",
          schedule: schedule(daily: clock(due)), level: "read", next: due + day, active: sweepRun, last: sweepLast),
        routine(
          "r-links", "Docs link check", prompt: "Find broken links in the docs and list the pages they are on.",
          project: web, schedule: ["kind": "every", "minutes": 360, "from": .double(at(0))], web: true,
          next: now + 6 * hour - 2 * minute, active: linksRun),
        routine(
          "r-changelog", "Changelog draft",
          prompt:
            "Draft release notes from what was merged into main since the last run, grouped by area. Do not change any file.",
          schedule: schedule(daily: "17:00"), next: next(17, now: now), last: changelogRuns[0]),
        routine(
          "r-audit", "Dependency audit", prompt: "Check the dependencies for updates and known vulnerabilities.",
          agent: "codex", model: "gpt-5.5", schedule: weekly([1], "08:30"), web: true, state: "paused",
          pause: ["agentId": "codex", "window": "five_hour", "usedPercent": 92, "resetsAt": .double(now + 2 * hour)]),
        routine(
          "r-review", "Weekly review",
          prompt: "Summarize what changed in the project this week and what is still open.", agent: "codex",
          model: "gpt-5.5", schedule: weekly([0], "20:00"), enabled: false, state: "off"),
      ]
      out.runs = [
        "r-sweep": ["runs": [sweepRun, sweepLast], "older": nil],
        "r-links": ["runs": [linksRun], "older": nil],
        "r-changelog": ["runs": .array(changelogRuns), "older": nil],
        "r-audit": ["runs": [], "older": nil],
        "r-review": ["runs": [], "older": nil],
      ]
      out.requests["s-sweep"] = [
        "entries": [
          [
            "kind": "tool", "id": "t-sweep", "title": "Run pnpm test --all", "toolKind": "execute",
            "status": "pending", "content": [], "locations": [],
            "permission": [
              "requestId": "r-sweep-ask",
              "options": [
                ["id": "allow-once", "name": "Allow once", "kind": "allow_once"],
                ["id": "reject-once", "name": "Deny", "kind": "reject_once"],
              ],
            ],
            "permissionResult": nil, "rawInput": "pnpm test --all",
            "description": "Runs every test, the slow integration ones included.",
          ]
        ],
        "askedAt": ["t-sweep": .double(waitingSince)], "suggestions": [],
      ]
      out.sessions = [session("s-sweep", title: "Nightly test sweep", now: now)]
      return out
    }

    private static func boxFixtures(_ now: Double) -> Fixtures {
      var out = Fixtures()
      let failed = run(
        "run-sync", routine: "r-sync", status: "failed", scheduledFor: at(3, days: -1), startedAt: at(3, days: -1),
        workingMs: 9 * minute, error: "pnpm bench exited with code 1")
      let queued = run(
        "run-digest", routine: "r-digest", status: "queued", scheduledFor: now - minute, startedAt: nil, workingMs: 0,
        ended: false)
      let once = run(
        "run-notes", routine: "r-notes", status: "succeeded", scheduledFor: at(10, days: -2),
        startedAt: at(10, days: -2), workingMs: 3 * minute, output: "Release notes for 0.4.0 are in docs/releases.md.")
      out.routines = [
        routine(
          "r-sync", "Sync job benchmark", prompt: "Benchmark the sync job and compare it with last night's run.",
          agent: "codex", project: notes, model: "gpt-5.5", schedule: schedule(daily: "03:00"), level: "commands",
          next: next(3, now: now), last: failed, failed: 1),
        routine(
          "r-digest", "Weekly digest", prompt: "Write a short digest of this week's merged pull requests.",
          project: notes, schedule: weekly([1], "09:00"), next: next(9, now: now) + 3 * day, active: queued),
        routine(
          "r-triage", "Morning triage",
          prompt:
            "Summarize the issues and pull requests opened or updated since the last run, and flag anything urgent.",
          project: notes, schedule: weekly([1, 2, 3, 4, 5], "09:00"), state: "paused",
          pause: ["agentId": "claude-code", "window": "seven_day", "usedPercent": nil, "resetsAt": .double(now + day)]
        ),
        routine(
          "r-notes", "Release notes for 0.4.0", prompt: "Draft the release notes for 0.4.0 from the merged changes.",
          project: notes, schedule: ["kind": "once", "at": "2026-11-21T10:00"], enabled: false, state: "done",
          last: once),
      ]
      out.runs = [
        "r-sync": ["runs": [failed], "older": nil], "r-digest": ["runs": [queued], "older": nil],
        "r-triage": ["runs": [], "older": nil], "r-notes": ["runs": [once], "older": nil],
      ]
      return out
    }

    // MARK: The whole app's demo

    /// The routines of the demo's MacBook Pro and build-box, each with a long history: one waiting
    /// on a site, one that failed twice in a row, one of a Bot and one that is off.
    static func demo() -> (mac: any HostChannel, box: any HostChannel) {
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      return (
        Channel(base: base, fixtures: demoMac(now), offline: false),
        Channel(base: base, fixtures: demoBox(now), offline: false)
      )
    }

    /// The latest `count` times a routine of `days` (Sunday is 0) was due, the newest first.
    private static func past(_ days: Set<Int>, _ hour: Int, _ count: Int, now: Double) -> [Double] {
      (0..<400).lazy.map { at(hour, days: -$0) }.filter { time in
        let weekday = Calendar.current.component(.weekday, from: Date(timeIntervalSince1970: time / 1000)) - 1
        return time < now - 10 * minute && days.contains(weekday)
      }.prefix(count).map { $0 }
    }

    /// The next time after now a routine of `days` is due.
    private static func coming(_ days: Set<Int>, _ hour: Int, now: Double) -> Double {
      (0..<8).lazy.map { at(hour, days: $0) }.first { time in
        let weekday = Calendar.current.component(.weekday, from: Date(timeIntervalSince1970: time / 1000)) - 1
        return time > now && days.contains(weekday)
      } ?? now + day
    }

    /// A run of a history: the failed and skipped ones by their place, everything else succeeded.
    private static func history(
      _ routine: String, times: [Double], failed: [Int: String] = [:], skipped: Set<Int> = [], outputs: [String],
      took: Double
    ) -> [JSONValue] {
      times.enumerated().map { index, time in
        let id = "\(routine)-\(index)"
        if skipped.contains(index) {
          return [
            "id": .string(id), "routineId": .string(routine), "trigger": "schedule", "scheduledFor": .double(time),
            "count": 1, "status": "skipped", "reason": "overlap", "sessionId": nil, "startedAt": nil, "endedAt": nil,
            "workingMs": 0, "stopReason": nil, "error": nil, "output": nil, "usage": nil, "changedFiles": [],
            "seen": true,
          ]
        }
        let error = failed[index]
        return run(
          id, routine: routine, status: error == nil ? "succeeded" : "failed", scheduledFor: time, startedAt: time,
          workingMs: took + Double(index % 5) * 9_000, output: error == nil ? outputs[index % outputs.count] : nil,
          error: error)
      }
    }

    private static func demoMac(_ now: Double) -> Fixtures {
      var out = Fixtures()
      let weekdays: Set<Int> = [1, 2, 3, 4, 5]
      let fridays = past([5], 17, 18, now: now)
      let asked = fridays[0] + 4 * minute
      let waiting = run(
        "r-weekly-now", routine: "r-weekly", status: "waiting", scheduledFor: fridays[0], startedAt: fridays[0],
        workingMs: 4 * minute, ended: false, session: "s-weekly")
      let reports = history(
        "r-weekly", times: Array(fridays.dropFirst()),
        outputs: ["The week is written up: 214 check-ins, 3 new streaks, 2 things shipped."], took: 5 * minute)
      let triage = history(
        "r-morning", times: past(weekdays, 9, 22, now: now), failed: [17: "GitHub did not answer in time"],
        skipped: [10],
        outputs: [
          "3 new issues, 1 duplicate closed.\n\n**One to think about, #208:** should the grid start on Monday for everyone?",
          "5 new issues, all labeled.", "No new issues.",
        ], took: 134_000)
      let packages = history(
        "r-packages", times: past([0, 1, 2, 3, 4, 5, 6], 8, 27, now: now).dropFirst(7).map { $0 },
        failed: [6: "npm did not answer"], skipped: [15],
        outputs: ["2 packages behind.", "Everything is up to date."], took: 48_000)
      var morning = routine(
        "r-morning", "Morning triage",
        prompt: "Go through new issues in habit-tracker, close duplicates and say what needs a decision.",
        schedule: weekly([1, 2, 3, 4, 5], "09:00"), level: "commands", web: true,
        next: coming(weekdays, 9, now: now), last: triage[0])
      if case .object(var fields) = morning {
        fields["botId"] = "bot-devmgr01"
        morning = .object(fields)
      }
      out.routines = [
        routine(
          "r-weekly", "Weekly report", prompt: "Write the week up as a page: check-ins, streaks, what shipped.",
          schedule: weekly([5], "17:00"), next: coming([5], 17, now: now), active: waiting, last: reports[0]),
        morning,
        routine(
          "r-packages", "Dependency check", prompt: "Check the dependencies for updates and known problems.",
          schedule: schedule(daily: "08:00"), web: true, enabled: false, state: "off", last: packages[0]),
      ]
      out.runs = [
        "r-weekly": ["runs": .array([waiting] + reports), "older": nil],
        "r-morning": ["runs": .array(triage), "older": nil],
        "r-packages": ["runs": .array(packages), "older": nil],
      ]
      out.requests["s-weekly"] = [
        "entries": [
          [
            "kind": "tool", "id": "t-weekly", "title": "Fetch https://github.com/sam/habit-tracker/pulls",
            "toolKind": "fetch", "status": "pending", "content": [], "locations": [],
            "permission": [
              "requestId": "r-weekly-ask",
              "options": [
                ["id": "allow-once", "name": "Allow once", "kind": "allow_once"],
                ["id": "allow-always", "name": "Always allow github.com", "kind": "allow_always"],
                ["id": "reject-once", "name": "Deny", "kind": "reject_once"],
              ],
            ],
            "permissionResult": nil, "rawInput": "https://github.com/sam/habit-tracker/pulls",
            "description": "It wants to read the pull requests merged this week.",
          ]
        ],
        "askedAt": ["t-weekly": .double(asked)], "suggestions": [],
      ]
      out.sessions = [session("s-weekly", title: "Weekly report", now: now)]
      return out
    }

    private static func demoBox(_ now: Double) -> Fixtures {
      var out = Fixtures()
      let reason =
        "The arm64 runner is out of disk space.\nThe build stopped at “Copy frameworks” with 212 MB left. Old build caches take up 38 GB. The run before it stopped in the same place."
      let every: Set<Int> = [0, 1, 2, 3, 4, 5, 6]
      let nightly = history(
        "r-nightly", times: past(every, 2, 22, now: now), failed: [0: reason, 1: reason], skipped: [7],
        outputs: ["Both builds passed."], took: 242_000)
      out.routines = [
        routine(
          "r-nightly", "Nightly build check", prompt: "Build the app for arm64 and x64, report what breaks.",
          agent: "codex", project: "/srv/notes-api", model: "gpt-5.5", schedule: schedule(daily: "02:00"),
          next: coming(every, 2, now: now), last: nightly[0], failed: 2)
      ]
      out.runs = ["r-nightly": ["runs": .array(nightly), "older": nil]]
      return out
    }

    // MARK: The channel

    /// The fixture answers of one computer: its routines and their runs, a waiting run's request,
    /// and changes merged into the routine they change.
    final class Channel: HostChannel {
      private let base: [String: JSONValue]
      private let fixtures: Mutex<Fixtures>
      private let stream: AsyncStream<ChannelMessage>
      private let events: AsyncStream<ChannelMessage>.Continuation

      init(base: [String: JSONValue], fixtures: Fixtures, offline: Bool) {
        self.base = base
        self.fixtures = Mutex(fixtures)
        let (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
        self.stream = stream
        self.events = events
        events.yield(.state(offline ? .hostOffline(since: Date(timeIntervalSinceNow: -20 * 3600)) : .connected))
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        let routineId = params["routineId"]?.stringValue ?? ""
        let sessionId = params["sessionId"]?.stringValue ?? ""
        switch method {
        case "routines.list":
          // After the sessions list, which says the computer reports run state, as on a real host.
          try? await Task.sleep(for: .milliseconds(500))
          return ["routines": .array(fixtures.withLock { $0.routines }), "problem": nil]
        case "routines.runs": return fixtures.withLock { $0.runs[routineId] } ?? ["runs": [], "older": nil]
        case "routines.markSeen", "routines.cancelRun": return .null
        case "routines.update":
          guard case .object(let changes)? = params["changes"] else { return .null }
          let changed = fixtures.withLock { fixtures -> JSONValue in
            guard let index = fixtures.routines.firstIndex(where: { $0["id"]?.stringValue == routineId }),
              case .object(var routine) = fixtures.routines[index]
            else { return .null }
            routine.merge(changes) { _, new in new }
            if let enabled = changes["enabled"]?.boolValue { routine["state"] = enabled ? "on" : "off" }
            fixtures.routines[index] = .object(routine)
            return .object(routine)
          }
          events.yield(.event(["type": "routine.changed", "routine": changed]))
          return changed
        case "sessions.requests":
          return fixtures.withLock { $0.requests[sessionId] } ?? ["entries": [], "askedAt": [:], "suggestions": []]
        case "sessions.list": return .array(fixtures.withLock { $0.sessions })
        case "tasks.list", "artifacts.list": return []
        case "agents.options": return Self.options
        default:
          if let answer = base[method] { return answer }
          throw HostRequestError(code: "unknown_method", message: method)
        }
      }

      func messages() -> AsyncStream<ChannelMessage> { stream }

      private static let options: JSONValue = [
        [
          "agentId": "claude-code",
          "config": [
            [
              "id": "model", "name": "Model", "category": "model", "type": "select", "value": "claude-sonnet-5-5",
              "choices": [
                ["value": "claude-fable-5-2", "name": "Fable 5.2"], ["value": "claude-opus-5-5", "name": "Opus 5.5"],
                ["value": "claude-sonnet-5-5", "name": "Sonnet 5.5"],
                ["value": "claude-haiku-5-5", "name": "Haiku 5.5"],
              ],
            ]
          ],
          "levels": [:], "remembered": [:], "defaults": [:], "observedAt": 0,
        ],
        [
          "agentId": "codex",
          "config": [
            [
              "id": "model", "name": "Model", "category": "model", "type": "select", "value": "gpt-5.5",
              "choices": [["value": "gpt-5.5", "name": "GPT-5.5"]],
            ]
          ],
          "levels": [:], "remembered": [:], "defaults": [:], "observedAt": 0,
        ],
      ]
    }
  }
#endif
