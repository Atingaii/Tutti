import KettuKit
import Observation
import SwiftUI

/// Shared state for iPad's 3rd column (Workbench / Bot panel / Inbox detail).
/// Exposed via `@Environment(\.tabletWorkbench)` so Session screens and Workstream 3's Workbench
/// grid plug straight into Column 3 without modifying `MainView.swift`.
@Observable
@MainActor
final class TabletWorkbenchState {
  var isOpen = false {
    didSet {
      // Clear on reopen rather than on close so a floating panel slides out showing its current
      // page instead of popping back to the overview mid-animation.
      guard isOpen, !oldValue else { return }
      resetBotPath()
    }
  }
  /// True when `SplitMain` is wide enough to dock Column 3 beside Column 2.
  private(set) var canDock = false
  /// Opening and closing Column 3 leaves the page's width as it is, so it moves in and out instead
  /// of appearing in one step.
  @ObservationIgnored var slides = true
  /// Whether Column 3 is currently docked beside Column 2 rather than presented as a floating card.
  /// Computed synchronously from `canDock && isOpen` so detail-pane toolbars never suffer a
  /// second-frame invalidation from a deferred `.onChange` mutation.
  var isDocked: Bool { canDock && isOpen }
  /// The tool page open inside Column 3 (`nil` shows the Workbench grid).
  var selectedPanel: WorkbenchPanel? = nil
  /// Active Inbox item displayed in Column 3 when Inbox is open in Column 2.
  var overviewDetail: InboxDetailRoute? = nil
  /// The Bot chat in Column 2, whose terminals the Bot's overview in Column 3 leads to.
  private(set) var botChat: ShownBotChat? = nil
  /// The pages pushed over a Bot's overview in Column 3, kept here so turning an iPad keeps them.
  private var botPath: [AppRoute] = []
  private var botPathOwner: BotRef? = nil

  func show(_ chat: ShownBotChat) {
    if botChat != chat { botChat = chat }
  }

  func botPath(for bot: BotRef) -> [AppRoute] {
    botPathOwner == bot ? botPath : []
  }

  func setBotPath(_ path: [AppRoute], for bot: BotRef) {
    if path.isEmpty && botPathOwner != bot { return }
    if botPathOwner == bot && botPath == path { return }
    botPathOwner = path.isEmpty ? nil : bot
    botPath = path
  }

  func appendBotPage(_ route: AppRoute, for bot: BotRef) {
    if botPathOwner != bot {
      botPathOwner = bot
      botPath = []
    }
    botPath.append(route)
  }

  func setCanDock(_ next: Bool) {
    if canDock != next { canDock = next }
  }

  func toggle() {
    let transition = TabletWorkbenchPanelMachine.toggle(
      isOpen: isOpen,
      selectedPanel: selectedPanel,
      canDock: !slides
    )
    apply(transition, duration: 0.22)
  }

  func open(_ panel: WorkbenchPanel? = nil) {
    let transition = TabletWorkbenchPanelMachine.open(
      currentOpen: isOpen,
      currentPanel: selectedPanel,
      targetPanel: panel,
      canDock: !slides
    )
    apply(transition, duration: 0.22)
  }

  func open(_ panel: SessionPanel) {
    open(panel.workbenchPanel)
  }

  func close() {
    let transition = TabletWorkbenchPanelMachine.close(
      isOpen: isOpen,
      selectedPanel: selectedPanel,
      canDock: !slides
    )
    apply(transition, duration: 0.22)
  }

  func backToGrid() {
    let transition = TabletWorkbenchPanelMachine.backToGrid(
      isOpen: isOpen,
      currentPanel: selectedPanel
    )
    apply(transition, duration: 0.2)
  }

  func openOverviewDetail(_ route: InboxDetailRoute) {
    let openChanged = !isOpen
    let detailChanged = overviewDetail != route
    guard openChanged || detailChanged else { return }
    let animate = openChanged && slides
    perform(animated: animate, duration: 0.22) {
      if detailChanged { overviewDetail = route }
      if openChanged { isOpen = true }
    }
  }

  func dismissForSidebar() {
    if isOpen { isOpen = false }
    if overviewDetail != nil { overviewDetail = nil }
  }

  func resetForContextChange(isOverview: Bool) {
    if selectedPanel != nil { selectedPanel = nil }
    if !isOverview && overviewDetail != nil { overviewDetail = nil }
    resetBotPath()
  }

  private func resetBotPath() {
    if !botPath.isEmpty { botPath = [] }
    if botPathOwner != nil { botPathOwner = nil }
  }

  private func apply(_ transition: TabletWorkbenchPanelMachine.Transition<WorkbenchPanel>, duration: Double) {
    guard transition.changed else { return }
    perform(animated: transition.animate, duration: duration) {
      if selectedPanel != transition.selectedPanel {
        selectedPanel = transition.selectedPanel
      }
      if isOpen != transition.isOpen {
        isOpen = transition.isOpen
      }
    }
  }

  private func perform(animated: Bool, duration: Double, _ updates: () -> Void) {
    if animated {
      withAnimation(.snappy(duration: duration), updates)
    } else {
      updates()
    }
  }
}

/// Reference-backed action wrapper for selecting an Inbox item into iPad Column 3 without
/// allocating fresh closures into the SwiftUI environment on every `SplitMain` render.
@MainActor
final class TabletInboxSelectAction {
  var select: ((InboxDetailRoute) -> Void)?

  init(select: ((InboxDetailRoute) -> Void)? = nil) {
    self.select = select
  }

  func callAsFunction(_ route: InboxDetailRoute) {
    select?(route)
  }
}

/// Reference-backed Workbench grid builder injected once via the environment so `MainView` renders
/// never invalidate descendants with newly allocated closures.
@MainActor
final class TabletWorkbenchGridBuilder {
  let build: (SessionModel, @escaping (WorkbenchPanel) -> Void) -> AnyView

  init(_ build: @escaping (SessionModel, @escaping (WorkbenchPanel) -> Void) -> AnyView) {
    self.build = build
  }

  func callAsFunction(_ session: SessionModel, _ onSelect: @escaping (WorkbenchPanel) -> Void) -> AnyView {
    build(session, onSelect)
  }
}

extension EnvironmentValues {
  /// Live state for iPad's 3rd column Workbench (`nil` on compact iPhone layouts).
  @Entry var tabletWorkbench: TabletWorkbenchState? = nil

  /// Optional custom Workbench grid builder hook for Workstream 3 (`w3-session-workbench`).
  /// When provided, `TabletWorkbenchColumn` renders this builder whenever `selectedPanel == nil`.
  @Entry var tabletWorkbenchGridBuilder: TabletWorkbenchGridBuilder? = nil

  /// Hook injected on iPad when Inbox is open in Column 2 so tapping an inbox row displays
  /// `InboxDetailPage` side-by-side in Column 3 instead of pushing over the list.
  @Entry var tabletInboxSelect: TabletInboxSelectAction? = nil
}

/// Convenience host modifier for Workstream 3 to plug its hi-fi Workbench grid into iPad Column 3.
struct TabletWorkbenchHost<Content: View>: View {
  let gridBuilder: TabletWorkbenchGridBuilder
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .environment(\.tabletWorkbenchGridBuilder, gridBuilder)
  }
}

extension AppRoute {
  /// Whether it shows the terminals of another Bot chat than this one.
  fileprivate func isTerminals(besides chat: ShownBotChat) -> Bool {
    guard case .botTerminals(let ref) = self else { return false }
    return ref != SessionRef(hostId: chat.hostId, sessionId: chat.sessionId ?? "")
  }
}

/// What iPad Column 3 currently presents, derived from Column 2's active route/selection.
enum TabletColumn3Context: Equatable {
  case session(SessionRef)
  case bot(hostId: String, botId: String)
  case overview
  case none
}

/// Top-right Workbench panel toggle button that stays anchored in the exact same top-right corner
/// whether Column 3 is open or closed.
struct TabletWorkbenchToggleButton: View {
  let isOpen: Bool
  let hasAttention: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(icon: .panel)
        .font(Typography.icon(17))
        .foregroundStyle(isOpen ? Palette.control : Palette.ink)
        .frame(width: 36, height: 36)
        .background(isOpen ? Palette.controlTint : Color.clear, in: Circle())
        .kettuGlass(in: Circle(), interactive: true)
        .overlay(alignment: .topTrailing) {
          if hasAttention && !isOpen {
            Circle()
              .fill(Palette.attDot)
              .frame(width: 7, height: 7)
              .offset(x: -2, y: 2)
          }
        }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isOpen ? Text("Close Workbench") : Text("Open Workbench"))
  }
}

/// The floating Workbench's rounded card. Docked it cuts nothing off, not even what reaches past the
/// safe area.
private nonisolated struct WorkbenchCardShape: Shape {
  let floating: Bool

  func path(in rect: CGRect) -> Path {
    floating
      ? RoundedRectangle(cornerRadius: 22, style: .continuous).path(in: rect)
      : Path(rect.insetBy(dx: -1000, dy: -1000))
  }
}

/// iPad Column 3 (402pt wide in landscape, floating card in portrait / half split):
/// - For a session: Workbench 3-column tile grid + quick actions, drilling into any `SessionPanelPage`
///   with a `<` back button returning to the grid.
/// - For a Bot: its About page and what it opens, on a stack of their own.
/// - For Inbox: `InboxDetailPage` side-by-side with the inbox list.
struct TabletWorkbenchColumn: View {
  let context: TabletColumn3Context
  @Bindable var state: TabletWorkbenchState
  var floating = false
  @Environment(AppModel.self) private var app
  @Environment(\.tabletWorkbenchGridBuilder) private var customGridBuilder

  /// When drilling into a concrete Workbench panel (`Files`, `Changes`, `Terminal`, etc.),
  /// `SessionPanelPage` already renders a native `NavigationStack` bar with its title, subtitle,
  /// and panel actions; fold `< Workbench` and the close toggle directly into that bar so two
  /// stacked headers never appear.
  private var usesPanelNavigationBar: Bool {
    switch context {
    case .session: state.selectedPanel != nil
    case .bot: true
    default: false
    }
  }

  var body: some View {
    let content = VStack(spacing: 0) {
      if !usesPanelNavigationBar {
        header
        Rectangle().fill(Palette.line).frame(height: 0.5)
      }
      bodyContent
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(Palette.desk)

    // Docking and floating change how it looks and never which view it is.
    content
      .clipShape(WorkbenchCardShape(floating: floating))
      .overlay {
        if floating {
          RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Palette.line, lineWidth: 0.5)
        }
      }
      .shadow(color: .black.opacity(floating ? 0.18 : 0), radius: floating ? 24 : 0, y: floating ? 10 : 0)
  }

  @ViewBuilder private var header: some View {
    HStack(spacing: 10) {
      switch context {
      case .session(let ref):
        if let panel = state.selectedPanel {
          Button {
            state.backToGrid()
          } label: {
            HStack(spacing: 4) {
              Image(icon: .chevronLeft).font(Typography.icon(15, .semibold))
              Text("Workbench")
                .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            }
            .foregroundStyle(Palette.control)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          Spacer(minLength: 4)
          panelTitleView(panel, hostId: ref.hostId)
            .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 4)
        } else {
          VStack(alignment: .leading, spacing: 1) {
            Text("Workbench")
              .font(Typography.scaled(16, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            if let title = app.host(ref.hostId)?.summary(ref.sessionId)?.shownTitle {
              Text(verbatim: title)
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 8)
        }
      case .bot: EmptyView()
      case .overview:
        Text("Details")
          .font(Typography.scaled(16, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
      case .none:
        Text("Workbench")
          .font(Typography.scaled(16, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
      }

      TabletWorkbenchToggleButton(isOpen: true, hasAttention: false) {
        state.close()
      }
    }
    .padding(.horizontal, 14)
    .frame(height: 52)
    .clipped()
    .background(Palette.card)
  }

  @ViewBuilder private func panelTitleView(_ panel: WorkbenchPanel, hostId: String) -> some View {
    if case .pluginPanel(let raw) = panel,
      let host = app.host(hostId),
      let entry = OpenedPluginPanels.openedEntries(on: host).first(where: { $0.id == raw })
    {
      Text(verbatim: entry.pluginTitle)
    } else {
      Text(panel.title)
    }
  }

  @ViewBuilder private var bodyContent: some View {
    switch context {
    case .session(let ref):
      if let host = app.host(ref.hostId) {
        let session = host.session(ref.sessionId)
        if let panel = state.selectedPanel {
          NavigationStack {
            SessionPanelPage(
              workbench: panel,
              session: session,
              onOpenMemberSession: { memberSessionId in
                app.open(.session(SessionRef(hostId: host.id, sessionId: memberSessionId)))
              }
            )
            .navigationBarBackButtonHidden(true)
            .toolbar {
              ToolbarItem(placement: .topBarLeading) {
                Button {
                  state.backToGrid()
                } label: {
                  HStack(spacing: 3) {
                    Image(icon: .chevronLeft).font(Typography.icon(15, .semibold))
                    Text("Workbench")
                  }
                }
              }
              ToolbarItem(placement: .topBarTrailing) {
                Button {
                  state.close()
                } label: {
                  Image(icon: .panel)
                    .foregroundStyle(Palette.control)
                }
                .accessibilityLabel(Text("Close Workbench"))
              }
            }
          }
          .id("\(ref.hostId)/\(ref.sessionId)/\(panel.id)")
        } else if let customGridBuilder {
          customGridBuilder(session) { panel in
            if let legacy = panel.legacyPanel { legacy.remember(on: host.id) }
            state.open(panel)
          }
        } else {
          DefaultWorkbenchGrid(session: session) { panel in
            panel.remember(on: host.id)
            state.open(panel)
          }
        }
      } else {
        placeholder(icon: .panel, text: "Session unavailable")
      }

    case .bot(let hostId, let botId):
      if let host = app.host(hostId) {
        let owner = BotRef(hostId: hostId, botId: botId)
        NavigationStack(
          path: Binding(
            get: { state.botPath(for: owner) },
            set: { state.setBotPath($0, for: owner) })
        ) {
          BotAboutView(
            host: host, botId: botId, chatSessionId: state.botChat?.session(hostId: hostId, botId: botId),
            close: { state.close() }
          )
          .navigationDestination(for: AppRoute.self) { RouteView(route: $0) }
        }
        .environment(\.openBotPage) { state.appendBotPage($0, for: owner) }
        // Another chat of the Bot took the place of the one these terminals belong to.
        .onChange(of: state.botChat) { _, chat in
          let path = state.botPath(for: owner)
          guard let chat, let index = path.firstIndex(where: { $0.isTerminals(besides: chat) }) else { return }
          state.setBotPath(Array(path.prefix(index)), for: owner)
        }
      } else {
        placeholder(icon: .bot, text: "Bot unavailable")
      }

    case .overview:
      if let detail = state.overviewDetail {
        NavigationStack {
          InboxDetailPage(initialRoute: detail, embedded: true)
        }
        .id(detail)
      } else {
        placeholder(icon: .overview, text: "Select an item to inspect")
      }

    case .none:
      placeholder(icon: .panel, text: "Open a session to use Workbench")
    }
  }

  private func placeholder(icon: ImageResource, text: LocalizedStringKey) -> some View {
    VStack(spacing: 12) {
      Tile(icon: icon, size: .large)
      Text(text)
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink3)
        .multilineTextAlignment(.center)
    }
    .padding(32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// Default 3-column Workbench grid + session actions matching `g14-tablet-wb.png`.
/// Automatically superseded if Workstream 3 injects `tabletWorkbenchGridBuilder`.
private struct DefaultWorkbenchGrid: View {
  let session: SessionModel
  let onOpen: (SessionPanel) -> Void

  private struct TileSpec: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let icon: ImageResource
    let panel: SessionPanel
    var badge: String? = nil
    var attention: Bool = false
  }

  private var tiles: [TileSpec] {
    let summary = session.host.summary(session.id)
    let waitingCount = summary?.permissionCount ?? 0
    return [
      TileSpec(id: "files", title: "Files", icon: .folder, panel: .files),
      TileSpec(id: "changes", title: "Changes", icon: .gitCompare, panel: .changes),
      TileSpec(id: "terminal", title: "Terminal", icon: .terminal, panel: .surfaces),
      TileSpec(id: "browser", title: "Browser", icon: .browser, panel: .surfaces),
      TileSpec(id: "devices", title: "Devices", icon: .devices, panel: .surfaces),
      TileSpec(id: "board", title: "Board", icon: .board, panel: .board),
      TileSpec(id: "subSessions", title: "Sub-sessions", icon: .subsession, panel: .subSessions),
      TileSpec(
        id: "requests",
        title: "Requests",
        icon: .inbox,
        panel: .requests,
        badge: waitingCount > 0 ? "\(waitingCount)" : nil,
        attention: waitingCount > 0
      ),
      TileSpec(id: "artifacts", title: "Artifacts", icon: .artifacts, panel: .artifacts),
    ]
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        LazyVGrid(
          columns: [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
          ],
          spacing: 10
        ) {
          ForEach(tiles) { tile in
            Button {
              onOpen(tile.panel)
            } label: {
              VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                  Image(icon: tile.icon)
                    .font(Typography.icon(22))
                    .foregroundStyle(tile.attention ? Palette.att : Palette.ink)
                    .frame(width: 34, height: 34)
                  if let badge = tile.badge {
                    Text(verbatim: badge)
                      .font(.system(size: 10.5, weight: .bold))
                      .foregroundStyle(.white)
                      .padding(.horizontal, 5)
                      .frame(minWidth: 16, minHeight: 16)
                      .background(Palette.attDot, in: Capsule())
                      .offset(x: 8, y: -4)
                  }
                }
                Text(tile.title)
                  .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 14)
              .padding(.horizontal, 6)
              .background(Palette.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                  .strokeBorder(tile.attention ? Palette.attRing : Palette.line, lineWidth: tile.attention ? 1 : 0.5)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }

        VStack(spacing: 0) {
          actionRow(icon: .sideChat, title: "Side chat", shortcut: "⌘J") {
            NotificationCenter.default.post(name: .kettuToggleSideChat, object: nil)
          }
          Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
          actionRow(icon: .search, title: "Find in session", shortcut: "⌘F") {
            NotificationCenter.default.post(name: .kettuToggleFind, object: nil)
          }
          Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
          actionRow(icon: .info, title: "Session info", shortcut: nil) {
            NotificationCenter.default.post(name: .kettuShowSessionInfo, object: nil)
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        )
      }
      .padding(16)
    }
  }

  private func actionRow(
    icon: ImageResource,
    title: LocalizedStringKey,
    shortcut: String?,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 11) {
        Image(icon: icon).font(Typography.icon(17)).foregroundStyle(Palette.iconInk).frame(width: 22)
        Text(title)
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 6)
        if let shortcut {
          Text(verbatim: shortcut)
            .font(Typography.mono(12, relativeTo: .caption2))
            .foregroundStyle(Palette.faint)
        }
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 46)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}
