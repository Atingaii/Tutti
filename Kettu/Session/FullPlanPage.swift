import SwiftUI

/// The whole plan as a page of paper, the agent's Markdown as written, with Copy in the bar. The
/// answer stays on the card in the thread, so the foot points back to it.
struct FullPlanPage: View {
  let markdown: String
  let title: String
  var subtitle: String?
  @Environment(\.dismiss) private var dismiss
  @State private var copied = false

  var body: some View {
    NavigationStack {
      ScrollView {
        MarkdownText(markdown: markdown, font: .system(size: 15))
          .padding(.horizontal, 22)
          .padding(.top, 6)
          .padding(.bottom, 30)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .background(Palette.planPaper)
      .kettuScrollEdgeSoftTop()
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .principal) {
          VStack(spacing: 1) {
            Text(verbatim: title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
            if let subtitle {
              Text(verbatim: subtitle).font(.caption).foregroundStyle(Palette.ink3)
            }
          }
          .lineLimit(1)
          .modifier(TitleGround(color: Palette.planPaper))
        }
        ToolbarItem(placement: .topBarLeading) {
          Button {
            dismiss()
          } label: {
            Image(icon: .chevronLeft)
          }
          .accessibilityLabel("Back to the card")
        }
        .kettuSharedBackgroundHidden()
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            UIPasteboard.general.string = markdown
            copied = true
          } label: {
            Image(icon: copied ? .check : .copy)
          }
          .accessibilityLabel(copied ? "Copied" : "Copy the plan")
        }
        .kettuSharedBackgroundHidden()
      }
      .safeAreaInset(edge: .bottom) {
        HStack(spacing: 8) {
          Text("Answer on the card in the session")
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity, alignment: .leading)
          Button("Back to the card") { dismiss() }
            .buttonStyle(RequestButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(Palette.app)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
      }
      .ignoresSafeArea(.keyboard, edges: .bottom)
    }
    .foregroundStyle(Palette.ink)
  }
}
