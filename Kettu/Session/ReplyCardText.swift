import KettuKit
import SwiftUI

/// A card of a reply as its title over its table, with what it adds in small text below.
struct ReplyCardText: View {
  let card: ReplyCard
  var font: Font?
  var projectPath: String?
  var pr: PullRequestRef?
  var onReply: ((String) -> Void)?
  var selectsText = true

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      MarkdownText(
        markdown: card.markdown(note: false), font: font, projectPath: projectPath, pr: pr, onReply: onReply,
        selectsText: selectsText, streaming: !card.done)
      if card.type == "app" { small(Text("Open on your computer to use this.")) }
      if let note = card.note { small(Text(verbatim: note)) }
    }
  }

  private func small(_ text: Text) -> some View {
    text
      .threadFont(13, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .fixedSize(horizontal: false, vertical: true)
  }
}
