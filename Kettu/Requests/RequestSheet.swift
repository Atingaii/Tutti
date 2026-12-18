import KettuKit
import SwiftUI

/// The requests the bar holds, one page each: who asks and what, answered as in the session's
/// dock. A sideways swipe or the pager moves between them; answering one goes on to the next, and
/// the sheet closes once none is left. Open session (or the Bot, for a Bot's work) is at the foot.
struct RequestSheet: View {
  @Environment(AppModel.self) private var app
  /// The request shown, by id; the one at `place` once it has gone.
  @State private var shownId: String?
  /// Where the request shown was, so the one after it takes its place once it is answered.
  @State private var place = 0
  /// Which way the last turn went, for the page's slide.
  @State private var forward = true

  var body: some View {
    let store = app.requests
    let items = store.sheetItems(in: app)
    let index = items.firstIndex { $0.id == shownId } ?? min(place, max(items.count - 1, 0))
    let item = items.indices.contains(index) ? items[index] : nil
    FittedSheet {
      SheetHeader(title: Text("Needs you")) {
        if items.count > 1 {
          DockPager(index: index, count: items.count) { turn($0, in: items, from: index) }
            .font(Typography.scaled(15, relativeTo: .subheadline))
        }
      }
    } content: {
      VStack(spacing: 0) {
        if let item {
          page(item)
            .id(item.id)
            .transition(
              .asymmetric(
                insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                removal: .opacity))
        }
      }
      .padding(.horizontal, 8)
      .padding(.bottom, 8)
      .animation(.smooth(duration: 0.3), value: item?.id)
      .simultaneousGesture(swipe(in: items, from: index), including: items.count > 1 ? .all : .subviews)
    }
    .onChange(of: items.map(\.id), initial: true) { _, ids in
      guard !ids.isEmpty else {
        store.sheet = false
        return
      }
      if let target = store.initialItemId {
        store.initialItemId = nil
        if let targetIndex = ids.firstIndex(of: target) {
          shownId = target
          place = targetIndex
          return
        }
      }
      if let shownId, ids.contains(shownId) {
        place = ids.firstIndex(of: shownId) ?? place
      } else {
        // The one shown was answered: the one after it, or the last, takes its place.
        let next = min(place, ids.count - 1)
        forward = true
        shownId = ids[next]
        place = next
      }
    }
    // A request's own button can open its task or document; the sheet gives way to it.
    .onChange(of: app.navigationMarker) { old, now in
      if old != now { store.sheet = false }
    }
    .onDisappear {
      store.initialItemId = nil
      store.sheetFilter = nil
    }
    .task(id: lastMessageKey(item)) {
      guard let item, let sessionId = item.sessionId, case .permission = item.ask(store.asks) else { return }
      await store.asks.loadLastAgentMessage(for: item.host, sessionId: sessionId, changedAt: item.changedAt)
    }
  }

  private func lastMessageKey(_ item: NeedItem?) -> String? {
    guard let item, let sessionId = item.sessionId, case .permission = item.ask(app.requests.asks) else { return nil }
    return "\(item.host.id)/\(sessionId)/\(item.changedAt)/\(item.host.state.isConnected)"
  }

  private func lastAgentMessage(for item: NeedItem) -> String? {
    guard let sessionId = item.sessionId, case .permission = item.ask(app.requests.asks) else { return nil }
    return app.requests.asks.lastAgentMessage(item.host, sessionId)
      ?? app.overview.reply(hostId: item.host.id, sessionId: sessionId)
  }

  private func page(_ item: NeedItem) -> some View {
    let store = app.requests
    let view = store.view(item)
    let footer = openWords(item)
    return VStack(alignment: .leading, spacing: 0) {
      NeedHead(item: item, open: true, asks: store.asks, view: view)
      NeedBody(
        item: item, asks: store.asks, view: view, openBelow: footer != nil, full: true,
        lastAgentMessage: lastAgentMessage(for: item)
      ) {
        open(item)
      }
      .padding(.horizontal, 12)
      .disabled(!item.host.state.isConnected)
      if let footer {
        Button {
          open(item)
        } label: {
          HStack(spacing: 4) {
            footer
            Image(icon: .chevronRight).font(Typography.icon(13, .semibold))
          }
          .font(Typography.button)
          .foregroundStyle(Palette.primaryInk)
          .frame(maxWidth: .infinity, minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
      }
    }
  }

  /// Open session, or Open and the Bot's name for a Bot's work; a task opens from its own button.
  private func openWords(_ item: NeedItem) -> Text? {
    switch item.kind {
    case .session:
      if let bot = item.bot(in: app) { return Text("Open \(bot.name)") }
      return Text("Open session")
    case .run: return Text("Open run")
    case .task: return nil
    }
  }

  private func open(_ item: NeedItem) {
    app.requests.sheet = false
    item.open(in: app, regular: app.regular)
  }

  private func turn(_ delta: Int, in items: [NeedItem], from index: Int) {
    guard !items.isEmpty else { return }
    let next = (index + delta + items.count) % items.count
    forward = delta > 0
    shownId = items[next].id
    place = next
  }

  /// A sideways swipe moves to the request before or after, as in the session's dock.
  private func swipe(in items: [NeedItem], from index: Int) -> some Gesture {
    DragGesture(minimumDistance: 24).onEnded { value in
      guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
      let delta = value.translation.width < 0 ? 1 : -1
      guard items.indices.contains(index + delta) else { return }
      turn(delta, in: items, from: index)
    }
  }
}
