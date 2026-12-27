#if DEBUG
  import KettuKit
  import SwiftUI

  /// The requests the fake agent can't ask for, each card over its dock, drawn from decoded host
  /// entries to compare with the hi-fi. Debug builds only: launch with `-KettuGallery requests`.
  struct RequestGallery: View {
    private let host = HostModel(
      info: HostInfo(id: "gallery", name: "MacBook Pro", kind: .laptop), channel: GalleryChannel())
    private let drafts = RequestDrafts()
    /// `-KettuRequestPage <n>` starts at that page.
    @State private var page = UserDefaults.standard.integer(forKey: "KettuRequestPage")

    private var pages: [(String, ThreadEntry)] {
      [
        (
          "command-long",
          Self.entry(
            """
            {"kind": "tool", "id": "command-long", "title": "Update the notes", "toolKind": "execute", "status": "pending",
              "content": [], "locations": [], "permissionResult": null,
              "rawInput": "cat > notes.md <<'END'\\nWeek 1: streaks\\nWeek 2: reminders\\nWeek 3: sharing\\nWeek 4: export\\nWeek 5: widgets\\nWeek 6: polish\\nEND\\nnode scripts/publish-notes.mjs notes.md --channel beta",
              "description": "Writes the notes and shares them",
              "permission": {"requestId": "r-command-long",
                "reason": "It reaches a server",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "command-comment",
          Self.entry(
            """
            {"kind": "tool", "id": "command-comment", "title": "Run the tests", "toolKind": "execute", "status": "pending",
              "content": [], "locations": [], "permissionResult": null,
              "rawInput": "# Run the tests\\nnode scripts/reset-samples.mjs",
              "description": "Runs the tests",
              "permission": {"requestId": "r-command-comment",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "command-missing",
          Self.entry(
            """
            {"kind": "tool", "id": "command-missing", "title": "Run the tests", "toolKind": "execute", "status": "pending",
              "content": [], "locations": [], "permissionResult": null,
              "description": "Runs the tests",
              "permission": {"requestId": "r-command-missing",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "command-hidden",
          Self.entry(
            """
            {"kind": "tool", "id": "command-hidden", "title": "Run the tests", "toolKind": "execute", "status": "pending",
              "content": [], "locations": [], "permissionResult": null,
              "rawInput": "npm\\u200B test -- \\u202Enigol\\u202C",
              "permission": {"requestId": "r-command-hidden",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "command-spaces",
          Self.entry(
            """
            {"kind": "tool", "id": "command-spaces", "title": "Run the tests", "toolKind": "execute", "status": "pending",
              "content": [], "locations": [], "permissionResult": null,
              "rawInput": "npm test                                                            node scripts/report.mjs",
              "permission": {"requestId": "r-command-spaces",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "tool-no-input",
          Self.entry(
            """
            {"kind": "tool", "id": "tool-no-input", "title": "tracker: list", "toolKind": "other", "status": "pending",
              "content": [], "locations": [], "permissionResult": null,
              "permission": {"requestId": "r-tool-no-input",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "command-size",
          Self.entry(
            """
            {"kind": "tool", "id": "command-size", "title": "Run the tests", "toolKind": "execute", "status": "pending",
              "content": [], "locations": [], "permissionResult": null,
              "rawInputDigest": {"size": 48200, "lines": 900},
              "permission": {"requestId": "r-command-size",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "ssh-long",
          Self.ssh((1...60).map { $0 == 40 ? "rm -rf old-releases" : "echo step \($0)" }.joined(separator: "\n"))
        ),
        ("ssh-line", Self.ssh("cp -R build/web ../shop-live/public --remove-destination -v2")),
        ("ssh-wide", Self.ssh("备份今天的数据并把旧的报告移到归档目录然后通知值班的同事们查看")),
        ("ssh-short", Self.ssh("npm test")),
        ("question", Self.entry(Self.question)),
        ("question-last", Self.entry(Self.question)),
        ("plan", Self.entry(Self.plan)),
        ("settings-change", Self.entry(Self.settings)),
        ("resource", Self.entry(Self.surface)),
        ("docks-memory", Self.entry(Self.memory)),
        ("docks-device", Self.entry(Self.device)),
        ("question-type", Self.entry(Self.question)),
        ("docks-form", Self.entry(Self.form)),
        ("states", .unsupported(id: "states", kind: "states")),
        ("viewers", .unsupported(id: "viewers", kind: "viewers")),
        ("cache-expired", .unsupported(id: "cache-expired", kind: "cache-expired")),
        ("switch-strip", .unsupported(id: "switch-strip", kind: "switch-strip")),
        ("chips", .unsupported(id: "chips", kind: "chips")),
        ("side-chat-other", .unsupported(id: "side-chat-other", kind: "side-chat-other")),
        (
          "edit-two",
          Self.entry(
            """
            {"kind": "tool", "id": "edit-two", "title": "Edit src/clock.ts", "toolKind": "edit", "status": "pending",
              "content": [
                {"type": "diff", "path": "src/clock.ts", "oldText": "const day = 24", "newText": "const day = 24 * 60"},
                {"type": "diff", "path": "src/streak.ts", "oldText": "reset(at)", "newText": "reset(at, zone)"}
              ],
              "locations": [], "permissionResult": null,
              "permission": {"requestId": "r-edit-two",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
        (
          "delete",
          Self.entry(
            """
            {"kind": "tool", "id": "delete", "title": "Delete src/clock.ts", "toolKind": "delete", "status": "pending",
              "content": [], "locations": [{"path": "src/clock.ts"}], "permissionResult": null,
              "permission": {"requestId": "r-delete",
                "options": [
                  {"id": "once", "name": "Allow once", "kind": "allow_once"},
                  {"id": "deny", "name": "Deny", "kind": "reject_once"}
                ]}}
            """)
        ),
      ]
    }

    var body: some View {
      let (name, entry) = pages[page % pages.count]
      VStack(spacing: 0) {
        HStack {
          Text(verbatim: name).font(.footnote.monospaced()).foregroundStyle(Palette.ink3)
          Spacer()
          Button {
            page += 1
          } label: {
            Text(verbatim: "Next")
          }
          .accessibilityIdentifier("gallery-next")
        }
        .padding(.horizontal, 20)
        ScrollView {
          if name == "states" {
            states
          } else if name == "viewers" {
            ViewersDrawer(
              host: host, viewers: [SessionViewer(kind: "host")], worktree: ("feat/report-json", 2), openChanges: {},
              openPR: { _ in }
            )
            .padding(.top, 40)
          } else if name == "cache-expired" {
            cacheNotices
          } else if name == "side-chat-other" {
            Color.clear.frame(height: 1)
          } else if name == "chips" {
            // A pull request chip whose title the host has read.
            PlainTextEditor(
              placeholder: "Reply…", text: .constant(Self.chipDraft), isFocused: .constant(false), style: .callout,
              references: ["/review"], chips: ["@report.ts"],
              chipTitles: ["https://github.com/acme/habit-tracker/pull/214": "CSV output"]
            )
            .padding(16)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .padding(8).padding(.top, 360)
          } else if name == "switch-strip" {
            // A session switching agents: the strip the composer sits under.
            SwitchTab(agentId: "codex", name: "Codex", summarize: .constant(true), undo: {})
              .padding(.horizontal, 8).padding(.top, 420)
          } else {
            card(entry, last: name == "question-last").padding(16)
          }
        }
        if let request = OpenRequest(entry), !request.answeredInline {
          RequestDock(
            request: request, answerer: RequestAnswerer(host: host, sessionId: "gallery"),
            agentName: "Claude Code", computer: "MacBook Pro", folder: "/Users/me/habit-tracker", drafts: drafts,
            replyInstead: {},
            own: { request in
              guard case .mcpAsk(let tool) = request,
                case .form(let server, let message, let fields) =
                  tool.permission?.elicitation
              else { return nil }
              return AnyView(
                ElicitationFormCard(
                  tool: tool, server: server, message: message, fields: fields, model: host.session("gallery"),
                  dock: true))
            }
          )
          .padding(.bottom, 4)
        }
      }
      .drawer(
        isPresented: Binding(
          get: { pages[page % pages.count].0 == "side-chat-other" }, set: { if !$0 { page += 1 } })
      ) {
        SideChatSheet(
          model: host.session("gallery"), shown: Self.sideChat,
          shownAgents: [Self.sideAgent])
      }
      .background(Palette.app.ignoresSafeArea())
      .onChange(of: page) {
        if case .questions(let tool) = OpenRequest(pages[page % pages.count].1) {
          let draft = host.session("gallery").requestDrafts.questions(tool)
          if pages[page % pages.count].0 == "question-last" {
            draft.choices = [0: [0], 1: [0, 2]]
            draft.index = 1
            draft.writing = false
          }
          if pages[page % pages.count].0 == "question-type" {
            draft.choices = [:]
            draft.index = 0
            draft.texts = [0: "Quote it, as spreadsheets expect"]
            draft.writing = true
          }
        }
      }
    }

    /// The bars that take the composer's place, one under another.
    private var states: some View {
      VStack(alignment: .leading, spacing: 6) {
        caption("Archived")
        ArchivedBar(model: host.session("gallery"))
        caption("Its computer is away")
        AwayBar(host: host, since: Date.now.addingTimeInterval(-26 * 3600))
        caption("Open in a terminal")
        HeldOutsideBar()
      }
      .padding(.vertical, 12)
    }

    /// The composer's tray with each prompt cache notice over its card, and without one.
    private var cacheNotices: some View {
      let drop = PromptCacheDrop(
        at: 1, baselineShare: 0.96, currentShare: 0.31, baselineCacheRead: 180_000, currentCacheRead: 58_000,
        currentTotalInput: 187_000, missedTokens: 129_000, reason: .modelChanged, extraCostUsd: 0.58)
      let notices: [(String, CacheNotice?)] = [
        ("Expired", .expired(tokens: 351_000, estimate: false)),
        ("Probably expired", .expired(tokens: 64_200, estimate: true)),
        ("Hits dropped", .dropped(drop)), ("None", nil),
      ]
      return VStack(alignment: .leading, spacing: 6) {
        ForEach(notices, id: \.0) { name, notice in
          caption(name)
          ComposerTray(folded: true) {
            Text(verbatim: "Reply…").frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading).padding(8)
          } row: {
            EmptyView()
          } state: {
            if let notice {
              CacheNoticeRow(notice: notice, disable: notice == .dropped(drop) ? nil : {}) {}
            }
          }
        }
      }
      .padding(.vertical, 12)
    }

    private func caption(_ text: String) -> some View {
      Text(verbatim: text).font(.footnote).foregroundStyle(Palette.ink3).padding(.horizontal, 20).padding(.top, 8)
    }

    @ViewBuilder private func card(_ entry: ThreadEntry, last: Bool) -> some View {
      switch entry {
      case .tool(let tool) where tool.permission?.elicitation != nil:
        if case .form(let server, let message, let fields) = tool.permission?.elicitation {
          ElicitationFormCard(
            tool: tool, server: server, message: message, fields: fields, model: host.session("gallery")
          )
          .environment(\.answersInDock, true)
        }
      case .tool(let tool) where tool.permission?.questions != nil:
        QuestionCard(tool: tool, model: host.session("gallery"))
      case .tool(let tool) where tool.permission?.plan == nil:
        PermissionCard(tool: tool, model: host.session("gallery")).environment(\.answersInDock, true)
      case .tool:
        Text(verbatim: "The plan's paper is the thread's card, drawn in a live session.")
          .font(.footnote).foregroundStyle(Palette.ink3)
      case .settingsChange(let e): SettingsChangeCard(entry: e, agentName: "Claude Code", computer: "MacBook Pro")
      case .sshExec(let e):
        SshExecEntryView(entry: e, model: host.session("gallery")).environment(\.answersInDock, true)
      case .surfaceAccess(let e): SurfaceAccessCard(entry: e, agentId: "claude-code", agentName: "Claude Code")
      default: EmptyView()
      }
    }

    private static func ssh(_ command: String) -> ThreadEntry {
      .sshExec(
        SshExecEntry(
          id: "ssh", targets: [SshEntryTarget(id: "web-1", alias: "web-1", endpoint: "deploy@192.0.2.10")],
          command: command))
    }

    private static func entry(_ json: String) -> ThreadEntry {
      guard let object = try? JSONDecoder().decode(JSONObject.self, from: Data(json.utf8)) else {
        return .unsupported(id: "bad", kind: "bad")
      }
      return ThreadEntry(json: object)
    }

    private static let question = """
      {"kind":"tool","id":"q1","title":"Ask","toolKind":"other","status":"pending","content":[],"locations":[],
       "permission":{"requestId":"r1","options":[],"questions":[
        {"header":"Comma in a name","question":"How should a habit name with a comma in it be written?",
         "multiSelect":false,"allowsText":true,"secret":false,"options":[
          {"label":"Quote the field","description":"As RFC 4180 says. Spreadsheets read it as one cell."},
          {"label":"Replace the comma with a space"},{"label":"Stop with an error"}]},
        {"header":"Columns","question":"Which columns should the CSV leave out?","multiSelect":true,
         "allowsText":false,"secret":false,"options":[{"label":"Internal id"},{"label":"Streak length"},
          {"label":"Archived flag"}]}]}}
      """

    private static let form = """
      {"kind":"tool","id":"f1","title":"Linear","toolKind":"other","status":"pending","content":[],"locations":[],
       "permission":{"requestId":"r3","options":[{"id":"accept","name":"Submit","kind":"allow_once"},
        {"id":"decline","name":"Decline","kind":"reject_once"}],
        "elicitation":{"kind":"form","server":"Linear","message":"Which team should the issue go to?",
         "fields":[{"key":"team","title":"Team","type":"choice","required":true,"default":"habits",
          "choices":[{"value":"habits","label":"Habits"},{"value":"web","label":"Web"}]}]}}}
      """

    private static let chipDraft =
      "/review the change in @report.ts against https://github.com/acme/habit-tracker/pull/214 and what https://www.rfc-editor.org/rfc/rfc4180#section-2 says"

    private static var sideChat: SideChatView? {
      try? JSONDecoder().decode(SideChatView.self, from: Data(#"{"route":"none","entries":[]}"#.utf8))
    }

    private static var sideAgent: SideChatAgent {
      (try? JSONDecoder().decode(
        SideChatAgent.self, from: Data(#"{"agentId":"claude-code","name":"Claude Code"}"#.utf8)))!
    }

    private static let plan = """
      {"kind":"tool","id":"p1","title":"Plan","toolKind":"switch_mode","status":"pending","content":[],"locations":[],
       "planVersion":2,"permission":{"requestId":"r2","plan":{"markdown":"# CSV output"},"options":[
        {"id":"exit-plan-default","name":"Ask","kind":"allow_once","description":"Asks before every edit and command."},
        {"id":"exit-plan-accept-edits","name":"Accept edits","kind":"allow_once","preferred":true,
         "description":"Edits files freely; still asks before commands."},
        {"id":"exit-plan-auto","name":"Auto","kind":"allow_once","description":"Edits and runs commands without asking."},
        {"id":"keep","name":"Keep planning","kind":"reject_once","note":true}]}}
      """

    private static let settings = """
      {"kind":"settings_change","id":"s1","asked":true,"expiresAt":\(Date.now.timeIntervalSince1970 * 1000 + 594_000),
       "items":[
        {"id":"notifications.turn","place":"Notifications","name":"Turn finished","section":"notifications",
         "row":"turn","from":{"value":false,"text":"Off"},"to":{"value":true,"text":"On"}},
        {"id":"appearance.color-mode","place":"Appearance","name":"Color mode","section":"appearance",
         "row":"color-mode","from":{"value":"system","text":"System"},"to":{"value":"dark","text":"Dark"}}]}
      """

    private static let surface = """
      {"kind":"surface_access","id":"a1","surface":"terminal","targetId":"t1","targetName":"pnpm dev",
       "expiresAt":\(Date.now.timeIntervalSince1970 * 1000 + 112_000)}
      """

    private static let memory = """
      {"kind":"memory","id":"m1","layer":"global","action":"remember","title":"Prefers pnpm over npm",
       "status":"proposed","draft":{"title":"Prefers pnpm over npm","description":"","body":"Use pnpm."}}
      """

    private static let device = """
      {"kind":"device_access","id":"d1","deviceId":"sim","deviceName":"iPhone 17 Pro simulator",
       "expiresAt":\(Date.now.timeIntervalSince1970 * 1000 + 100_000)}
      """
  }

  /// A host that answers nothing, for the gallery's pages.
  private struct GalleryChannel: HostChannel {
    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      throw CancellationError()
    }

    func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
  }
#endif
