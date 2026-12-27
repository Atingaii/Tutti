import KettuKit
import SwiftUI

// Everything that comes up over a session from its bar, one at a time: the tools around it, its
// outline, side chat and info, and what its title's menu asks more about. They share a presenter,
// so going from the tools to the outline changes what the open drawer holds instead of closing one
// and opening another.

/// What is open over the session.
enum SessionDrawer: Identifiable {
  case tools, board, subSessions, outline, branches, export, delegate, viewers, info, sideChat
  case fork(ForkChoiceTarget)
  case removeWorktree(SessionSummary)
  case pullRequest(PullRequestTarget)
  case plugin(PluginLinkTarget)
  case edit(EditFromFacts)
  case audio(AudioSource)

  var id: String {
    switch self {
    case .tools: "tools"
    case .board: "board"
    case .subSessions: "subSessions"
    case .outline: "outline"
    case .branches: "branches"
    case .export: "export"
    case .delegate: "delegate"
    case .viewers: "viewers"
    case .info: "info"
    case .sideChat: "sideChat"
    case .fork(let target): "fork:\(target.id)"
    case .removeWorktree(let summary): "worktree:\(summary.id)"
    case .pullRequest(let target): "pr:\(target.id)"
    case .plugin(let target): "plugin:\(target.id)"
    case .edit(let facts): "edit:\(facts.id)"
    case .audio(let source): "audio:\(source.name)"
    }
  }
}

/// A drawer's head where the title needs a quiet line under it: both at the start, what the drawer
/// offers and the round close button at the end.
struct DrawerHead<Trail: View>: View {
  let title: Text
  var note: Text?
  /// Where the drawer was before, for a page that took its place.
  var back: (() -> Void)?
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 10) {
      if let back {
        Button(action: back) {
          RoundIcon(icon: .back, size: 32).frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(-6)
        .accessibilityLabel("Back")
      }
      VStack(alignment: .leading, spacing: 1) {
        title.font(Typography.navTitle).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
        if let note { note.font(Typography.facts).foregroundStyle(Palette.ink3) }
      }
      .lineLimit(1)
      Spacer(minLength: 0)
      trail
      DrawerClose()
    }
    .padding(.leading, back == nil ? 20 : 16)
    .padding(.trailing, 16)
    .padding(.top, 20)
    .padding(.bottom, 12)
    .frame(minHeight: 64)
  }
}

extension DrawerHead where Trail == EmptyView {
  init(title: Text, note: Text? = nil, back: (() -> Void)? = nil) {
    self.init(title: title, note: note, back: back) { EmptyView() }
  }
}

/// The round close button of a drawer.
struct DrawerClose: View {
  @Environment(\.putAway) private var putAway

  var body: some View {
    Button(action: putAway) {
      RoundIcon(icon: .close, size: 32).frame(width: 44, height: 44).contentShape(Circle())
    }
    .buttonStyle(.plain)
    .padding(-6)
    .accessibilityLabel("Close")
  }
}

/// A drawer's card of rows, with the hairlines the rows put between themselves.
struct DrawerCard<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) { content }
      .hairlineCard()
      .padding(.horizontal, 16)
  }
}

/// The line between two rows of a `DrawerCard`, starting where their names do.
struct DrawerLine: View {
  var inset: CGFloat = 48

  var body: some View {
    Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, inset)
  }
}

/// A row of a `DrawerCard`: an icon, a name, what it holds now and a chevron.
struct DrawerRow<Trail: View>: View {
  let icon: ImageResource
  let title: Text
  var chevron = true
  let action: () -> Void
  @ViewBuilder var trail: Trail

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 22)
        title.font(Typography.body).foregroundStyle(Palette.ink).lineLimit(1)
        Spacer(minLength: 8)
        trail.font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3).lineLimit(1)
        if chevron { Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint) }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
  }
}

/// Presents the session's drawers. It sits under the bar with no size of its own, which is where a
/// card hangs from beside a split layout.
struct SessionDrawers: View {
  let model: SessionModel
  let app: AppModel
  let outline: SessionOutline
  let track: OutlineTrack
  let panelSummary: PanelSummary
  let viewers: [SessionViewer]?
  @Binding var drawer: SessionDrawer?
  @Binding var nativeBranchCount: Int?
  @Binding var toast: MarketToast?
  let messageTime: (String) -> Double?
  let reveal: (String, Int?) -> Void
  let openWorkbench: (WorkbenchPanel) -> Void

  var body: some View {
    let shown = current
    Color.clear
      .frame(width: 1, height: 1)
      .drawer(
        item: Binding(
          get: { shown },
          set: { if $0 == nil { clear() } })
      ) { content($0) }
      .accessibilityHidden(shown == nil)
  }

  /// The drawer asked for here, or the one something in the thread or the composer asked for.
  private var current: SessionDrawer? {
    if let drawer { return drawer }
    if model.infoOpen { return .info }
    if model.sideChatOpen { return .sideChat }
    return model.pendingEditFacts.map(SessionDrawer.edit)
  }

  private func clear() {
    drawer = nil
    model.infoOpen = false
    model.sideChatOpen = false
    model.pendingEditFacts = nil
  }

  @ViewBuilder private func content(_ item: SessionDrawer) -> some View {
    switch item {
    case .tools:
      SessionToolsDrawer(
        session: model, summary: panelSummary,
        openPanel: openWorkbench,
        open: { drawer = $0 },
        openMarketplace: { app.open(.marketplace(hostId: model.host.id, tab: .plugins)) }
      )
    case .board: BoardDrawer(session: model)
    case .subSessions: SubSessionsDrawer(session: model)
    case .outline:
      SessionOutlineSheet(
        rows: outline.rows,
        currentEntryId: track.position()?.entryId ?? outline.rows.last?.entryId,
        messageTime: messageTime,
        jump: { row in reveal(row.entryId, outline.pos(of: row.entryId)) },
        copiedPrompt: { toast = MarketToast(text: String(localized: "Copied prompt"), ok: true) }
      )
    case .branches:
      SessionBranchesSheet(model: model) { result in
        nativeBranchCount = result.nodes.count
        toast = MarketToast(text: String(localized: "Switched branch"), ok: true)
        Task { await model.load() }
      }
    case .export: SessionExportSheet(model: model)
    case .delegate: SessionDelegateSheet(model: model) { app.open(.session($0)) }
    case .viewers:
      ViewersDrawer(
        host: model.host, viewers: viewers ?? [],
        worktree: model.summary.flatMap { summary in
          summary.worktree.flatMap { _ in summary.branch }.map { ($0, panelSummary.changedFiles) }
        },
        pr: model.summary?.pr,
        openChanges: { openWorkbench(.changes) },
        openPR: { drawer = .pullRequest(PullRequestTarget(url: $0.url)) }
      )
    case .info:
      if model.session?.origin == .subagent {
        SubagentInfoSheet(session: model)
      } else {
        ContextSheet(session: model)
      }
    case .sideChat: SideChatSheet(model: model)
    case .fork(let target): ForkChoiceSheet(model: model, target: target) { model.forked = $0 }
    case .removeWorktree(let summary):
      WorktreeRemovalSheet(
        question: .session(summary, host: model.host) { toast = MarketToast(text: $0, ok: true) })
    case .pullRequest(let target): PullRequestSheet(host: model.host, target: target)
    case .plugin(let target): PluginLinkSheet(host: model.host, target: target)
    case .edit(let facts): EditFromHereSheet(model: model, facts: facts)
    case .audio(let source): AudioDrawer(host: model.host, source: source)
    }
  }
}

/// A sound a reply links to, with its player.
private struct AudioDrawer: View {
  let host: HostModel
  let source: AudioSource

  var body: some View {
    VStack(spacing: 0) {
      DrawerHead(title: Text(verbatim: source.name))
      AudioClipView(source: source, host: host)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
    }
    .drawerHeight(.fit)
  }
}
