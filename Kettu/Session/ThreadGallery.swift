#if DEBUG
  import KettuKit
  import SwiftUI

  /// Thread entries the fake agent can't write, drawn from decoded host entries through the thread's
  /// own items to compare with the hi-fi. Debug builds only: launch with `-KettuGallery thread`.
  struct ThreadGallery: View {
    @State private var app = AppModel()
    @State private var host = Self.makeHost()
    @State private var page = Self.initialPage

    private static func makeHost() -> HostModel {
      let host = HostModel(
        info: HostInfo(id: "gallery", name: "MacBook Pro", kind: .laptop), channel: GalleryChannel())
      if let summary = try? JSONDecoder().decode(SessionSummary.self, from: Data(Self.startedSummary.utf8)) {
        var gallerySummary = summary
        gallerySummary.id = "gallery"
        gallerySummary.parentId = nil
        host.hold(prepared: gallerySummary, for: "gallery-main")
        host.session("gallery").summaryChanged(gallerySummary)
      }
      return host
    }

    private static var initialPage: Int {
      guard let wanted = UserDefaults.standard.string(forKey: "KettuGalleryPage") else { return 0 }
      return pageOrder.firstIndex(of: wanted) ?? 0
    }

    private static let pageOrder = [
      "switch-agent", "git", "answered", "settings-record", "unknown", "computer-use",
      "lists", "chips", "comments", "find", "from-others", "started", "worktree", "attachments", "gallery",
    ]

    private var pages: [(String, String)] {
      [
        ("switch-agent", Self.switchAgent),
        ("git", Self.git),
        ("answered", Self.answered),
        ("settings-record", Self.settings),
        ("unknown", Self.unknown),
        ("computer-use", Self.computer),
        ("lists", Self.lists),
        ("chips", Self.chips),
        ("comments", Self.marked),
        ("find", Self.marked),
        ("from-others", Self.fromOthers),
        ("started", Self.started),
        ("worktree", Self.worktree),
        ("attachments", Self.attachments),
        ("gallery", Self.replyGallery),
      ]
    }

    var body: some View {
      let (name, json) = pages[page % pages.count]
      let items = ConversationItem.build(Self.entries(json)[...])
      let model = host.session("gallery")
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
          VStack(alignment: .leading, spacing: 12) {
            ForEach(items, id: \.id) { item in
              ConversationItemView(item: item, model: model)
                .environment(\.threadMarks, Self.marks(name, item))
                .opacity(name == "worktree" && item.isUser ? 0.5 : 1)
            }
            if name == "worktree" { worktreeStates(model) }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
      }
      .environment(app)
      .background(Palette.app.ignoresSafeArea())
      .onAppear {
        guard let summary = try? JSONDecoder().decode(SessionSummary.self, from: Data(Self.startedSummary.utf8))
        else { return }
        for (id, title) in [("other-2", "Check the CLI docs"), ("other-3", "Lint the fixtures")] {
          var other = summary
          other.id = id
          other.title = title
          other.status = .ready
          host.hold(prepared: other, for: "gallery")
        }
        host.hold(prepared: summary, for: "gallery")
      }
    }

    /// Each state a worktree is drawn in, one under another.
    @ViewBuilder private func worktreeStates(_ model: SessionModel) -> some View {
      WorktreeWaitNote()
      ForEach(Self.worktreeStates, id: \.state) { worktree in
        WorktreeStateCard(model: model, worktree: worktree)
      }
    }

    private static var worktreeStates: [SessionWorktree] {
      let json = """
        [{"path":"/w/grid","branch":"feat/grid","base":"main","baseOid":"a1","state":"setup"},
         {"path":"/w/grid","branch":"feat/grid","base":"main","baseOid":"a1","state":"setup-failed",
          "failure":{"stage":"setup","exitCode":1,"message":"$ pnpm build:icons\\nError: Cannot find module 'sharp'\\n    at resolve (node:internal/modules:1145:15)"}},
         {"path":"/w/grid","branch":"feat/grid","base":"main","baseOid":"a1","state":"missing"}]
        """
      return (try? JSONDecoder().decode([SessionWorktree].self, from: Data(json.utf8))) ?? []
    }

    private static func marks(_ page: String, _ item: ConversationItem) -> ThreadMarks {
      switch page {
      case "comments":
        guard case .agent = item else { return ThreadMarks() }
        return ThreadMarks(
          comments: ["so scripts get one object per habit", "An empty report prints [] and exits with 0."])
      case "find": return ThreadMarks(words: ["json"], current: item.id == "a1")
      default: return ThreadMarks()
      }
    }

    private static func entries(_ json: String) -> [ThreadEntry] {
      guard let objects = try? JSONDecoder().decode([JSONObject].self, from: Data(json.utf8)) else { return [] }
      return objects.map(ThreadEntry.init(json:))
    }

    private static let switchAgent = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Plan the CSV export first."}]},
       {"kind":"tool","id":"p1","title":"Plan","toolKind":"switch_mode","status":"completed","content":[],
        "locations":[],"planVersion":1,
        "permissionResult":{"optionId":"exit-plan-accept-edits","kind":"allow_once"}},
       {"kind":"compaction","id":"c1","status":"completed","summary":"The report command takes --json."},
       {"kind":"user","id":"u2","content":[{"type":"text","text":"Now the CSV export, same columns."}]},
       {"kind":"agent","id":"a2","markdown":"Added `--csv`, exclusive with `--json`.","attachments":[],
        "streaming":false},
       {"kind":"turn_end","id":"e2","stopReason":"end_turn","durationMs":31000},
       {"kind":"takeover","id":"t1","agentId":"codex","turns":6,"omitted":0,"summarize":true,
        "carried":"[Turn 1, the user]\\nAdd a --json flag to the report command. Same columns as the table.\\n\\n[Turn 1, Claude Code]\\nThe report command now takes --json. It prints the same rows the table shows, so scripts get one object per habit.\\n\\n[Turn 2, the user]\\nNow the CSV export, same columns.\\n\\n[Turn 2, Claude Code]\\nAdded --csv, exclusive with --json."},
       {"kind":"user","id":"u3","content":[{"type":"text","text":"Review both flags, tidy the help."}]},
       {"kind":"agent","id":"a3","markdown":"Both flags read well. I shortened the help text and grouped the output options.",
        "attachments":[],"streaming":false},
       {"kind":"turn_end","id":"e3","stopReason":"end_turn","durationMs":27000}]
      """

    private static let git = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Commit, push and open a pull request."}]},
       {"kind":"git","id":"g1","event":"branch","branch":"feat/report-json"},
       {"kind":"git","id":"g2","event":"commit","more":2,"commits":[
         {"oid":"a1c9e2f04b7d","subject":"feat(report): add json output"},
         {"oid":"7b3d0aa91c2e","subject":"test(report): cover json output"}]},
       {"kind":"git","id":"g3","event":"push","upstream":"origin/feat/report-json","count":4},
       {"kind":"git","id":"g4","event":"pull_request","url":"https://github.com/amigoer/habit-tracker/pull/208"},
       {"kind":"agent","id":"a1","markdown":"It is open as a draft while CI runs.","attachments":[],
        "streaming":false}]
      """

    private static let answered = """
      [{"kind":"tool","id":"x0","title":"pnpm test","toolKind":"execute","status":"completed","content":[],
        "locations":[],"rawInput":"pnpm test","permissionResult":{"optionId":"allow","kind":"allow_once"}},
       {"kind":"tool","id":"x1","title":"Edit src/clock.ts","toolKind":"edit","status":"completed","content":[],
        "locations":[{"path":"src/clock.ts"}],"permissionResult":{"optionId":"always","kind":"allow_always"}},
       {"kind":"tool","id":"x2","title":"rm -rf dist","toolKind":"execute","status":"failed","content":[],
        "locations":[],"rawInput":"rm -rf dist","permissionResult":{"optionId":"reject","kind":"reject_once"}},
       {"kind":"tool","id":"q1","title":"Ask","toolKind":"other","status":"completed","content":[],"locations":[],
        "permissionResult":{"optionId":"answer","kind":"allow_once","questions":[
         {"question":"Which date format?","answered":true,"answer":"ISO 8601"},
         {"question":"Include archived habits?","answered":true,"answer":"No"},
         {"question":"Pretty-print by default?","answered":false}]}},
       {"kind":"tool","id":"q2","title":"Ask","toolKind":"other","status":"completed","content":[],"locations":[],
        "permissionResult":{"optionId":"answer","kind":"allow_once","questions":[
         {"question":"在窄屏和大字号模式下，历史会话数据迁移和兼容性策略应该优先采用哪一种完整实施方案？","answered":true,"answer":"保留原有本地数据库表结构并通过增量迁移脚本平滑兼容所有历史会话记录与已归档项目，同时在设置中保留可随时回退的安全开关"},
         {"question":"如果用户同时开启自定义回答且输入了超长无空格中文补充说明，应当如何展示？","answered":true,"answer":"完整自动折行显示所有中文字符且绝不撑宽外层卡片或裁切顶部收起按钮"},
         {"question":"是否需要立即清理旧缓存？","answered":false}]}},
       {"kind":"tool","id":"q3","title":"Ask","toolKind":"other","status":"cancelled","content":[],"locations":[],
        "question":"Which date format?\\n1. ISO 8601\\n2. Unix time","permissionResult":"cancelled",
        "questionEnd":"cancelled"},
       {"kind":"tool","id":"q4","title":"Ask","toolKind":"other","status":"cancelled","content":[],"locations":[],
        "question":"Include archived habits?","permissionResult":"withdrawn","questionEnd":"interrupted"},
       {"kind":"tool","id":"q5","title":"Ask","toolKind":"other","status":"cancelled","content":[],"locations":[],
        "question":"Should the report print one object per habit, or one per day with every habit in it?",
        "permissionResult":"withdrawn","questionEnd":"replaced"},
       {"kind":"tool","id":"p1","title":"Plan","toolKind":"switch_mode","status":"completed",
        "locations":[],"planVersion":1,"permissionResult":{"optionId":"exit-plan-accept-edits","kind":"allow_once"},
        "content":[{"type":"markdown","markdown":"1. Add `--json` to the report command.\\n2. Print one object per habit.\\n3. Cover it with a test."}]},
       {"kind":"tool","id":"p2","title":"Plan","toolKind":"switch_mode","status":"completed","content":[],
        "locations":[],"planVersion":2,"permissionResult":{"optionId":"reject","kind":"reject_once"}},
       {"kind":"surface_access","id":"s1","surface":"terminal","targetId":"t1","targetName":"pnpm dev",
        "decision":"allow"},
       {"kind":"surface_access","id":"s2","surface":"browser","targetId":"b1","targetName":"localhost:5173",
        "decision":"timeout"},
       {"kind":"tool","id":"m1","title":"create_issue","toolKind":"other","status":"completed","content":[],
        "locations":[],"elicitation":{"server":"linear","kind":"form"},
        "permissionResult":{"optionId":"accept","kind":"allow_once","fields":[
         {"title":"Team","value":"Habits"},{"title":"Title","value":"Dates in --json lack the UTC offset"}]}},
       {"kind":"market_publish","id":"k1","action":"publish","item":{"name":"habit-coach","slug":"habit-coach",
        "kind":"skill","description":"Coaches a habit streak."},"visibility":"public","folder":"skills/habit-coach",
        "outcome":{"kind":"published","handle":"amigoer","version":"1.2.0"}},
       {"kind":"market_publish","id":"k2","action":"publish","item":{"name":"habit-coach","slug":"habit-coach",
        "kind":"skill","description":"Coaches a habit streak."},"listingId":"habitco2mn","version":"1.3.0",
        "previous":"1.2.0","visibility":"public","folder":"skills/habit-coach",
        "outcome":{"kind":"published","listingId":"habitco2mn","handle":"amigoer","version":"1.3.0","held":true}},
       {"kind":"market_publish","id":"k3","action":"publish","item":{"name":"changelog-writer",
        "slug":"changelog-writer","kind":"skill","description":"One line per change."},"version":"1.0.0",
        "visibility":"public","folder":"skills/changelog-writer",
        "outcome":{"kind":"published","listingId":"changelg3rs","handle":"amigoer","version":"1.0.0","held":true}},
       {"kind":"tool","id":"x3","title":"git push","toolKind":"execute","status":"completed","content":[],
        "locations":[],"rawInput":"git push",
        "permissionResult":{"optionId":"allow","kind":"allow_once","device":{"id":"d2","name":"MacBook Pro"}}}]
      """

    private static let settings = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Stop publishing new artifacts by default."}]},
       {"kind":"settings_change","id":"c1","asked":false,"outcome":{"kind":"changed"},"items":[
         {"id":"sharing.auto-publish","place":"Sharing","name":"Auto-publish","section":"sharing","row":"auto",
          "from":{"value":true,"text":"On"},"to":{"value":false,"text":"Off"}}]},
       {"kind":"user","id":"u2","content":[{"type":"text","text":"Use Haiku for the small jobs, and stop writing session titles."}]},
       {"kind":"settings_change","id":"c2","asked":false,"outcome":{"kind":"changed"},"items":[
         {"id":"general.light","place":"General","name":"Lightweight tasks","section":"general","row":"light",
          "from":{"value":"auto","text":"Automatic"},"to":{"value":"haiku","text":"Haiku 5.5"}},
         {"id":"general.titles","place":"General","name":"Write session titles","section":"general","row":"titles",
          "from":{"value":true,"text":"On"},"to":{"value":false,"text":"Off"}}]},
       {"kind":"user","id":"u3","content":[{"type":"text","text":"Undo the publishing change after all."}]},
       {"kind":"settings_change","id":"c3","asked":false,"outcome":{"kind":"changed","undone":true},"items":[
         {"id":"sharing.auto-publish","place":"Sharing","name":"Auto-publish","section":"sharing","row":"auto",
          "from":{"value":true,"text":"On"},"to":{"value":false,"text":"Off"}}]},
       {"kind":"settings_change","id":"c4","asked":true,"outcome":{"kind":"expired"},"items":[
         {"id":"remote.access","place":"Remote","name":"Remote access","section":"remote","row":"access",
          "from":{"value":false,"text":"Off"},"to":{"value":true,"text":"On"}}]}]
      """

    private static let unknown = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Check the report on a real export, then open a pull request."}]},
       {"kind":"future_entry","id":"f1"},
       {"kind":"agent","id":"a1","markdown":"The export matches the table, column for column. The dates now carry the UTC offset.",
        "attachments":[],"streaming":false}]
      """

    private static let computer = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Export the icon from Frame Studio."}]},
       {"kind":"control_note","id":"n1","surface":"computer","event":"handed_back","durationMs":12000},
       {"kind":"control_note","id":"n2","surface":"computer","event":"paused","app":"Frame Studio"}]
      """

    private static let lists = """
      [{"kind": "agent", "id": "a1", "markdown": "Steps:\\n\\n1. Install the tools:\\n\\n   ```bash\\n   pnpm install\\n   pnpm build\\n   ```\\n\\n2. Run the tests.\\n\\n- [x] Read the export\\n\\n  It matches the table.\\n- [ ] Open a pull request", "attachments": [], "streaming": false}]
      """

    private static let chips = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"/review the change in @src/report.ts against https://github.com/acme/habit-tracker/pull/214 and what https://www.rfc-editor.org/rfc/rfc4180 says"}]},
       {"kind":"user","id":"u2","content":[{"type":"text","text":"Read @docs/ and @terminal:ab12cd34 then fix it."}]}]
      """

    private static let marked = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Add a `--json` flag to the report command. Same columns as the table."}]},
       {"kind":"agent","id":"a1","markdown":"The report command now takes `--json`. It prints the same rows the table shows, so scripts get one object per habit.\\n\\n- Dates are ISO 8601 in the user's time zone.\\n- An empty report prints [] and exits with 0.",
        "attachments":[],"streaming":false},
       {"kind":"user","id":"u2","content":[{"type":"text","text":"Does --json honor the date range too?"}]}]
      """

    private static let fromOthers = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Let Codex review it first."}],
        "device":{"id":"d2","name":"MacBook Pro"}},
       {"kind":"session_message","id":"m1","content":[{"type":"text","text":"Dates in `--json` should carry the UTC offset, and the keys need one fixed order."}],
        "from":{"sessionId":"started-1","title":"Review the JSON flag"}},
       {"kind":"user","id":"r1","content":[{"type":"text","text":"Review the JSON flag ended."}],
        "from":{"sessionId":"started-1","title":"Review the JSON flag","ended":{"agent":"Codex","stopReason":"end_turn"}}},
       {"kind":"user","id":"r2","content":[{"type":"text","text":"Check the CLI docs was stopped."}],
        "from":{"sessionId":"other-2","title":"Check the CLI docs","ended":{"agent":"Claude Code","stopReason":"cancelled"}}},
       {"kind":"user","id":"r3","content":[{"type":"text","text":"Lint the fixtures failed."}],
        "from":{"sessionId":"other-3","title":"Lint the fixtures","ended":{"agent":"OpenCode","stopReason":null}}},
       {"kind":"notice","id":"n1","severity":"info","cause":"reports_paused","title":"Reports from started sessions are paused",
        "description":"10 reports woke this session since your last message. Send a message to let them through again."},
       {"kind":"user","id":"k1","content":[{"type":"text","text":"Your step is not reported yet. Call `report_step` when it is done."}],
        "kettu":true},
       {"kind":"user","id":"u2","content":[{"type":"text","text":"Skip the archived fixtures."}],"steered":true}]
      """

    private static let worktree = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Add a weekly grid under Today, one column per day."}]}]
      """

    private static let attachments = """
      [{"kind":"user","id":"u1","content":[
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"a1","type":"image","name":"screen_launch_01.png"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"a2","type":"file","name":"release_2026_12_19_production_final.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"a3","type":"image","name":"screen_launch_02.png"}}},
        {"type":"text","text":"Three attachments stay on one trailing-aligned row."}]},
       {"kind":"user","id":"u2","content":[
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b1","type":"image","name":"capture_home_light.png"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b2","type":"image","name":"capture_home_dark.png"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b3","type":"file","name":"release_2026_12_19_production_final.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b4","type":"image","name":"capture_session_01.png"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b5","type":"file","name":"crash_report_startup_stacktrace_2026.txt"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b6","type":"image","name":"capture_session_02.png"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b7","type":"file","name":"config_production_override_v2.yml"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"b8","type":"file","name":"trace_startup_timeline_2026.json"}}},
        {"type":"text","text":"Please compare these screenshots and logs to find why the release build shows a blank screen on launch without clipping either side of this bubble."}]},
       {"kind":"user","id":"u3","content":[
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c1","type":"file","name":"diagnostics_bundle_01.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c2","type":"file","name":"diagnostics_bundle_02.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c3","type":"file","name":"diagnostics_bundle_03.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c4","type":"file","name":"diagnostics_bundle_04.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c5","type":"file","name":"diagnostics_bundle_05.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c6","type":"file","name":"diagnostics_bundle_06.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c7","type":"file","name":"diagnostics_bundle_07.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c8","type":"file","name":"diagnostics_bundle_08.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c9","type":"file","name":"diagnostics_bundle_09.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c10","type":"file","name":"diagnostics_bundle_10.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c11","type":"file","name":"diagnostics_bundle_11.log"}}},
        {"type":"ref","ref":{"kind":"attachment","attachment":{"id":"c12","type":"file","name":"diagnostics_bundle_12.log"}}},
        {"type":"text","text":"Attachment-heavy message with 12 files: collapses past two rows into a +N tile and expands in place cleanly."}]}]
      """

    private static let started = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Have Codex review the flags while you write the docs."}]},
       {"kind":"agent","id":"a1","markdown":"Started a review in Codex. I'll write the docs meanwhile.","attachments":[],
        "streaming":false},
       {"kind":"session_started","id":"s1","sessionId":"started-1"}]
      """

    private static let replyGallery = """
      [{"kind":"user","id":"u1","content":[{"type":"text","text":"Show the sidebar captures, desktop layout, and live demo link."}]},
       {"kind":"agent","id":"a1","markdown":"Captured `/Users/demo/shots/sidebar-light.png` across all form factors without cropping:\\n\\n```ui gallery\\ntitle: Layout captures across three viewports\\nnote: Tap any screenshot to open the full-screen viewer.\\n| File | Caption | Size |\\n|---|---|---|\\n| /Users/demo/shots/sidebar-light.png | Sidebar (light) | 272×820 |\\n| shots/desktop-wide.png | Desktop overview | 1280×720 |\\n| shots/phone-portrait.png | Mobile thread stays readable without clipping captions or cropping tall captures | |\\n| shots/missing-capture.png | Missing shot | 404 |\\n| https://kettu.sh/docs/cards | Reference docs | External |\\n```","attachments":[],"streaming":false},
       {"kind":"agent","id":"a2","markdown":"```ui gallery\\ntitle: Single wide capture\\n| File | Caption | Size |\\n|---|---|---|\\n| shots/single-hero.png | Before and after alignment check | 1200×680 |\\n```","attachments":[],"streaming":false},
       {"kind":"agent","id":"a3","markdown":"```ui gallery\\ntitle: Capturing dark mode…\\n| File | Caption |\\n|---|---|\\n| shots/dark-pen","attachments":[],"streaming":true}]
      """

    private static let startedSummary = #"""
      {"id":"started-1","agentId":"codex","projectPath":"/private/tmp/kettu-369-work/habit-tracker","scratch":false,"title":"Review the JSON flag","status":"running","attention":"none","permissionCount":0,"createdAt":1795371357518,"updatedAt":1795371357521,"parentId":"gallery","origin":"user","routine":null,"task":null,"description":null,"missing":false,"branch":null,"pr":null,"prs":[],"cache":null,"model":"balanced","pinnedAt":null,"archivedAt":null,"acpSessionId":"fake-mws5r1hr-10","plan":null,"turnStartedAt":1795381823903,"activity":null,"phase":null,"lastTurn":null}
      """#

    private struct GalleryChannel: HostChannel {
      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        if method == "media.read", let path = params["path"]?.stringValue {
          if path.contains("missing-capture") {
            return .object(["kind": .string("not_found")])
          }
          if let sample = Self.sampleImage(for: path) {
            let length = params["length"]?.intValue ?? sample.png.count
            let slice = length == 0 ? Data() : Data(sample.png.prefix(length))
            return .object([
              "kind": .string("granted"),
              "media": .object([
                "name": .string(MediaReferences.displayName(for: path)),
                "kind": .string("image"),
                "mimeType": .string("image/png"),
                "size": .int(sample.png.count),
                "width": .int(sample.width),
                "height": .int(sample.height),
              ]),
              "offset": .int(0),
              "length": .int(slice.count),
              "bytes": .bytes(slice),
            ])
          }
        }
        throw CancellationError()
      }

      func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }

      private static func sampleImage(for path: String) -> (png: Data, width: Int, height: Int)? {
        let spec: (width: Int, height: Int, accent: UIColor, label: String)
        if path.contains("sidebar-light") {
          spec = (272, 820, UIColor(red: 0.95, green: 0.35, blue: 0.11, alpha: 1), "272×820")
        } else if path.contains("desktop-wide") {
          spec = (1280, 720, UIColor(red: 0.0, green: 0.38, blue: 0.89, alpha: 1), "1280×720")
        } else if path.contains("phone-portrait") {
          spec = (390, 844, UIColor(red: 0.13, green: 0.63, blue: 0.42, alpha: 1), "390×844")
        } else if path.contains("single-hero") {
          spec = (1200, 680, UIColor(red: 0.48, green: 0.36, blue: 0.75, alpha: 1), "1200×680")
        } else {
          return nil
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: spec.width, height: spec.height)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
          UIColor(red: 0.96, green: 0.96, blue: 0.98, alpha: 1).setFill()
          ctx.fill(CGRect(origin: .zero, size: size))
          spec.accent.withAlphaComponent(0.16).setFill()
          ctx.fill(CGRect(x: 24, y: 24, width: size.width - 48, height: min(140, size.height * 0.22)))
          spec.accent.setStroke()
          let border = UIBezierPath(
            roundedRect: CGRect(x: 12, y: 12, width: size.width - 24, height: size.height - 24), cornerRadius: 20)
          border.lineWidth = 6
          border.stroke()
          let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: max(22, min(size.width * 0.12, 54)), weight: .semibold),
            .foregroundColor: spec.accent,
          ]
          let text = spec.label as NSString
          let textSize = text.size(withAttributes: attrs)
          text.draw(
            at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
            withAttributes: attrs)
        }
        guard let png = image.pngData() else { return nil }
        return (png, spec.width, spec.height)
      }
    }
  }
#endif
