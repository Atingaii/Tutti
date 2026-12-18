import KettuKit
import SwiftUI

/// The tray on the keyboard that comments on a passage of a reply: the passage, two lines at most
/// beside a bar, then the note. Add keeps it for the next message, Add and send sends it now with
/// the draft; Cancel or a swipe down closes it, and the composer's own draft stays as it was.
struct ReplyBox: View {
  let model: SessionModel
  let quote: String
  let agentName: String
  @State private var text = ""
  @State private var focused = false
  @State private var drag: CGFloat = 0
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.kettuProtectedSurface) private var protectedSurface

  private var ready: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.cachedAt == nil }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(quote)
        .font(.system(size: 13.5))
        .foregroundStyle(Palette.ink3)
        .lineSpacing(1.5)
        .lineLimit(2)
        .padding(.leading, 10)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.lineStrong).frame(width: 2) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .accessibilityLabel(Text("Commenting on: \(quote)"))
      let radii = Palette.radii(dark: colorScheme == .dark, protected: protectedSurface)
      PlainTextEditor(
        placeholder: "Comment for \(agentName)", text: $text, lines: 1...5, isFocused: $focused, style: .callout
      )
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .background {
        let cardShape = RoundedRectangle(cornerRadius: radii.composerCard, style: .continuous)
        cardShape.fill(Palette.composerCard)
        ThemeBackgroundLayer(region: .composer).clipShape(cardShape)
      }
      .overlay(
        RoundedRectangle(cornerRadius: radii.composerCard, style: .continuous)
          .strokeBorder(focused ? Palette.control : Palette.line, lineWidth: focused ? 1.5 : 0.5)
      )
      .padding(.horizontal, 6)
      HStack(spacing: 8) {
        Button("Cancel") { model.replyQuote = nil }
          .buttonStyle(.plain)
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 12)
          .frame(minHeight: 40)
        Spacer(minLength: 0)
        Button("Add and send") { model.addComment(text, send: true) }
          .buttonStyle(.secondary(.small))
          .disabled(!ready)
        Button("Add") { model.addComment(text, send: false) }
          .buttonStyle(.primary(.small))
          .disabled(!ready)
      }
      .font(.system(size: 15))
      .padding(.horizontal, 6)
      .padding(.bottom, 8)
    }
    .background(
      Palette.tray,
      in: RoundedRectangle(
        cornerRadius: Palette.radii(dark: colorScheme == .dark, protected: protectedSurface).composerTray,
        style: .continuous)
    )
    .overlay(
      RoundedRectangle(
        cornerRadius: Palette.radii(dark: colorScheme == .dark, protected: protectedSurface).composerTray,
        style: .continuous
      ).strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
    )
    .padding(.horizontal, 8)
    .padding(.bottom, 2)
    .offset(y: max(0, drag))
    .gesture(
      DragGesture(minimumDistance: 10)
        .onChanged { drag = $0.translation.height }
        .onEnded { value in
          if value.translation.height > 50 {
            model.replyQuote = nil
          }
          withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { drag = 0 }
        }
    )
    .onAppear { focused = true }
  }
}
