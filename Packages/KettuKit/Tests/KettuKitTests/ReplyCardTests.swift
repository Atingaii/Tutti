import Foundation
import Testing

@testable import KettuKit

@Suite("Cards of a reply as tables")
struct ReplyCardTests {
  /// What the desktop makes of every sample card, whole and while it is written, and of whole
  /// replies with cards in them.
  private struct Samples: Decodable {
    struct Card: Decodable {
      let name: String
      let source: String
      let done: Bool
      let plain: String
    }
    struct Reply: Decodable {
      let markdown: String
      let plain: String
    }
    let cards: [Card]
    let replies: [Reply]
  }

  private static func samples() throws -> Samples {
    let url = try #require(
      Bundle.module.url(forResource: "reply-cards", withExtension: "json", subdirectory: "Resources"))
    return try JSONDecoder().decode(Samples.self, from: Data(contentsOf: url))
  }

  @Test("Reads each card as the desktop does, whole and while it is written")
  func readsCards() throws {
    for card in try Self.samples().cards {
      let read = ReplyCard(name: ReplyCard.name(meta: card.name), source: card.source, done: card.done)
      #expect(read.markdown() == card.plain, "\(card.name), done \(card.done): \(card.source)")
    }
  }

  @Test("Takes the cards out of a reply, and leaves other fences alone")
  func readsReplies() throws {
    for reply in try Self.samples().replies {
      #expect(ReplyCard.plain(reply.markdown) == reply.plain)
    }
  }

  @Test("Preserves consecutive numeric filenames in streamed and complete galleries")
  func numericGalleryPaths() {
    let source = "| File | Caption |\n|---|---|\n| 1.png | First |\n| 2.png | Second |\n"
    for done in [false, true] {
      let card = ReplyCard(name: "gallery", source: done ? source : source + "| 3.p", done: done)
      #expect(card.galleryItems.map(\.path) == ["1.png", "2.png"])
    }
  }

  @Test("Extracts gallery items from ui gallery cards and unwraps backticks, links, and angle brackets")
  func galleryItemsExtraction() {
    let source = """
      title: Sidebar verification
      note: Captured on macOS
      | File | Caption | Size | Note |
      |---|---|---|---|
      | /Users/alice/shots/sidebar-12797-light.png | Light sidebar | 272×820 | 2x |
      | `shots/sidebar-dark.png` | Dark sidebar | 272×820 | |
      | ![Preview](</Users/alice/My Shots/home (1).png> "Home") | Home screen | | Desktop |
      | [Mobile shot](/Users/alice/Bob's Shots/phone.webp) | Phone | 390×844 | |
      | https://example.com/demo.png | Hosted demo | | |
      |   | Missing path row | 100 | |
      | ![]( ) | Empty link row | | |
      | `  ` | Empty code row | | |
      """
    let card = ReplyCard(name: "gallery", source: source, done: true)
    #expect(card.title == "Sidebar verification")
    #expect(card.note == "Captured on macOS")
    #expect(
      card.galleryItems == [
        ReplyCard.GalleryItem(
          path: "/Users/alice/shots/sidebar-12797-light.png", caption: "Light sidebar", detail: "272×820 · 2x"),
        ReplyCard.GalleryItem(path: "shots/sidebar-dark.png", caption: "Dark sidebar", detail: "272×820"),
        ReplyCard.GalleryItem(path: "/Users/alice/My Shots/home (1).png", caption: "Home screen", detail: "Desktop"),
        ReplyCard.GalleryItem(path: "/Users/alice/Bob's Shots/phone.webp", caption: "Phone", detail: "390×844"),
        ReplyCard.GalleryItem(path: "https://example.com/demo.png", caption: "Hosted demo", detail: ""),
      ])
  }

  @Test("Returns no gallery items for non-gallery cards and handles partial streaming rows")
  func galleryItemsNonGalleryAndStreaming() {
    let filesCard = ReplyCard(
      name: "files",
      source: """
        | Path | Note |
        |---|---|
        | shots/home.png | Added |
        """,
      done: true)
    #expect(filesCard.galleryItems.isEmpty)

    let streamingCard = ReplyCard(
      name: "gallery",
      source: """
        title: Loading screens
        | File | Caption |
        |---|---|
        | shots/first.png | First screen |
        | shots/second.pn
        """,
      done: false)
    #expect(streamingCard.galleryItems == [ReplyCard.GalleryItem(path: "shots/first.png", caption: "First screen")])
  }

  @Test("Extracts gallery paths from raw markdown while ignoring nested code fences")
  func galleryPathsInRawMarkdown() {
    let markdown = """
      Real gallery:

      ```ui gallery
      title: Real
      | File | Caption |
      |---|---|
      | /Users/alice/My Shots/a.png | A |
      | `[B](shots/b.png)` | B |
      ```

      ````markdown
      ```ui gallery
      | File | Caption |
      |---|---|
      | shots/nested-example.png | Should be ignored |
      ```
      ````

      ~~~ui gallery
      | File | Caption |
      |---|---|
      | shots/tilde.webp | Tilde fence |
      ~~~
      """
    #expect(
      ReplyCard.galleryPaths(in: markdown) == [
        "/Users/alice/My Shots/a.png",
        "shots/b.png",
        "shots/tilde.webp",
      ])
  }
}
