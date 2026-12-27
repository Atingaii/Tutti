import KettuKit
import SwiftUI

/// Everything that waits for the user on every computer, one at a time over the page it was opened
/// from: who asks and where, then the same card and answers as the session itself. The chevron or a
/// sideways swipe looks at the next without answering this one; answering one brings the next, and
/// the drawer goes once none is left. At its foot is the way to what does not wait for an answer.
struct NeedDrawer: View {
  @Environment(AppModel.self) private var app
  @Environment(\.putAway) private var putAway
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The request shown, by id; the one at `place` once it has gone.
  @State private var shownId: String?
  /// The request the user last turned to, by its `answersId`.
  @State private var chosenId: String?
  /// Where the request shown was, so the one after it takes its place once it is answered.
  @State private var place = 0
  /// Which way the last turn went, for the page's slide.
  @State private var forward = true

  var body: some View {
    let store = app.requests
    let items = store.items(in: app)
    let index = items.firstIndex { $0.id == shownId } ?? min(place, max(items.count - 1, 0))
    let item = items.indices.contains(index) ? items[index] : nil
    let answersId = item.map { $0.answersId(store.view($0)) }
    VStack(spacing: 0) {
      DrawerBar(title: items.count > 1 ? Text("\(index + 1) of \(items.count)") : Text("Needs you")) {
        if items.count > 1 {
          GlassButton(.chevronRight, label: "Shows the next request") { turn(1, in: items, from: index) }
        }
      }
      if let toast = app.toast, toast.id == store.goneNote {
        Banner(icon: .info) { Text(verbatim: toast.message).fixedSize(horizontal: false, vertical: true) }
          .padding(.horizontal, 20)
          .padding(.bottom, 10)
          .transition(.opacity)
      }
      VStack(spacing: 0) {
        if let item {
          page(item)
            .id(item.id)
            .transition(
              reduceMotion
                ? .identity
                : .asymmetric(
                  insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                  removal: .opacity))
        }
      }
      .padding(.horizontal, 20)
      .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: item?.id)
      .holdsAnswers(
        answersId, chosen: chosenId,
        answeredHere: { store.asks.answeredHere(itemId: $0, now: answersId.map { [$0] } ?? []) }
      ) {
        item.map { InboxCopy.blockingTitle(for: $0, asks: store.asks, view: store.view($0)) }
      }
      .simultaneousGesture(swipe(in: items, from: index), including: items.count > 1 ? .all : .subviews)
      foot
    }
    .padding(.bottom, 6)
    .drawerHeight(.fit, fill: Palette.panel)
    .onChange(of: items.map(\.id), initial: true) { _, ids in
      guard !ids.isEmpty else {
        putAway()
        return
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
    // A request's own button can open its task or document; the drawer gives way to it.
    .onChange(of: app.navigationMarker) { old, now in
      if old != now { putAway() }
    }
  }

  private func page(_ item: NeedItem) -> some View {
    let store = app.requests
    let view = store.view(item)
    return VStack(alignment: .leading, spacing: 8) {
      Button {
        open(item)
      } label: {
        NeedHead(item: item, open: true, asks: store.asks, view: view)
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text("Opens the session"))
      NeedBody(item: item, asks: store.asks, view: view) { open(item) }
        .disabled(!item.host.state.isConnected)
    }
  }

  /// What agents posted to look at and what runs now, on the page that lists them.
  @ViewBuilder private var foot: some View {
    let posted = app.agentInbox.openMessages().count
    let running = RunningNowItem.items(in: app).count { $0.group == .running }
    if posted > 0 || running > 0 {
      Button {
        putAway()
        app.open(.overview)
      } label: {
        HStack(spacing: 4) {
          OverviewCounts(posted: posted, running: running)
          Image(icon: .chevronRight).font(Typography.icon(11))
        }
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.horizontal, 20) }
      .padding(.top, 6)
    }
  }

  private func open(_ item: NeedItem) {
    putAway()
    item.open(in: app, regular: app.usesSplitSelection)
  }

  private func turn(_ delta: Int, in items: [NeedItem], from index: Int) {
    guard !items.isEmpty else { return }
    let next = (index + delta + items.count) % items.count
    forward = delta > 0
    shownId = items[next].id
    chosenId = items[next].answersId(app.requests.view(items[next]))
    place = next
  }

  /// A sideways swipe looks at the request before or after; it never answers one.
  private func swipe(in items: [NeedItem], from index: Int) -> some Gesture {
    DragGesture(minimumDistance: 24).onEnded { value in
      guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
      let delta = value.translation.width < 0 ? 1 : -1
      guard items.indices.contains(index + delta) else { return }
      turn(delta, in: items, from: index)
    }
  }
}

/// "3 to look at · 7 running", or the one there is.
struct OverviewCounts: View {
  let posted: Int
  let running: Int

  var body: some View {
    Group {
      if posted > 0, running > 0 {
        Text("\(Text("\(posted) to look at")) · \(Text("\(running) running"))")
      } else if posted > 0 {
        Text("\(posted) to look at")
      } else {
        Text("\(running) running")
      }
    }
    .monospacedDigit()
  }
}
