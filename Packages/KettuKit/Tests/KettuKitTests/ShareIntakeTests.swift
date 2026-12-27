import Foundation
import Testing

@testable import KettuKit

struct ShareIntakeTests {
  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "kettu-share-intake-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func makeSparseFile(size: Int, named name: String, in dir: URL) throws -> URL {
    let url = dir.appending(path: name)
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: UInt64(size))
    return url
  }

  @Test func oversizedFileAndImageAreRejectedBeforeCopying() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let staging = root.appending(path: "staging")
    let bigFile = try makeSparseFile(size: ShareIntakeLimit.maxFileBytes + 1, named: "archive.zip", in: root)
    let bigImage = try makeSparseFile(size: ShareIntakeLimit.maxFileBytes + 1, named: "panorama.png", in: root)

    let fileOutcome = try ShareIntake.stageFile(from: bigFile, into: staging)
    let imageOutcome = try ShareIntake.stageFile(from: bigImage, into: staging)

    #expect(fileOutcome == .tooLarge(name: "archive.zip"))
    #expect(imageOutcome == .tooLarge(name: "panorama.png"))
    // Neither oversized file nor oversized image creates or copies anything into the staging folder.
    #expect(!FileManager.default.fileExists(atPath: staging.path))
  }

  @Test func fileAtExactLimitStagesSuccessfully() throws {
    let root = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let staging = root.appending(path: "staging")
    let exact = try makeSparseFile(size: 1024, named: "photo.jpg", in: root)

    let outcome = try ShareIntake.stageFile(from: exact, into: staging, maxBytes: 1024)
    guard case .staged(let stagedURL) = outcome else {
      Issue.record("Expected staged outcome at exact byte limit")
      return
    }
    #expect(stagedURL.lastPathComponent == "photo.jpg")
    #expect(FileManager.default.fileExists(atPath: stagedURL.path))
    #expect(AttachmentFile.fileSize(at: stagedURL) == 1024)
  }

  @Test func trackerEnforcesSharedAttachmentCapAndReportsSkippedCounts() {
    var tracker = ShareIntakeTracker(maxAttachments: 20)

    // Oversized item does not consume an attachment slot.
    let firstReserved = tracker.reserveSlotOrSkipOverLimit()
    #expect(firstReserved)
    tracker.recordTooLarge(name: "huge.png")
    #expect(tracker.attachedCount == 0)
    #expect(tracker.tooLargeNames == ["huge.png"])
    #expect(tracker.skippedForLimitCount == 0)

    // Mix of images and files up to the shared 20-attachment cap.
    for _ in 0..<20 {
      let reserved = tracker.reserveSlotOrSkipOverLimit()
      #expect(reserved)
      tracker.recordAttached()
    }
    #expect(tracker.attachedCount == 20)
    #expect(!tracker.hasAttachmentRoom)

    // Excess items are skipped before loading/copying.
    for _ in 0..<5 {
      let reserved = tracker.reserveSlotOrSkipOverLimit()
      #expect(!reserved)
    }
    #expect(tracker.skippedForLimitCount == 5)
    #expect(tracker.attachedCount == 20)
  }
}
