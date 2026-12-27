import KettuKit
import SwiftUI

/// Session info, which the tray's pie opens: how full the context is and with what, the agent's
/// own estimates of its skills and MCP servers, Compact now and when it compacts by itself, the
/// prompt cache, the output speed, the account's windows and the session's tokens and requests.
/// A host too old for a part leaves it out.
struct ContextSheet: View {
  let session: SessionModel
  @Environment(\.putAway) private var putAway
  @Environment(AppModel.self) private var app
  @AppStorage(PlanLimitDisplayMode.storageKey) private var planLimitDisplayMode = PlanLimitDisplayMode.used
  @State private var breakdown: ContextBreakdown?
  @State private var failure: String?
  @State private var reading = false
  @State private var estimates: ContextEstimates?
  @State private var autoCompact: AutoCompactSettings?
  @State private var overview: ModelRequestsOverview?
  @State private var compacting = false
  @State private var compactFailure: String?
  @ScaledMetric(relativeTo: .subheadline) private var rowSize = 14.5

  private var view: SessionView? { session.session }
  private var agent: AgentStatus? {
    let id = view?.agentId ?? session.summary?.agentId
    return id.flatMap { agentId in session.host.agents.first { $0.id == agentId } }
  }
  private var account: AgentAccount? { agent?.account }
  private var cacheSnapshot: PromptCacheSnapshot {
    PromptCacheSnapshot.resolve(session: view, summary: session.summary, account: account)
  }
  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 10) {
          if let view { AgentMark(view.agentId, size: 22).padding(.top, 2) }
          VStack(alignment: .leading, spacing: 1) {
            Text("Session info").font(.headline).foregroundStyle(Palette.ink)
            if let heading { Text(verbatim: heading).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
          }
          Spacer()
          DrawerClose()
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 8)

        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            SessionPlace(session: session)
            if let view, let usage = view.usage {
              ContextSection(
                title: Text("Context"), detail: contextDetail(usage)
              ) {
                context(usage, idle: !view.status.isRunning)
                estimateRows
                compactRow(view)
              }
              SessionMcpSection(session: session, leave: putAway)
              if cacheSnapshot.hasAnyData {
                PromptCacheRows(snapshot: cacheSnapshot, clock: session.host.clock, running: view.status.isRunning)
              }
              if let speed = view.speed {
                ContextSection(
                  title: Text("Output speed"), detail: Text("Last 12 requests")
                ) {
                  OutputSpeedRows(speed: speed)
                }
              }
              accountSection(usage)
              sessionSection(usage)
            } else if cacheSnapshot.hasAnyData {
              PromptCacheRows(
                snapshot: cacheSnapshot, clock: session.host.clock, running: view?.status.isRunning ?? false)
            }
          }
          .padding(.horizontal, 20)
          .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
      }
      .toolbar(.hidden, for: .navigationBar)
      .containerBackground(Palette.card, for: .navigation)
      .navigationDestination(for: ContextList.self) { ContextListView(list: $0) }
    }
    .drawerHeight(.full, fill: Palette.card)
    .failureAlert($compactFailure, title: "Couldn't compact the context")
    .task(id: readKey) { await read() }
    .task { await readExtras() }
    // The account's windows below may be old; the desktop asks for them when its panel opens.
    .task { if let agent { await UsagePageModel.refreshLimitsIfDue(for: agent, on: session.host) } }
  }

  /// The context the breakdown was read for; a new one reads it again once the turn is over.
  private var readKey: String {
    guard let view, let usage = view.usage else { return "" }
    return "\(usage.used)/\(usage.size)/\(view.status.isRunning)"
  }

  private func read() async {
    guard let view, let usage = view.usage, usage.pending != true, !view.status.isRunning else { return }
    reading = true
    defer { reading = false }
    do {
      breakdown = try await session.host.client.context(session.id)
      failure = nil
    } catch {
      breakdown = nil
      failure = error.localizedDescription
    }
  }

  /// "Claude Code · Fable 5.2 High · 42 requests".
  private var heading: String? {
    guard let view else { return nil }
    let model = session.host.modelTitle(view.config, provider: view.provider, agentId: view.agentId)?.words
    let effort = view.config.first { $0.category == .thoughtLevel && !$0.isBoolean }?.shownEffortName
    let requests = overview?.requests.map { String(localized: "\($0) requests") }
    let parts: [String?] = [
      session.host.harnessName(view.agentId), [model, effort].compactMap(\.self).joined(separator: " "), requests,
    ]
    return parts.compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
  }

  /// The parts a host too old for them does not answer, which then stay out.
  private func readExtras() async {
    guard let view else { return }
    let client = session.host.client
    estimates = try? await client.contextEstimates(session.id)
    if AgentMark.harness(view.agentId) != "antigravity" {
      autoCompact = try? await client.autoCompact(view.agentId)
    }
    overview = try? await client.modelRequestsOverview(session.id)
  }

  /// The agent's own estimates of what its skills and MCP servers take, apart from the measure.
  @ViewBuilder private var estimateRows: some View {
    let skills = estimates?.skills?.compactMap(\.tokens).reduce(0, +) ?? 0
    let servers = estimates?.mcpServers?.compactMap(\.tokens).reduce(0, +) ?? 0
    if skills + servers > 0 {
      VStack(alignment: .leading, spacing: 2) {
        if skills > 0 {
          ContextValue(label: Text("Skills, estimated")) { Text(verbatim: "~" + UsageFormat.tokens(skills)) }
        }
        if servers > 0 {
          ContextValue(label: Text("MCP servers, estimated")) { Text(verbatim: "~" + UsageFormat.tokens(servers)) }
        }
      }
      .padding(.top, 6)
    }
  }

  /// Compact now, which sends the agent's own /compact, and when it compacts by itself.
  @ViewBuilder private func compactRow(_ view: SessionView) -> some View {
    let canCompact = view.commands.contains { $0.name == "compact" }
    let at = autoCompactLine
    if canCompact || at != nil {
      HStack(spacing: 10) {
        if canCompact {
          Button {
            compacting = true
            Task {
              defer { compacting = false }
              if let message = await session.compactNow() {
                compactFailure = message
              } else {
                putAway()
              }
            }
          } label: {
            Label {
              Text("Compact now")
            } icon: {
              if compacting {
                ProgressView().controlSize(.mini)
              } else {
                Image(icon: .compact)
              }
            }
          }
          .buttonStyle(.secondary(.small))
          .disabled(compacting || !session.canCompactNow)
        }
        if let at { Text(verbatim: at).font(.footnote).foregroundStyle(.secondary) }
      }
      .padding(.top, 10)
    }
  }

  /// "Auto-compacts at 160k", in the harness's own unit.
  private var autoCompactLine: String? {
    if let settings = autoCompact {
      let model = view?.config.first { $0.category == .model }.flatMap { $0.stringValue }
      let value = settings.models?.first { $0.model == model }?.value ?? settings.all
      guard let value else { return nil }
      switch settings.unit {
      case "percent": return String(localized: "Auto-compacts at \(value)% full")
      case "tokens": return String(localized: "Auto-compacts at \(UsageFormat.tokens(value))")
      default: return String(localized: "Auto-compacts with \(UsageFormat.tokens(value)) left")
      }
    }
    guard let view, AgentMark.harness(view.agentId) == "antigravity", session.host.canShowAntigravityThreshold,
      let settings = session.host.admin.settings
    else { return nil }
    let threshold = settings.agents["antigravity"]?.autoCompactThreshold
    guard
      HostSettings.Harness.AutoCompactThreshold.isSupported(
        hostVersion: session.host.admin.details?.version ?? session.host.info.version,
        reported: threshold)
    else { return nil }
    switch threshold {
    case .off: return nil
    case .percent(let value): return String(localized: "Auto-compacts at \(value)% full")
    case nil:
      return String(
        localized: "Auto-compacts at \(HostSettings.Harness.AutoCompactThreshold.defaultPercent)% full")
    }
  }

  // MARK: Context

  @ViewBuilder private func context(_ usage: SessionUsage, idle: Bool) -> some View {
    if usage.pending == true {
      ContextBar(rows: nil, buffer: 0, used: 0, size: max(1, usage.size))
        .padding(.top, 2)
        .padding(.bottom, 11)
      Text("Waiting for the next model response to measure the compacted context.")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    } else {
      let rows = idle ? breakdown.map { Self.ordered($0.sources.filter { $0.tokens > 0 }) } : nil
      let buffer = idle ? breakdown?.buffer ?? 0 : 0
      ContextBar(rows: rows, buffer: buffer, used: usage.used, size: usage.size)
        .padding(.top, 2)
        .padding(.bottom, 11)
      if let rows, !rows.isEmpty {
        VStack(spacing: 0) {
          ForEach(Array(rows.enumerated()), id: \.offset) { _, category in
            if let list = breakdown?.list(for: category) {
              NavigationLink(value: list) {
                ContextRow(
                  name: ContextRow.name(category.name), tokens: category.tokens, size: usage.size,
                  color: Self.color(category), opens: true)
              }
              .buttonStyle(.plain)
            } else {
              ContextRow(
                name: ContextRow.name(category.name), tokens: category.tokens, size: usage.size,
                color: Self.color(category), opens: false)
            }
          }
          if buffer > 0 {
            ContextRow(
              name: String(localized: "Autocompact buffer"), tokens: buffer, size: usage.size, color: nil, opens: false)
          }
          ContextRow(
            name: String(localized: "Free"), tokens: max(0, usage.size - usage.used - buffer), size: usage.size,
            color: Palette.selected, opens: false, quiet: true)
        }
      } else if !idle {
        Text("What fills the context shows between turns.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      } else if let failure {
        HStack(alignment: .firstTextBaseline) {
          Text("Couldn't break the context down: \(failure)")
            .font(.footnote)
            .foregroundStyle(Palette.ink2)
          Spacer()
          Button("Try again") { Task { await read() } }
            .font(.footnote.weight(.semibold))
        }
      } else if reading {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("Reading what fills the context…").font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }

  /// Formats used/total context with colored percentage, or pending status right after compact.
  private func contextDetail(_ usage: SessionUsage) -> Text {
    if usage.pending == true {
      return Text("Waiting for next reply")
    }
    let share = usage.size > 0 ? Double(usage.used) / Double(usage.size) : 0
    return Text(
      "\(UsageFormat.tokens(usage.used)) of \(UsageFormat.tokens(usage.size)) · \(Text(UsageFormat.wholePercent(share * 100)).foregroundStyle(ContextPie.color(share)))"
    )
  }

  /// The account's windows, one ring each with when it resets, which open the host's usage,
  /// followed by what happens when the quota runs out on hosts with `atLimit`.
  @ViewBuilder private func accountSection(_ usage: SessionUsage) -> some View {
    let now = Date.now.timeIntervalSince1970 * 1000
    let windows = agent.map(session.host.planLimits)?.cardWindows(now: now) ?? []
    let atLimitInfo = resolveAtLimitRow(now: now)
    if !windows.isEmpty {
      ContextSection(
        title: Text("Plan limits"),
        detail: Text(verbatim: account?.email ?? account?.label ?? agent?.name ?? "")
      ) {
        VStack(spacing: 0) {
          Button {
            putAway()
            app.open(.usage(hostId: session.host.id, agent: agent?.id))
          } label: {
            VStack(spacing: 0) {
              ForEach(Array(windows.enumerated()), id: \.element.limit.window) { index, window in
                if index > 0 { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 30) }
                HStack(spacing: 10) {
                  LimitRing(window: window, size: 20, showRemaining: planLimitDisplayMode.showsRemaining)
                  VStack(alignment: .leading, spacing: 1) {
                    Text(
                      verbatim: window.limit.title.model.map { "\(window.limit.title.name) · \($0)" }
                        ?? window.limit.title.name
                    )
                    .foregroundStyle(Palette.ink)
                    if let resetsAt = window.limit.resetsAt, !window.limit.isStale(now: now) {
                      Text("Resets \(UsageFormat.reset(resetsAt))").font(.footnote).foregroundStyle(.secondary)
                    }
                  }
                  Spacer(minLength: 6)
                  Text(verbatim: window.formattedPercent(in: planLimitDisplayMode))
                    .monospacedDigit()
                    .foregroundStyle(window.level == .bad ? Palette.limitBad : Palette.ink)
                    .accessibilityLabel(
                      Text(verbatim: planLimitDisplayMode.spokenPercent(window.shownPercent(in: planLimitDisplayMode))))
                }
                .font(.system(size: rowSize))
                .padding(.vertical, 6)
                .contentShape(Rectangle())
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityHint(Text("Usage on \(session.host.displayName)"))

          if let atLimitInfo {
            Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 30)
            atLimitRow(atLimitInfo)
          }
        }
      }
    } else if let atLimitInfo {
      ContextSection(title: Text("When the quota runs out")) {
        atLimitRow(atLimitInfo)
      }
    }
  }

  private struct AtLimitRowInfo {
    let homeAgentId: String
    let rule: ResolvedAtLimitRule
    let target: AtLimitNextTarget?
  }

  private func resolveAtLimitRow(now: Double) -> AtLimitRowInfo? {
    guard session.host.admin.settings?.supportsAtLimit == true,
      let view,
      view.origin != .subagent,
      view.origin != .botWork,
      view.provider == nil,
      view.pendingProvider == nil
    else { return nil }
    let home: SessionHome =
      session.summary?.home
      ?? SessionHome(
        agentId: view.agentId,
        model: view.config.first { $0.category == .model && $0.type == "select" }?.stringValue
          ?? session.summary?.model,
        effort: view.config.first { $0.category == .thoughtLevel && $0.type == "select" }?.stringValue,
        mode: view.config.first { $0.category == .mode && $0.type == "select" }?.stringValue)
    let resolved = AtLimitUI.nextTakeover(host: session.host, home: home, currentAgentId: view.agentId, now: now)
    return AtLimitRowInfo(homeAgentId: home.agentId, rule: resolved.rule, target: resolved.target)
  }

  private func atLimitRow(_ info: AtLimitRowInfo) -> some View {
    HStack(spacing: 10) {
      if let target = info.target {
        AgentMark(target.agentId, size: 22).accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: atLimitTitle(info))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        if let detail = info.target?.detailLine {
          Text(verbatim: detail)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      Spacer(minLength: 8)
      Button {
        putAway()
        app.open(.manage(session.host.id, .atLimit(info.homeAgentId)))
      } label: {
        Text("Change")
          .foregroundStyle(Palette.control)
      }
      .buttonStyle(.plain)
    }
    .font(.system(size: rowSize))
    .padding(.vertical, 6)
  }

  private func atLimitTitle(_ info: AtLimitRowInfo) -> String {
    if let target = info.target {
      return String(localized: "Then \(AtLimitUI.spaceAfterLatin(target.name))")
    }
    switch info.rule.mode {
    case .wait: return String(localized: "Waits for reset, then continues")
    case .stop: return String(localized: "Stops when quota runs out")
    default: return String(localized: "Waits for first reset to continue")
    }
  }

  /// This session's tokens, with its cost: billed on a pay-as-you-go account, at API prices otherwise.
  @ViewBuilder private func sessionSection(_ usage: SessionUsage) -> some View {
    if let tokens = usage.tokens {
      // A subscription is not billed by the token, so its estimate would mislead.
      let cost: Text? =
        if let cost = usage.cost, account?.planTier == nil {
          Text(cost.amount.formatted(.currency(code: cost.currency)))
        } else if let costUsd = overview?.costUsd {
          Text("\(costUsd.formatted(.currency(code: "USD"))) at API prices")
        } else {
          nil
        }
      ContextSection(title: Text("This session"), detail: cost) {
        Text(tokenLine(tokens)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
      }
    }
  }

  /// "1.91M in · 1.79M cached · 41.6k out": the host counts the cache apart from `input`, and
  /// "in" is all of it, as on the desktop.
  private func tokenLine(_ tokens: TokenTotals) -> String {
    let input = tokens.input + (tokens.cacheRead ?? 0) + (tokens.cacheWrite ?? 0)
    var parts = [String(localized: "\(UsageFormat.tokens(input)) in")]
    if let cached = tokens.cacheRead, cached > 0 {
      parts.append(String(localized: "\(UsageFormat.tokens(cached)) cached"))
    }
    parts.append(String(localized: "\(UsageFormat.tokens(tokens.output)) out"))
    return parts.joined(separator: " · ")
  }

  /// "99% · resets Fri".
  private func windowValue(_ window: CardWindow, now: Double) -> String {
    let percent = window.shownPercent(in: planLimitDisplayMode)
    guard let resetsAt = window.limit.resetsAt, !window.limit.isStale(now: now) else { return "\(percent)%" }
    return String(localized: "\(percent)% · resets \(UsageFormat.reset(resetsAt))")
  }

  /// The report's sources in the desktop's fixed order; others after them as reported.
  private static let order = ["messages", "memory files", "system tools", "mcp tools", "system prompt", "skills"]

  static func ordered(_ rows: [ContextBreakdown.Category]) -> [ContextBreakdown.Category] {
    rows.enumerated().sorted { a, b in
      let ra = order.firstIndex(of: a.element.name.lowercased()) ?? order.count
      let rb = order.firstIndex(of: b.element.name.lowercased()) ?? order.count
      return ra != rb ? ra < rb : a.offset < b.offset
    }
    .map(\.element)
  }

  /// Each source's fixed color from the desktop's context colors.
  static func color(_ category: ContextBreakdown.Category) -> Color {
    let index = order.firstIndex(of: category.name.lowercased()) ?? 5
    return Palette.contextSources[min(index, Palette.contextSources.count - 2)]
  }
}

/// Full computer name, project name, full project path, and optional worktree/branch details so
/// tapping a truncated composer tray item always reveals the complete workspace context.
struct SessionPlace: View {
  let session: SessionModel
  /// Whether the folder's or the worktree's path shows as well.
  var paths = true
  /// The branch when the session itself names none.
  var fallbackBranch: String?
  @ScaledMetric(relativeTo: .subheadline) private var rowSize = 14.5

  private var isScratchSession: Bool { session.summary?.scratch == true }

  private var location: SessionLocationInfo {
    let rawProjectPath = session.session?.projectPath ?? session.summary?.projectPath ?? session.projectPath
    let resolvedName =
      isScratchSession
      ? String(localized: "No project")
      : rawProjectPath.map { session.host.projectName($0) }
    return SessionLocationInfo.resolve(
      hostName: session.host.displayName,
      projectName: resolvedName,
      projectPath: isScratchSession ? nil : rawProjectPath,
      folderPath: isScratchSession ? nil : session.folder,
      branch: session.summary?.branch ?? fallbackBranch
    )
  }

  var body: some View {
    let location = location
    if location.hasAnyDetail {
      Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 9) {
        if !location.hostName.isEmpty {
          place(Text("Computer"), location.hostName) {
            HostIcon(session.host.info, size: 13, relativeTo: .footnote)
          }
        }
        if let name = location.projectName {
          place(Text("Project"), name) {
            if isScratchSession {
              DashedFolder(size: 13)
            } else {
              ProjectIconMark(
                icon: location.projectPath.flatMap { session.host.projectIcon($0) }, size: 14, fallback: .folder(),
                dynamicType: false)
            }
          }
        }
        if paths {
          if let path = location.worktreePath {
            folder(Text("Worktree"), path)
          } else if let path = location.projectPath {
            folder(Text("Folder"), path)
          }
        }
        if let branch = location.branch {
          place(Text("Branch"), branch) {
            Image(icon: .branch).font(Typography.icon(14)).foregroundStyle(Palette.ink2)
          }
        }
      }
      .font(.system(size: rowSize))
      .padding(.top, 8)
      .padding(.bottom, 20)
    }
  }

  /// Where the session is, one line each: the gray name and what it is, whole.
  private func place(_ label: Text, _ value: String, @ViewBuilder mark: () -> some View) -> some View {
    GridRow {
      label.foregroundStyle(Palette.ink3)
      HStack(spacing: 6) {
        mark().fixedSize().accessibilityHidden(true)
        Text(verbatim: value).foregroundStyle(Palette.ink).textSelection(.enabled)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .combine)
  }

  private func folder(_ label: Text, _ path: String) -> some View {
    GridRow {
      label.foregroundStyle(Palette.ink3)
      Text(verbatim: path).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A section of the sheet: a gray title, then its rows.
/// A part of the sheet under a hairline that runs across it: its icon, title and a detail or an
/// action at the end, then its rows.
struct ContextSection<Content: View>: View {
  let title: Text
  var detail: Text?
  /// A link at the end of the title's line, in place of a detail.
  var trail: AnyView?
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.horizontal, -20)
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        title.font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if let detail { detail.font(.footnote).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
        if let trail { trail }
      }
      .padding(.top, 14)
      .padding(.bottom, 8)
      content
    }
    .padding(.bottom, 12)
  }
}

/// A label and its value on one line.
private struct ContextValue<Value: View>: View {
  let label: Text
  @ViewBuilder var value: Value
  @ScaledMetric(relativeTo: .subheadline) private var size = 14.5

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      label.foregroundStyle(.secondary).layoutPriority(1)
      Spacer(minLength: 8)
      value.fontWeight(.medium).foregroundStyle(Palette.ink).multilineTextAlignment(.trailing).monospacedDigit()
    }
    .font(.system(size: size))
    .padding(.vertical, 3)
    .accessibilityElement(children: .combine)
  }
}

/// A source of the context: its swatch, its name, its tokens and its share of the window; nil
/// color draws the buffer's stripes.
private struct ContextRow: View {
  let name: String
  let tokens: Int
  let size: Int
  let color: Color?
  let opens: Bool
  var quiet = false
  @ScaledMetric(relativeTo: .subheadline) private var font = 14.5

  var body: some View {
    HStack(spacing: 8) {
      Group {
        if let color {
          RoundedRectangle(cornerRadius: 2.5).fill(color)
        } else {
          Stripes(color: Palette.contextSources[6], width: 2).clipShape(RoundedRectangle(cornerRadius: 2.5))
        }
      }
      .frame(width: 9, height: 9)
      Text(name).foregroundStyle(quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.ink)).lineLimit(1)
      if opens {
        Image(icon: .chevronRight).font(Typography.icon(13)).foregroundStyle(.tertiary)
      }
      Spacer(minLength: 2)
      Text(UsageFormat.tokens(tokens))
        .monospacedDigit()
        .foregroundStyle(quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.ink))
      Text(UsageFormat.wholePercent(size > 0 ? Double(tokens) / Double(size) * 100 : 0))
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .frame(minWidth: 34, alignment: .trailing)
    }
    .font(.system(size: font))
    .frame(minHeight: 26)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  /// The names Claude Code's report gives, in the app's words; others as reported.
  static func name(_ reported: String) -> String {
    switch reported.lowercased() {
    case "system prompt": String(localized: "System prompt")
    case "system tools": String(localized: "System tools")
    case "mcp tools": String(localized: "MCP tools")
    case "custom agents": String(localized: "Custom agents")
    case "memory files": String(localized: "Memory files")
    case "skills": String(localized: "Skills")
    case "messages": String(localized: "Messages")
    default: reported
    }
  }
}

/// Diagonal stripes, as the autocompact buffer is drawn.
private struct Stripes: View {
  let color: Color
  let width: CGFloat

  var body: some View {
    Canvas { context, size in
      guard GeometrySafety.isValidSize(size), size.width > 0, size.height > 0, width.isFinite, width > 0 else { return }
      var path = Path()
      var x = -size.height
      while x < size.width {
        path.move(to: CGPoint(x: x, y: size.height))
        path.addLine(to: CGPoint(x: x + size.height, y: 0))
        x += width * 2
      }
      context.stroke(path, with: .color(color), lineWidth: width * 0.75)
    }
  }
}

/// The context stacked by source, then the autocompact buffer in stripes, with free space as the
/// track.
struct ContextBar: View {
  let rows: [ContextBreakdown.Category]?
  let buffer: Int
  let used: Int
  let size: Int

  var body: some View {
    GeometryReader { proxy in
      HStack(spacing: 1.5) {
        if let rows {
          ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            Rectangle().fill(ContextSheet.color(row)).frame(width: width(row.tokens, proxy.size.width))
          }
          if buffer > 0 {
            Stripes(color: Palette.contextSources[6], width: 3).frame(width: width(buffer, proxy.size.width))
          }
        } else {
          Rectangle().fill(ContextPie.color(size > 0 ? Double(used) / Double(size) : 0))
            .frame(width: width(used, proxy.size.width))
        }
        Spacer(minLength: 0)
      }
    }
    .frame(height: 9)
    .background(Palette.selected)
    .clipShape(Capsule())
    .accessibilityElement()
    .accessibilityLabel(Text("Context used"))
    .accessibilityValue(Text(UsageFormat.percent(size > 0 ? Double(used) / Double(size) : 0)))
  }

  private func width(_ tokens: Int, _ total: CGFloat) -> CGFloat {
    guard size > 0 else { return 0 }
    return max(1, total * CGFloat(tokens) / CGFloat(size))
  }
}

/// One of the report's lists, such as its MCP tools, with each item's tokens as reported.
private struct ContextListView: View {
  let list: ContextList

  /// A skill's detail is Claude Code's own source key, such as `syncedSkills`; a plugin's skill
  /// already names its plugin.
  private var showsDetail: Bool { list.name.caseInsensitiveCompare("skills") != .orderedSame }

  var body: some View {
    List {
      ForEach(Array(list.items.enumerated()), id: \.offset) { _, item in
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 2) {
            Text(item.name).font(Typography.mono(14)).lineLimit(2)
            if showsDetail, let detail = item.detail {
              Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
          }
          Spacer()
          Text(item.tokens).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
      }
    }
    .formPage(Text(ContextRow.name(list.name)))
  }
}

/// The prompt cache in Session info: how long it lasts and what it holds, its hit rate,
/// a drop in its hit rate, token counts, how long it is kept, the last request and what a reply in
/// time saves.
struct PromptCacheRows: View {
  let snapshot: PromptCacheSnapshot
  let clock: HostClock
  let running: Bool
  /// Only how long it lasts and what it holds, on the title's line.
  var brief = false

  var body: some View {
    PromptCacheClock(expiry: snapshot.expiry, clock: clock) { nowMs in
      section(nowMs: nowMs)
    }
  }

  private func section(nowMs: Double) -> some View {
    let expiry = snapshot.expiry
    let hit = snapshot.hit
    let drop = snapshot.drop
    let phase = expiry?.phase(now: nowMs)
    let expired = phase == .expired
    let warnDetail: Bool =
      if expired {
        !running
      } else {
        !running && (phase == .ending || drop != nil)
      }
    return ContextSection(
      title: Text("Prompt cache"),
      detail: detailText(nowMs: nowMs, expired: expired, warn: warnDetail)
    ) {
      if !brief {
        VStack(alignment: .leading, spacing: 9) {
          if expired, let summary = resendNote {
            summary
              .font(.footnote)
              .foregroundStyle(running ? Palette.ink2 : Palette.warning)
              .fixedSize(horizontal: false, vertical: true)
          }
          if let drop {
            dropCallout(drop)
          }
          VStack(alignment: .leading, spacing: 0) {
            if let hit {
              let hitLabel: Text =
                hit.source == .sessionTotals ? Text("Session cache hit") : Text("Cache hit")
              ContextValue(label: hitLabel) {
                Text(
                  verbatim: "\(hit.percent)%"
                )
              }
              ContextValue(label: Text("Cache read")) {
                Text(verbatim: UsageFormat.tokens(hit.cacheRead))
              }
              if let cacheWrite = hit.cacheWrite, cacheWrite > 0 {
                ContextValue(label: Text("Cache write")) {
                  Text(verbatim: UsageFormat.tokens(cacheWrite))
                }
              }
              ContextValue(label: Text("Uncached input")) {
                Text(verbatim: UsageFormat.tokens(hit.uncachedInput))
              }
            }
            ContextValue(label: Text("Retention")) {
              retentionValue(expiry)
            }
            if let lastAt = snapshot.lastRequestAt, lastAt > 0 {
              ContextValue(label: Text("Last request")) {
                Text(verbatim: PromptCacheFormatting.clockTime(lastAt))
              }
            }
          }
          if let note = footnote(expired: expired) {
            note
              .font(.footnote)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
    }
  }

  private func detailText(nowMs: Double, expired: Bool, warn: Bool) -> Text {
    let raw: Text
    if let expiry = snapshot.expiry {
      if expired {
        raw = expiry.estimate ? Text("Probably expired") : Text("Expired")
      } else {
        let remaining = formattedRemaining(expiry.remainingMs(now: nowMs))
        let tokens = UsageFormat.tokens(snapshot.cachedContextTokens)
        if snapshot.cachedContextTokens > 0 {
          raw =
            expiry.estimate
            ? Text("About \(remaining) left \u{00B7} \(tokens) tokens cached")
            : Text("\(remaining) left \u{00B7} \(tokens) tokens cached")
        } else {
          raw = expiry.estimate ? Text("About \(remaining) remaining") : Text("\(remaining) remaining")
        }
      }
    } else if let hit = snapshot.hit {
      raw = Text("\(hit.percent)% hit")
    } else {
      raw = Text(verbatim: "")
    }
    return warn ? raw.foregroundStyle(Palette.warning) : raw
  }

  /// What the next message costs once the cache is gone.
  private var resendNote: Text? {
    guard let expiry = snapshot.expiry, snapshot.cachedContextTokens > 0 else { return nil }
    let tokens = UsageFormat.tokens(snapshot.cachedContextTokens)
    return expiry.estimate
      ? Text("If it has expired, the next message reads about \(tokens) tokens again at full price.")
      : Text("The next message reads about \(tokens) tokens again at full price.")
  }

  private func dropCallout(_ drop: PromptCacheDrop) -> some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    return HStack(alignment: .top, spacing: 8) {
      Image(icon: drop.reason == .expired ? .timer : .database)
        .font(Typography.icon(14))
        .foregroundStyle(Palette.warning)
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 2) {
        Text("Prompt cache hit dropped")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Palette.warning)
        Text(verbatim: drop.words(short: false))
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(Palette.ink2)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(Palette.warningTint, in: shape)
    .overlay(shape.strokeBorder(Palette.warning.opacity(0.24), lineWidth: 0.5))
    .accessibilityElement(children: .combine)
  }

  private func retentionValue(_ expiry: CacheExpiry?) -> Text {
    guard let expiry, let life = PromptCacheFormatting.lifetime(for: expiry) else {
      return Text("Dynamic lifetime")
    }
    switch (life.unit, life.estimate, life.count == 1) {
    case (.hours, true, true): return Text("Lasts about \(life.count) hour")
    case (.hours, true, false): return Text("Lasts about \(life.count) hours")
    case (.hours, false, true): return Text("Lasts \(life.count) hour")
    case (.hours, false, false): return Text("Lasts \(life.count) hours")
    case (.minutes, true, _): return Text("Lasts about \(life.count) min")
    case (.minutes, false, _): return Text("Lasts \(life.count) min")
    }
  }

  private func footnote(expired: Bool) -> Text? {
    if snapshot.expiry != nil {
      guard !expired else { return nil }
      return Text("Reply before it runs out and the cached part costs about a tenth as much.")
    }
    return Text("This model's cache lifetime is managed dynamically by the server, with no fixed countdown.")
  }

  private func formattedRemaining(_ remainingMs: Double) -> String {
    if let minutes = PromptCacheFormatting.infoWholeMinutes(remainingMs) {
      return String(localized: "\(minutes) min")
    }
    return PromptCacheFormatting.countdown(remainingMs)
  }
}

/// The output speed: the latest request's in tokens a second over a bar for each of the last 12,
/// then first token, this turn and this session. A reading timed from when the request was sent,
/// waiting included, is marked approximate.
struct OutputSpeedRows: View {
  let speed: OutputSpeed
  /// Only the latest requests, without the first token, the turn and the session.
  var brief = false

  var body: some View {
    let last = speed.last.ms > 0 ? Double(speed.last.tokens) * 1000 / speed.last.ms : 0
    let top = max(1, speed.recent.map(\.rate).max() ?? 1)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .bottom) {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: (speed.last.approx ? "~" : "") + String(Int(last.rounded())))
              .font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
            Text(verbatim: "tok/s").font(.footnote).foregroundStyle(.secondary)
          }
          Text("\(UsageFormat.tokens(speed.last.tokens)) tokens in \(Self.seconds(speed.last.ms))")
            .font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 10)
        HStack(alignment: .bottom, spacing: 3) {
          ForEach(Array(speed.recent.enumerated()), id: \.offset) { index, reading in
            RoundedRectangle(cornerRadius: 1.5)
              .fill(index == speed.recent.count - 1 ? Palette.ink : Palette.lineStrong)
              .frame(width: 8, height: max(3, 26 * reading.rate / top))
          }
        }
        .frame(height: 26, alignment: .bottom)
        .accessibilityHidden(true)
      }
      if !brief {
        HStack(alignment: .top) {
          if let first = speed.last.firstTokenMs {
            stat(Text(verbatim: Self.seconds(first)), Text("First token"))
            Spacer()
          }
          stat(rate(speed.turn), Text("This turn"))
          Spacer()
          stat(rate(speed.session), Text("This session"))
        }
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func rate(_ totals: OutputSpeed.Totals) -> Text {
    Text(verbatim: (totals.approx > 0 ? "~" : "") + "\(Int(totals.rate.rounded())) tok/s")
  }

  private func stat(_ value: Text, _ label: Text) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      value.font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).monospacedDigit()
      label.font(.caption).foregroundStyle(.secondary)
    }
  }

  static func seconds(_ ms: Double) -> String {
    (ms / 1000).formatted(.number.precision(.fractionLength(1))) + " s"
  }
}
