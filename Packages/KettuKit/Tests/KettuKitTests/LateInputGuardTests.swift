import Foundation
import Testing

@testable import KettuKit

@Suite("Late keyboard input after a send")
struct LateInputGuardTests {
  private let sent = "我现在没有办法去处理这个，因为我现在人没有在家，然后那你就用用 GitHub action 去打包吧"

  /// A box's guard, held by reference since `#expect` calls nothing that changes a value.
  private final class Box {
    var late = LateInputGuard()

    func drops(_ text: String, at now: TimeInterval) -> Bool {
      late.drops(text, at: now)
    }
  }

  private func watching(_ text: String) -> Box {
    let box = Box()
    box.late.emptied(of: text, at: 0)
    return box
  }

  @Test("Drops the keyboard's tidied copy, cut short or whole, however often it comes")
  func dropsTidiedCopy() {
    let late = watching(sent)
    #expect(late.drops("我现在没有办法去处理这个，因为我现在人没有在家，那你就用 GitHub Action", at: 1.8))
    #expect(late.drops("我现在没有办法去处理这个，因为我现在人没有在家，那你就用 GitHub Action 去打包吧。", at: 2.4))
    let english = watching("um so can you check the build and tell me what broke")
    #expect(english.drops("So, can you check the build and tell me what broke?", at: 0.4))
  }

  @Test("Drops a copy that comes in pieces, down to its last letter and mark")
  func dropsPieces() {
    let late = watching(sent)
    #expect(!late.drops("我现在没有", at: 0.5))
    #expect(late.drops("我现在没有办法去处理这个，", at: 0.6))
    #expect(late.drops("因为我现在人没有在家，", at: 0.7))
    #expect(late.drops("吧", at: 0.8))
    #expect(late.drops("。", at: 0.9))
  }

  @Test("Drops a short message only when it comes back whole and at once")
  func shortMessages() {
    let whole = watching("不等")
    #expect(whole.drops("不等。", at: 1))
    let typed = watching("yes")
    #expect(!typed.drops("y", at: 0.3))
    #expect(!typed.drops("ye", at: 0.4))
    #expect(!typed.drops("yes", at: 0.5))
    let key = watching("1")
    #expect(!key.drops("1", at: 0.5))
  }

  @Test("Keeps what the user types or says next")
  func keepsTheUsersOwn() {
    // The same opening words, typed letter by letter faster than most.
    let typed = watching("Can you check the tests")
    let next = "Can you check the build"
    for end in 1...next.count { #expect(!typed.drops(String(next.prefix(end)), at: Double(end) * 0.1)) }

    let other = watching(sent)
    #expect(!other.drops("帮我看一下今天的构建为什么失败了", at: 0.5))
    #expect(!other.drops(sent, at: 0.6))

    // Said on after the send: the copy is in it, and so are new words.
    let more = watching(sent)
    #expect(!more.drops(sent + "，另外把今天的版本说明也一起写好发给我看", at: 0.5))
  }

  @Test("Watches for a moment only, and again when the app or the keyboard comes and goes")
  func watchesForAMoment() {
    let over = watching(sent)
    #expect(!over.drops(sent, at: 3.1))

    let away = watching(sent)
    away.late.hold()
    #expect(away.drops(sent, at: 60))

    let back = watching(sent)
    back.late.hold()
    back.late.renew(at: 60)
    #expect(back.drops(sent, at: 62))

    let later = watching(sent)
    later.late.hold()
    later.late.renew(at: 60)
    #expect(!later.drops(sent, at: 64))
  }

  @Test("Stops once a failed send puts its message back, or the user pastes")
  func stopsWhenFilled() {
    let late = watching(sent)
    late.late.stop()
    #expect(!late.drops(sent, at: 0.5))
    let never = Box()
    never.late.renew(at: 0)
    #expect(!never.drops(sent, at: 0.5))
  }

  @Test("A draft that went is off the disk without waiting for the next gathered write")
  func removesDraftAtOnce() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-draft-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DraftStore(folder: folder, delay: 600)
    await store.saveAndFlush(SessionDraft(text: sent), for: "s", on: "h")
    // A store of its own reads only the disk, as the next launch does.
    #expect(DraftStore(folder: folder).draft("s", on: "h")?.text == sent)
    store.save(SessionDraft(text: ""), for: "s", on: "h")
    for _ in 0..<200 where DraftStore(folder: folder).draft("s", on: "h") != nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(DraftStore(folder: folder).draft("s", on: "h") == nil)
  }
}
