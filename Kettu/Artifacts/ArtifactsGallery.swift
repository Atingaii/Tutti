#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// One computer on fixtures for Artifacts, for what a test host cannot make: pages published
  /// with an access code and visitors, a canvas an agent is drawing on, a page asking to read files,
  /// agents without a mark of their own, a page whose stylesheet arrives late, and Recently deleted.
  /// A Debug build launched with `-KettuGallery artifacts` opens on them; `artifacts-empty` opens on
  /// a computer with none. None of it is in a Release build.
  enum ArtifactsGallery {
    static var page: String? {
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return ["artifacts", "artifacts-empty"].contains(name) ? name : nil
    }

    static var isOn: Bool { page != nil }

    static func hosts() -> [HostModel] {
      var answers = ComputersGallery.answers()
      if case .array(var agents)? = answers["agents.list"], case .object(var agent)? = agents.first {
        agent["id"] = "antigravity"
        agent["name"] = "Antigravity"
        agent["harnessId"] = "antigravity"
        agent["harnessName"] = "Google Antigravity"
        agent["limits"] = []
        agent["account"] = .null
        agents.append(.object(agent))
        answers["agents.list"] = .array(agents)
      }
      let now = Date.now.timeIntervalSince1970 * 1000
      answers["sessions.list"] = .array(Session.all.map { $0.json(now: now) })
      let items = page == "artifacts-empty" ? [] : Item.all(now: now)
      return [
        HostModel(
          info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: Channel(base: answers, items: items, now: now))
      ]
    }

    // MARK: Sessions

    nonisolated private struct Session {
      let id: String
      let agent: String
      let project: String
      let title: String
      let ago: Double

      static let report = Session(
        id: "gs-report", agent: "claude-code", project: Item.tracker, title: "JSON flag for habits report", ago: 6)
      static let grid = Session(id: "gs-grid", agent: "codex", project: Item.web, title: "Grid layout", ago: 1)
      static let audit = Session(
        id: "gs-audit", agent: "antigravity", project: Item.tracker, title: "Onboarding review", ago: 900)
      static let palette = Session(
        id: "gs-palette", agent: "codex", project: Item.web, title: "Dark mode palette", ago: 80)
      static let all = [report, grid, audit, palette]

      func json(now: Double) -> JSONValue {
        [
          "id": .string(id), "agentId": .string(agent), "projectPath": .string(project), "scratch": false,
          "title": .string(title), "status": "closed", "attention": "none", "permissionCount": 0,
          "createdAt": .double(now - (ago + 60) * 60_000), "updatedAt": .double(now - ago * 60_000),
          "parentId": nil, "origin": "user", "routine": nil, "task": nil, "description": nil, "missing": false,
          "branch": nil, "pr": nil, "prs": [], "cache": nil, "model": nil, "pinnedAt": nil,
          // The whole app's demo has sessions of its own on Home.
          "archivedAt": DemoGallery.isOn ? .double(now - ago * 60_000) : nil,
          "plan": nil, "turnStartedAt": nil, "activity": nil, "phase": nil, "lastTurn": nil,
        ]
      }
    }

    // MARK: Artifacts

    nonisolated private struct Item {
      static let tracker = "/Users/me/Dev/habit-tracker"
      static let web = "/Users/me/Dev/habits-web"

      let id: String
      let title: String
      let project: String
      let session: Session
      let version: Int
      /// Minutes since it was last written.
      let ago: Double
      var type: String?
      var canvas = false
      var pages = 0
      var editing = false
      /// Days since it was deleted.
      var deleted: Double?
      var share: (access: ShareAccess, code: String?)?
      var files: [String: String]

      var entry: String {
        canvas
          ? ArtifactPaths.canvas
          : type == "document"
            ? "document.md" : type == "slides" ? "slides.json" : type == "sheet" ? "workbook.json" : "index.html"
      }

      func summary(now: Double) -> JSONValue {
        let size = files.values.reduce(0) { $0 + $1.utf8.count }
        return [
          "id": .string(id), "title": .string(title), "project": .string(project), "sessionId": .string(session.id),
          "version": .int(version), "pages": .int(pages), "canvas": .bool(canvas), "files": .int(files.count),
          "size": .int(size), "createdAt": .double(now - (ago + 600) * 60_000),
          "updatedAt": .double(now - ago * 60_000),
          "deletedAt": deleted.map { .double(now - $0 * 86_400_000) } ?? .null,
          "type": type.map(JSONValue.string) ?? .null, "editing": editing ? [.string(session.id)] : [],
          "scratch": false,
        ]
      }

      func content(version: Int) -> JSONValue {
        let paths = files.keys.sorted { $0 == entry ? true : $1 == entry ? false : $0 < $1 }
        return [
          "title": .string(title), "version": .int(version),
          "html": .string(type == nil && !canvas ? files["index.html"] ?? "" : ""),
          "type": type.map { ["name": .string($0), "format": 1] } ?? .null,
          "files": .array(
            paths.map { path in
              [
                "path": .string(path), "size": .int(files[path]?.utf8.count ?? 0),
                "type": .string(Self.mime(path)), "hash": .string("\(id)-\(path)"),
              ]
            }),
        ]
      }

      static func mime(_ path: String) -> String {
        if path.hasSuffix(".html") { return "text/html; charset=utf-8" }
        if path.hasSuffix(".css") { return "text/css; charset=utf-8" }
        if path.hasSuffix(".md") { return "text/markdown; charset=utf-8" }
        return "application/json; charset=utf-8"
      }

      static func all(now: Double) -> [Item] {
        [
          Item(
            id: "art_grid", title: "Grid screens", project: web, session: .grid, version: 3, ago: 0.5, canvas: true,
            pages: 3, editing: true, files: Pages.canvas),
          Item(
            id: "art_report", title: "Week 45 report", project: tracker, session: .report, version: 7, ago: 23,
            share: (.code, "7KQ2"), files: ["index.html": Pages.report]),
          Item(
            id: "art_flow", title: "Weekly grid flow", project: web, session: .grid, version: 2, ago: 48,
            files: ["index.html": Pages.flow]),
          Item(
            id: "art_palette", title: "Dark mode palette", project: web, session: .palette, version: 2, ago: 85,
            share: (.public, nil), files: ["index.html": Pages.palette, "style.css": Pages.paletteStyle]),
          Item(
            id: "art_streaks", title: "How streaks count", project: tracker, session: .report, version: 1,
            ago: 12 * 1440, type: "document", files: ["document.md": Pages.streaks]),
          Item(
            id: "art_release", title: "0.4 release review", project: web, session: .grid, version: 4, ago: 14 * 1440,
            type: "slides", share: (.public, nil), files: ["slides.json": Pages.release]),
          Item(
            id: "art_audit", title: "Onboarding audit", project: tracker, session: .audit, version: 3, ago: 15 * 1440,
            type: "document", files: ["document.md": Pages.audit]),
          Item(
            id: "art_sync", title: "Sync job timings", project: tracker, session: .report, version: 2, ago: 16 * 1440,
            type: "slides", share: (.code, "M4TX"), files: ["slides.json": Pages.sync]),
          Item(
            id: "art_budget", title: "Hosting budget", project: tracker, session: .report, version: 1, ago: 17 * 1440,
            type: "sheet", files: ["workbook.json": Pages.budget]),
          Item(
            id: "art_draft", title: "Habits draft", project: tracker, session: .report, version: 2, ago: 40 * 1440,
            deleted: 1, files: ["index.html": Pages.draft]),
          Item(
            id: "art_rules", title: "Streak rules, first pass", project: tracker, session: .report, version: 1,
            ago: 40 * 1440, type: "document", deleted: 7, files: ["document.md": Pages.streaks]),
          Item(
            id: "art_old_review", title: "0.3 release review", project: web, session: .grid, version: 6,
            ago: 40 * 1440, type: "slides", deleted: 18, files: ["slides.json": Pages.release]),
          Item(
            id: "art_scratch", title: "Palette scratch", project: web, session: .palette, version: 2, ago: 40 * 1440,
            canvas: true, pages: 2, deleted: 27.2, files: Pages.scratch),
        ]
      }
    }

    // MARK: The host

    nonisolated private final class Channel: HostChannel {
      private let base: [String: JSONValue]
      private let items: [Item]
      private let now: Double
      private let shares: Mutex<[String: (access: ShareAccess, code: String?)]>
      private let asked = Mutex(false)
      private let stream: AsyncStream<ChannelMessage>
      private let events: AsyncStream<ChannelMessage>.Continuation

      init(base: [String: JSONValue], items: [Item], now: Double) {
        self.base = base
        self.items = items
        self.now = now
        var shares: [String: (access: ShareAccess, code: String?)] = [:]
        for item in items { if let share = item.share { shares[item.id] = share } }
        self.shares = Mutex(shares)
        (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
        events.yield(.state(.connected))
      }

      func messages() -> AsyncStream<ChannelMessage> { stream }

      private func item(_ params: JSONValue) throws -> Item {
        guard let item = items.first(where: { $0.id == params["id"]?.stringValue }) else {
          throw HostRequestError(code: "not_found", message: "No such artifact")
        }
        return item
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        switch method {
        case "artifacts.list":
          let deleted = params["deleted"]?.boolValue == true
          return .array(items.filter { ($0.deleted != nil) == deleted }.map { $0.summary(now: now) })
        case "artifacts.read":
          let item = try item(params)
          return item.content(version: params["version"]?.intValue ?? item.version)
        case "artifacts.file":
          let item = try item(params)
          let path = params["path"]?.stringValue ?? ""
          guard let text = item.files[path] else { throw HostRequestError(code: "not_found", message: path) }
          // The palette's stylesheet comes late, as over a slow relay, so a thumbnail has to wait for it.
          if path == "style.css" { try await Task.sleep(for: .seconds(8)) }
          return ["bytes": .string(Data(text.utf8).base64EncodedString())]
        case "artifacts.versions":
          let item = try item(params)
          return .array(versions(item))
        case "artifacts.comments":
          return try item(params).id == "art_report" ? .array(Self.comments(now: now)) : []
        case "artifacts.watch":
          let item = try item(params)
          watched(item)
          return .null
        case "artifacts.openFrame": return ["path": "/frames/gallery"]
        case "artifacts.frameRuntime":
          // The page's first request waits on the user's answer, as the computer asks it.
          let first = asked.withLock { asked in
            defer { asked = true }
            return !asked
          }
          if first {
            events.yield(
              .event([
                "type": "artifacts.consentAsked",
                "ask": [
                  "requestId": "ask-1", "artifactId": "art_flow", "title": "Weekly grid flow",
                  "project": .string(Item.web), "capability": "files", "agent": nil,
                ],
              ]))
          }
          try await Task.sleep(for: .seconds(3600))
          return .null
        case "sharing.status": return status()
        case "sharing.visitors": return 3
        case "sharing.setAccess":
          let id = params["id"]?.stringValue ?? ""
          let access = ShareAccess(rawValue: params["access"]?.stringValue ?? "") ?? .private
          shares.withLock { $0[id] = (access, access == .code ? "7KQ2" : nil) }
          return ["status": status()]
        case "sharing.newCode":
          let id = params["id"]?.stringValue ?? ""
          shares.withLock { $0[id]?.code = "R8DW" }
          return ["status": status()]
        case "sharing.publish":
          let id = params["id"]?.stringValue ?? ""
          let access = ShareAccess(rawValue: params["access"]?.stringValue ?? "") ?? .private
          shares.withLock { $0[id] = (access, access == .code ? "7KQ2" : nil) }
          return ["status": status()]
        case "sharing.unpublish":
          let id = params["id"]?.stringValue ?? ""
          shares.withLock { $0[id] = nil }
          return ["status": status()]
        case "sharing.openLink": return ["url": "https://example.com"]
        case "artifacts.unwatch", "artifacts.closeFrame", "artifacts.consent", "artifacts.rename",
          "artifacts.delete", "artifacts.undelete", "artifacts.resolve", "artifacts.markSent":
          return .null
        default:
          if let answer = base[method] { return answer }
          throw HostRequestError(code: "unknown_method", message: method)
        }
      }

      /// The canvas being drawn on says who draws which frame; the others say who reads them.
      private func watched(_ item: Item) {
        guard item.id == "art_grid" else { return }
        let events = events
        Task {
          try? await Task.sleep(for: .milliseconds(400))
          events.yield(
            .event([
              "type": "artifacts.activity", "id": "art_grid", "viewers": 1,
              "sessions": [
                [
                  "sessionId": .string(Session.grid.id), "editing": true, "doing": "draw",
                  "focus": ["path": "pages/empty.html", "offset": nil, "page": "empty"],
                ]
              ],
            ]))
        }
      }

      private func versions(_ item: Item) -> [JSONValue] {
        let notes = [
          "Started the report", "Outline from the habits JSON", "First draft from the report\u{2019}s JSON",
          "Stat cards for the week", "Added the check-ins chart", "Completion as a weekly rate",
          "Added the table by habit",
        ]
        let minutes: [Double] = [2900, 2860, 1500, 1460, 45, 16, 0]
        return (1...item.version).reversed().map { version in
          let index = min(version, notes.count) - 1
          let note = item.id == "art_report" ? notes[index] : nil
          let ago = item.id == "art_report" ? minutes[index] + item.ago : item.ago + Double(item.version - version) * 50
          return [
            "version": .int(version), "createdAt": .double(now - ago * 60_000), "author": .string(item.session.id),
            "note": note.map(JSONValue.string) ?? .null, "size": 3185,
          ]
        }
      }

      private func status() -> JSONValue {
        let shares = shares.withLock { $0 }
        let published: [JSONValue] = items.compactMap { item in
          guard let share = shares[item.id] else { return nil }
          let slugs = ["art_report": "k7m2p9xq4t", "art_palette": "p3v8d2kq6m", "art_release": "r5t1w9zc4h"]
          let slug = slugs[item.id] ?? "s2n6j8bx3f"
          return [
            "id": .string(item.id), "url": .string("https://\(slug).kettu.page/"), "version": .int(item.version),
            "publishedAt": .double(now - (item.ago + 2) * 60_000), "target": "kettu", "otherAccount": false,
            "accountEmail": "you@example.com", "access": .string(share.access.rawValue),
            "code": share.code.map(JSONValue.string) ?? .null, "codeLocked": false,
          ]
        }
        return [
          "kettu": ["account": ["email": "you@example.com"], "storage": ["used": 1.2e9, "limit": 20e9]],
          "cloudflare": nil, "published": .array(published), "auto": ["enabled": true, "blocked": []],
        ]
      }

      /// Three open threads on the report's elements, one with the agent's answer, and one resolved.
      private static func comments(now: Double) -> [JSONValue] {
        let tags = ArtifactSource.startTags(Pages.report)
        let h1 = tags.first { $0.name == "h1" }?.start
        let stats = tags.filter { $0.name == "div" }.map(\.start)
        let you: JSONValue = ["person": "owner", "session": nil]
        func at(_ minutes: Double) -> JSONValue { .double(now - minutes * 60_000) }
        func anchor(_ offset: Int?, _ tag: String, _ text: String) -> JSONValue {
          [
            "version": 7, "path": "index.html", "page": nil, "offset": offset.map(JSONValue.int) ?? .null,
            "tag": .string(tag), "text": .string(text), "missing": false,
          ]
        }
        // The stat cards are the third to fifth divs: after main's eyebrow and sub line, and .stats.
        let completion = stats.count > 3 ? stats[3] : nil
        let streak = stats.count > 5 ? stats[5] : nil
        return [
          [
            "id": "thr_1", "anchor": anchor(completion, "div", "79% Completion +4 pts"),
            "comments": [
              ["author": you, "createdAt": at(22), "body": "Use the weekly rate, not the daily average."],
              [
                "author": ["person": "owner", "session": .string(Session.report.id)], "createdAt": at(20),
                "body": "v7 uses the weekly rate. Is 79% right?",
              ],
            ],
            "resolvedAt": nil, "sentAt": nil, "sentTo": nil,
          ],
          [
            "id": "thr_2", "anchor": anchor(h1, "h1", "Habits report"),
            "comments": [["author": you, "createdAt": at(20), "body": "Put the week number in the title."]],
            "resolvedAt": nil, "sentAt": nil, "sentTo": nil,
          ],
          [
            "id": "thr_3", "anchor": anchor(streak, "div", "12 d Longest streak Morning run"),
            "comments": [["author": you, "createdAt": at(19), "body": "Name the habit in the card\u{2019}s title."]],
            "resolvedAt": nil, "sentAt": nil, "sentTo": nil,
          ],
          [
            "id": "thr_4", "anchor": anchor(nil, "div", ""),
            "comments": [["author": you, "createdAt": at(90), "body": "Start the week on Monday."]],
            "resolvedAt": at(60), "sentAt": at(80), "sentTo": .string(Session.report.id),
          ],
        ]
      }
    }

    // MARK: Contents

    nonisolated private enum Pages {
      static let budget = #"""
        {"sheets":[{"name":"2026","columns":{"A":150,"B":90,"C":90,"D":100},"cells":{
        "A1":{"f":"SUM(D2:D4)","v":714},"B1":"Per month","C1":"Months","D1":"Year",
        "A2":"Build machine","B2":38,"C2":12,"D2":{"f":"B2*C2","v":456},
        "A3":"Backups","B3":9.5,"C3":12,"D3":{"f":"B3*C3","v":114},
        "A4":"Domain and mail","B4":12,"C4":12,"D4":{"f":"B4*C4","v":144}}}]}
        """#

      static let report = #"""
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Habits report</title>
        <style>
        :root{--ink:#1c1c1e;--ink3:#8a8a90;--teal:#2d6e7e;--teal2:#a8c4cb;--paper:#faf9f6;--card:#efeee9}
        @media (prefers-color-scheme: dark){:root{--ink:#f2f2f2;--ink3:#8a8a90;--teal:#6cc0d2;--teal2:#35565e;--paper:#141414;--card:#222}}
        body{margin:0;background:var(--paper);color:var(--ink);font:16px/1.45 -apple-system,system-ui,sans-serif}
        main{max-width:720px;margin:0 auto;padding:16px 20px 64px}
        .eyebrow{font-size:11.5px;font-weight:600;letter-spacing:.08em;color:var(--teal);text-transform:uppercase}
        h1{margin:3px 0;font:500 32px/1.15 Georgia,serif;letter-spacing:-.02em}
        .sub{font-size:13.5px;color:var(--ink3)} code{font:13px ui-monospace,monospace}
        .stats{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-top:16px}
        .stat{padding:10px 11px;border-radius:12px;background:var(--card)}
        .stat b{display:block;font-size:22px;font-weight:600}.stat span{display:block;font-size:13px;font-weight:500}
        .stat small{color:var(--ink3);font-size:12px}
        h2{margin:24px 0 10px;font:500 19px/1.2 Georgia,serif}
        .bars{display:flex;align-items:flex-end;gap:10px;height:120px}
        .bars p{flex:1;margin:0;text-align:center;font-size:11.5px;color:var(--ink3)}
        .bars i{display:block;background:var(--teal2);border-radius:3px;margin:4px 0}.bars .top i{background:var(--teal)}
        table{width:100%;border-collapse:collapse;font-size:15px}
        th{font-size:12px;font-weight:400;color:var(--ink3);text-align:left;padding-bottom:6px;border-bottom:.5px solid #bbb}
        td{height:36px;border-bottom:.5px solid #ddd}td.n{text-align:right}
        </style></head>
        <body><main>
        <div class="eyebrow">Habit tracker · Week 45</div>
        <h1>Habits report</h1>
        <div class="sub">Nov 2 to Nov 8, 2026 · from <code>habits report --json</code></div>
        <div class="stats">
        <div class="stat"><b>79%</b><span>Completion</span><small>+4 pts</small></div>
        <div class="stat"><b>33</b><span>Check-ins</span><small>of 42 planned</small></div>
        <div class="stat"><b>12 d</b><span>Longest streak</span><small>Morning run</small></div>
        </div>
        <h2>Check-ins per day</h2>
        <section class="bars">
        <p>5<i style="height:70px"></i>Mon</p><p class="top">6<i style="height:84px"></i>Tue</p><p>4<i style="height:56px"></i>Wed</p><p>5<i style="height:70px"></i>Thu</p><p>5<i style="height:70px"></i>Fri</p><p>5<i style="height:70px"></i>Sat</p><p>3<i style="height:42px"></i>Sun</p>
        </section>
        <h2>By habit</h2>
        <table><tr><th>Habit</th><th class="n">Done</th><th class="n">Streak</th></tr>
        <tr><td>Morning run</td><td class="n">7/7</td><td class="n">12 d</td></tr>
        <tr><td>Read 20 pages</td><td class="n">6/7</td><td class="n">4 d</td></tr>
        <tr><td>Journal</td><td class="n">6/7</td><td class="n">0 d</td></tr>
        <tr><td>Sleep by 11</td><td class="n">6/7</td><td class="n">1 d</td></tr>
        </table>
        </main></body></html>
        """#

      static let flow = #"""
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Weekly grid flow</title>
        <style>
        body{margin:0;font:16px/1.45 -apple-system,system-ui,sans-serif;color:#1c1c1e;background:#fff}
        @media (prefers-color-scheme: dark){body{color:#f2f2f2;background:#111}}
        main{padding:12px 20px 48px;max-width:720px;margin:0 auto}
        h1{margin:0;font-size:26px;font-weight:650;letter-spacing:-.025em}.sub{margin-top:4px;font-size:14px;color:#8a8a90}
        .stats{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-top:16px}
        .stat{padding:10px 11px 12px;border-radius:12px;background:rgba(127,127,127,.12);font-size:12.5px;color:#8a8a90}
        .stat b{display:block;margin-top:6px;font-size:20px;color:inherit}
        .row{display:flex;justify-content:space-between;height:44px;align-items:center;border-bottom:.5px solid #ddd}
        .sk{display:block;height:10px;border-radius:5px;background:rgba(127,127,127,.16)}
        </style></head>
        <body><main>
        <h1>Weekly grid flow</h1>
        <div class="sub">Reads the grid’s components and routes in this project.</div>
        <div class="stats"><div class="stat">Components<b>–</b></div><div class="stat">Routes<b>–</b></div><div class="stat">Data hooks<b>–</b></div></div>
        <div style="margin-top:22px">
        <div class="row"><i class="sk" style="width:150px"></i><i class="sk" style="width:64px"></i></div>
        <div class="row"><i class="sk" style="width:118px"></i><i class="sk" style="width:48px"></i></div>
        <div class="row"><i class="sk" style="width:176px"></i><i class="sk" style="width:72px"></i></div>
        </div>
        </main>
        <script>kettu.use('files')</script></body></html>
        """#

      static let palette = #"""
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Dark mode palette</title><link rel="stylesheet" href="style.css"></head>
        <body><main><h1>Dark mode palette</h1><p>Eight swatches for the grid in dark mode.</p>
        <div class="sw"><i style="background:#141414"></i><i style="background:#222"></i><i style="background:#35565e"></i><i style="background:#6cc0d2"></i><i style="background:#f2f2f2"></i><i style="background:#b8b8bd"></i><i style="background:#e5605a"></i><i style="background:#3987e5"></i></div>
        </main></body></html>
        """#

      static let paletteStyle = #"""
        body{margin:0;background:#141414;color:#f2f2f2;font:16px/1.45 -apple-system,system-ui,sans-serif}
        main{padding:28px 24px}h1{margin:0 0 6px;font:600 30px/1.1 -apple-system,system-ui;letter-spacing:-.02em}
        p{margin:0 0 20px;color:#8a8a90}.sw{display:grid;grid-template-columns:repeat(4,1fr);gap:10px}
        .sw i{display:block;height:90px;border-radius:14px;box-shadow:inset 0 0 0 1px rgba(255,255,255,.08)}
        """#

      static let draft = #"""
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>body{margin:0;padding:24px;font:16px/1.45 -apple-system,system-ui;background:#faf9f6;color:#1c1c1e}</style></head>
        <body><h1>Habits draft</h1><p>A first pass at the week view.</p></body></html>
        """#

      static let streaks = """
        # How streaks count

        A streak is the number of days in a row a habit was checked in, counted in the user's own time zone.

        ## The rules

        1. A day counts once its check-in is saved before local midnight.
        2. A skipped day ends the streak; a rest day the user planned does not.
        3. Moving to another time zone keeps the streak.
        """

      static let audit = """
        # Onboarding audit

        What a new user sees in the first five minutes, and where they stop.

        ## Findings

        1. The first habit takes four taps; the sample list could fill it.
        2. Reminders are asked for before the user has a habit.
        3. The week grid is empty until the second day.
        """

      static let release = #"""
        {"title":"0.4 release review","slides":[
        {"layout":"title","title":"0.4 release review","subtitle":"What shipped and what slipped"},
        {"layout":"two-column","title":"Shipped","left":{"heading":"Web","bullets":["Week grid","Dark mode"]},"right":{"heading":"iOS","text":"Widgets and the streak badge."}},
        {"layout":"table","title":"Crash-free sessions","columns":["Platform","Rate"],"rows":[["iOS","99.6%"],["Web","99.9%"]]}
        ]}
        """#

      static let sync = #"""
        {"title":"Sync job timings","slides":[
        {"layout":"title","title":"Sync job timings","subtitle":"Before and after the batch writes"},
        {"layout":"table","title":"Per device","columns":["Device","Time"],"rows":[["iPhone","0.5 s"],["Web","0.7 s"]]}
        ]}
        """#

      private static func screen(_ title: String, _ body: String, dark: Bool = false) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body{margin:0;height:800px;font:22px/1.4 -apple-system,system-ui;background:\(dark ? "#141414" : "#faf9f6");color:\(dark ? "#f2f2f2" : "#1c1c1e")}
        header{padding:40px 56px 16px;font-weight:600;font-size:40px;letter-spacing:-.02em}
        .g{display:grid;grid-template-columns:repeat(7,1fr);gap:14px;padding:0 56px}
        .g i{display:block;height:120px;border-radius:18px;background:\(dark ? "#35565e" : "#a8c4cb")}.g i.on{background:#2d6e7e}
        p{padding:0 56px;color:#8a8a90}
        </style></head><body><header>\(title)</header>\(body)</body></html>
        """
      }

      static let canvas: [String: String] = [
        ArtifactPaths.canvas: canvasFile(["week": "Week grid", "day": "Day detail", "empty": "Empty week"]),
        "pages/week.html": screen(
          "Week grid", "<div class=\"g\">" + String(repeating: "<i class=\"on\"></i><i></i>", count: 7) + "</div>"),
        "pages/day.html": screen(
          "Day detail", "<p>Tuesday · 6 of 6 habits</p><div class=\"g\"><i class=\"on\"></i></div>"),
        "pages/empty.html": screen("Empty week", "<p>Check in once to start the grid.</p>"),
      ]

      static let scratch: [String: String] = [
        ArtifactPaths.canvas: canvasFile(["a": "Swatches", "b": "Contrast"]),
        "pages/a.html": screen("Swatches", "<div class=\"g\"><i class=\"on\"></i><i></i></div>", dark: true),
        "pages/b.html": screen("Contrast", "<p>4.8 : 1</p>", dark: true),
      ]

      /// The pages in one column, each 1280 by 800.
      private static func canvasFile(_ pages: KeyValuePairs<String, String>) -> String {
        let list = pages.enumerated().map { index, page in
          let x = 0
          let y = index * 960
          return
            #"{"id":"\#(page.key)","canvas":"c1","name":"\#(page.value)","file":"pages/\#(page.key).html","x":\#(x),"y":\#(y),"width":1280,"height":800,"locked":false}"#
        }
        return #"{"format":1,"canvases":[{"id":"c1","name":"Screens"}],"pages":["# + list.joined(separator: ",")
          + #"],"notes":[]}"#
      }
    }
  }
#endif
