import Foundation
import Testing

@testable import KettuKit

@Suite struct DraftPutBackTests {
  private func item(_ id: String) throws -> SessionDraft.Item {
    let json = #"{"id":"\#(id)","type":"image","name":"Image 1","mimeType":"image/png","size":1}"#
    return SessionDraft.Item(attachment: try JSONDecoder().decode(Attachment.self, from: Data(json.utf8)))
  }

  private func pending(_ text: String) -> PendingSend? {
    PendingSend(scope: "bot", message: PendingSend.message(text: text), options: "")
      .failed(with: HostRequestError(code: "timeout", message: ""))
  }

  @Test func unsentGoesAheadOfWhatWasWrittenSince() throws {
    var draft = SessionDraft(text: "next", items: [try item("new")])
    let sent = pending("first")
    draft.putBack(text: "first", items: [try item("old")], pending: sent)
    #expect(draft.text == "first\nnext")
    #expect(draft.items.map(\.attachment.id) == ["old", "new"])
    #expect(draft.pending == sent)
  }

  @Test func anEmptyDraftIsTheMessageAsItWasAndKeepsItsRequestId() throws {
    var draft = SessionDraft(text: "")
    let sent = try #require(pending("first"))
    draft.putBack(text: "first", items: [], pending: sent)
    #expect(draft.text == "first")
    let again = PendingSend.next(
      after: draft.pending, scope: "bot", message: PendingSend.message(text: draft.text), options: "")
    #expect(again.requestId == sent.requestId)
  }

  @Test func aMergedDraftIsSentAsANewMessage() throws {
    var draft = SessionDraft(text: "next")
    let sent = try #require(pending("first"))
    draft.putBack(text: "first", items: [], pending: sent)
    let merged = PendingSend.next(
      after: draft.pending, scope: "bot", message: PendingSend.message(text: draft.text), options: "")
    #expect(merged.requestId != sent.requestId)
  }

  @Test func attachmentsAloneLeaveTheTextAndARefusalKeepsAnEarlierWaitingSend() throws {
    let waiting = pending("next")
    var draft = SessionDraft(text: "next", items: [try item("same")], pending: waiting)
    draft.putBack(text: "", items: [try item("same")], pending: nil)
    #expect(draft.text == "next")
    #expect(draft.items.map(\.attachment.id) == ["same"])
    #expect(draft.pending == waiting)
  }
}
