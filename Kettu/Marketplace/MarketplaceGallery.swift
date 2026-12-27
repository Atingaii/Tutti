#if DEBUG
  import Foundation
  import KettuKit

  /// One computer on fixtures, for the Marketplace states a test host cannot make: a computer
  /// signed in to a Kettu account with listings of its own, drafts and a refused version; Kettu
  /// Marketplace listings with a workflow's flow and an MCP bundle; a sign-in waiting on a code;
  /// a workflow waiting for approval; and a session asking to publish. A Debug build launched with
  /// `-KettuGallery market` opens the app on it; `-KettuMarketSignedOut YES` signs the computer
  /// out, `-KettuMarketFresh YES` has nothing installed and `-KettuMarketSession YES` opens the
  /// session, `-KettuMarketThread YES` the one with what plugins leave in a thread,
  /// `-KettuMarketSettings YES` the computer's settings and `-KettuMarketOlderHost YES` a computer
  /// from before plugins. `-KettuMarketTab installed` opens the Marketplace on a tab, on these
  /// fixtures or on a paired computer. None of it is in a Release build.
  enum MarketplaceGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "market" }
    private static var signedOut: Bool { UserDefaults.standard.bool(forKey: "KettuMarketSignedOut") }
    static var session: Bool { UserDefaults.standard.bool(forKey: "KettuMarketSession") }
    /// Opens the session whose thread holds what plugins leave in it.
    static var thread: Bool { UserDefaults.standard.bool(forKey: "KettuMarketThread") }
    /// Opens the computer's settings, where its plugins are.
    static var settings: Bool { UserDefaults.standard.bool(forKey: "KettuMarketSettings") }
    /// Nothing installed yet.
    private static var fresh: Bool { UserDefaults.standard.bool(forKey: "KettuMarketFresh") }
    /// A computer from before Kettu's plugins, which does not know their requests.
    private static var olderHost: Bool { UserDefaults.standard.bool(forKey: "KettuMarketOlderHost") }

    /// The tab to open the Marketplace on at launch.
    static var tab: MarketTab? {
      switch UserDefaults.standard.string(forKey: "KettuMarketTab") {
      case "all": .all
      case "plugins": .plugins
      case "skills": .skills
      case "mcp": .mcp
      case "workflows": .workflows
      case "installed": .installed
      case "published": .published
      default: nil
      }
    }

    /// Opens the session, or the Marketplace on its tab, on the first computer.
    @MainActor static func open(in app: AppModel) {
      guard let host = app.hosts.first else { return }
      if isOn, session {
        app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: false)
      } else if isOn, thread {
        app.open(SessionRef(hostId: host.id, sessionId: threadId), regular: false)
      } else if isOn, settings {
        app.open(.hostSettings(host.id))
      } else if let tab {
        app.open(.marketplace(hostId: host.id, tab: tab))
      }
    }

    static let hostId = "gallery-macbook"
    static let sessionId = "g-release-notes"
    static let threadId = "g-plugin-thread"

    static func hosts() -> [HostModel] {
      var answers = ComputersGallery.answers()
      let market = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(fixture.utf8))) ?? [:]
      answers.merge(market) { _, new in new }
      if case .object(var settings) = answers["settings.get"] ?? [:] {
        settings["marketplace"] = fresh ? ["mcp": [], "skills": []] : answers["marketplace"] ?? [:]
        answers["settings.get"] = .object(settings)
      }
      answers["mcp.status"] = status
      answers["market.connect"] = [
        "loginId": "g-login", "kind": "device", "userCode": "WDJB-MJHT",
        "verificationUri": "https://github.com/login/device",
        "expiresAt": .double(Date.now.addingTimeInterval(14 * 60).timeIntervalSince1970 * 1000),
      ]
      if signedOut {
        answers["market.account"] = ["account": nil]
        if case .object(var community)? = answers["market.community"] {
          community["signedIn"] = false
          community["yours"] = []
          answers["market.community"] = .object(community)
        }
        answers["market.published"] = ["account": nil, "mine": nil, "error": nil, "drafts": [], "origins": [:]]
      }
      if !olderHost { PluginsGallery.answers(into: &answers) }
      let now = Date.now.timeIntervalSince1970 * 1000
      answers["sessions.list"] = [summary(now), summary(now, id: threadId, title: "Ship 1.2")]
      answers["sessions.watch"] = .null
      answers["sessions.unwatch"] = .null
      answers["sessions.open#\(sessionId)"] = snapshot(now)
      answers["sessions.open#\(threadId)"] = snapshot(
        now, id: threadId, title: "Ship 1.2", entries: PluginsGallery.threadEntries(now: now))
      if McpLibraryGallery.isOn { McpLibraryGallery.answers(into: &answers) }
      return [
        HostModel(
          info: HostInfo(id: hostId, name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: Channel(answers: answers))
      ]
    }

    /// The demo's second computer: a database server of its own, a skill both have and no plugins.
    static let box: any HostChannel = {
      var answers = ComputersGallery.answers()
      let market = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(fixture.utf8))) ?? [:]
      for (method, answer) in market where method.hasPrefix("market.") { answers[method] = answer }
      let installed: JSONValue = [
        "mcp": [
          [
            "id": "custom:postgres", "name": "postgres", "title": "Postgres", "source": "custom", "version": nil,
            "spec": ["type": "stdio", "command": "npx", "args": ["-y", "mcp-postgres"]], "agents": ["codex"],
            "on": true,
          ]
        ],
        "skills": [
          [
            "id": "anthropics/skills/pdf", "name": "pdf", "description": "Reads, fills and makes PDF files.",
            "source": "catalog", "origin": "anthropics/skills", "version": "4f2c9e1", "agents": "all", "on": true,
          ]
        ],
      ]
      answers["marketplace"] = installed
      if case .object(var settings) = answers["settings.get"] ?? [:] {
        settings["marketplace"] = installed
        answers["settings.get"] = .object(settings)
      }
      answers["market.connections"] = [:]
      answers["market.communityInstalled"] = ["standings": [:]]
      answers["mcp.status"] = status
      answers["plugins.list"] = ["plugins": []]
      answers["plugins.refs"] = ["plugins": []]
      return Channel(answers: answers)
    }()

    /// Answers by method, a session's, a listing's or a server's own first.
    private final class Channel: HostChannel {
      let answers: [String: JSONValue]
      private let stream: AsyncStream<ChannelMessage>

      init(answers: [String: JSONValue]) {
        self.answers = answers
        let (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
        self.stream = stream
        events.yield(.state(.connected))
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        // The app writes whole lists, so the patch over the fixture's settings is the new state.
        if method == "settings.update", case .object(let patch)? = params["patch"]?["marketplace"],
          case .object(var marketplace)? = answers["settings.get"]?["marketplace"]
        {
          marketplace.merge(patch) { _, new in new }
          return ["marketplace": .object(marketplace)]
        }
        // The host lists one kind per tab.
        if method == "market.community", let kind = params["kind"]?.stringValue,
          case .object(var page)? = answers[method], case .array(let items)? = page["items"]
        {
          page["items"] = .array(items.filter { $0["kind"]?.stringValue == kind })
          return .object(page)
        }
        for key in ["sessionId", "taskId", "id", "serverId"] {
          if let id = params[key]?.stringValue, let answer = answers["\(method)#\(id)"] { return answer }
        }
        if let answer = answers[method] { return answer }
        throw HostRequestError(code: "unknown_method", message: method)
      }

      func messages() -> AsyncStream<ChannelMessage> { stream }
    }

    /// Kettu's own server with its tools, and the file one agent keeps servers in.
    private static var status: JSONValue {
      let tools: [JSONValue] = (1...64).map { ["name": .string("tool_\($0)"), "description": "A Tutti tool"] }
      return [
        "servers": [
          ["name": "kettu", "title": "Tutti", "builtIn": true, "running": true, "error": nil, "tools": .array(tools)]
        ],
        "places": [
          [
            "agentId": "claude-code", "path": "/Users/me/.claude.json", "exists": true, "project": "",
            "listCommand": nil,
          ]
        ],
      ]
    }

    private static func summary(_ now: Double, id: String = sessionId, title: String = "Release notes skill")
      -> JSONValue
    {
      [
        "id": .string(id), "agentId": "claude-code", "projectPath": "/Users/me/Dev/habit-tracker",
        "scratch": false, "title": .string(title), "status": id == sessionId ? "running" : "ready",
        "attention": id == sessionId ? "permission" : "none", "permissionCount": id == sessionId ? 1 : 0,
        "createdAt": .double(now - 300_000), "updatedAt": .double(now - 12_000),
        "parentId": nil, "origin": "user", "routine": nil, "task": nil, "description": nil, "missing": false,
        "branch": "main", "pr": nil, "prs": [], "cache": nil, "model": "fable", "pinnedAt": nil, "archivedAt": nil,
        "acpSessionId": nil, "plan": nil, "turnStartedAt": id == sessionId ? .double(now - 33_000) : nil,
        "activity": nil, "phase": nil,
        "lastTurn": nil,
      ]
    }

    private static func snapshot(
      _ now: Double, id: String = sessionId, title: String = "Release notes skill", entries given: [JSONValue]? = nil
    ) -> JSONValue {
      let publish: JSONValue = [
        "kind": "market_publish", "id": "k-relnotes", "action": "publish",
        "item": [
          "name": "Release notes", "slug": "release-notes", "kind": "skill",
          "description": "Writes release notes from merged work.",
        ],
        "listingId": "relnote7kl", "version": "1.3.0", "previous": "1.2.0", "installs": 38, "visibility": "public",
        "notes": "Skips areas with no changes instead of printing an empty heading.",
        "adds": [], "runs": [], "manifest": "SKILL.md", "folder": "skills/release-notes",
        "files": [["path": "SKILL.md", "size": 2140], ["path": "examples/empty-areas.md", "size": 860]], "bytes": 3000,
        "changes": [
          ["status": "modified", "path": "SKILL.md", "added": 18, "removed": 6],
          ["status": "added", "path": "examples/empty-areas.md", "added": 6, "removed": 0],
        ],
        "outcome": nil,
      ]
      let tool = { (id: String, title: String, kind: String) -> JSONValue in
        [
          "kind": "tool", "id": .string(id), "title": .string(title), "toolKind": .string(kind), "status": "completed",
          "content": [], "locations": [], "permission": nil, "permissionResult": nil, "rawInput": nil,
        ]
      }
      let entries: [JSONValue] =
        given ?? [
          [
            "kind": "user", "id": "u-1",
            "content": [["type": "text", "text": "Skip empty areas and publish it as the next version."]],
            "at": .double(now - 33_000),
          ],
          tool("t-1", "Edit SKILL.md", "edit"), tool("t-2", "Write examples/empty-areas.md", "edit"),
          tool("t-3", "mcp__kettu__marketplace_check", "other"), publish,
        ]
      return [
        "session": [
          "id": .string(id), "agentId": "claude-code", "projectPath": "/Users/me/Dev/habit-tracker",
          "acpSessionId": nil, "status": given == nil ? "running" : "ready", "title": .string(title),
          "config": [
            [
              "id": "model", "name": "Model", "category": "model", "type": "select", "value": "fable",
              "choices": [["value": "fable", "name": "Fable 5.2"]],
            ]
          ],
          "usage": [
            "used": 58_000, "size": 200_000, "cost": nil, "tokens": nil,
            "cache": ["lastRequestAt": .double(now - 20_000), "ttl": 300_000],
          ],
          "error": nil, "turnStartedAt": given == nil ? .double(now - 33_000) : nil, "turnStartUsed": nil,
          "createdAt": .double(now - 300_000), "updatedAt": .double(now - 12_000), "parentId": nil, "origin": "user",
          "routine": nil, "subagent": nil, "queue": [], "queuePaused": false,
          "commands": [
            ["name": "review", "description": "Review the change on this branch"],
            ["name": "init", "description": "Set up the project's guide"],
          ],
        ],
        "entries": .array(entries), "seq": 1, "older": nil, "plan": nil,
      ]
    }

    // Made-up listings, publishers and paths under /Users/me.
    private static let fixture = #"""
      {
      "marketplace":{"mcp":[
        {"id":"io.github.github/github-mcp-server","name":"github","title":"GitHub","source":"registry","version":"0.31.0","spec":{"type":"http","url":"https://api.githubcopilot.com/mcp/","oauth":{"flow":"device"}},"agents":["claude-code","codex","opencode"],"on":true},
        {"id":"com.microsoft/playwright-mcp","name":"playwright","title":"Playwright","source":"registry","version":"0.0.41","spec":{"type":"stdio","command":"npx","args":["-y","@playwright/mcp@0.0.41"]},"agents":["claude-code","codex"],"on":true},
        {"id":"com.figma.mcp/mcp","name":"figma","title":"Figma","source":"registry","version":"1.0.0","spec":{"type":"http","url":"https://mcp.figma.com/mcp","oauth":{"flow":"browser"}},"agents":["claude-code"],"on":true}],
       "skills":[
        {"id":"anthropics/skills/pdf","name":"pdf","description":"Reads, fills and makes PDF files.","source":"catalog","origin":"anthropics/skills","version":"4f2c9e1","agents":"all","on":true},
        {"id":"kettu:commitc5gh","name":"commit-coach","description":"Writes commit messages the way the project does.","source":"kettu","origin":"@noor","version":"1.2.0","agents":"all","on":true}]},
      "market.keys":{},
      "market.skillFiles":{"name":"pdf","description":"Reads, fills and makes PDF files.","skillMd":"# PDF\n\nUse this skill when reading, splitting, merging or filling PDF forms.\n\n## Rules\n- Extract text with layout preserved before summarizing.\n- Keep form fields editable after filling.\n- Report page counts and any password-protected pages.","files":[{"path":"SKILL.md","size":1420},{"path":"scripts/fill_form.py","size":3240},{"path":"references/acroform.md","size":1980}],"truncated":false},
      "market.connections":{"io.github.github/github-mcp-server":{"state":"connected","account":"sam"},"com.figma.mcp/mcp":{"state":"needs-reconnect","reason":"The sign-in expired"}},
      "market.catalog":{"fetchedAt":1795361400000,"error":null,"sections":[
        {"id":"featured","items":[
          {"id":"io.github.github/github-mcp-server","title":"GitHub","publisher":"GitHub","official":true,"description":"Repositories, issues, pull requests and CI.","version":"0.31.0","updated":"2026-11-14T09:00:00Z","repository":"https://github.com/github/github-mcp-server","website":"https://github.com","brand":"github","spec":{"type":"http","url":"https://api.githubcopilot.com/mcp/","oauth":{"flow":"device"}}},
          {"id":"app.linear/linear","title":"Linear","publisher":"Linear","official":true,"description":"Find, create and update issues, projects and cycles.","version":"1.4.0","updated":"2026-11-10T09:00:00Z","repository":null,"website":"https://linear.app","brand":"linear","spec":{"type":"http","url":"https://mcp.linear.app/mcp","oauth":{"flow":"browser"}}}]},
        {"id":"development","items":[
          {"id":"io.github.github/github-mcp-server","title":"GitHub","publisher":"GitHub","official":true,"description":"Repositories, issues, pull requests and CI.","version":"0.31.0","updated":"2026-11-14T09:00:00Z","repository":"https://github.com/github/github-mcp-server","website":"https://github.com","brand":"github","spec":{"type":"http","url":"https://api.githubcopilot.com/mcp/","oauth":{"flow":"device"}}},
          {"id":"com.microsoft/playwright-mcp","title":"Playwright","publisher":"Microsoft","official":true,"description":"Drives a real browser: opens pages, clicks, types and reads what shows.","version":"0.0.41","updated":"2026-11-02T09:00:00Z","repository":"https://github.com/microsoft/playwright-mcp","website":null,"brand":null,"spec":{"type":"stdio","command":"npx","args":["-y","@playwright/mcp@0.0.41"]}},
          {"id":"io.sentry/sentry-mcp","title":"Sentry","publisher":"Sentry","official":true,"description":"Reads issues, events and releases from Sentry.","version":"0.20.0","updated":"2026-11-08T09:00:00Z","repository":null,"website":"https://sentry.io","brand":"sentry","spec":{"type":"stdio","command":"npx","args":["-y","@sentry/mcp-server"],"env":[{"name":"SENTRY_ACCESS_TOKEN","input":true,"secret":true,"required":true,"description":"A user auth token"}]}}]}]},
      "market.skills":{"catalog":[
        {"id":"anthropics/skills/pdf","name":"pdf","description":"Reads, fills and makes PDF files.","publisher":"Anthropic","official":true,"repository":"https://github.com/anthropics/skills","path":"skills/pdf","version":"4f2c9e1"},
        {"id":"anthropics/skills/frontend-design","name":"frontend-design","description":"Distinctive interfaces instead of generic layouts: type, color and motion chosen on purpose.","publisher":"Anthropic","official":true,"repository":"https://github.com/anthropics/skills","path":"skills/frontend-design","version":"4f2c9e1"}],
        "own":[
          {"agentId":"codex","name":"changelog","description":"CHANGELOG entries from merged work","path":"/Users/me/.agents/skills/changelog","enabled":true,"plugin":null},
          {"agentId":"opencode","name":"changelog","description":"CHANGELOG entries from merged work","path":"/Users/me/.agents/skills/changelog","enabled":true,"plugin":null},
          {"agentId":"codex","name":"sql-style","description":"House rules for migrations and queries","path":"/Users/me/.agents/skills/sql-style","enabled":true,"plugin":null}],
        "builtIn":[{"name":"kettu-artifacts","description":"Tutti's artifacts"},{"name":"kettu-sessions","description":"Tutti's sessions"},{"name":"kettu-workflows","description":"Tutti's workflows"},{"name":"kettu-browser","description":"Tutti's browser"},{"name":"kettu-devices","description":"Tutti's devices"},{"name":"kettu-terminals","description":"Tutti's terminals"},{"name":"kettu-settings","description":"Tutti's settings"},{"name":"kettu-marketplace","description":"Tutti's marketplace"},{"name":"kettu-computer-use","description":"Tutti's computer use"}],
        "error":null},
      "market.account":{"account":{"name":"Sam","email":"sam@example.com"}},
      "market.community":{"signedIn":true,"next":null,"error":null,"yours":[],"items":[
        {"id":"featdev2ab","handle":"kettu-labs","slug":"feature-development","name":"Feature development","kind":"workflow","harness":null,"description":"Research, a design and a plan you review, then build, review and ship.","visibility":"public","version":"1.3.0","installs":1840,"updatedAt":"2026-11-14T09:00:00Z","official":true,"steps":["Research","Design","Plan","Build","Code review","Ship"],"waits":["Design","Plan"]},
        {"id":"bugfixx3cd","handle":"kettu-labs","slug":"bug-fix","name":"Bug fix","kind":"workflow","harness":null,"description":"Reproduce it, fix it, and have another agent check the fix.","visibility":"public","version":"1.1.0","installs":1210,"updatedAt":"2026-11-12T09:00:00Z","official":true,"steps":["Reproduce","Fix","Check"],"waits":[]},
        {"id":"docsref4ef","handle":"lena","slug":"docs-refresh","name":"Docs refresh","kind":"workflow","harness":null,"description":"Finds pages the code has outgrown, rewrites them and has another agent check them.","visibility":"public","version":"2.0.0","installs":312,"updatedAt":"2026-11-20T09:00:00Z","official":false,"steps":["Find stale pages","Write","Review"],"waits":["Write"]},
        {"id":"commitc5gh","handle":"noor","slug":"commit-coach","name":"Commit coach","kind":"skill","harness":null,"description":"Writes commit messages the way the project does.","visibility":"public","version":"1.3.0","installs":2600,"updatedAt":"2026-11-18T09:00:00Z","official":false},
        {"id":"notesrch6j","handle":"lena","slug":"notes-search","name":"Notes search","kind":"mcp-server","harness":null,"description":"Searches your Markdown notes by meaning, on your own computer.","visibility":"public","version":"1.1.0","installs":420,"updatedAt":"2026-11-16T09:00:00Z","official":false}]},
      "market.communityListing#featdev2ab":{"state":"listed","listing":{"id":"featdev2ab","handle":"kettu-labs","slug":"feature-development","name":"Feature development","kind":"workflow","harness":null,"description":"Research, a design and a plan you review, then build, review and ship.","about":null,"visibility":"public","version":"1.3.0","versions":["1.2.0","1.3.0"],"adds":[{"label":"steps","items":["Research","Design","Plan","Build","Code review","Ship"]},{"label":"waits","items":["Design","Plan"]},{"label":"servers","items":["github"]}],"installs":1840,"updatedAt":"2026-11-14T09:00:00Z","mine":false,"official":true},"server":null,"bundle":null},
      "market.communityListing#docsref4ef":{"state":"listed","listing":{"id":"docsref4ef","handle":"lena","slug":"docs-refresh","name":"Docs refresh","kind":"workflow","harness":null,"description":"Finds pages the code has outgrown, rewrites them and has another agent check them.","about":null,"visibility":"public","version":"2.0.0","versions":["2.0.0"],"adds":[{"label":"steps","items":["Find stale pages","Write","Review"]},{"label":"waits","items":["Write"]}],"installs":312,"updatedAt":"2026-11-20T09:00:00Z","mine":false,"official":false},"server":null,"bundle":null},
      "market.communityListing#notesrch6j":{"state":"listed","listing":{"id":"notesrch6j","handle":"lena","slug":"notes-search","name":"Notes search","kind":"mcp-server","harness":null,"description":"Searches your Markdown notes by meaning, on your own computer.","about":null,"visibility":"public","version":"1.1.0","versions":["1.0.0","1.1.0"],"adds":[],"installs":420,"updatedAt":"2026-11-16T09:00:00Z","mine":false,"official":false},"server":null,"bundle":{"from":"upload","size":2516582}},
      "market.communityListing#commitc5gh":{"state":"listed","listing":{"id":"commitc5gh","handle":"noor","slug":"commit-coach","name":"Commit coach","kind":"skill","harness":null,"description":"Writes commit messages the way the project does.","about":null,"visibility":"public","version":"1.3.0","versions":["1.2.0","1.3.0"],"adds":[{"label":"skills","items":["commit-coach"]}],"installs":2600,"updatedAt":"2026-11-18T09:00:00Z","mine":false,"official":false},"server":null,"bundle":null},
      "market.communityWorkflow#featdev2ab":{"version":"1.3.0","problem":null,"workflow":{"format":1,"name":"Feature development","description":"Research, a design and a plan you review, then build, review and ship.","locales":{},"sendBackLimit":3,"steps":[
        {"id":"research","name":"Research","prompt":"Research the requirement.","by":"agent","handIn":"outcome","outcomes":[{"name":"Worth doing","to":["design"],"end":null,"limit":null},{"name":"Not worth doing","to":[],"end":"dropped","limit":null}],"youReview":false,"hint":null,"reviewOf":[],"tools":{"mcp":[],"skills":[]}},
        {"id":"design","name":"Design","prompt":"Write the design.","by":"agent","handIn":"document","outcomes":[{"name":"Designed","to":["plan"],"end":null,"limit":null}],"youReview":true,"hint":null,"reviewOf":[],"tools":{"mcp":[],"skills":[]}},
        {"id":"plan","name":"Plan","prompt":"Write the plan.","by":"agent","handIn":"document","outcomes":[{"name":"Planned","to":["build"],"end":null,"limit":null}],"youReview":true,"hint":null,"reviewOf":[],"tools":{"mcp":[],"skills":[]}},
        {"id":"build","name":"Build","prompt":"Build it.","by":"agent","handIn":"note","outcomes":[{"name":"Built","to":["code-review"],"end":null,"limit":null}],"youReview":false,"hint":null,"reviewOf":[],"tools":{"mcp":[],"skills":[]}},
        {"id":"code-review","name":"Code review","prompt":"Review it.","by":"agent","handIn":"outcome","outcomes":[{"name":"Approved","to":["ship"],"end":null,"limit":null},{"name":"Changes needed","to":["build"],"end":null,"limit":3}],"youReview":false,"hint":null,"reviewOf":["build"],"tools":{"mcp":[],"skills":[]}},
        {"id":"ship","name":"Ship","prompt":"Open the pull request.","by":"agent","handIn":"note","outcomes":[{"name":"Shipped","to":[],"end":"done","limit":null}],"youReview":false,"hint":null,"reviewOf":[],"tools":{"mcp":["github"],"skills":[]}}]}},
      "market.communityInstalled":{"standings":{"commitc5gh":{"state":"listed","current":"1.3.0","versions":["1.2.0","1.3.0"]}}},
      "paths.complete":{"folder":"/Users/sam/Documents","entries":[{"name":"Notes","kind":"folder","executable":false}],"exact":{"kind":"folder","executable":false}},
      "market.bundlePrepare#notesrch6j":{"token":"g-bundle","name":"Notes search","version":"1.1.0","type":"node","runs":"server/index.js","blocked":null,"previous":null,"inputs":[
        {"key":"notes_dir","title":"Notes folder","description":null,"type":"directory","secret":false,"required":true,"multiple":false,"default":"~/Documents/Notes","min":null,"max":null,"env":null,"args":true},
        {"key":"max_results","title":"Max results","description":null,"type":"number","secret":false,"required":false,"multiple":false,"default":"20","min":1,"max":100,"env":null,"args":true},
        {"key":"read_only","title":"Read only","description":null,"type":"boolean","secret":false,"required":false,"multiple":false,"default":"true","min":null,"max":null,"env":null,"args":true},
        {"key":"sync_key","title":"Sync key","description":null,"type":"string","secret":true,"required":false,"multiple":false,"default":null,"min":null,"max":null,"env":"NOTES_SYNC_KEY","args":false}]},
      "market.published":{"account":{"name":"Sam","email":"sam@example.com"},"error":null,
        "mine":{"publisher":{"handle":"sam","since":"2026-09-02T09:00:00Z"},"storage":{"bytes":3400000,"limit":104857600},"listings":[
          {"id":"relnote7kl","handle":"sam","slug":"release-notes","name":"Release notes","kind":"skill","harness":null,"description":"Writes release notes from merged work.","about":null,"visibility":"public","current":"1.2.0","installs":{"total":38,"week":6,"days":[0,1,0,2,1,0,0,1,2,1,0,3,1,0,1,2,0,1,1,0,2,1,1,0,1,2,1,0,2,1]},"takenDown":null,"createdAt":"2026-10-01T09:00:00Z","updatedAt":"2026-11-12T09:00:00Z","official":false,"versions":[
            {"version":"1.2.0","notes":"Groups changes by area.","status":"live","bytes":2900,"files":2,"checks":[{"check":"paths","target":null,"result":"passed","note":null},{"check":"skill","target":null,"result":"passed","note":null},{"check":"secrets","target":null,"result":"passed","note":null},{"check":"package","target":null,"result":"passed","note":null}],"agent":"claude-code","session":"Release notes skill","publishedAt":"2026-11-12T09:00:00Z"},
            {"version":"1.1.0","notes":"First steady version.","status":"live","bytes":2600,"files":2,"checks":[],"agent":null,"session":null,"publishedAt":"2026-10-20T09:00:00Z"},
            {"version":"1.0.0","notes":"First version.","status":"withdrawn","bytes":2100,"files":1,"checks":[],"agent":null,"session":null,"publishedAt":"2026-10-01T09:00:00Z"}]},
          {"id":"habitco2mn","handle":"sam","slug":"habit-coach","name":"Habit coach","kind":"skill","harness":null,"description":"Coaches a habit streak.","about":null,"visibility":"private","current":"0.4.0","installs":{"total":0,"week":0,"days":[]},"takenDown":null,"createdAt":"2026-11-01T09:00:00Z","updatedAt":"2026-11-15T09:00:00Z","official":false,"versions":[
            {"version":"0.5.0","notes":"Adds a monthly view.","status":"held","bytes":1900,"files":1,"checks":[],"agent":"claude-code","session":"Release notes skill","publishedAt":"2026-11-20T09:00:00Z"},
            {"version":"0.4.0","notes":"Weekly summary.","status":"live","bytes":1800,"files":1,"checks":[],"agent":null,"session":null,"publishedAt":"2026-11-15T09:00:00Z"}]},
          {"id":"standup2pq","handle":"sam","slug":"standup","name":"Standup","kind":"workflow","harness":null,"description":"Collects what changed yesterday and drafts the standup.","about":null,"visibility":"public","current":"1.0.0","installs":{"total":12,"week":2,"days":[]},"takenDown":null,"createdAt":"2026-11-05T09:00:00Z","updatedAt":"2026-11-05T09:00:00Z","official":false,"versions":[
            {"version":"1.0.0","notes":"First version.","status":"live","bytes":1200,"files":1,"checks":[],"agent":null,"session":null,"publishedAt":"2026-11-05T09:00:00Z"}]},
          {"id":"changelg3rs","handle":"sam","slug":"changelog-writer","name":"Changelog writer","kind":"skill","harness":null,"description":"One line per change.","about":null,"visibility":"public","current":null,"installs":{"total":0,"week":0,"days":[]},"takenDown":null,"createdAt":"2026-11-21T09:00:00Z","updatedAt":"2026-11-21T09:00:00Z","official":false,"versions":[
            {"version":"1.0.0","notes":"First version.","status":"held","bytes":900,"files":1,"checks":[],"agent":null,"session":null,"publishedAt":"2026-11-21T09:00:00Z"}]},
          {"id":"plancheck4t","handle":"sam","slug":"plan-check","name":"Plan check","kind":"skill","harness":null,"description":"Checks a plan against the design.","about":null,"visibility":"public","current":"1.0.0","installs":{"total":4,"week":1,"days":[]},"takenDown":null,"createdAt":"2026-11-10T09:00:00Z","updatedAt":"2026-11-22T09:00:00Z","official":false,"versions":[
            {"version":"1.1.0","notes":"Reads the design first.","status":"refused","refusal":{"reason":"It reads a secret from the environment.","at":"2026-11-22T09:00:00Z"},"bytes":1500,"files":1,"checks":[],"agent":null,"session":null,"publishedAt":"2026-11-22T09:00:00Z"},
            {"version":"1.0.0","notes":"First version.","status":"live","bytes":1200,"files":1,"checks":[],"agent":null,"session":null,"publishedAt":"2026-11-10T09:00:00Z"}]}]},
        "drafts":[
          {"id":"d-relnotes","path":"/Users/me/Dev/habit-tracker/skills/release-notes","manifest":{"slug":"release-notes","name":"Release notes","kind":"skill","harness":null,"description":"Writes release notes from merged work.","version":"1.3.0","notes":"Skips areas with no changes.","agent":"claude-code","session":"Release notes skill"},"listingId":"relnote7kl","sessionId":null,"sessionTitle":"Release notes skill","agentId":"claude-code","createdAt":1795350000000,"error":null,"problems":[]},
          {"id":"d-standup","path":"/Users/me/Dev/workflows/standup","manifest":{"slug":"standup","name":"Standup","kind":"workflow","harness":null,"description":"Collects what changed yesterday and drafts the standup.","version":"1.1.0","notes":null,"agent":null,"session":null},"listingId":"standup2pq","sessionId":null,"sessionTitle":null,"agentId":null,"createdAt":1795340000000,"error":"The check found a token in a file.","problems":[{"path":"workflow.yaml","message":"Line 14 looks like a GitHub token."}]}],
        "origins":{"relnote7kl":{"path":"/Users/me/Dev/habit-tracker/skills/release-notes","sessions":{}}}},
      "workflows.list":[
        {"id":"docs-refresh","source":"github","name":"Docs refresh","problems":[],"approval":"changed","hash":"g-hash-1","origin":{"kind":"github","url":"https://github.com/acme/workflows/blob/main/docs-refresh.yaml"},"file":"/Users/me/.kettu/workflows/docs-refresh.yaml","addedAt":1795000000000,"pins":{},"workflow":{"format":1,"name":"Docs refresh","description":"Finds pages the code has outgrown, rewrites them and has another agent check them.","locales":{},"sendBackLimit":2,"steps":[
          {"id":"find","name":"Find stale pages","prompt":"Reads docs and code; goes online","by":"agent","handIn":"note","outcomes":[{"name":"Found","to":["write"],"end":null,"limit":null}],"youReview":false,"hint":null,"reviewOf":[],"tools":{"mcp":[],"skills":[]}},
          {"id":"write","name":"Write","prompt":"Edits files, runs commands","by":"agent","handIn":"document","outcomes":[{"name":"Written","to":["review"],"end":null,"limit":null}],"youReview":true,"hint":null,"reviewOf":[],"tools":{"mcp":["github"],"skills":[]}},
          {"id":"review","name":"Review","prompt":"Checks the pages","by":"agent","handIn":"outcome","outcomes":[{"name":"Good","to":[],"end":"done","limit":null},{"name":"Changes needed","to":["write"],"end":null,"limit":2}],"youReview":false,"hint":null,"reviewOf":["write"],"tools":{"mcp":[],"skills":[]}}]}},
        {"id":"standup","source":"user","name":"Standup","problems":[],"approval":"approved","hash":"g-hash-2","origin":null,"file":"/Users/me/.kettu/workflows/standup.yaml","addedAt":1795100000000,"pins":{},"workflow":{"format":1,"name":"Standup","description":"Collects what changed yesterday and drafts the standup.","locales":{},"sendBackLimit":3,"steps":[
          {"id":"collect","name":"Collect","prompt":"Read yesterday's merges.","by":"agent","handIn":"note","outcomes":[{"name":"Done","to":["draft"],"end":null,"limit":null}],"youReview":false,"hint":null,"reviewOf":[],"tools":{"mcp":[],"skills":[]}},
          {"id":"draft","name":"Draft","prompt":"Draft the standup.","by":"agent","handIn":"document","outcomes":[{"name":"Done","to":[],"end":"done","limit":null}],"youReview":true,"hint":null,"reviewOf":[],"tools":{"mcp":[],"skills":[]}}]}}]
      }
      """#
  }
#endif
