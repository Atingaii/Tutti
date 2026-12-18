import KettuKit
import Observation
import SwiftUI

/// Shared state for iPad's 3rd column (Workbench / Bot panel / Inbox detail).
/// Exposed via `@Environment(\.tabletWorkbench)` so Session screens and Workstream 3's Workbench
/// grid plug straight into Column 3 without modifying `MainView.swift`.
@Observable
@MainActor
final class TabletWorkbenchState {
  var isOpen = false
  /// Whether Column 3 is currently docked beside Column 2 (wide landscape) rather than floating.
  var isDocked = false
  /// The tool page open inside Column 3 (`nil` shows the Workbench grid).
  var selectedPanel: WorkbenchPanel? = nil
  /// Active Bot panel tab when viewing a Bot in Column 2.
  var selectedBotTab: BotPanelRoute.Tab = .tasks
  /// Active Inbox item displayed in Column 3 when Inbox is open in Column 2.
  var overviewDetail: InboxDetailRoute? = nil

  func toggle() {
    withAnimation(.snappy(duration: 0.24)) {
      isOpen.toggle()
    }
  }

  func open(_ panel: WorkbenchPanel? = nil) {
    withAnimation(.snappy(duration: 0.24)) {
      selectedPanel = panel
      isOpen = true
    }
  }

  func open(_ panel: SessionPanel) {
    open(panel.workbenchPanel)
  }

  func close() {
    withAnimation(.snappy(duration: 0.22)) {
      isOpen = false
    }
  }

  func backToGrid() {
    withAnimation(.snappy(duration: 0.2)) {
      selectedPanel = nil
    }
  }
}

/// Value-type action wrapper for selecting an Inbox item into iPad Column 3 without storing a raw closure in `@Entry`.
struct TabletInboxSelectAction {
  let select: @MainActor (InboxDetailRoute) -> Void

  @MainActor func callAsFunction(_ route: InboxDetailRoute) {
    select(route)
  }
}

extension EnvironmentValues {
  /// Live state for iPad's 3rd column Workbench (`nil` on compact iPhone layouts).
  @Entry var tabletWorkbench: TabletWorkbenchState? = nil

  /// Optional custom Workbench grid builder hook for Workstream 3 (`w3-session-workbench`).
  /// When provided, `TabletWorkbenchColumn` renders this builder whenever `selectedPanel == nil`.
  @Entry var tabletWorkbenchGridBuilder: ((SessionModel, @escaping (WorkbenchPanel) -> Void) -> AnyView)? = nil

  /// Hook injected on iPad when Inbox is open in Column 2 so tapping an inbox row displays
  /// `InboxDetailPage` side-by-side in Column 3 instead of pushing over the list.
  @Entry var tabletInboxSelect: TabletInboxSelectAction? = nil
}

/// Convenience host modifier for Workstream 3 to plug its hi-fi Workbench grid into iPad Column 3.
struct TabletWorkbenchHost<Content: View>: View {
  let gridBuilder: (SessionModel, @escaping (WorkbenchPanel) -> Void) -> AnyView
  @ViewBuilder let content: () -> Content

  var body: some View {
    content()
      .environment(\.tabletWorkbenchGridBuilder, gridBuilder)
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

/// iPad Column 3 (402pt wide in landscape, floating card in portrait / half split):
/// - For a session: Workbench 3-column tile grid + quick actions, drilling into any `SessionPanelPage`
///   with a `<` back button returning to the grid.
/// - For a Bot: Tasks / Memory / Space panel via `BotPanelView`.
/// - For Inbox: `InboxDetailPage` side-by-side with the inbox list.
struct TabletWorkbenchColumn: View {
  let context: TabletColumn3Context
  @Bindable var state: TabletWorkbenchState
  var floating = false
  @Environment(AppModel.self) private var app
  @Environment(\.tabletWorkbenchGridBuilder) private var customGridBuilder
  @State private var botPath: [BotSidebarRoute] = []

  /// When drilling into a concrete Workbench panel (`Files`, `Changes`, `Terminal`, etc.),
  /// `SessionPanelPage` already renders a native `NavigationStack` bar with its title, subtitle,
  /// and panel actions; fold `< Workbench` and the close toggle directly into that bar so two
  /// stacked headers never appear.
  private var usesPanelNavigationBar: Bool {
    if case .session = context, state.selectedPanel != nil { return true }
    return false
  }

  var body: some View {
    VStack(spacing: 0) {
      if !usesPanelNavigationBar {
        header
        Rectangle().fill(Palette.line).frame(height: 0.5)
      }
      bodyContent
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(Palette.desk)
    .clipShape(RoundedRectangle(cornerRadius: floating ? 22 : 0, style: .continuous))
    .overlay {
      if floating {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      }
    }
    .shadow(color: floating ? .black.opacity(0.18) : .clear, radius: floating ? 24 : 0, y: floating ? 10 : 0)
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
      case .bot(let hostId, let botId):
        let botName = app.host(hostId)?.bot(botId)?.name ?? String(localized: "Bot")
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: botName)
            .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Text(state.selectedBotTab.title)
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 8)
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
        VStack(spacing: 0) {
          Segmented(
            selection: $state.selectedBotTab,
            options: [BotPanelRoute.Tab.tasks, .memory, .space],
            small: true
          ) { tab in
            Text(tab.title)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(Palette.card)
          Rectangle().fill(Palette.line).frame(height: 0.5)
          NavigationStack(path: $botPath) {
            BotPanelView(
              host: host,
              botId: botId,
              initialTab: state.selectedBotTab,
              embedded: true,
              onNavigate: { route in botPath.append(route) }
            )
            .navigationDestination(for: BotSidebarRoute.self) { route in
              if let bot = host.bot(botId) {
                switch route {
                case .task(let requestId):
                  BotTaskDetailView(host: host, bot: bot, requestId: requestId)
                case .doneIssues:
                  BotDoneIssuesView(host: host, bot: bot) { requestId in
                    botPath.append(.task(requestId))
                  }
                case .workRecord:
                  BotWorkRecordView(host: host, bot: bot) { requestId in
                    botPath.append(.task(requestId))
                  }
                case .memoryEntry(let entryId):
                  BotMemoryEntryView(host: host, bot: bot, entryId: entryId)
                case .spaceFile(let entry):
                  BotSpaceFilePreview(host: host, bot: bot, entry: entry)
                }
              }
            }
          }
          .onChange(of: "\(hostId)/\(botId)/\(state.selectedBotTab.rawValue)") {
            if !botPath.isEmpty { botPath = [] }
          }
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
