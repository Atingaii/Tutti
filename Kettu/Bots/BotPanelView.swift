import KettuKit
import SwiftUI

/// Full Bot panel page (`Tasks` | `Memory` | `Files`) pushed from `BotPage` summary rows,
/// `BotColumnSheet`, or embedded in the session sidebar.
struct BotPanelView: View {
  let host: HostModel
  let botId: String
  var initialTab: BotPanelRoute.Tab = .tasks
  var embedded: Bool = false
  var onNavigate: ((BotSidebarRoute) -> Void)? = nil

  @State private var tab: BotPanelRoute.Tab
  @State private var pushedRoute: BotSidebarRoute?
  @State private var addingMemory = false
  @State private var importingSpaceFile = false

  @Environment(AppModel.self) private var app

  init(
    host: HostModel,
    botId: String,
    initialTab: BotPanelRoute.Tab = .tasks,
    embedded: Bool = false,
    onNavigate: ((BotSidebarRoute) -> Void)? = nil
  ) {
    self.host = host
    self.botId = botId
    self.initialTab = initialTab
    self.embedded = embedded
    self.onNavigate = onNavigate
    _tab = State(initialValue: initialTab)
  }

  private var activeTab: BotPanelRoute.Tab {
    embedded ? initialTab : tab
  }

  private func navigate(_ route: BotSidebarRoute) {
    if let onNavigate {
      onNavigate(route)
    } else {
      pushedRoute = route
    }
  }

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  private var waitingTasksCount: Int {
    guard let bot else { return 0 }
    let rows = BotRequest.groupedAttempts(host.requests(forBot: botId)).rows.filter { $0.archivedAt == nil }
    let reqWait = rows.count {
      $0.status == .waitingUser || ($0.status == .delivered && $0.awaitsDeliveryAction)
    }
    return max(bot.needsYouCount, reqWait) + (bot.channelReplies?.count ?? 0) + (bot.grantAsks?.count ?? 0)
  }

  private var activeTasksCount: Int {
    guard let bot else { return 0 }
    let rows = BotRequest.groupedAttempts(host.requests(forBot: botId)).rows.filter { $0.archivedAt == nil }
    let reqRun = rows.count { $0.status == .running || $0.status == .queued || $0.status == .received }
    return max(bot.activeCount, reqRun)
  }

  private var memoryProposalCount: Int {
    host.botMemoryProposals[botId]?.count ?? 0
  }

  var body: some View {
    Group {
      if let bot {
        VStack(spacing: 0) {
          if !embedded {
            BotAVSegmentedBar(
              selection: $tab,
              waitingTasksCount: waitingTasksCount,
              memoryProposalCount: memoryProposalCount
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Palette.desk)
            .overlay(alignment: .bottom) {
              Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
            }
          }

          Group {
            switch activeTab {
            case .tasks:
              BotTasksView(host: host, bot: bot, onNavigate: navigate)
            case .memory:
              BotMemoryView(host: host, bot: bot, addingMemory: $addingMemory)
            case .space:
              BotSpaceView(
                host: host,
                bot: bot,
                importingFile: $importingSpaceFile,
                onOpenFile: { entry in navigate(.spaceFile(entry)) }
              )
            }
          }
        }
        .background(Palette.desk.ignoresSafeArea())
        .navigationTitle(Text(activeTab.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if !embedded {
            ToolbarItem(placement: .principal) {
              HStack(spacing: 7) {
                BotAvatarView(
                  avatar: bot.avatar,
                  size: 22,
                  status: bot.status,
                  unread: false,
                  isPrivate: bot.isPrivate,
                  offline: !online,
                  host: host,
                  botId: bot.id,
                  fallbackName: bot.name,
                  ground: Palette.desk
                )
                VStack(alignment: .leading, spacing: 0.5) {
                  Text(verbatim: bot.name)
                    .font(Typography.scaled(14.5, .semibold, relativeTo: .headline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                  Text(
                    verbatim: BotDisplay.statusSubtitle(
                      for: bot, host: host, waitingCount: waitingTasksCount, activeCount: activeTasksCount
                    )
                  )
                  .font(Typography.scaled(11, relativeTo: .caption2))
                  .foregroundStyle(waitingTasksCount > 0 ? Palette.att : Palette.ink3)
                  .lineLimit(1)
                }
              }
            }
          }

          switch activeTab {
          case .tasks:
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                navigate(.workRecord)
              } label: {
                Image(icon: .history)
              }
              .accessibilityLabel("Work record")
            }
          case .memory:
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                addingMemory = true
              } label: {
                Image(icon: .plus)
              }
              .disabled(!online)
              .accessibilityLabel("Add memory")
            }
          case .space:
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                importingSpaceFile = true
              } label: {
                Image(icon: .plus)
              }
              .disabled(!online)
              .accessibilityLabel("Add file")
            }
          }
        }
        .modifier(
          StandaloneBotPanelDestination(
            enabled: onNavigate == nil,
            route: $pushedRoute,
            host: host,
            bot: bot
          )
        )
      } else {
        ContentUnavailableView("Bot not found", image: .bot)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Palette.desk.ignoresSafeArea())
      }
    }
  }
}

/// Registers item-based destinations only when `BotPanelView` is pushed standalone onto a
/// root stack rather than hosted inside a sidebar `NavigationStack(path:)`.
private struct StandaloneBotPanelDestination: ViewModifier {
  let enabled: Bool
  @Binding var route: BotSidebarRoute?
  let host: HostModel
  let bot: BotView

  func body(content: Content) -> some View {
    if enabled {
      content.navigationDestination(item: $route) { target in
        switch target {
        case .task(let requestId):
          BotTaskDetailView(host: host, bot: bot, requestId: requestId)
        case .doneIssues:
          BotDoneIssuesView(host: host, bot: bot)
        case .workRecord:
          BotWorkRecordView(host: host, bot: bot)
        case .memoryEntry(let entryId):
          BotMemoryEntryView(host: host, bot: bot, entryId: entryId)
        case .spaceFile(let entry):
          BotSpaceFilePreview(host: host, bot: bot, entry: entry)
        }
      }
    } else {
      content
    }
  }
}

/// Registers a fallback task detail destination only when the parent stack does not handle routing.
struct OptionalTaskDetailDestination: ViewModifier {
  let enabled: Bool
  @Binding var requestId: String?
  let host: HostModel
  let bot: BotView

  func body(content: Content) -> some View {
    if enabled {
      content.navigationDestination(item: $requestId) { id in
        BotTaskDetailView(host: host, bot: bot, requestId: id)
      }
    } else {
      content
    }
  }
}

/// Registers a fallback workspace file destination only when the parent stack does not handle routing.
struct OptionalSpaceFileDestination: ViewModifier {
  let enabled: Bool
  @Binding var entry: BotWorkspaceEntry?
  let host: HostModel
  let bot: BotView

  func body(content: Content) -> some View {
    if enabled {
      content.navigationDestination(item: $entry) { item in
        BotSpaceFilePreview(host: host, bot: bot, entry: item)
      }
    } else {
      content
    }
  }
}

/// Centered empty-state stage shared across Bot detail deskForm pages (`Tasks`, `Memory`, `Files`).
struct BotDetailEmptyStage<Action: View>: View {
  let icon: ImageResource
  let title: Text
  var description: Text? = nil
  var footnote: Text? = nil
  @ViewBuilder var action: Action

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        Image(icon: icon)
          .font(Typography.icon(23, .regular))
          .foregroundStyle(Palette.ink3)
          .frame(width: 52, height: 52)
          .hairlineCard(radius: 16)
          .padding(.bottom, 14)

        title
          .font(Typography.scaled(17, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)

        if let description {
          description
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 272)
            .padding(.top, 6)
        }

        action
          .padding(.top, 16)
      }
      .padding(.top, 76)
      .padding(.bottom, 48)
      .padding(.horizontal, 20)

      if let footnote {
        footnote
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .padding(.top, 12)
          .padding(.bottom, 8)
      }
    }
    .frame(maxWidth: .infinity)
  }
}

extension BotDetailEmptyStage where Action == EmptyView {
  init(icon: ImageResource, title: Text, description: Text? = nil, footnote: Text? = nil) {
    self.init(icon: icon, title: title, description: description, footnote: footnote) {
      EmptyView()
    }
  }
}
