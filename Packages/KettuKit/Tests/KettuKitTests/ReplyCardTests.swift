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
}
