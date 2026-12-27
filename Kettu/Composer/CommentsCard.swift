import KettuKit
import SwiftUI

/// The comments on passages waiting in the composer, numbered, each removable; they go with the
/// message below it.
struct CommentsCard: View {
  let model: SessionModel

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("\(model.comments.count) comments · sent with your message below")
          .font(.system(size: 13))
          .foregroundStyle(Palette.ink3)
        Spacer(minLength: 8)
        Button("Remove all") { withAnimation(.easeOut(duration: 0.18)) { model.comments = [] } }
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(Palette.primaryInk)
          .buttonStyle(.plain)
      }
      .padding(.bottom, 6)
      ForEach(Array(model.comments.enumerated()), id: \.element.id) { index, comment in
        if index > 0 { Divider() }
        row(index + 1, comment)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(Palette.control.opacity(0.08), in: shape)
    .overlay(shape.strokeBorder(Palette.control.opacity(0.22), lineWidth: 0.5))
  }

  private func row(_ number: Int, _ comment: PassageComment) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Text(number, format: .number)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(Palette.primaryInk)
        .frame(width: 20, height: 20)
        .background(Palette.card, in: Circle())
        .overlay(Circle().strokeBorder(Palette.control.opacity(0.3), lineWidth: 0.5))
        .padding(.top, 2)
      VStack(alignment: .leading, spacing: 2) {
        Text(comment.passage)
          .font(.system(size: 13))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .padding(.leading, 8)
          .overlay(alignment: .leading) { Rectangle().fill(Palette.lineStrong).frame(width: 2) }
        Text(comment.note).font(.system(size: 15)).foregroundStyle(Palette.ink).lineLimit(3)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        withAnimation(.easeOut(duration: 0.18)) { model.comments.removeAll { $0.id == comment.id } }
      } label: {
        Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
          .frame(width: 28, height: 28).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Remove comment \(number)")
    }
    .padding(.vertical, 6)
    .accessibilityElement(children: .combine)
  }
}
