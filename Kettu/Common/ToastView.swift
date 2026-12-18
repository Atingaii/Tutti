import SwiftUI

/// The kit's toast (`.toast`): a dark pill with an optional icon, what happened and an optional
/// action in bold white.
struct ToastPill: View {
  var icon: ImageResource?
  var iconTint: Color = Palette.toastInk
  let text: Text
  var actionTitle: Text?
  var action: (() -> Void)?

  var body: some View {
    HStack(spacing: 9) {
      if let icon { Image(icon: icon).font(Typography.icon(17)).foregroundStyle(iconTint) }
      text
        .font(Typography.scaled(14.5, relativeTo: .subheadline))
        .foregroundStyle(Palette.toastInk)
        .lineLimit(2)
        .truncationMode(.middle)
      if let actionTitle, let action {
        Button(action: action) {
          actionTitle.font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline)).foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .padding(.leading, 6)
      }
    }
    .padding(.horizontal, 16)
    .frame(minHeight: 44)
    .background(Palette.toast, in: Capsule())
    .shadow(color: Color(hex: 0x0A1018).opacity(0.5), radius: 15, y: 12)
    .padding(.horizontal, 24)
  }
}

/// The app's toast: what happened and Undo, or the action it names; it leaves by itself after a
/// few seconds.
struct ToastView: View {
  let toast: Toast
  let close: () -> Void

  private var action: Text { toast.action.map { Text(verbatim: $0) } ?? Text("Undo") }

  var body: some View {
    ToastPill(text: Text(toast.message), actionTitle: action) {
      toast.undo()
      close()
    }
    .accessibilityElement(children: .combine)
    .accessibilityAction(named: action) {
      toast.undo()
      close()
    }
    .task {
      AccessibilityNotification.Announcement(toast.message).post()
      try? await Task.sleep(for: .seconds(toast.seconds))
      close()
    }
  }
}
