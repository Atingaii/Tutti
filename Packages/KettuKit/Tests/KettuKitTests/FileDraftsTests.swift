import Foundation
import Testing

@testable import KettuKit

struct FileDraftsTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: "file-drafts-\(UUID().uuidString)")

  /// Whether any file under the folder holds the words.
  private func onDisk(_ words: String) -> Bool {
    let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    while let url = files?.nextObject() as? URL {
      if let data = try? Data(contentsOf: url), String(decoding: data, as: UTF8.self).contains(words) { return true }
    }
    return false
  }

  @Test func unsavedTextComesBackAfterARestartWithTheVersionItStartedFrom() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DraftStore(folder: folder, delay: 60)
    FileDrafts().keep(
      FileDraft(text: "mine", version: "v1"), saved: "theirs", path: "a.swift", in: "/p", on: "h", store: store)
    await store.flushAndWait()

    let read = FileDrafts().draft("a.swift", in: "/p", on: "h", store: DraftStore(folder: folder))
    #expect(read == FileDraft(text: "mine", version: "v1"))
    #expect(FileDrafts().draft("a.swift", in: "/other", on: "h", store: store) == nil)
    #expect(FileDrafts().draft("a.swift", in: "/p", on: "other", store: store) == nil)
  }

  @Test(.timeLimit(.minutes(1))) func keptTextIsWrittenWithoutWaitingForTheStore() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DraftStore(folder: folder, delay: 60)
    FileDrafts().keep(
      FileDraft(text: "typed", version: "v1"), saved: "old", path: "a", in: "/p", on: "h", store: store)
    // Nothing flushes the store: the write has to start by itself.
    for _ in 0..<500 where !onDisk("typed") { try await Task.sleep(for: .milliseconds(10)) }
    #expect(onDisk("typed"))
    _ = store
  }

  @Test func aDraftBeingWrittenIsStillRead() {
    defer { try? FileManager.default.removeItem(at: folder) }
    let drafts = FileDrafts()
    let store = DraftStore(folder: folder, delay: 60)
    for round in 0..<200 {
      let draft = FileDraft(text: "typed \(round)", version: "v1")
      drafts.keep(draft, saved: "old", path: "a", in: "/p", on: "h", store: store)
      #expect(drafts.draft("a", in: "/p", on: "h", store: store) == draft)
    }
  }

  @Test func textThatIsTheSavedOneAgainLeavesNoDraft() {
    let drafts = FileDrafts()
    let store = DraftStore(folder: folder, delay: 60)
    defer { try? FileManager.default.removeItem(at: folder) }
    drafts.keep(FileDraft(text: "edit", version: "v1"), saved: "old", path: "a", in: "/p", on: "h", store: store)
    drafts.keep(FileDraft(text: "old", version: "v1"), saved: "old", path: "a", in: "/p", on: "h", store: store)
    #expect(drafts.draft("a", in: "/p", on: "h", store: store) == nil)
  }

  @Test func aDraftTheFileAlreadyHoldsIsDroppedOnReading() async {
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = DraftStore(folder: folder, delay: 60)
    let drafts = FileDrafts()
    drafts.keep(FileDraft(text: "mine", version: "v1"), saved: "old", path: "a", in: "/p", on: "h", store: store)
    #expect(drafts.unsaved("a", in: "/p", on: "h", current: "other", store: store)?.text == "mine")
    #expect(drafts.unsaved("a", in: "/p", on: "h", current: "mine", store: store) == nil)
    await store.flushAndWait()
    #expect(FileDrafts().draft("a", in: "/p", on: "h", store: DraftStore(folder: folder)) == nil)
  }

  @Test func discardingRemovesIt() {
    let drafts = FileDrafts()
    drafts.keep(FileDraft(text: "edit", version: "v1"), saved: "old", path: "a", in: "/p", on: "h", store: nil)
    drafts.remove("a", in: "/p", on: "h", store: nil)
    #expect(drafts.draft("a", in: "/p", on: "h", store: nil) == nil)
  }

  @Test func savingRemovesTheSentTextAndKeepsWhatWasTypedSince() {
    let drafts = FileDrafts()
    drafts.keep(FileDraft(text: "sent", version: "v1"), saved: "old", path: "a", in: "/p", on: "h", store: nil)
    drafts.saved("sent", version: "v2", path: "a", in: "/p", on: "h", store: nil)
    #expect(drafts.draft("a", in: "/p", on: "h", store: nil) == nil)

    drafts.keep(
      FileDraft(text: "sent and more", version: "v2"), saved: "sent", path: "a", in: "/p", on: "h", store: nil)
    drafts.saved("sent", version: "v3", path: "a", in: "/p", on: "h", store: nil)
    #expect(drafts.draft("a", in: "/p", on: "h", store: nil) == FileDraft(text: "sent and more", version: "v3"))
  }

  @Test func aFileWithSecretsIsNeverWritten() async {
    defer { try? FileManager.default.removeItem(at: folder) }
    let drafts = FileDrafts()
    let store = DraftStore(folder: folder, delay: 60)
    drafts.keep(
      FileDraft(text: "API_KEY=hunter2", version: "v1"), saved: "", path: "web/.env.local", in: "/p", on: "h",
      store: store)
    await store.flushAndWait()
    #expect(drafts.draft("web/.env.local", in: "/p", on: "h", store: store)?.text == "API_KEY=hunter2")
    #expect(!onDisk("hunter2"))
    #expect(FileDrafts().draft("web/.env.local", in: "/p", on: "h", store: store) == nil)
    drafts.removeAll()
    #expect(drafts.draft("web/.env.local", in: "/p", on: "h", store: store) == nil)
  }

  @Test func secretFilesAreToldByTheirPaths() {
    for path in [
      ".env", "a/.env.production", "prod.env", ".npmrc", "keys/server.pem", "deploy.key", ".ssh/config",
      "home/.aws/credentials", "id_ed25519", "config/secrets.yaml", "client_secret.json", "terraform.tfvars",
    ] {
      #expect(FileDrafts.holdsSecrets(path), "\(path)")
    }
    for path in ["README.md", "src/environment.ts", "TokenParser.swift", "docs/passwords.md", "keyboard.swift"] {
      #expect(!FileDrafts.holdsSecrets(path), "\(path)")
    }
  }
}
