import SwiftUI

/// 已归档会话只读底部栏：替代输入框，同时提供删除与一键恢复操作。
struct ArchivedBar: View {
  let model: SessionModel
  /// 触发永久删除二次确认；未提供时（如静态预览画廊）仅显示恢复按钮。
  var onDelete: (() -> Void)? = nil

  var body: some View {
    let connected = model.host.state.isConnected
    NoComposerBar(icon: .archive) {
      Text("Archived \u{00B7} read-only")
    } action: {
      HStack(spacing: 6) {
        if let onDelete {
          Button(action: onDelete) {
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            Image(icon: .trash)
              .font(Typography.icon(15.5))
              .foregroundStyle(Palette.danger)
              .frame(width: 32, height: 30)
              .background(Palette.dangerTint, in: shape)
              .overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
              .contentShape(shape)
          }
          .buttonStyle(.plain)
          .disabled(!connected)
          .opacity(connected ? 1 : 0.45)
          .accessibilityLabel(Text("Delete"))
        }
        Button("Restore") { model.host.unarchive(model.id) }
          .buttonStyle(.primary(.small))
          .disabled(!connected)
      }
    }
  }
}
