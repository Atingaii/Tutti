import KettuKit
import SwiftUI

/// One answer to a waiting request, as the session's dock and Home's card both offer it.
struct RequestAnswer: Identifiable {
  /// `main` is the primary answer, `decline` the one that says no, `more` sits beside the decline
  /// in the dock, and `extra` is an agent's option of another kind, on a row of its own there.
  enum Role { case main, decline, more, extra }

  let id: String
  let title: Text
  let icon: ImageResource
  let role: Role
  /// The icon's color on an answer that is not the main one.
  var tint: Color?
  /// Danger tint fill style (used for high-risk SSH execution confirmations).
  var destructive: Bool = false
  /// Card-colored surface with a hairline border and danger text (destructive permission Allow once).
  var outlineDanger: Bool = false
  let action: () -> Void
}

extension OpenRequest {
  /// The answers given in place, in the dock's order; none for the requests answered in a dock or
  /// card of their own (questions, plans, MCP forms, publishes and reports).
  func answers(_ answerer: RequestAnswerer) -> [RequestAnswer] {
    func main(
      _ id: String, _ title: Text, icon: ImageResource = .check, _ action: @escaping () -> Void
    ) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: icon, role: .main, action: action)
    }
    func decline(_ id: String, _ title: Text, _ action: @escaping () -> Void) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: .close, role: .decline, tint: Palette.dangerStrong, action: action)
    }
    func alwaysAnswer(_ id: String, _ title: Text, _ action: @escaping () -> Void) -> RequestAnswer {
      RequestAnswer(id: id, title: title, icon: .checkDouble, role: .more, tint: Palette.ok, action: action)
    }
    switch self {
    case .permission(let tool):
      let isDestructive = tool.effectivePermissionRisk == .destructive
      let options = tool.permission?.options ?? []
      let requestId = tool.permission?.requestId ?? ""
      let deny = options.first { $0.kind == .rejectOnce } ?? options.first { !$0.kind.allows }
      let once = options.first { $0.kind == .allowOnce }
      let always = isDestructive ? nil : options.first { $0.kind == .allowAlways }
      let shown = Set([deny?.id, once?.id, always?.id].compactMap(\.self))
      func allowTitle(_ option: PendingPermission.Option, isOnce: Bool) -> Text {
        if option.id == kettuAllowBotMcpOptionId { return Text("Always allow for this Bot") }
        if option.id == kettuAllowSessionOptionId { return Text("Always allow in this session") }
        return isOnce ? Text("Allow once") : Text("Always allow")
      }
      func allowIcon(_ option: PendingPermission.Option, defaultIcon: ImageResource) -> ImageResource {
        option.id == kettuAllowBotMcpOptionId ? .bot : defaultIcon
      }
      var out: [RequestAnswer] = []
      if let first = once ?? always {
        out.append(
          RequestAnswer(
            id: first.id, title: allowTitle(first, isOnce: first == once),
            icon: allowIcon(first, defaultIcon: .check),
            role: .main, outlineDanger: isDestructive
          ) {
            answerer.permission(requestId, first)
          })
      }
      if let deny { out.append(decline(deny.id, Text("Deny")) { answerer.permission(requestId, deny) }) }
      if let always, once != nil {
        out.append(
          RequestAnswer(
            id: always.id, title: allowTitle(always, isOnce: false),
            icon: allowIcon(always, defaultIcon: .checkDouble), role: .more, tint: Palette.ok
          ) {
            answerer.permission(requestId, always)
          })
      }
      for option in options where !shown.contains(option.id) {
        if isDestructive && option.kind == .allowAlways { continue }
        let isBotMcp = option.id == kettuAllowBotMcpOptionId
        let isSessionAllow = option.id == kettuAllowSessionOptionId
        let title: Text =
          if isBotMcp {
            Text("Always allow for this Bot")
          } else if isSessionAllow {
            Text("Always allow in this session")
          } else {
            Text(verbatim: option.name)
          }
        let icon: ImageResource =
          if isBotMcp {
            .bot
          } else if isSessionAllow {
            .checkDouble
          } else {
            option.kind.allows ? .check : .close
          }
        out.append(
          RequestAnswer(
            id: option.id, title: title, icon: icon,
            role: .extra, tint: (isBotMcp || isSessionAllow) ? Palette.ok : Palette.ink3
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
        alwaysAnswer("always", Text("Always allow")) { answerer.device(e.id, .always) },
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
    case .botChange(let e):
      let act: Text =
        switch e.action {
        case .create: Text("Create")
        case .update: Text("Update")
        case .delete: Text("Delete")
        case .roleEdit: Text("Save role")
        }
      return [
        main("confirm", act) { answerer.botChange(e.id, decision: .confirm, keepSessions: e.bot.keepSessions) },
        decline("decline", Text("Don’t")) { answerer.botChange(e.id, decision: .decline) },
      ]
    case .botTargetAccess(let e):
      let mode: BotHostProjectMode = e.requestedProjectPath == nil ? .allProjects : .selectedProjects
      let paths: [String]? = e.requestedProjectPath.map { [$0] }
      if e.registerProjectOnly {
        return [
          main("register", Text("Register folder as project"), icon: .folderAdd) {
            answerer.botTargetAccess(
              e.id, decision: .allowPermanent, projectMode: mode, projectPaths: paths, level: e.requestedLevel,
              registerProject: true)
          },
          decline("decline", Text("Deny")) { answerer.botTargetAccess(e.id, decision: .decline) },
        ]
      }
      var items: [RequestAnswer] = [
        main("once", Text("Just this once")) {
          answerer.botTargetAccess(
            e.id, decision: .allowOnce, projectMode: mode, projectPaths: paths, level: e.requestedLevel)
        },
        decline("decline", Text("Deny")) { answerer.botTargetAccess(e.id, decision: .decline) },
        alwaysAnswer(
          "perm",
          e.requestedFolder == true ? Text("Add folder to grants") : Text("Add to grants")
        ) {
          answerer.botTargetAccess(
            e.id, decision: .allowPermanent, projectMode: mode, projectPaths: paths, level: e.requestedLevel)
        },
      ]
      if e.canPromoteLocalFolderToProject {
        items.append(
          RequestAnswer(
            id: "promote", title: Text("Add as project & allow"), icon: .folderAdd, role: .extra,
            tint: Palette.primaryInk
          ) {
            answerer.botTargetAccess(
              e.id, decision: .allowPermanent, projectMode: mode, projectPaths: paths, level: e.requestedLevel,
              registerProject: true)
          })
      }
      return items
    case .botSshAccess(let e):
      return [
        main("once", Text("Just this once")) {
          answerer.botSshAccess(e.id, decision: .allowOnce, level: e.level)
        },
        decline("decline", Text("Deny")) { answerer.botSshAccess(e.id, decision: .decline) },
        alwaysAnswer("perm", Text("Add to grants")) {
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
            id: "allow_readonly", title: Text("Allow read-only"), icon: .eye, role: .more,
            tint: Palette.ink2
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
          Text("Run canary on \(alias)")
        } else {
          Text("Run on all \(e.targets.count) servers")
        }
      return [
        RequestAnswer(
          id: "run", title: runTitle, icon: e.isHighRisk ? .alert : .check, role: .main,
          destructive: e.isHighRisk
        ) {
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
        // 试跑失败时安全反转：默认主操作为「中止全量执行」，强行继续降为警示次按钮。
        return [
          main("stop", Text("Abort rollout"), icon: .stopCircle) {
            answerer.sshRollout(e.id, decision: .stop)
          },
          RequestAnswer(
            id: "continue", title: Text("Continue anyway (^[\(remaining) server](inflect: true))"), icon: .play,
            role: .decline, tint: Palette.dangerStrong, destructive: true
          ) {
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
        main("confirm", confirm.title, icon: confirm.icon) { answerer.routineChange(e.id, decision: .confirm) },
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
        RequestAnswer(id: "skip", title: Text("Skip"), icon: .skip, role: .decline, tint: Palette.ink3) {
          answerer.control(e.id, .skipped)
        },
      ]
    case .hostRequest(let e):
      switch e.subject {
      case .site:
        return [
          main("session", Text("Allow for this session")) { answerer.site(e.id, .session) },
          decline("deny", Text("Don't allow")) { answerer.site(e.id, .deny) },
          alwaysAnswer("project", Text("Always allow")) { answerer.site(e.id, .project) },
        ]
      case .app:
        return [
          main("session", Text("Allow for this session")) { answerer.app(e.id, .session) },
          decline("deny", Text("Don't allow")) { answerer.app(e.id, .deny) },
          alwaysAnswer("always", Text("Always allow")) { answerer.app(e.id, .always) },
        ]
      case .computerSetup:
        // The setup is done only at that computer, so a device can only put it off.
        return [
          RequestAnswer(id: "decline", title: Text("Not now"), icon: .close, role: .decline, tint: Palette.ink3) {
            answerer.declineSetup(e.id)
          }
        ]
      }
    case .fileAccess(let e):
      // macOS file access permission dialogs only open on the host computer; iOS can decline.
      return [
        RequestAnswer(id: "decline", title: Text("Not now"), icon: .close, role: .decline, tint: Palette.ink3) {
          answerer.declineFileAccess(e.id)
        }
      ]
    case .questions, .plan, .mcpAsk, .publish, .report, .suggestion, .genui, .decision:
      return []
    }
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
    case .botChange: .bot
    case .botTargetAccess(let e): e.requestedProjectPath == nil ? .computer : .folder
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
      let subject = mono(PermissionSubject.of(tool, folder: folder))
      // Without a path or a command, the step's own title says it all.
      if tool.toolKind != .execute ? tool.locations.isEmpty : tool.rawInput == nil {
        return Text(verbatim: tool.title)
      }
      switch tool.toolKind {
      case .execute: return Text("Run \(subject)")
      case .edit: return Text("Edit \(subject)")
      case .delete: return Text("Delete \(subject)")
      case .move: return Text("Move \(subject)")
      case .read: return Text("Read file \(subject)")
      case .fetch: return Text("Fetch \(subject)")
      default: return Text("\(Text(tool.permissionTitle)) \(subject)")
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
    case .botChange(let e):
      switch e.action {
      case .create: return Text("Create Bot \(bold(e.bot.name))")
      case .update: return Text("Update Bot \(bold(e.bot.name))")
      case .delete: return Text("Delete Bot \(bold(e.bot.name))")
      case .roleEdit: return Text("Update role for \(bold(e.bot.name))")
      }
    case .botTargetAccess(let e):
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
      return Text("Run \(mono(e.command))")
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
      return Text("Send \(Text(verbatim: e.title).fontWeight(.semibold).foregroundStyle(Palette.ink)) to Kettu")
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
