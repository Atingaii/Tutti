import KettuKit
import SwiftUI

/// One of a Bot's top-level pages — Tasks, Memory, or Files — opened directly from its card or link.
struct BotWorkPage: View {
  let host: HostModel
  let botId: String
  var tab: BotPanelRoute.Tab = .tasks

  @State private var opened: BotSidebarRoute?
  @State private var addingMemory = false
  @State private var importingFile = false

  private var online: Bool { host.state.isConnected }

  var body: some View {
    if let bot = host.bot(botId), bot.isExternal {
      ExternalJobsView(host: host, bot: bot)
        .background(Palette.app.ignoresSafeArea())
        .kettuNavigationTitle(Text("Handed to it")) {
          BotNavSubtitle(bot: bot, host: host, ground: Palette.app)
        }
        .navigationBarTitleDisplayMode(.inline)
    } else if let bot = host.bot(botId) {
      Group {
        switch tab {
        case .tasks: BotTasksView(host: host, bot: bot) { opened = $0 }
        case .memory: BotMemoryView(host: host, bot: bot, addingMemory: $addingMemory)
        case .space:
          BotSpaceView(host: host, bot: bot, importingFile: $importingFile) { opened = .spaceFile($0) }
        }
      }
      .background(Palette.app.ignoresSafeArea())
      .kettuNavigationTitle(Text(tab.title)) {
        BotNavSubtitle(bot: bot, host: host, ground: Palette.app)
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { bar }
      .navigationDestination(item: $opened) { route in
        switch route {
        case .task(let id): BotTaskDetailView(host: host, bot: bot, requestId: id)
        case .doneIssues: BotWorkRecordView(host: host, bot: bot, week: true)
        case .workRecord: BotWorkRecordView(host: host, bot: bot)
        case .memoryEntry(let id): BotMemoryEntryView(host: host, bot: bot, entryId: id)
        case .spaceFile(let entry): BotSpaceFilePreview(host: host, bot: bot, entry: entry)
        }
      }
    } else {
      BotMissing()
    }
  }

  @ToolbarContentBuilder private var bar: some ToolbarContent {
    switch tab {
    case .tasks:
      ToolbarItem(placement: .topBarTrailing) {
        bar("Work record", .history) { opened = .workRecord }
      }
    case .memory:
      if HostMemory.of(host).canWrite(.bot) {
        ToolbarItem(placement: .topBarTrailing) {
          bar("Add memory", .plus) { addingMemory = true }.disabled(!online)
        }
      }
    case .space:
      ToolbarItem(placement: .topBarTrailing) {
        bar("Add file", .plus) { importingFile = true }.disabled(!online)
      }
    }
  }

  private func bar(_ name: LocalizedStringKey, _ icon: ImageResource, action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(icon: icon) }.accessibilityLabel(name)
  }
}

// MARK: - Rows

extension View {
  /// The plain list of Tasks, Memory and Files: rows on the page itself, without cards or lines.
  func botList() -> some View {
    listStyle(.plain)
      .scrollContentBackground(.hidden)
      .background(Palette.app)
      .environment(\.defaultMinListRowHeight, 1)
      .scrollDismissesKeyboard(.interactively)
  }

  /// A row of that list.
  func botRow(top: CGFloat = 8, bottom: CGFloat = 8) -> some View {
    listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets(top: top, leading: 20, bottom: bottom, trailing: 20))
      .listRowBackground(Color.clear)
  }
}

/// A group's name and count over its rows, with a note or a button after them.
struct BotListHeader<Tail: View>: View {
  let title: Text
  let count: Int
  var warm = false
  @ViewBuilder var tail: Tail

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      title.font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
        .foregroundStyle(warm ? Palette.att : Palette.ink)
        .accessibilityAddTraits(.isHeader)
      if count > 0 {
        Text(count, format: .number).monospacedDigit().foregroundStyle(warm ? Palette.att : Palette.ink3)
      }
      Spacer(minLength: 8)
      tail.foregroundStyle(Palette.ink3)
    }
    .font(Typography.scaled(14, relativeTo: .subheadline))
    .botRow(top: 16, bottom: 4)
  }
}

extension BotListHeader where Tail == EmptyView {
  init(title: Text, count: Int, warm: Bool = false) {
    self.init(title: title, count: count, warm: warm) { EmptyView() }
  }
}

/// The square a row starts with: white with a ring for what someone works on, gray for the rest.
struct BotRowTile<Mark: View>: View {
  var raised = false
  @ViewBuilder let mark: Mark

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    mark
      .foregroundStyle(Palette.iconInk)
      .frame(width: 32, height: 32)
      .background {
        if raised { Color.clear.raised(.card, in: shape) } else { shape.fill(Palette.subtle) }
      }
      .accessibilityHidden(true)
  }
}

/// A row of that list: its square, its name, up to three lines under it and what follows.
struct BotListRow<Tile: View, Lines: View>: View {
  let title: String
  var time: String?
  @ViewBuilder let tile: Tile
  @ViewBuilder let lines: Lines

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      tile
      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: title)
            .font(Typography.scaled(15.5, .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
          if let time {
            Text(verbatim: time).font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
              .monospacedDigit()
          }
        }
        lines
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
      }
      .padding(.top, 1)
    }
    .contentShape(Rectangle())
  }
}

/// What waits for the user, on the attention tint: its square, words and answers.
struct BotWaitCard<Tile: View, Content: View>: View {
  @ViewBuilder let tile: Tile
  @ViewBuilder let content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    HStack(alignment: .top, spacing: 12) {
      tile
      VStack(alignment: .leading, spacing: 4) { content }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 1)
    }
    .padding(12)
    .background(Palette.attTint.opacity(0.5), in: shape)
    .overlay { shape.strokeBorder(Palette.attRing, lineWidth: 1) }
    .padding(.horizontal, -8)
    .botRow(top: 5, bottom: 5)
  }
}

/// The last line of a list, under a rule: a count at the left and where it belongs at the right.
struct BotListFooter<Tail: View>: View {
  let text: Text
  @ViewBuilder let tail: Tail

  var body: some View {
    HStack(spacing: 8) {
      text.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
      tail
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.top, 14)
    .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 1) }
    .botRow(top: 14, bottom: 20)
  }
}

/// An empty list: what goes here and what puts it there.
struct BotDetailEmptyStage<Action: View>: View {
  let icon: ImageResource
  let title: Text
  var description: Text?
  var footnote: Text?
  @ViewBuilder var action: Action

  var body: some View {
    VStack(spacing: 0) {
      Image(icon: icon)
        .font(Typography.icon(24))
        .foregroundStyle(Palette.ink3)
        .padding(.bottom, 12)
        .accessibilityHidden(true)
      title
        .font(Typography.scaled(17, .semibold, relativeTo: .headline))
        .foregroundStyle(Palette.ink)
      if let description {
        description
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .frame(maxWidth: 290)
          .padding(.top, 5)
      }
      action.padding(.top, 16)
      if let footnote {
        footnote.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).padding(.top, 20)
      }
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 20)
    .padding(.top, 88)
    .padding(.bottom, 40)
    .frame(maxWidth: .infinity)
  }
}

extension BotDetailEmptyStage where Action == EmptyView {
  init(icon: ImageResource, title: Text, description: Text? = nil, footnote: Text? = nil) {
    self.init(icon: icon, title: title, description: description, footnote: footnote) { EmptyView() }
  }
}
