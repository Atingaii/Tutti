import Foundation
import KettuKit
import Testing
import UniformTypeIdentifiers

struct SensitiveClipboardTests {
  @Test func defaultLifetimeIsSixtySeconds() {
    #expect(SensitiveClipboard.lifetime == 60)
  }

  @Test func payloadMarksLocalOnlyAndSetsSixtySecondExpiration() {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let prepared = SensitiveClipboard.payload("whsec_example_value", now: now)

    #expect(prepared.items == [[UTType.utf8PlainText.identifier: "whsec_example_value"]])
    #expect(prepared.options.localOnly)
    #expect(prepared.options.expirationDate == now.addingTimeInterval(60))
  }

  @Test func writeForwardsPlainTextItemAndOptionsToSink() {
    let now = Date(timeIntervalSince1970: 1_760_000_500)
    var capturedItems: [[String: Any]] = []
    var capturedOptions: SensitiveClipboard.WriteOptions?

    SensitiveClipboard.write("7KQ2", now: now) { items, options in
      capturedItems = items
      capturedOptions = options
    }

    #expect(capturedItems.count == 1)
    #expect(capturedItems.first?[UTType.utf8PlainText.identifier] as? String == "7KQ2")
    #expect(
      capturedOptions == SensitiveClipboard.WriteOptions(localOnly: true, expirationDate: now.addingTimeInterval(60)))
  }

  @Test func nonPositiveLifetimeClampsToOneSecondMinimum() {
    let now = Date(timeIntervalSince1970: 1_760_001_000)
    let zero = SensitiveClipboard.payload("secret", now: now, lifetime: 0)
    let negative = SensitiveClipboard.payload("secret", now: now, lifetime: -15)

    #expect(zero.options.localOnly)
    #expect(zero.options.expirationDate == now.addingTimeInterval(1))
    #expect(negative.options.expirationDate == now.addingTimeInterval(1))
  }
}
