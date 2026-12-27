import KettuKit
import SwiftUI

/// A card of a reply as its title over its table (or native gallery for `ui gallery`), with what it
/// adds in small text below.
struct ReplyCardText: View {
  let card: ReplyCard
  var font: Font?
  var projectPath: String?
  var pr: PullRequestRef?
  var onReply: ((String) -> Void)?
  var selectsText = true
  var sessionModel: SessionModel?

  var body: some View {
    if let sessionModel, shouldRenderGallery(for: sessionModel) {
      ReplyGalleryCard(card: card, model: sessionModel, projectPath: resolvedProjectPath(for: sessionModel))
    } else {
      VStack(alignment: .leading, spacing: 8) {
        MarkdownText(
          markdown: card.markdown(note: false), font: font, projectPath: projectPath, pr: pr, onReply: onReply,
          selectsText: selectsText, streaming: !card.done)
        if card.type == "app" { small(Text("Open on your computer to use this.")) }
        if let note = card.note { small(Text(verbatim: note)) }
      }
    }
  }

  private func resolvedProjectPath(for model: SessionModel) -> String? {
    model.folder ?? model.projectPath ?? model.session?.projectPath ?? projectPath
  }

  private func shouldRenderGallery(for model: SessionModel) -> Bool {
    guard card.type == "gallery" else { return false }
    let items = card.galleryItems
    if items.isEmpty {
      return !card.done
    }
    if resolvedProjectPath(for: model) != nil {
      return true
    }
    return items.contains { ReplyGalleryCard.webURL(for: $0.path) != nil }
  }

  private func small(_ text: Text) -> some View {
    text
      .threadFont(13, relativeTo: .footnote)
      .foregroundStyle(Palette.threadMuted)
      .fixedSize(horizontal: false, vertical: true)
  }
}
