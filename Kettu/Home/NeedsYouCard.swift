import KettuKit
import SwiftUI

/// Needs you as one card: the open request with what it asks and its answers, the others as
/// two-line rows under it, one tap opening another; answering one opens the next. The Routines
/// pages show it for a routine's run that waits.
struct NeedsYouCard: View {
  let items: [NeedItem]
  /// The request open, by id; the newest when nil or once it is answered.
  @Binding var openId: String?
  let asks: PendingAsks
  let views: TaskViews

  var body: some View {
    let open = items.first { $0.id == openId } ?? items.first
    VStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
        let isOpen = item.id == open?.id
        NeedRow(item: item, open: isOpen, asks: asks, view: view(item)) {
          withAnimation(.smooth(duration: 0.32)) { openId = item.id }
        }
        .overlay(alignment: .top) {
          if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 54) }
        }
      }
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    .padding(.horizontal, 8)
    .padding(.top, 8)
  }

  private func view(_ item: NeedItem) -> TaskView? {
    if case .task(let task) = item.kind { return views.view(item.host, task.id) }
    return nil
  }
}

/// One request on the card: open, its head with the facts and then what it asks with the answers;
/// folded, the title and one line saying what it asks.
private struct NeedRow: View {
  let item: NeedItem
  let open: Bool
  let asks: PendingAsks
  let view: TaskView?
  let choose: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: open ? openTarget : choose) {
        NeedHead(item: item, open: open, asks: asks, view: view)
      }
      .buttonStyle(RowPressStyle())
      .accessibilityHint(open ? Text("Opens the session") : Text("Shows this request"))
      if open {
        NeedBody(item: item, asks: asks, view: view, open: openTarget)
          .padding(.horizontal, 12)
          .padding(.bottom, 13)
          .disabled(!item.host.state.isConnected)
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .clipped()
  }

  private func openTarget() {
    item.open(in: app, regular: splitCanDockColumns)
  }
}
