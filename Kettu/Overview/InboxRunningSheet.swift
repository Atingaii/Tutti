import KettuKit
import SwiftUI

/// Native `.sheet` presenting active work across all computers (`g15-inbox-running.png`),
/// grouped into **Needs you** first and **Running** second.
struct InboxRunningSheet: View {
  let items: [RunningNowItem]
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var sizeClass

  private var needsYouItems: [RunningNowItem] {
    items.filter { $0.group == .needsYou }
  }

  private var runningItems: [RunningNowItem] {
    items.filter { $0.group == .running }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if items.isEmpty {
        emptyState
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            if !needsYouItems.isEmpty {
              sectionHeader(LocalizedStringResource("Inbox group: Needs you", defaultValue: "Needs you"))
              ForEach(Array(needsYouItems.enumerated()), id: \.element.id) { index, item in
                if index > 0 { InboxRowDivider(leading: 56) }
                row(item)
              }
            }
            if !runningItems.isEmpty {
              sectionHeader(LocalizedStringResource("Running", defaultValue: "Running"))
                .padding(.top, needsYouItems.isEmpty ? 0 : 8)
              ForEach(Array(runningItems.enumerated()), id: \.element.id) { index, item in
                if index > 0 { InboxRowDivider(leading: 56) }
                row(item)
              }
            }
            Color.clear.frame(height: 24)
          }
        }
      }
    }
    .background(Palette.app)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .presentationBackground(Palette.app)
  }

  private var header: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Running now")
          .font(Typography.scaled(20, .semibold, relativeTo: .title3))
          .foregroundStyle(Palette.ink)
        subtitleText
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
      }
      Spacer(minLength: 0)
      GlassButton(.close, label: "Close") { dismiss() }
        .scaleEffect(0.88)
        .frame(width: 36, height: 36)
    }
    .padding(.horizontal, 20)
    .padding(.top, 20)
    .padding(.bottom, 8)
  }

  private var subtitleText: Text {
    let runningCount = runningItems.count
    let waitingCount = needsYouItems.count
    if runningCount > 0 && waitingCount > 0 {
      return Text("\(runningCount) running · \(waitingCount) need you")
    } else if waitingCount > 0 {
      return Text("\(waitingCount) need you")
    } else if runningCount > 0 {
      return Text("\(runningCount) running")
    }
    return Text("Nothing running right now")
  }

  private func sectionHeader(_ title: LocalizedStringResource) -> some View {
    Text(title)
      .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, 10)
      .padding(.bottom, 4)
      .accessibilityAddTraits(.isHeader)
  }

  private func row(_ item: RunningNowItem) -> some View {
    Button {
      dismiss()
      item.open(in: app, regular: sizeClass == .regular)
    } label: {
      HStack(spacing: 12) {
        TaskRing(states: item.ringStates, size: 24, line: 2.6)
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: item.title)
            .font(Typography.scaled(16, .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          HStack(spacing: 5) {
            if let bot = item.bot {
              BotAvatarView(
                avatar: bot.avatar,
                size: 13,
                host: item.host,
                botId: bot.id,
                fallbackName: item.botFallbackName ?? bot.name
              )
              .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else if let agentId = item.agentId {
              AgentMark(agentId, size: 12)
            }
            Text(verbatim: item.subtitleSubject)
              .lineLimit(1)
              .layoutPriority(1)
            Text(verbatim: "·")
            HostIcon(item.host.info, size: 11, relativeTo: .caption2)
              .fixedSize()
            Text(verbatim: item.host.displayName)
              .lineLimit(1)
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
        }
        Spacer(minLength: 8)
        if item.group == .needsYou {
          InboxTagPill(
            text: String(localized: LocalizedStringResource("Inbox pill: Needs you", defaultValue: "Needs you")),
            tone: .wait
          )
        } else if let progress = item.stepProgressText {
          Text(verbatim: progress)
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
            .fixedSize()
        }
        Image(icon: .chevronRight)
          .font(Typography.icon(15))
          .foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 8)
      .frame(minHeight: 58)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
    .opacity(item.host.isOffline ? 0.45 : 1)
  }

  private var emptyState: some View {
    VStack(spacing: 8) {
      Text("Nothing running right now")
        .font(Typography.scaled(16, .medium, relativeTo: .callout))
        .foregroundStyle(Palette.ink2)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(32)
  }
}
