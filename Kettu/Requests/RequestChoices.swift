import KettuKit
import SwiftUI

/// One answer to a waiting request, as the session's dock and every request card offer it.
struct RequestAnswer: Identifiable {
  /// `main` lets it happen, `decline` stops it, `more` and `extra` are the wider ones on lines of
  /// their own under the two.
  enum Role { case main, decline, more, extra }

  let id: String
  let title: Text
  let icon: ImageResource
  let role: Role
  /// Neither lets it happen nor stops it, such as putting something off.
  var neutral = false
  /// Lets something destructive happen: green without its fill.
  var outlined = false
  /// Lets happen what a permission asks for.
  var allows = false
  /// What it would allow without the computer having sent it, which is asked once more.
  var missing: AskedSubject?
  let action: () -> Void

  var tone: AnswerCapsule.Tone { neutral ? .plain : role == .decline ? .deny : .allow }
}

extension OpenRequest {
  /// Whether `headline` says all that allowing it would allow, so a place that shows no more than
  /// that may offer to. Only a permission or a command can hold more than its headline.
  func isWholeInHeadline(folder: String?) -> Bool {
    switch self {
    case .permission(let tool): AskedSubject(tool, folder: folder).isWholeInLine
    case .sshExec(let entry): AskedSubject(command: entry.command).isWholeInLine
    default: true
    }
  }

  /// The answers given in place; none for the requests answered in a form of their own (questions,
  /// plans, MCP forms, publishes and reports).
  func answers(_ answerer: RequestAnswerer, drafts: RequestDrafts? = nil) -> [RequestAnswer] {
    func main(
      _ id: String, _ title: Text, icon: ImageResource = .check, outlined: Bool = false,
      missing: AskedSubject? = nil, _ action: @escaping () -> Void
    ) -> RequestAnswer {
      RequestAnswer(
        id: id, title: title, icon: icon, role: .main, outlined: outlined, allows: true, missing: missing,
        action: action)
    }
    func decline(_ id: String, _ title: Text, _ action: @escaping () -> Void) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: .close, role: .decline, action: action)
    }
    func alwaysAnswer(_ id: String, _ title: Text, _ action: @escaping () -> Void) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: .checkDouble, role: .more, action: action)
    }
    switch self {
    case .permission(let tool):
      let destroys = tool.effectivePermissionRisk == .destructive
      let options = tool.permission?.options ?? []
      let requestId = tool.permission?.requestId ?? ""
      let deny = options.first { $0.kind == .rejectOnce } ?? options.first { !$0.kind.allows }
      let subject = AskedSubject(tool)
      let missing = subject.isMissing ? subject : nil
      // Without an answer for this one time, the first that allows says itself what it covers.
      let once = options.first { $0.kind == .allowOnce } ?? options.first { $0.kind.allows }
      var out: [RequestAnswer] = []
      if let deny { out.append(decline(deny.id, Text("Deny")) { answerer.permission(requestId, deny) }) }
      if let once {
        out.append(
          main(
            once.id, once.kind == .allowOnce ? Text("Allow once") : once.alwaysWords(),
            outlined: destroys, missing: missing
          ) { answerer.permission(requestId, once) })
      }
      for option in options where option.id != deny?.id && option.id != once?.id {
        if destroys && option.kind.allows { continue }
        let wide = option.kind == .allowAlways
        out.append(
          RequestAnswer(
            id: option.id, title: wide ? option.alwaysWords() : option.words(),
            icon: option.id == kettuAllowBotMcpOptionId
              ? .bot : wide ? .checkDouble : option.kind.allows ? .check : .close,
            role: wide ? .more : .extra, allows: option.kind.allows, missing: option.kind.allows ? missing : nil
          ) { answerer.permission(requestId, option) })
      }
      return out
    case .settings(let e):
      return [
        main("change", Text("Change")) { answerer.settings(e.id, .change) },
        decline("keep", Text("Don't change")) { answerer.settings(e.id, .keep) },
      ]
    case .surface(let e):
      if e.browserUpload != nil {
        return [
          main("allow", Text("Allow upload")) { answerer.surface(e.id, .allow) },
          decline("deny", Text("Don’t allow")) { answerer.surface(e.id, .deny) },
        ]
      }
      if e.surface == .terminal && e.rename != nil {
        return [
          main("allow", Text("Rename")) { answerer.surface(e.id, .allow) },
          decline("deny", Text("Keep the name")) { answerer.surface(e.id, .deny) },
        ]
      }
      return [
        main("allow", Text("Allow for this session")) { answerer.surface(e.id, .allow) },
        decline("deny", Text("Don't allow")) { answerer.surface(e.id, .deny) },
      ]
    case .device(let e):
      return [
        main("session", Text(DeviceAccessEntry.Choice.session.title)) { answerer.device(e.id, .session) },
        decline("deny", Text("Don't allow")) { answerer.device(e.id, .deny) },
        alwaysAnswer("always", Text("Always allow \(VisibleText.marked(e.deviceName))")) {
          answerer.device(e.id, .always)
        },
      ]
    case .projectMcp(let e):
      return [
        main("use", Text("Use")) { answerer.projectMcp(e.id, .use) },
        decline("skip", Text("Don’t use")) { answerer.projectMcp(e.id, .skip) },
        alwaysAnswer("all", Text("Use all")) { answerer.projectMcp(e.id, .all) },
      ]
    case .mcpChange(let e):
      let act: Text = e.action == .add ? Text("Add") : e.turnsOn ? Text("Turn on") : Text("Turn off")
      return [
        main("confirm", act) { answerer.mcpChange(e.id, .confirm) },
        decline("decline", Text("Don’t")) { answerer.mcpChange(e.id, .decline) },
      ]
    case .extensionChange(let e):
      return [
        main("confirm", e.action == .install ? Text("Install") : Text("Change")) {
          answerer.extensionChange(e.id, .confirm)
        },
        decline("decline", Text("Don’t")) { answerer.extensionChange(e.id, .decline) },
      ]
    case .botChange(let e):
      let act: Text =
        switch e.action {
        case .create: Text("Create")
        case .update: Text("Update")
        case .delete: Text("Delete")
        case .roleEdit: Text("Save role")
        }
      return [
        main("confirm", act, outlined: e.action == .delete) {
          answerer.botChange(e.id, decision: .confirm, keepSessions: e.bot.keepSessions)
        },
        decline("decline", Text("Don’t")) { answerer.botChange(e.id, decision: .decline) },
      ]
    case .botTargetAccess(let e) where e.handoff != nil:
      func answer(_ decision: BotTargetAccessDecision) {
        answerer.botTargetAccess(
          e.id, decision: decision, projectMode: decision == .decline ? nil : .allProjects,
          projectPaths: decision == .decline ? nil : [])
      }
      guard let outside = e.handoff?.external else {
        return [
          decline("decline", Text("Don’t")) { answer(.decline) },
          main("once", Text("Hand it over")) { answer(.allowOnce) },
        ]
      }
      var answers = [
        decline("decline", Text("Deny")) { answer(.decline) },
        main("once", Text("Just this once")) { answer(.allowOnce) },
      ]
      if outside.always { answers.append(alwaysAnswer("perm", Text("Always allow")) { answer(.allowPermanent) }) }
      return answers
    case .botTargetAccess(let e):
      let mode: BotHostProjectMode = e.requestedProjectPath == nil ? .allProjects : .selectedProjects
      let paths: [String]? = e.requestedProjectPath.map { [$0] }
      let level = drafts?.botTargetLevel(for: e) ?? e.requestedLevel
      func answer(_ decision: BotTargetAccessDecision, register: Bool? = nil) {
        guard decision != .decline else { return answerer.botTargetAccess(e.id, decision: .decline) }
        answerer.botTargetAccess(
          e.id, decision: decision, projectMode: mode, projectPaths: paths, level: level, registerProject: register)
      }
      if e.registerProjectOnly {
        return [
          decline("decline", Text("Deny")) { answer(.decline) },
          main("register", Text("Register")) { answer(.allowPermanent, register: true) },
        ]
      }
      let place = VisibleText.marked(e.requestedProjectName ?? e.hostName)
      let bot = VisibleText.marked(e.botName)
      let always: Text =
        switch level {
        case .read: Text("Always let \(bot) read \(place)")
        case .write: Text("Always let \(bot) change \(place)")
        case .commands: Text("Always let \(bot) change \(place) and run commands")
        case .full: Text("Always let \(bot) do anything in \(place)")
        }
      var items: [RequestAnswer] = [
        decline("decline", Text("Deny")) { answer(.decline) },
        main("once", Text("Allow once")) { answer(.allowOnce) },
        alwaysAnswer("perm", always) { answer(.allowPermanent) },
      ]
      if e.canPromoteLocalFolderToProject {
        items.append(
          RequestAnswer(id: "promote", title: Text("Add as project & allow"), icon: .folderAdd, role: .extra) {
            answer(.allowPermanent, register: true)
          })
      }
      return items
    case .botSshAccess(let e):
      let bot = VisibleText.marked(e.botName)
      let server = VisibleText.marked(e.alias.isEmpty ? e.endpoint : e.alias)
      return [
        main("once", Text("Allow once")) {
          answerer.botSshAccess(e.id, decision: .allowOnce, level: e.level)
        },
        decline("decline", Text("Deny")) { answerer.botSshAccess(e.id, decision: .decline) },
        alwaysAnswer("perm", Text("Always let \(bot) use \(server)")) {
          answerer.botSshAccess(e.id, decision: .allowPermanent, level: e.level)
        },
      ]
    case .sshAccess(let e):
      var items: [RequestAnswer] = [
        main("allow", Text("Allow access")) {
          answerer.sshAccess(e.id, decision: .allow, durationMinutes: e.defaultDurationMinutes)
        },
        decline("deny", Text("Deny")) {
          answerer.sshAccess(e.id, decision: .deny)
        },
      ]
      if e.requestedLevel == .exec {
        items.append(
          RequestAnswer(
            id: "allow_readonly", title: Text("Allow read-only"), icon: .eye, role: .more
          ) {
            answerer.sshAccess(e.id, decision: .allowReadOnly, durationMinutes: e.defaultDurationMinutes)
          })
      }
      return items
    case .sshExec(let e):
      let useCanary = e.supportsCanary && e.defaultCanary
      let alias = e.resolvedCanaryAlias
      let runTitle: Text =
        if e.targets.count <= 1 {
          Text("Run command")
        } else if useCanary {
          Text("Run canary on \(VisibleText.marked(alias))")
        } else {
          Text("Run on all \(e.targets.count) servers")
        }
      return [
        main("run", runTitle, outlined: e.isHighRisk) {
          answerer.sshExec(
            e.id, decision: .run, canary: e.supportsCanary ? useCanary : nil,
            canaryAlias: e.supportsCanary && useCanary ? alias : nil)
        },
        decline("deny", Text("Cancel")) {
          answerer.sshExec(e.id, decision: .deny)
        },
      ]
    case .sshRollout(let e):
      let remaining = e.remainingAfterCanary
      if e.canaryFailed {
        return [
          decline("stop", Text("Abort rollout")) {
            answerer.sshRollout(e.id, decision: .stop)
          },
          main("continue", Text("Continue anyway (^[\(remaining) server](inflect: true))"), outlined: true) {
            answerer.sshRollout(e.id, decision: .continue)
          },
        ]
      }
      return [
        main("continue", Text("Continue on remaining \(remaining)"), icon: .check) {
          answerer.sshRollout(e.id, decision: .continue)
        },
        decline("stop", Text("Abort (\(remaining) skipped)")) {
          answerer.sshRollout(e.id, decision: .stop)
        },
      ]
    case .routineChange(let e):
      let confirm: (title: Text, icon: ImageResource) =
        switch e.action {
        case .create: (Text("Create"), .check)
        case .update: (Text("Change"), .check)
        case .delete: (Text("Delete"), .trash)
        case .run: (Text("Run"), .play)
        }
      return [
        main("confirm", confirm.title, icon: confirm.icon, outlined: e.action == .delete) {
          answerer.routineChange(e.id, decision: .confirm)
        },
        decline("decline", Text("Don’t")) { answerer.routineChange(e.id, decision: .decline) },
      ]
    case .projectHooks(let e):
      return [
        main("use", Text("Run")) { answerer.projectHooks(e.id, .use) },
        decline("skip", Text("Don't run")) { answerer.projectHooks(e.id, .skip) },
        alwaysAnswer("all", Text("Always run")) { answerer.projectHooks(e.id, .all) },
      ]
    case .memory(let e):
      return [
        main("remember", Text(e.action.allow)) { answerer.memory(e.id, remember: true) },
        decline("forget", Text(e.action.deny)) { answerer.memory(e.id, remember: false) },
      ]
    case .control(let e):
      return [
        main("done", Text("Done")) { answerer.control(e.id, .done) },
        RequestAnswer(id: "skip", title: Text("Skip"), icon: .skip, role: .decline, neutral: true) {
          answerer.control(e.id, .skipped)
        },
      ]
    case .hostRequest(let e):
      switch e.subject {
      case .site(let origin):
        return [
          main("session", Text("Allow for this session")) { answerer.site(e.id, .session) },
          decline("deny", Text("Don't allow")) { answerer.site(e.id, .deny) },
          alwaysAnswer("project", Text("Always allow \(VisibleText.marked(origin)) in this project")) {
            answerer.site(e.id, .project)
          },
        ]
      case .app(let name):
        return [
          main("session", Text("Allow for this session")) { answerer.app(e.id, .session) },
          decline("deny", Text("Don't allow")) { answerer.app(e.id, .deny) },
          alwaysAnswer("always", Text("Always allow \(VisibleText.marked(name))")) { answerer.app(e.id, .always) },
        ]
      case .computerSetup:
        // The setup is done only at that computer, so a device can only put it off.
        return [
          RequestAnswer(id: "decline", title: Text("Not now"), icon: .close, role: .decline, neutral: true) {
            answerer.declineSetup(e.id)
          }
        ]
      }
    case .fileAccess(let e):
      // macOS file access permission dialogs only open on the host computer; iOS can decline.
      return [
        RequestAnswer(id: "decline", title: Text("Not now"), icon: .close, role: .decline, neutral: true) {
          answerer.declineFileAccess(e.id)
        }
      ]
    case .questions, .plan, .mcpAsk, .publish, .report, .suggestion, .genui, .decision:
      return []
    }
  }

  /// Where a job it asks to hand over would go, outside Kettu.
  var service: ExternalProvider? {
    if case .botTargetAccess(let entry) = self { return entry.handoff?.external?.provider }
    return nil
  }

  /// The request's mark: the tool's kind, the surface it asks for, or what it is.
  var icon: ImageResource {
    switch self {
    case .permission(let tool): tool.kindIcon
    case .settings: .settings
    case .surface(let e): e.surface == .terminal ? .terminal : .browser
    case .device: .phone
    case .projectMcp(let e): e.whole ? .folder : .mcp
    case .mcpChange: .mcp
    case .extensionChange(let e): e.icon
    case .botChange: .bot
    case .botTargetAccess(let e): e.handoff != nil ? .bot : e.requestedProjectPath == nil ? .computer : .folder
    case .botSshAccess: .server
    case .sshAccess: .server
    case .sshExec: .terminal
    case .sshRollout(let e): e.canaryFailed ? .alert : .checkCircle
    case .routineChange: .routines
    case .projectHooks: .terminal
    case .memory: .brain
    case .control(let e):
      switch e.surface {
      case .browser: .browser
      case .device: .phone
      case .terminal: .terminal
      case .computer: .laptop
      }
    case .hostRequest(let e):
      switch e.subject {
      case .site: .globe
      case .app: .browser
      case .computerSetup: .laptop
      }
    case .fileAccess: .lock
    case .questions: .chatQuestion
    case .plan: .plan
    case .mcpAsk: .mcp
    case .publish: .marketplace
    case .report: .bug
    case .suggestion: .flow
    case .genui: .sliders
    case .decision: .layers
    }
  }

  /// What is asked, short enough for one line: the dock's head, and a folded request on Home.
  /// `mono` is the size of a command or a path within it.
  func headline(computer: String, folder: String?, mono size: CGFloat) -> Text {
    func mono(_ text: String) -> Text {
      Text(verbatim: text).font(Typography.mono(size, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
    }
    func bold(_ text: String) -> Text {
      Text(verbatim: text).fontWeight(.semibold).foregroundStyle(Palette.ink)
    }
    switch self {
    case .permission(let tool):
      let request = AskedSubject(tool, folder: folder)
      guard let preview = request.preview else {
        // A tool with no input is told by its name; anything else says that nothing was sent.
        return Text(verbatim: request.kind == .input ? tool.title : request.missingWords)
      }
      let subject = mono(preview)
      switch tool.toolKind {
      case .execute: return Text("Run \(subject)")
      case .edit: return Text("Edit \(subject)")
      case .delete: return Text("Delete \(subject)")
      case .move: return Text("Move \(subject)")
      case .read: return Text("Read file \(subject)")
      case .fetch: return Text("Fetch \(subject)")
      case .search: return Text("\(Text(tool.permissionTitle)) \(subject)")
      default: return Text("\(Text(verbatim: tool.title)) \(subject)")
      }
    case .settings(let e):
      return Text("Change \(bold(String(localized: "\(e.items.count) settings"))) on \(computer)")
    case .surface(let e):
      if let upload = e.browserUpload {
        let host = URL(string: upload.url)?.host() ?? upload.url
        return Text("Upload local files to \(mono(host))")
      }
      if e.browserTarget == true {
        return Text("Switch to your browser \(bold(e.targetName))")
      }
      if e.surface == .terminal, let rename = e.rename {
        return Text("Rename terminal \(mono(e.targetName)) to \(mono(rename))")
      }
      return e.surface == .terminal
        ? Text("Use your terminal \(mono(e.targetName))") : Text("Use your tab \(bold(e.targetName))")
    case .device(let e):
      return Text("Use \(bold(e.deviceName))")
    case .projectMcp(let e):
      if e.whole { return bold(String(localized: "This project’s own settings")) }
      return Text("Start \(bold(String(localized: "\(e.servers.count) MCP servers")))")
    case .mcpChange(let e):
      if let server = e.server { return Text("Add \(bold(server.name)) on \(computer)") }
      let titles = Set(e.items.map(\.title))
      let what = titles.count == 1 ? titles.first ?? "" : String(localized: "\(e.items.count) MCP server switches")
      return e.turnsOn ? Text("Turn on \(bold(what))") : Text("Turn off \(bold(what))")
    case .extensionChange(let e):
      if let install = e.install { return Text("Install \(bold(install.title)) on \(computer)") }
      let what = e.items.count == 1 ? e.items[0].title : String(counted: "^[\(e.items.count) extension](inflect: true)")
      return Text("Change \(bold(what)) on \(computer)")
    case .botChange(let e):
      switch e.action {
      case .create: return Text("Create Bot \(bold(e.bot.name))")
      case .update: return Text("Update Bot \(bold(e.bot.name))")
      case .delete: return Text("Delete Bot \(bold(e.bot.name))")
      case .roleEdit: return Text("Update role for \(bold(e.bot.name))")
      }
    case .botTargetAccess(let e):
      if let handoff = e.handoff { return Text("\(bold(e.botName)) wants to hand work to \(bold(handoff.name))") }
      let target = e.requestedProjectName ?? e.hostName
      if e.registerProjectOnly {
        return Text("Register \(bold(target)) as project")
      }
      return Text("Allow \(bold(e.botName)) access to \(bold(target))")
    case .botSshAccess(let e):
      let name = e.alias.isEmpty ? e.endpoint : e.alias
      return Text("Allow \(bold(e.botName)) SSH access to \(bold(name))")
    case .sshAccess(let e):
      if e.targets.count == 1, let only = e.targets.first {
        let name = only.alias.isEmpty ? only.endpoint : only.alias
        return Text("SSH access to \(bold(name))")
      }
      return Text("SSH access to \(bold(String(localized: "\(e.targets.count) servers")))")
    case .sshExec(let e):
      return Text("Run \(mono(AskedSubject(command: e.command).line))")
    case .sshRollout(let e):
      let alias = e.canaryResult?.alias ?? e.resolvedCanaryAlias
      return e.canaryFailed
        ? Text("Canary failed on \(bold(alias))")
        : Text("Canary succeeded on \(bold(alias))")
    case .routineChange(let e):
      switch e.action {
      case .create: return Text("Create routine \(bold(e.routine.name))")
      case .update: return Text("Change routine \(bold(e.routine.name))")
      case .delete: return Text("Delete routine \(bold(e.routine.name))")
      case .run: return Text("Run routine \(bold(e.routine.name))")
      }
    case .projectHooks(let e):
      return Text("Run \(bold(String(localized: "\(e.hooks.count) project hooks")))")
    case .memory(let e):
      let title = e.draft?.title ?? e.title
      if e.layer == .bot {
        switch e.action {
        case .remember: return Text("Remember \(bold("\u{201C}\(title)\u{201D}")) in Bot memory")
        case .update: return Text("Change \(bold("\u{201C}\(title)\u{201D}")) in Bot memory")
        case .forget: return Text("Forget \(bold("\u{201C}\(title)\u{201D}")) from Bot memory")
        }
      }
      switch e.action {
      case .remember: return Text("Remember \(bold("\u{201C}\(title)\u{201D}")) everywhere")
      case .update: return Text("Change \(bold("\u{201C}\(title)\u{201D}")) everywhere")
      case .forget: return Text("Forget \(bold("\u{201C}\(title)\u{201D}")) everywhere")
      }
    case .control(let e):
      let target = e.target.map { " · \($0)" } ?? ""
      switch e.step {
      case .signIn: return Text("Sign in\(target)")
      case .code: return Text("Enter a code\(target)")
      case .check: return Text("Pass a check\(target)")
      case .other: return Text("Do a step\(target)")
      }
    case .hostRequest(let e):
      switch e.subject {
      case .site(let origin): return Text("Open \(mono(origin))")
      case .app(let name): return Text("Use \(bold(name)) on \(computer)")
      case .computerSetup: return Text("Set up computer use on \(computer)")
      }
    case .fileAccess(let e):
      return Text("Access \(bold(e.shortSummary)) on \(computer)")
    case .questions(let tool):
      return Text(verbatim: tool.permission?.questions?.first?.question ?? tool.question ?? tool.title)
    case .plan(let tool):
      let steps = PlanSteps.of(tool.permission?.plan?.markdown ?? "").count
      return steps > 0 ? Text("\(Text("Plan ready")) · \(Text("\(steps) steps"))") : Text("Plan ready")
    case .mcpAsk(let tool):
      switch tool.permission?.elicitation {
      case .form(let server, _, _), .url(let server, _, _):
        return Text("\(Text(verbatim: server).fontWeight(.semibold).foregroundStyle(Palette.ink)) asks for input")
      default: return Text(verbatim: tool.title)
      }
    case .publish(let e):
      switch e.action {
      case .unlist: return Text("Unlist \(bold(e.item.name))")
      case .delete: return Text("Delete \(bold(e.item.name))")
      case .publish, .other: return Text("Publish \(bold(e.item.name))")
      }
    case .report(let e):
      return Text("Send \(Text(verbatim: e.title).fontWeight(.semibold).foregroundStyle(Palette.ink)) to Tutti")
    case .suggestion(let card):
      return bold(SuggestionText.name(card))
    case .genui(let e):
      return bold(e.title)
    case .decision(let e):
      return bold(e.title.isEmpty ? String(localized: "Decision") : e.title)
    }
  }
}

/// A plan's steps as its Markdown lists them: the numbered items, else the bullets, at the top
/// level and without their inline marks.
enum PlanSteps {
  static func of(_ markdown: String) -> [AttributedString] {
    var numbered: [String] = []
    var bullets: [String] = []
    for line in markdown.split(whereSeparator: \.isNewline) {
      let text = String(line)
      if let match = text.firstMatch(of: /^ {0,3}\d{1,3}[.)]\s+(.+)$/) {
        numbered.append(String(match.1))
      } else if let match = text.firstMatch(of: /^ ?[-*+]\s+(?:\[[ xX]\]\s+)?(.+)$/) {
        bullets.append(String(match.1))
      }
    }
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (numbered.isEmpty ? bullets : numbered).map { item in
      (try? AttributedString(markdown: item, options: options)) ?? AttributedString(item)
    }
  }
}
