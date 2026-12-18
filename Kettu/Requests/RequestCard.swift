import KettuKit
import SwiftUI

/// A waiting request open on a card (`.nq-body`), as Home's Needs you shows it: a line saying what
/// the agent wants, what is asked in enough detail to decide, and two answers side by side, the
/// main one wider. It gives the dock's answers through the same answerer and drafts, so a request
/// is answered the same way from either.
struct RequestCard: View {
  let request: OpenRequest
  let answerer: RequestAnswerer
  /// The computer the session runs on.
  let computer: String
  /// The session's folder, which files are named within.
  var folder: String?
  let drafts: RequestDrafts
  /// A saved copy shown offline can't answer.
  var connected = true
  /// Why the last answer given here failed.
  var failure: String?
  /// The session's last agent message shown above a permission in the request sheet.
  var lastAgentMessage: String?
  /// Every answer the session's dock gives, laid out as the dock does: the main one across and the
  /// others under it, as on the request bar's sheet.
  var full = false
  /// The page offers Open session under the card, so a request answered only in the session draws
  /// no button for it.
  var openBelow = false
  /// Opens the session, for what is read or answered there: the whole plan, an MCP server's form,
  /// a publish or a problem report.
  let open: () -> Void
  @State private var answered = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      card
      if let failure {
        Banner(tone: .bad, icon: .alert) { Text(verbatim: failure).fixedSize(horizontal: false, vertical: true) }
          .transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.2), value: failure)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("Request"))
  }

  private var card: some View {
    Group {
      switch request {
      case .questions(let tool):
        CardQuestion(tool: tool, draft: drafts.questions(tool), answerer: answerer, answered: $answered)
      case .plan(let tool):
        CardPlan(tool: tool, drafts: drafts, answerer: answerer, open: open, answered: $answered)
      case .decision(let entry):
        CardDecision(entry: entry, drafts: drafts, answerer: answerer, answered: $answered)
      case .mcpAsk, .publish, .report, .suggestion, .genui:
        VStack(alignment: .leading, spacing: 0) {
          RequestLead(icon: request.icon, text: request.headline(computer: computer, folder: folder, mono: 13))
          if !openBelow {
            CardAnswers {
              Button(action: open) {
                Label("Open session", image: .external)
              }
              .buttonStyle(.card(.primary))
            }
            .padding(.top, 4)
          }
        }
      default:
        VStack(alignment: .leading, spacing: 0) {
          if case .permission = request, let lastMessage = trimmedLastMessage {
            LastAgentMessageBlock(text: lastMessage)
              .padding(.bottom, 10)
          }
          RequestLead(icon: request.icon, text: lead, destructive: isDestructivePermission)
          content
          answers.padding(.top, 12)
        }
      }
    }
    .disabled(!connected)
    .sensoryFeedback(.success, trigger: answered)
  }

  private var isDestructivePermission: Bool {
    if case .permission(let tool) = request { return tool.effectivePermissionRisk == .destructive }
    return false
  }

  private var trimmedLastMessage: String? {
    guard let raw = lastAgentMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
    return raw
  }

  /// "Wants to run a command", what is asked after the agent's own words.
  private var lead: Text {
    func wants(_ what: Text) -> Text {
      Text("Wants to \(what.fontWeight(.medium).foregroundStyle(Palette.ink))")
    }
    switch request {
    case .permission(let tool): return wants(Text(tool.wantsWhat))
    case .settings(let e): return wants(Text("change \(e.items.count) settings"))
    case .surface(let e):
      if e.browserUpload != nil { return wants(Text("upload local files to")) }
      if e.browserTarget == true { return wants(Text("switch to your browser")) }
      if e.rename != nil { return wants(Text("rename your terminal")) }
      return wants(e.surface == .terminal ? Text("use your terminal") : Text("use your tab"))
    case .device: return wants(Text("use your device"))
    case .projectMcp(let e):
      return e.whole
        ? wants(Text("use this project’s own settings")) : wants(Text("start \(e.servers.count) MCP servers"))
    case .mcpChange(let e):
      return e.action == .add ? wants(Text("add an MCP server")) : wants(Text("change MCP servers"))
    case .botChange(let e):
      switch e.action {
      case .create: return wants(Text("create a Bot"))
      case .update: return wants(Text("update a Bot"))
      case .delete: return wants(Text("delete a Bot"))
      case .roleEdit: return wants(Text("update a Bot role"))
      }
    case .botTargetAccess(let e):
      if e.registerProjectOnly {
        return wants(Text("register \(e.requestedProjectName ?? e.hostName) as a project"))
      }
      return wants(Text("access \(e.requestedProjectName ?? e.hostName)"))
    case .botSshAccess(let e):
      return wants(Text("use SSH server \(e.alias.isEmpty ? e.endpoint : e.alias)"))
    case .sshAccess(let e):
      if e.targets.count == 1, let first = e.targets.first {
        let name = first.alias.isEmpty ? first.endpoint : first.alias
        return wants(Text("access SSH server \(name)"))
      }
      return wants(Text("access \(e.targets.count) SSH servers"))
    case .sshExec(let e):
      if e.targets.count == 1, let first = e.targets.first {
        let name = first.alias.isEmpty ? first.endpoint : first.alias
        return wants(Text("run an SSH command on \(name)"))
      }
      return wants(Text("run an SSH command on \(e.targets.count) servers"))
    case .sshRollout(let e):
      let alias = e.canaryResult?.alias ?? e.resolvedCanaryAlias
      let target = Text(verbatim: alias).fontWeight(.medium).foregroundStyle(Palette.ink)
      return e.canaryFailed
        ? Text("Canary failed on \(target)")
        : Text("Canary succeeded on \(target)")
    case .routineChange(let e):
      switch e.action {
      case .create: return wants(Text("create a routine"))
      case .update: return wants(Text("change a routine"))
      case .delete: return wants(Text("delete a routine"))
      case .run: return wants(Text("run a routine now"))
      }
    case .projectHooks(let e): return wants(Text("run \(e.hooks.count) project hooks"))
    case .memory(let e):
      if e.layer == .bot {
        switch e.action {
        case .remember: return wants(Text("save to Bot memory"))
        case .update: return wants(Text("change Bot memory"))
        case .forget: return wants(Text("forget from Bot memory"))
        }
      }
      switch e.action {
      case .remember: return wants(Text("save to global memory"))
      case .update: return wants(Text("change global memory"))
      case .forget: return wants(Text("forget from global memory"))
      }
    case .control(let e):
      let step: Text =
        switch e.step {
        case .signIn: Text("sign in")
        case .code: Text("enter a code")
        case .check: Text("pass a check")
        case .other: Text("do a step")
        }
      return Text("Wants you to \(step.fontWeight(.medium).foregroundStyle(Palette.ink))")
    case .hostRequest(let e):
      switch e.subject {
      case .site: return wants(Text("open a new site"))
      case .app: return wants(Text("use an app"))
      case .computerSetup: return wants(Text("set up computer use"))
      }
    case .fileAccess(let e):
      return e.access == .write
        ? wants(Text("edit protected files on \(computer)"))
        : wants(Text("read protected files on \(computer)"))
    case .questions, .plan, .decision, .mcpAsk, .publish, .report, .suggestion, .genui:
      return Text(verbatim: "")
    }
  }

  @ViewBuilder private var content: some View {
    switch request {
    case .permission(let tool):
      if let diff = tool.firstDiff {
        HStack(spacing: 7) {
          Text(verbatim: PermissionSubject.of(tool, folder: folder))
            .font(Typography.mono(13.5, relativeTo: .footnote))
            .tracking(-0.27)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.head)
          let counts = tool.diffCounts
          LineCounts(added: counts.added, removed: counts.removed, size: 13.5)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 7)
        CompactDiff(diff: diff, inset: 10)
          .frame(maxHeight: 118, alignment: .top)
          .clipped()
          .background(Palette.card)
          .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
      } else {
        RequestCommand(text: PermissionSubject.of(tool, folder: folder))
      }
      if let reason = tool.description, !reason.isEmpty {
        RequestWhy(text: Text(verbatim: reason))
      }
    case .settings(let e):
      RequestRows {
        ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            Text(verbatim: item.name).foregroundStyle(Palette.ink2).lineLimit(1)
            Spacer(minLength: 6)
            Text(verbatim: item.from.text).strikethrough(color: Palette.faint).foregroundStyle(Palette.faint)
              .lineLimit(1)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            Text(verbatim: item.to.text).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text("\(item.name), from \(item.from.text) to \(item.to.text)"))
        }
      }
    case .surface(let e):
      if let upload = e.browserUpload {
        RequestResource(icon: .globe, name: upload.url, mono: true)
        RequestWhy(text: e.reason)
        if !upload.files.isEmpty {
          RequestRows {
            ForEach(Array(upload.files.prefix(5).enumerated()), id: \.offset) { _, file in
              HStack(spacing: 8) {
                Text(verbatim: file.name).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                  .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                  .font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.ink3)
              }
            }
          }
        }
      } else {
        RequestResource(
          icon: e.surface == .terminal ? .terminal : .browser, name: e.targetName, mono: e.surface == .terminal,
          note: e.browserTarget == true ? nil : Text("Opened by you"))
        RequestWhy(text: e.reason)
      }
    case .device(let e):
      RequestResource(icon: .phone, name: e.deviceName)
    case .projectMcp(let e):
      RequestRows {
        ForEach(Array(e.servers.enumerated()), id: \.offset) { _, server in
          target(server.name, server.target)
        }
        ForEach(Array((e.items ?? []).enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            item.kind.label.foregroundStyle(Palette.ink2).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 6)
            Text(verbatim: item.target).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
              .lineLimit(1).truncationMode(.middle)
          }
        }
      }
    case .mcpChange(let e):
      RequestRows {
        if let server = e.server {
          target(server.title, server.target)
        }
        ForEach(Array(e.items.enumerated()), id: \.offset) { _, item in
          HStack(spacing: 8) {
            Text(verbatim: item.title).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 6)
            McpTargetWords(target: item.target, host: answerer.host).foregroundStyle(Palette.ink3).lineLimit(1)
            Image(icon: .arrowRight).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
            Text(item.to ? "On" : "Off").fontWeight(.medium).foregroundStyle(Palette.ink)
          }
        }
      }
    case .botChange(let e):
      RequestResource(icon: .bot, name: "\(e.bot.name) (@\(e.bot.handle))")
      if !e.bot.description.isEmpty {
        RequestWhy(text: Text(verbatim: e.bot.description), lines: 2)
      }
    case .botTargetAccess(let e):
      let targetNote =
        e.registerProjectOnly
        ? "\(e.hostName) · \(String(localized: "Register folder as project"))"
        : "\(e.hostName) · \(BotV2Labels.grantLevelTitle(e.requestedLevel))"
      RequestResource(
        icon: e.requestedProjectPath == nil ? .computer : .folder,
        name: e.requestedProjectName ?? e.hostName,
        note: Text(verbatim: targetNote))
      if !e.reason.isEmpty {
        RequestWhy(text: Text(verbatim: e.reason), lines: 2)
      }
    case .botSshAccess(let e):
      RequestResource(
        icon: .server,
        name: e.alias.isEmpty ? e.endpoint : e.alias,
        note: Text(verbatim: "\(e.endpoint) · \(BotV2Labels.sshLevelTitle(e.level))"))
      if !e.reason.isEmpty {
        RequestWhy(text: Text(verbatim: e.reason), lines: 2)
      }
    case .sshAccess(let e):
      let summaryName =
        e.groupLabel
        ?? (e.targets.count == 1
          ? (e.targets.first.map { $0.alias.isEmpty ? $0.endpoint : $0.alias } ?? "")
          : String(localized: "\(e.targets.count) servers"))
      let levelLabel = SshSessionCopy.levelLabel(e.requestedLevel)
      let note = e.hasProduction ? "\(levelLabel) · PROD" : levelLabel
      RequestResource(icon: .server, name: summaryName, note: Text(verbatim: note))
      if !e.reason.isEmpty {
        RequestWhy(text: Text(verbatim: e.reason), lines: 2)
      }
    case .sshExec(let e):
      if e.isHighRisk || e.hasProduction {
        HStack(spacing: 6) {
          if e.isHighRisk { Pill("High risk", tone: .bad) }
          if e.hasProduction { Pill(Text(verbatim: "PROD"), tone: .bad) }
          if e.fullAccessOverride { Pill("Full Access guard", tone: .warn) }
          Spacer(minLength: 0)
        }
        .padding(.bottom, 6)
      }
      RequestCommand(text: e.command)
      if let cwd = e.cwd, !cwd.isEmpty {
        RequestWhy(text: Text(verbatim: "cwd: \(cwd)"), lines: 1)
      }
    case .sshRollout(let e):
      let canary = e.canaryResult
      let codeText = canary?.exitCode.map(String.init) ?? "—"
      let msText = String(Int((canary?.durationMs ?? 0).rounded()))
      let meta = String(localized: "exit \(codeText) · \(msText) ms · \(e.remainingAfterCanary) remaining")
      RequestResource(
        icon: e.canaryFailed ? .alert : .checkCircle,
        name: canary?.alias ?? e.resolvedCanaryAlias,
        note: Text(verbatim: meta))
      if let err = canary?.error, !err.isEmpty {
        RequestWhy(text: Text(verbatim: err), lines: 2)
      } else {
        let preview = SshSessionCopy.nodeOutputPreview(canary)
        if !preview.isEmpty {
          RequestCommand(text: preview).padding(.top, 6)
        }
      }
    case .routineChange(let e):
      RequestResource(
        icon: .routines,
        name: e.routine.name,
        note: e.action == .run ? nil : Text(verbatim: RoutineFormat.words(e.routine.schedule, short: true)))
      if e.action == .create, !e.routine.prompt.isEmpty {
        RequestWhy(text: Text(verbatim: e.routine.prompt), lines: 2)
      } else if e.action == .update, let before = e.before, before.prompt != e.routine.prompt, !e.routine.prompt.isEmpty
      {
        RequestWhy(text: Text(verbatim: e.routine.prompt), lines: 2)
      } else if e.action == .delete, let sessions = e.sessions, sessions > 0 {
        RequestWhy(text: Text("Its \(sessions) run sessions are deleted with it."), lines: 2)
      }
    case .projectHooks(let e):
      RequestRows {
        ForEach(Array(e.hooks.enumerated()), id: \.offset) { _, hook in
          target(hook.event, hook.target)
        }
      }
    case .memory(let e):
      if e.layer == .global {
        Text("Global memory always asks")
          .font(Typography.scaled(11, .medium, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 7)
          .padding(.vertical, 2.5)
          .background(Palette.subtle, in: Capsule())
          .padding(.top, 4)
      }
      RequestResource(icon: .brain, name: e.draft?.title ?? e.title)
      if let body = e.draft?.body, !body.isEmpty {
        RequestWhy(text: Text(verbatim: body), lines: 3)
      }
    case .control(let e):
      if let target = e.target {
        RequestResource(icon: request.icon, name: target)
      }
      if !e.reason.isEmpty {
        RequestWhy(text: Text(verbatim: e.reason))
      }
    case .hostRequest(let e):
      switch e.subject {
      case .site(let origin): RequestResource(icon: .globe, name: origin, mono: true)
      case .app(let name): RequestResource(icon: .browser, name: name, note: Text(verbatim: computer))
      case .computerSetup: RequestWhy(text: Text("It is set up on \(computer) itself."))
      }
    case .fileAccess(let e):
      let inferredHome = FileAccessPathClassifier.inferHomeDir(from: e.paths)
      let shown = e.paths.prefix(3).map {
        FileAccessPathClassifier.describeFileAccessPath(
          $0, homeDir: inferredHome, isDirectoryHint: e.hasDirectory && e.paths.count == 1 ? true : nil)
      }
      VStack(alignment: .leading, spacing: 6) {
        ForEach(Array(shown.enumerated()), id: \.offset) { _, info in
          FileAccessPathRow(info: info)
        }
        if e.paths.count > 3 {
          Text("and \(e.paths.count - 3) more")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
      }
      RequestWhy(text: Text("Finish this on \(computer): macOS asks there."))
    case .questions, .plan, .decision, .mcpAsk, .publish, .report, .suggestion, .genui:
      EmptyView()
    }
  }

  private func target(_ name: String, _ target: String) -> some View {
    HStack(spacing: 8) {
      Text(verbatim: name).fontWeight(.medium).foregroundStyle(Palette.ink).lineLimit(1).layoutPriority(1)
      Spacer(minLength: 6)
      Text(verbatim: target).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        .lineLimit(1).truncationMode(.middle)
    }
  }

  /// The main answer and the one that declines, side by side; the dock's others wait in the session.
  /// In `full`, all of the dock's answers as the dock lays them out.
  @ViewBuilder private var answers: some View {
    let all = request.answers(answerer)
    let main = all.first { $0.role == .main }
    if full {
      let others = all.filter { $0.role == .decline || $0.role == .more }
      let extras = all.filter { $0.role == .extra }
      VStack(spacing: 8) {
        DockActions {
          if let main { answer(main, kind: .primary) }
        } others: {
          ForEach(others) { answer($0, kind: .secondary) }
        }
        if !extras.isEmpty {
          HStack(spacing: 8) {
            ForEach(extras) { answer($0, kind: .secondary) }
          }
        }
      }
    } else {
      let decline = all.first { $0.role == .decline }
      CardAnswers {
        if let decline { answer(decline, kind: .secondary) }
        if let main { answer(main, kind: .primary) }
      }
    }
  }

  private func answer(_ item: RequestAnswer, kind: KettuButtonStyle.Kind) -> some View {
    let resolvedKind: KettuButtonStyle.Kind =
      item.outlineDanger ? .destructiveOutline : item.destructive ? .danger : kind
    return Button {
      answered += 1
      item.action()
    } label: {
      Label {
        item.title
      } icon: {
        Image(icon: item.icon).foregroundStyle(item.tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
      }
    }
    .buttonStyle(full ? .dock(resolvedKind) : .card(resolvedKind))
    .tint(
      resolvedKind == .primary
        ? Palette.primaryInk
        : (resolvedKind == .danger || resolvedKind == .destructiveOutline) ? Palette.danger : Palette.ink)
  }
}

/// A request card's first line (`.nq-lead`): the request's mark in the fox orange and what the
/// agent wants, its point in ink.
struct RequestLead: View {
  let icon: ImageResource
  let text: Text
  var destructive = false

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.attDot)
      text.foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail)
      if destructive {
        Spacer(minLength: 4)
        Pill("Destructive", tone: .bad)
      }
    }
    .font(Typography.scaled(14.5, relativeTo: .subheadline))
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 2)
    .padding(.top, 1)
    .padding(.bottom, 8)
  }
}

/// Tinted context block shown above a permission in the request sheet with the session's last
/// agent message: three lines with a bottom fade, tap to expand.
struct LastAgentMessageBlock: View {
  let text: String
  @State private var expanded = false
  @State private var clampedHeight: CGFloat = 0
  @State private var fullHeight: CGFloat = 0

  private var isTruncated: Bool { fullHeight > clampedHeight + 1 }

  private var formatted: AttributedString {
    let cleaned =
      text
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line in line.replacing(/^[#>\s]+(?=\S)/, with: "") }
      .joined(separator: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: cleaned, options: options)) ?? AttributedString(cleaned)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    Button {
      guard isTruncated || expanded else { return }
      withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        Text("It just said")
          .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
        if expanded {
          ScrollView {
            bodyText
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .scrollBounceBehavior(.basedOnSize)
          .frame(maxHeight: 200)
          .fixedSize(horizontal: false, vertical: true)
        } else {
          bodyText
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) {
              $0.size.height
            } action: {
              clampedHeight = $0
            }
            .background {
              bodyText
                .fixedSize(horizontal: false, vertical: true)
                .hidden()
                .onGeometryChange(for: CGFloat.self) {
                  $0.size.height
                } action: {
                  fullHeight = $0
                }
            }
            .overlay(alignment: .bottom) {
              if isTruncated {
                LinearGradient(
                  colors: [Palette.subtle.opacity(0), Palette.subtle], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 22)
                .allowsHitTesting(false)
              }
            }
        }
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: shape)
      .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityValue(
      isTruncated || expanded ? (expanded ? Text("Expanded") : Text("Collapsed")) : Text(verbatim: ""))
  }

  private var bodyText: some View {
    Text(formatted)
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .lineSpacing(2)
      .multilineTextAlignment(.leading)
  }
}

/// The command a request would run (`.req-cmd`), as typed, on the code ground.
struct RequestCommand: View {
  let text: String

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    Text(verbatim: text)
      .font(Typography.mono(13.5, relativeTo: .footnote))
      .tracking(-0.27)
      .foregroundStyle(Palette.threadInk)
      .lineSpacing(2)
      .lineLimit(4)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 11)
      .padding(.vertical, 9)
      .background(Palette.codeBlock, in: shape)
      .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }
}

/// The agent's reason for a request (`.req-why`), beside a gray bar.
struct RequestWhy: View {
  let text: Text
  var lines = 4

  var body: some View {
    text
      .font(Typography.scaled(14, relativeTo: .footnote))
      .foregroundStyle(Palette.threadMuted)
      .lineSpacing(2)
      .lineLimit(lines)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, 10)
      .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
      .padding(.top, 8)
  }
}

/// What a request would use (`.nq-res`): a terminal, a tab or a device, by its name, on the sunk
/// gray.
struct RequestResource: View {
  let icon: ImageResource
  let name: String
  var mono = false
  var note: Text?

  var body: some View {
    HStack(spacing: 10) {
      Image(icon: icon).font(Typography.icon(16)).foregroundStyle(Palette.ink2)
      Text(verbatim: name)
        .font(
          mono
            ? Typography.mono(14, relativeTo: .subheadline) : Typography.scaled(14.5, .medium, relativeTo: .subheadline)
        )
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 6)
      if let note {
        note.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize()
      }
    }
    .padding(.horizontal, 11)
    .frame(minHeight: 37)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// Rows of what a request changes or starts (`.nq-set`), 40 points each on the sunk gray.
struct RequestRows<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          row
            .frame(minHeight: 40)
            .overlay(alignment: .top) {
              if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
            }
        }
      }
    }
    .font(Typography.scaled(14.5, relativeTo: .subheadline))
    .padding(.horizontal, 12)
    .padding(.vertical, 2)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

/// A request card's answers (`.nq-acts`): one across, or two side by side with the last, the main
/// one, half again as wide.
struct CardAnswers<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    AnswerRow(spacing: 8) { content }
  }
}

private struct AnswerRow: Layout {
  let spacing: CGFloat

  /// As the kit's flex row does it: each button keeps its 14 point sides, the room left is shared
  /// one to one and a half, and a button whose words would not fit keeps their width.
  private func widths(_ width: CGFloat, _ subviews: Subviews) -> [CGFloat] {
    let count = subviews.count
    let safeWidth = GeometrySafety.nonNegativeFinite(width)
    let safeSpacing = GeometrySafety.nonNegativeFinite(spacing)
    guard count == 2 else {
      let each = max(0, (safeWidth - safeSpacing * CGFloat(max(count - 1, 0))) / CGFloat(max(count, 1)))
      return Array(repeating: each, count: count)
    }
    let sides: CGFloat = 28
    let room = max(0, safeWidth - safeSpacing)
    let share = max(0, room - 2 * sides) / 2.5
    var widths = [min(room, sides + share), max(0, room - min(room, sides + share))]
    if room >= 2 * sides {
      widths = [sides + share, sides + share * 1.5]
    }
    for index in 0..<2 {
      let words = GeometrySafety.nonNegativeFinite(subviews[index].sizeThatFits(.unspecified).width)
      if words > widths[index] {
        widths[index] = min(words, room)
        widths[1 - index] = max(0, room - widths[index])
        break
      }
    }
    return widths
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = GeometrySafety.proposalWidth(proposal.width) ?? 320
    let heights = zip(subviews, widths(width, subviews)).map { view, w in
      GeometrySafety.nonNegativeFinite(view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height)
    }
    return CGSize(width: width, height: heights.max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let safeSpacing = GeometrySafety.nonNegativeFinite(spacing)
    let safeHeight = GeometrySafety.nonNegativeFinite(bounds.height)
    var x = bounds.minX
    for (view, w) in zip(subviews, widths(bounds.width, subviews)) {
      view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: safeHeight))
      x += w + safeSpacing
    }
  }
}

/// An ask's question on a card: the question, its choices, and Something else… or Skip beside
/// Send answer, Next on all but the last of several.
private struct CardQuestion: View {
  let tool: ToolEntry
  @Bindable var draft: QuestionDraft
  let answerer: RequestAnswerer
  @Binding var answered: Int
  @FocusState private var focused: Bool
  @State private var picked = 0

  private var question: PendingQuestion? {
    draft.questions.indices.contains(draft.current) ? draft.questions[draft.current] : nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if draft.questions.count > 1 {
        AdaptiveHeaderRow(spacing: 8, stackedSpacing: 4) {
          RequestLead(icon: .chatQuestion, text: Text("Question \(draft.current + 1) of \(draft.questions.count)"))
        } trailing: {
          StepDots(count: draft.questions.count, current: draft.current) { draft.given($0) }
            .padding(.bottom, 8)
        }
      }
      if let question {
        Text(verbatim: question.question)
          .font(Typography.scaled(16, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .lineSpacing(3)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 2)
          .padding(.bottom, 10)
        if draft.writing || question.secret {
          AnswerField(draft: draft, secret: question.secret, focused: $focused).onAppear { focused = true }
        } else {
          options(question)
        }
        CardAnswers {
          other(question)
          Button {
            if draft.isLast { submit() } else { go(draft.current + 1) }
          } label: {
            if !draft.isLast {
              Text("Next")
            } else if draft.questions.count == 1 {
              Text("Send answer")
            } else {
              Text("Submit \(draft.givenCount) answers")
            }
          }
          .buttonStyle(.card(.primary))
          .disabled(draft.isLast && draft.givenCount == 0)
        }
        .padding(.top, 12)
      }
    }
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .sensoryFeedback(.selection, trigger: picked)
    .onChange(of: draft.writing) { _, writing in focused = writing }
  }

  /// Something else… opens the field, Options goes back to the choices, and Skip passes a
  /// question that takes no words.
  @ViewBuilder private func other(_ question: PendingQuestion) -> some View {
    if draft.writing && !question.secret {
      Button {
        withAnimation(.easeOut(duration: 0.2)) { draft.writing = false }
      } label: {
        Label("Options", image: .chevronLeft)
      }
      .buttonStyle(.card(.secondary))
    } else if question.allowsText && !question.secret {
      Button {
        withAnimation(.easeOut(duration: 0.2)) { draft.writing = true }
      } label: {
        Text("Something else…")
      }
      .buttonStyle(.card(.secondary))
    } else {
      Button {
        draft.skip()
        if draft.isLast { submit() } else { go(draft.current + 1) }
      } label: {
        Text("Skip")
      }
      .buttonStyle(.card(.secondary))
    }
  }

  private func options(_ question: PendingQuestion) -> some View {
    VStack(spacing: 6) {
      ForEach(Array(question.options.enumerated()), id: \.offset) { offset, choice in
        let selected = draft.choices[draft.current, default: []].contains(offset)
        let (label, recommended) = QuestionDraft.split(choice.label)
        Button {
          draft.toggle(offset)
          picked += 1
        } label: {
          HStack(alignment: .top, spacing: 10) {
            ChoiceMark(multi: question.multiSelect, on: selected).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
              AdaptiveOptionTitle(
                title: label,
                showBadge: recommended,
                font: Typography.scaled(15, relativeTo: .callout),
                color: Palette.ink
              ) {
                Pill(Text("Recommended"), tone: .fox)
              }
              if let description = choice.description, !description.isEmpty {
                Text(verbatim: description)
                  .font(Typography.scaled(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink3)
                  .multilineTextAlignment(.leading)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
              }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          }
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(OptionStyle(selected: selected, compact: true))
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
      let typed = draft.texts[draft.current] ?? ""
      if !typed.isEmpty {
        Button {
          withAnimation(.easeOut(duration: 0.2)) { draft.writing = true }
        } label: {
          HStack(spacing: 10) {
            Image(icon: .edit).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
            Text(verbatim: typed).font(Typography.scaled(15, relativeTo: .callout)).foregroundStyle(Palette.ink)
              .lineLimit(2)
            Spacer(minLength: 0)
          }
        }
        .buttonStyle(OptionStyle(selected: true, compact: true))
      }
    }
  }

  private func go(_ step: Int) {
    withAnimation(.easeOut(duration: 0.2)) {
      draft.writing = false
      draft.index = max(0, min(step, draft.questions.count - 1))
    }
  }

  private func submit() {
    guard let requestId = tool.permission?.requestId else { return }
    focused = false
    answered += 1
    answerer.questions(requestId, draft.answers)
  }
}

/// A plan to approve on a card: Plan ready with how many steps, the first three, View plan, which
/// opens it in the session, and Approve, which starts building in the mode picked there, else the
/// agent's preferred one.
private struct CardPlan: View {
  let tool: ToolEntry
  let drafts: RequestDrafts
  let answerer: RequestAnswerer
  let open: () -> Void
  @Binding var answered: Int

  var body: some View {
    let steps = PlanSteps.of(tool.permission?.plan?.markdown ?? "")
    VStack(alignment: .leading, spacing: 0) {
      RequestLead(icon: .plan, text: lead(steps.count))
      if !steps.isEmpty {
        VStack(spacing: 0) {
          ForEach(Array(steps.prefix(3).enumerated()), id: \.offset) { index, step in
            HStack(spacing: 9) {
              Text(verbatim: "\(index + 1)")
                .font(Typography.scaled(12, .medium, relativeTo: .caption))
                .foregroundStyle(Palette.ink2)
                .frame(width: 20, height: 20)
                .raised(.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
              Text(step).foregroundStyle(Palette.ink).lineLimit(1)
              Spacer(minLength: 0)
            }
            .frame(height: 36)
            .overlay(alignment: .top) {
              if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
            }
          }
          if steps.count > 3 {
            Text("\(steps.count - 3) more")
              .foregroundStyle(Palette.ink3)
              .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
              .padding(.leading, 29)
              .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
          }
        }
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      CardAnswers {
        Button(action: open) {
          Label("View plan", image: .plan)
        }
        .buttonStyle(.card(.secondary))
        Button(action: approve) {
          Label("Approve", image: .check)
        }
        .buttonStyle(.card(.primary))
        .disabled(drafts.planMode(tool) == nil)
      }
      .padding(.top, 12)
    }
  }

  private func lead(_ steps: Int) -> Text {
    let ready = Text("Plan ready").fontWeight(.medium).foregroundStyle(Palette.ink)
    return steps > 0 ? Text("\(ready) · \(Text("\(steps) steps"))") : ready
  }

  private func approve() {
    guard let mode = drafts.planMode(tool), let requestId = tool.permission?.requestId else { return }
    answered += 1
    answerer.permission(requestId, mode)
  }
}

/// Visual decision card inside `RequestSheet` / Home: option preview strip synced with `RequestDrafts`
/// and immediate `None of these` / `Pick <X>` actions.
private struct CardDecision: View {
  let entry: DecisionEntry
  let drafts: RequestDrafts
  let answerer: RequestAnswerer
  @Binding var answered: Int

  private var ordered: [DecisionOption] { entry.orderedOptions }
  private var selectedId: String { drafts.decisionOption(for: entry) }
  private var selectedOption: DecisionOption? { ordered.first { $0.id == selectedId } ?? ordered.first }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      RequestLead(
        icon: .layers,
        text: Text(verbatim: entry.title.isEmpty ? String(localized: "Decision") : entry.title)
          .fontWeight(.medium).foregroundStyle(Palette.ink)
      )
      if let prompt = entry.prompt, !prompt.isEmpty {
        Text(verbatim: prompt)
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }
      if entry.hasVisualPreviews {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { idx, option in
              let isOn = option.id == selectedId
              let letter = entry.optionLetter(for: option.id)
              let fallback = entry.fallbackImage(for: option, at: idx)
              Button {
                drafts.decisionSelection[entry.id] = option.id
              } label: {
                VStack(alignment: .leading, spacing: 4) {
                  DecisionPreviewView(
                    option: option, letter: letter, sessionId: answerer.sessionId, host: answerer.host,
                    fallbackImage: fallback
                  )
                  .frame(width: 112, height: 74)
                  .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                  .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                      .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 2 : 0.5)
                  )
                  Text(verbatim: option.isCurrent ? String(localized: "Current") : (letter.map { "\($0) · \(option.label)" } ?? option.label))
                    .font(Typography.scaled(12, isOn ? .semibold : .regular, relativeTo: .caption))
                    .foregroundStyle(isOn ? Palette.control : Palette.ink2)
                    .lineLimit(1)
                    .frame(width: 112, alignment: .leading)
                }
              }
              .buttonStyle(.plain)
            }
          }
        }
      } else {
        VStack(spacing: 6) {
          ForEach(ordered) { option in
            let isOn = option.id == selectedId
            Button {
              drafts.decisionSelection[entry.id] = option.id
            } label: {
              HStack(spacing: 10) {
                ChoiceMark(multi: false, on: isOn)
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(verbatim: option.label)
                      .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
                      .foregroundStyle(Palette.ink)
                    if option.recommended == true {
                      Text("Recommended")
                        .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                        .foregroundStyle(Palette.primaryInk)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                  }
                  if !option.summary.isEmpty {
                    Text(verbatim: option.summary)
                      .font(Typography.scaled(13, relativeTo: .footnote))
                      .foregroundStyle(Palette.ink3)
                      .lineLimit(2)
                  }
                }
                Spacer(minLength: 0)
              }
              .padding(10)
              .background(
                isOn ? Palette.controlTint : Palette.subtle,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                  .strokeBorder(isOn ? Palette.control : Palette.line, lineWidth: isOn ? 1.5 : 0.5)
              )
            }
            .buttonStyle(.plain)
          }
        }
      }
      CardAnswers {
        Button("None of these") {
          answered += 1
          answerer.decision(entry.id, kind: .none, optionId: nil, note: nil)
        }
        .buttonStyle(.card(.secondary))
        Button {
          guard let opt = selectedOption else { return }
          answered += 1
          answerer.decision(entry.id, kind: .pick, optionId: opt.id, note: nil)
        } label: {
          let label = selectedOption.map { entry.shortLabel(for: $0) } ?? ""
          Text("Pick \(label)")
        }
        .buttonStyle(.card(.primary))
        .disabled(selectedOption == nil)
      }
      .padding(.top, 4)
    }
  }
}

extension ToolEntry {
  /// The first diff the call would make (preserving all hunks).
  var firstDiff: ToolDiff? {
    for item in content {
      if case .diff(let diff) = item { return diff }
    }
    return nil
  }
}
