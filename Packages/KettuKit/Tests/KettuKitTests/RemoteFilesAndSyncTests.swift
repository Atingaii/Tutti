import Foundation
import Testing

@testable import KettuKit

@Suite("Remote files, Host FS and Cloud Sync types")
struct RemoteFilesAndSyncTests {
  @Test("Decodes document media kind instead of falling back to other (#102)")
  func documentMediaKind() throws {
    let json = Data(#"{"name":"paper.pdf","kind":"document","mimeType":"application/pdf","size":2048}"#.utf8)
    let media = try JSONDecoder().decode(MediaFile.self, from: json)
    #expect(media.kind == .document)
    #expect(media.name == "paper.pdf")
    #expect(FilePath.isDocument("docs/paper.pdf"))
    #expect(FilePath.isDocument("report.docx"))
    #expect(!FilePath.isDocument("main.swift"))
  }

  @Test("Parses file.read and file.archive payloads")
  func rawReadAndArchive() throws {
    let raw = try RawFileRead(
      json: [
        "kind": "granted",
        "name": "data.bin",
        "size": 100,
        "offset": 10,
        "length": 4,
        "bytes": .bytes(Data("test".utf8)),
      ])
    guard case .granted(let name, let size, let offset, let length, let bytes) = raw else {
      Issue.record("Expected granted raw file read")
      return
    }
    #expect(name == "data.bin")
    #expect(size == 100)
    #expect(offset == 10)
    #expect(length == 4)
    #expect(bytes == Data("test".utf8))

    #expect(try RawFileRead(json: ["kind": "is_directory"]) == .isDirectory)

    let archive = try FileArchiveResult(
      json: [
        "kind": "granted",
        "name": "src.zip",
        "fileCount": 3,
        "totalBytes": 512,
        "bytes": .bytes(Data([0x50, 0x4B, 0x03, 0x04])),
      ])
    guard case .granted(let zipName, let count, let total, let zipBytes) = archive else {
      Issue.record("Expected granted archive")
      return
    }
    #expect(zipName == "src.zip")
    #expect(count == 3)
    #expect(total == 512)
    #expect(zipBytes.count == 4)
  }

  @Test("Decodes fs.* entries and HostAdmin sync/forwards/inbox events")
  func hostFsAndAdminEvents() throws {
    let dirEntry = HostFsEntry(name: "link", path: "/tmp/link", kind: "symlink", targetKind: "dir")
    #expect(dirEntry.isDirectory)
    let fileEntry = HostFsEntry(name: "a.txt", path: "/tmp/a.txt", kind: "file", size: 12)
    #expect(!fileEntry.isDirectory)

    let patch = HostSettingsPatch()
      .allowUserForwards(true)
      .allowLanForwards(false)
      .inboxRequireConfirm(true)
    #expect(patch.json["remote"]?["allowUserForwards"] == .bool(true))
    #expect(patch.json["remote"]?["allowLanForwards"] == .bool(false))
    #expect(patch.json["remote"]?["inbox"]?["requireConfirm"] == .bool(true))

    let syncEvent = HostAdminEvent(
      json: [
        "type": "sync.changed",
        "state": [
          "enabled": true,
          "status": "idle",
          "plan": "free",
          "cloudOff": false,
          "keyInitialized": true,
          "vaultGeneration": 1,
          "objectCount": 14,
          "syncedDomainCount": 12,
          "usedBytes": 1024,
          "quotaBytes": 1_073_741_824,
          "coreDomains": ["settings": true, "memory": true, "secrets": true],
          "optionalDomains": ["modelProviders": true],
          "backendId": "own-relay",
          "availableBackends": [
            ["id": "own-relay", "name": "Self-hosted Relay", "kind": "own-relay", "requiresPro": false]
          ],
          "relayPushEnabled": true,
          "autoTrustPairedKeyHandoff": true,
          "requireExecutableGate": false,
          "onlinePeers": [],
        ],
      ])
    guard case .syncChanged(let state) = syncEvent else {
      Issue.record("Expected syncChanged event")
      return
    }
    #expect(state.enabled)
    #expect(state.plan == "free")
    #expect(state.backendId == "own-relay")
    #expect(state.effectiveAutoTrustHandoff)
    #expect(!state.effectiveRequireExecutableGate)
  }
}
