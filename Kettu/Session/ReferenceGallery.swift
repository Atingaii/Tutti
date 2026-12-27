#if DEBUG
  import Foundation
  import KettuKit

  /// Two computers on fixtures for the sessions and Bot requests a thread names: a mark of each
  /// state, a title of its own words, an id in inline code, a record on another computer, one off
  /// the lists, and sent messages that reference sessions. A Debug build launched with
  /// `-KettuGallery refs` opens the thread `-KettuRefPage` names: `marks`, `edges`, `sent`, `long`,
  /// `live`, whose references change and whose reply streams while it is open, or `bot`, the marks
  /// in a Bot's chat. None of it is in a Release build.
  enum ReferenceGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "refs" }
    private static var page: String { UserDefaults.standard.string(forKey: "KettuRefPage") ?? "marks" }

    private static let mac = "gallery-macbook"
    private static let box = "gallery-linux"
    private static let thread = id(0)
    private static let project = "/Users/me/Dev/habit-tracker"
    private static let site = "/Users/me/Dev/habits-site"
    private static let bot = "bot-gallery"

    private static func id(_ index: Int) -> String {
      "5e55a000-0000-4000-8000-" + String(format: "%012x", index)
    }
    private static func request(_ index: Int) -> String { "req-" + String(format: "%012x", 0xa0_0000 + index) }

    // MARK: Computers

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      var answers = ComputersGallery.answers()
      for method in ["sessions.watch", "sessions.unwatch"] { answers[method] = .null }
      answers["sessions.requests"] = ["entries": [], "askedAt": [:], "suggestions": []]
      answers["projects.list"] = .array(
        [project, site].enumerated().map { index, path in
          [
            "path": .string(path), "name": .string(SessionLocationInfo.lastPathComponent(path)), "missing": false,
            "lastOpenedAt": .double(now), "pinnedAt": nil, "archivedAt": nil, "order": .int(index),
          ]
        })
      var other = answers
      answers["sessions.list"] = .array(sessions(now))
      answers["bots.list"] = ["bots": [botRecord(now)], "requests": .array(requests(now)), "channels": []]
      other["sessions.list"] = [
        session(
          id(20), "Rebuild the arm64 packages", now, ["status": "running", "turnStartedAt": .double(now - 90_000)])
      ]
      other["bots.list"] = ["bots": [], "requests": [], "channels": []]
      let open = snapshot(now)
      let blank: @MainActor @Sendable (String, String) -> JSONValue? = { method, id in
        guard method == "sessions.open" else { return nil }
        return id == thread ? open : opened(id, [say("a-\(id)", "This is the session the reference opened.", now)], now)
      }
      let channel = PanelChannel(answers: answers, seed: nil, made: blank)
      if page == "live" { play(on: channel, now) }
      return [
        HostModel(
          info: HostInfo(id: mac, name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: channel),
        HostModel(
          info: HostInfo(id: box, name: "Linux Server", kind: .desktop, system: "Linux", version: "0.2.4"),
          channel: PanelChannel(answers: other, seed: nil, made: blank)),
      ]
    }

    /// Opens the thread once the lists are read, as a tap on its row would.
    static func stage(_ app: AppModel) {
      Task {
        for _ in 0..<100 where !app.hosts.allSatisfy(\.loaded) { try? await Task.sleep(for: .milliseconds(50)) }
        if page == "bot" {
          app.open(.botChat(BotChatRoute(hostId: mac, botId: bot, chatId: "main")))
        } else {
          app.open(.session(SessionRef(hostId: mac, sessionId: thread)))
        }
      }
    }

    // MARK: Records

    private static func session(
      _ id: String, _ title: String, _ now: Double, _ changes: [String: JSONValue] = [:]
    ) -> JSONValue {
      var fields: [String: JSONValue] = [
        "id": .string(id), "agentId": "claude-code", "projectPath": .string(project), "scratch": false,
        "title": .string(title), "status": "ready", "attention": "none", "permissionCount": 0,
        "createdAt": .double(now - 3_600_000), "updatedAt": .double(now - 60_000), "parentId": nil, "origin": "user",
        "routine": nil, "task": nil, "description": nil, "missing": false, "branch": nil, "pr": nil, "prs": [],
        "cache": nil, "model": "opus", "pinnedAt": nil, "archivedAt": nil, "acpSessionId": nil, "plan": nil,
        "turnStartedAt": nil, "activity": nil, "phase": nil, "lastTurn": nil,
      ]
      fields.merge(changes) { _, new in new }
      return .object(fields)
    }

    private static func sessions(_ now: Double) -> [JSONValue] {
      var thread: [String: JSONValue] = page == "live" ? ["status": "running", "turnStartedAt": .double(now)] : [:]
      if page == "bot" {
        thread = ["origin": "bot_main", "bot": ["botId": .string(bot), "botName": "Dev", "role": "main"]]
      }
      return [
        session(Self.thread, "Where the release stands", now, thread),
        session(
          id(1), "Pick a name for the export command", now,
          ["status": "awaiting_permission", "attention": "permission", "permissionCount": 1]),
        session(
          id(2), "Add a weekly habit grid view", now, ["status": "running", "turnStartedAt": .double(now - 9000)]),
        session(id(3), "Watch the nightly sync", now, ["stillRunning": ["commands": 1]]),
        session(id(4), "Speed up the sync job", now, ["interrupted": ["at": .double(now - 5000)]]),
        session(id(5), "Retry sync on a 503", now, ["attention": "error"]),
        session(id(6), "Why does the streak reset at midnight?", now),
        session(id(7), "New landing page copy", now, ["projectPath": .string(site)]),
      ]
    }

    private static func requests(_ now: Double) -> [JSONValue] {
      func made(_ index: Int, _ title: String, _ status: String, _ changes: [String: JSONValue] = [:]) -> JSONValue {
        var fields: [String: JSONValue] = [
          "id": .string(request(index)), "botId": .string(bot), "title": .string(title), "prompt": .string(title),
          "source": ["kind": "main"], "targetHostId": nil, "targetHostName": "MacBook Pro",
          "targetPlatform": "darwin", "projectPath": .string(project), "projectName": "habit-tracker",
          "agentId": "claude-code", "model": "opus", "scope": ["level": "edit", "web": true], "worktree": false,
          "branch": nil, "sessionId": nil, "status": .string(status), "summary": nil, "error": nil, "dedupKey": nil,
          "createdAt": .double(now - 900_000), "updatedAt": .double(now - 60_000), "startedAt": nil, "endedAt": nil,
          "archivedAt": nil,
        ]
        fields.merge(changes) { _, new in new }
        return .object(fields)
      }
      return [
        made(1, "Update the store screenshots", "queued"),
        made(2, "Write the release notes", "delivered", ["endedAt": .double(now - 60_000)]),
        made(
          3, "Test the packages on Linux", "running",
          ["targetHostId": .string(box), "targetHostName": "Linux Server", "sessionId": .string(id(20))]),
      ]
    }

    private static func botRecord(_ now: Double) -> JSONValue {
      [
        "id": .string(bot), "name": "Dev", "handle": "dev", "description": "",
        "avatar": ["kind": "preset", "preset": "architect", "palette": "fox"], "agentId": "claude-code",
        "model": "opus", "effort": nil, "targets": [], "scope": ["level": "edit", "web": true],
        "limits": ["maxConcurrent": nil, "maxDaily": nil, "timeLimitMinutes": nil, "maxUnattendedRounds": nil],
        "paused": false, "mainSessionId": page == "bot" ? .string(thread) : nil,
        "chats": page == "bot"
          ? [
            [
              "id": "main", "kind": "main", "sessionId": .string(thread), "title": "Dev", "archived": false,
              "createdAt": .double(now), "updatedAt": .double(now),
            ]
          ] : [],
        "createdAt": .double(now - 9_000_000), "updatedAt": .double(now - 60_000), "roleMarkdown": "",
        "status": "running", "unread": false, "activeCount": 1, "needsYouCount": 0, "pendingHostCount": 0,
        "todayCount": 3, "memoryCount": 0, "lastActivityAt": .double(now - 60_000),
      ]
    }

    // MARK: Threads

    private static func say(_ id: String, _ markdown: String, _ at: Double, streaming: Bool = false) -> JSONValue {
      [
        "kind": "agent", "id": .string(id), "markdown": .string(markdown), "attachments": [],
        "streaming": .bool(streaming), "at": .double(at),
      ]
    }

    private static func ask(_ id: String, _ text: String, _ at: Double) -> JSONValue {
      ["kind": "user", "id": .string(id), "content": [["type": "text", "text": .string(text)]], "at": .double(at)]
    }

    private static func opened(_ id: String, _ entries: [JSONValue], _ now: Double) -> JSONValue {
      let running = page == "live" && id == thread
      return [
        "session": [
          "id": .string(id), "agentId": "claude-code", "projectPath": .string(project), "acpSessionId": nil,
          "status": running ? "running" : "ready",
          "title": id == thread ? "Where the release stands" : nil, "config": [], "commands": [], "usage": nil,
          "error": nil, "turnStartedAt": running ? .double(now) : nil, "turnStartUsed": nil,
          "createdAt": .double(now - 3_600_000), "updatedAt": .double(now), "parentId": nil, "origin": "user",
          "routine": nil, "subagent": nil, "queue": [], "queuePaused": false,
        ],
        "entries": .array(entries), "seq": 0, "older": nil, "plan": nil,
      ]
    }

    private static func snapshot(_ now: Double) -> JSONValue {
      let entries: [JSONValue] =
        switch page {
        case "edges": [ask("u", "Which of these are open?", now - 60_000), say("m", edges, now - 30_000)]
        case "sent": sent(now)
        case "long": [ask("u", "List every step", now - 60_000), say("m", long, now - 30_000)]
        case "live": [ask("u", "Keep me posted", now - 60_000), say("m", marks, now - 30_000)]
        default: [ask("u", "Where does the release stand?", now - 60_000), say("m", marks, now - 30_000)]
        }
      return opened(thread, entries, now)
    }

    private static func link(_ index: Int) -> String { "[\(id(index))](kettu://session/\(id(index)))" }

    private static var marks: String {
      """
      Here is where each part stands:

      - \(link(1))
      - [](kettu://request/\(request(1)))
      - \(link(2))
      - \(link(3))
      - \(link(4))
      - \(link(5))
      - `\(request(2))`
      - `\(id(6))`

      The packages build in [](kettu://session/\(box)/\(id(20))), and [the tests on Linux](kettu://request/\(request(3))) \
      start after that.
      """
    }

    private static var edges: String {
      """
      Own words: [the grid view](kettu://session/\(id(2))) comes first.

      Not on this device: [an old experiment](kettu://session/\(id(99))) and `\(id(98))`.

      Not references: `8cad0f6`, `req-12`, [the docs](https://example.com/docs), \
      [a deeper path](kettu://session/a/b/c).

      ```
      \(id(2))
      kettu://session/\(id(2))
      ```

      | Step | Work |
      | --- | --- |
      | Build | \(link(20)) |
      | Notes | `\(request(2))` |
      """
    }

    private static var long: String {
      (1...60).map { step in
        "\(step). \(link(step % 7 + 1)) comes before `\(request(step % 3 + 1))`, then the step after it can start."
      }.joined(separator: "\n")
    }

    private static func sent(_ now: Double) -> [JSONValue] {
      let old =
        "Referenced project sessions (use `get_session`, `read_session_history`, or `send_message` with exact `id`):"
      let new =
        "Referenced sessions (the user picked these; read them with get_session / read_session_history and message them with send_message, using the exact id):"
      func line(_ index: Int, _ title: String, _ path: String, _ rest: String = "") -> String {
        "- [\(title)](kettu://session/\(id(index))) (`sessionId`: `\(id(index))`, `project`: `\(path)`\(rest))"
      }
      let grid = line(2, "Add a weekly habit grid view", project)
      let page = line(7, "New landing page copy", site)
      let remote = line(
        20, "Rebuild the arm64 packages", project, ", `host`: `\(box)`, `hostName`: `Linux Server`, `status`: `running`"
      )
      return [
        ask(
          "u-1",
          "Take the layout from \"Add a weekly habit grid view\" and the words from \"New landing page copy\".\n\n\(old)\n\(grid)\n\(page)",
          now - 90_000),
        say("m-1", "I read both. The layout goes in first.", now - 80_000),
        ask("u-2", "Is \"Rebuild the arm64 packages\" done?\n\n\(new)\n\(remote)", now - 70_000),
        say("m-2", "Not yet, it is still running.", now - 60_000),
        ask("u-3", "This one was cut short.\n\n\(new)\n- [Add a weekly habit grid view](kettu://sess", now - 50_000),
      ]
    }

    // MARK: Live changes

    /// Changes a title and two states, and streams a reply, while the thread is open.
    private static func play(on channel: PanelChannel, _ now: Double) {
      Task {
        try? await Task.sleep(for: .seconds(6))
        channel.emit([
          "type": "session.summary",
          "summary": session(id(2), "Weekly grid view, ready to review", now, ["updatedAt": .double(now)]),
        ])
        channel.emit([
          "type": "session.summary",
          "summary": session(id(1), "Export command: named `habits export`", now, ["status": "running"]),
        ])
        var seq = 0
        @MainActor func send(_ patch: JSONValue) {
          seq += 1
          channel.emit([
            "type": "session.patches",
            "batch": ["sessionId": .string(thread), "seq": .int(seq), "patches": [patch]],
          ])
        }
        send(["op": "entry.add", "entry": say("m-live", "", now, streaming: true)])
        var rest = Substring(long)
        while !rest.isEmpty {
          send(["op": "entry.appendText", "id": "m-live", "text": .string(String(rest.prefix(24)))])
          rest = rest.dropFirst(24)
          try? await Task.sleep(for: .milliseconds(50))
        }
        send(["op": "entry.update", "id": "m-live", "changes": ["streaming": false]])
      }
    }
  }
#endif
