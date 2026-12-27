import Foundation
import Testing

@testable import KettuKit

@Suite("Bots' pictures kept on this device")
struct BotAvatarCacheTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: "avatars-\(UUID().uuidString)")

  /// How many files are kept. A test's process on a Mac may write protected files but not read them.
  private var kept: Int {
    let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
    return (files?.allObjects as? [URL] ?? []).count {
      (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
  }

  private func cache(files: [String]) -> DeviceCache {
    let cache = DeviceCache(folder: folder)
    for file in files { cache.save(avatar: Data("picture".utf8), as: file, of: "bot", on: "mac") }
    cache.flushNow()
    return cache
  }

  @Test func aChangedAvatarLeavesOnlyTheFilesItUses() {
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = cache(files: ["avatar-idle.webp", "avatar-working.webp"])
    #expect(kept == 2)
    cache.removeAvatars(of: "bot", on: "other")
    cache.removeAvatars(of: "bot", on: "mac", except: ["avatar-idle.webp"])
    cache.flushNow()
    #expect(kept == 1)
    cache.removeAvatars(of: "bot", on: "mac")
    cache.flushNow()
    #expect(kept == 0)
  }

  @Test func removingTheHostRemovesItsPictures() {
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = cache(files: ["avatar.png"])
    #expect(kept == 1)
    cache.remove("mac")
    #expect(kept == 0)
  }

  @Test func onlyANameWithTheContentsDigestIsNeverOutOfDate() {
    #expect(BotAvatar.isNamedByContent("avatar.0123456789ab.png"))
    #expect(BotAvatar.isNamedByContent("avatar-needs_you.abcdef012345.svg"))
    for file in ["avatar.png", "avatar-idle.webp", "avatar.v2.png", "avatar.0123456789xy.png", ""] {
      #expect(!BotAvatar.isNamedByContent(file))
    }
  }

  /// A read that crosses a change brings the new picture for the old name, which would then show
  /// whenever the Bot went back to the old one.
  @Test func anotherPictureIsNotKeptUnderANameWithADigest() {
    let data = Data("picture".utf8)
    #expect(BotAvatar.isContent(data, of: "avatar.2cea274d0bed.png"))
    #expect(!BotAvatar.isContent(Data("other".utf8), of: "avatar.2cea274d0bed.png"))
    #expect(BotAvatar.isContent(Data("other".utf8), of: "avatar.png"))
  }
}
