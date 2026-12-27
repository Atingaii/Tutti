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
        "archiveName": "my-folder.zip",
        "entryCount": 5,
        "bytes": .bytes(Data([0x50, 0x4B, 0x03, 0x04])),
      ])
    guard case .granted(let zipName, let count, let total, let zipBytes) = archive else {
      Issue.record("Expected granted archive")
      return
    }
    #expect(zipName == "my-folder.zip")
    #expect(count == 5)
    #expect(total == 4)
    #expect(zipBytes.count == 4)
  }

  @Test("Serializes archiveName in file.archive requests and parses archiveName with fallbacks")
  func fileArchiveProtocolContract() async throws {
    let zipData = Data([0x50, 0x4B, 0x03, 0x04])
    let channel = CallRecorder([
      "file.archive": [
        "kind": "granted",
        "archiveName": "my-folder.zip",
        "entryCount": 7,
        "bytes": .bytes(zipData),
      ]
    ])
    let client = HostClient(channel: channel)

    let result = try await client.archiveFiles(
      paths: ["src/my-folder"], projectPath: "/workspace/repo", archiveName: "my-folder.zip")
    #expect(channel.last?.method == "file.archive")
    #expect(
      channel.last?.params
        == [
          "paths": ["src/my-folder"],
          "projectPath": "/workspace/repo",
          "archiveName": "my-folder.zip",
        ])
    #expect(channel.last?.params["name"] == nil)
    #expect(
      result
        == .granted(
          archiveName: "my-folder.zip",
          entryCount: 7,
          totalBytes: zipData.count,
          bytes: zipData))

    _ = try await client.archiveFiles(paths: ["/tmp/folder"], archiveName: "   ")
    #expect(channel.last?.params == ["paths": ["/tmp/folder"]])

    // Prefers host protocol fields (`archiveName`, `entryCount`) over legacy (`name`, `fileCount`).
    let preferred = try FileArchiveResult(
      json: [
        "kind": "granted",
        "archiveName": "preferred.zip",
        "name": "legacy.zip",
        "entryCount": 9,
        "fileCount": 3,
        "totalBytes": 512,
        "bytes": .bytes(zipData),
      ])
    #expect(
      preferred
        == .granted(
          archiveName: "preferred.zip",
          entryCount: 9,
          totalBytes: 512,
          bytes: zipData))

    // Falls back to legacy `name` and `fileCount` when `archiveName` / `entryCount` are absent or blank.
    let legacyOnly = try FileArchiveResult(
      json: [
        "kind": "granted",
        "name": "legacy-only.zip",
        "fileCount": 2,
        "totalBytes": 256,
        "bytes": .bytes(zipData),
      ])
    #expect(
      legacyOnly
        == .granted(
          archiveName: "legacy-only.zip",
          entryCount: 2,
          totalBytes: 256,
          bytes: zipData))

    let blankArchiveNameFallback = try FileArchiveResult(
      json: [
        "kind": "granted",
        "archiveName": "   ",
        "name": "src.zip",
        "fileCount": 3,
        "totalBytes": 512,
        "bytes": .bytes(zipData),
      ])
    #expect(
      blankArchiveNameFallback
        == .granted(
          archiveName: "src.zip",
          entryCount: 3,
          totalBytes: 512,
          bytes: zipData))

    // Falls back to default `"archive.zip"` and `bytes.count` when metadata fields are omitted.
    let defaultFallback = try FileArchiveResult(
      json: [
        "kind": "granted",
        "bytes": .bytes(zipData),
      ])
    #expect(
      defaultFallback
        == .granted(
          archiveName: "archive.zip",
          entryCount: 0,
          totalBytes: zipData.count,
          bytes: zipData))

    #expect(try FileArchiveResult(json: ["kind": "not_found"]) == .notFound)
    #expect(try FileArchiveResult(json: ["kind": "forbidden"]) == .forbidden)
    #expect(try FileArchiveResult(json: ["kind": "busy"]) == .unsupported(kind: "busy"))
    #expect(throws: HostRequestError.self) {
      _ = try FileArchiveResult(json: ["kind": "granted", "archiveName": "broken.zip"])
    }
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

  @Test("Decodes forwards.status, forwards.listPorts, and inbox.status payloads matching Kettu v0.1.99/dev")
  func forwardsAndInboxHostWireDecoding() throws {
    // Shape from KettuAI/Kettu src/shared/remote/user-forwards.ts (same in v0.1.99 and dev).
    let forwardsEvent = HostAdminEvent(
      json: [
        "type": "forwards.changed",
        "status": [
          "enabled": true,
          "activeTunnels": [
            [
              "id": "tun-1",
              "deviceId": "dev-1",
              "deviceName": "Phone",
              "host": "127.0.0.1",
              "port": 5173,
              "via": "direct",
              "relayLabel": .null,
              "openedAt": 1_700_000_000_000.0,
            ]
          ],
        ],
      ])
    guard case .forwardsChanged(let forwards) = forwardsEvent else {
      Issue.record("Expected forwardsChanged event")
      return
    }
    #expect(forwards.enabled)
    #expect(forwards.activeTunnels.count == 1)
    #expect(forwards.activeTunnels[0].id == "tun-1")
    #expect(forwards.activeTunnels[0].host == "127.0.0.1")
    #expect(forwards.activeTunnels[0].port == 5173)
    #expect(forwards.activeTunnels[0].via == "direct")
    #expect(forwards.activeTunnels[0].relayLabel == nil)

    // Missing optional fields do not fail the whole decode.
    let minimalForwards = try JSONDecoder().decode(UserForwardsStatus.self, from: Data("{}".utf8))
    #expect(!minimalForwards.enabled)
    #expect(minimalForwards.activeTunnels.isEmpty)

    let minimalTunnel = try JSONDecoder().decode(
      ActiveUserForwardTunnel.self, from: Data(#"{"id":"tun-2","host":"::1","port":8080}"#.utf8))
    #expect(minimalTunnel.id == "tun-2")
    #expect(minimalTunnel.host == "::1")
    #expect(minimalTunnel.port == 8080)
    #expect(minimalTunnel.deviceName.isEmpty)
    #expect(minimalTunnel.via == nil)

    let ports = try JSONDecoder().decode(
      [DiscoveredLoopbackPort].self,
      from: Data(#"[{"host":"127.0.0.1","port":5173,"process":"node"},{"host":"::1","port":8080}]"#.utf8))
    #expect(ports.count == 2)
    #expect(ports[0].id == "127.0.0.1:5173")
    #expect(ports[0].process == "node")
    #expect(ports[1].id == "::1:8080")
    #expect(ports[1].process == nil)

    // Shape from KettuAI/Kettu src/shared/remote/inbox.ts + src/main/index.ts (desktop app, v0.1.99 and dev).
    let inboxEvent = HostAdminEvent(
      json: [
        "type": "inbox.changed",
        "status": [
          "resolvedDir": "/Users/me/Downloads/Kettu",
          "defaultDir": "/Users/me/Downloads/Kettu",
          "isCustomDir": false,
          "freeBytes": 412_000_000_000,
          "requireConfirm": false,
          "canAsk": true,
          "minFreeBytes": 536_870_912,
          "activeTransfers": 0,
          "recent": [
            [
              "transferId": "tr-1",
              "filename": "report.pdf",
              "savedPath": "/Users/me/Downloads/Kettu/report.pdf",
              "sizeBytes": 4096,
              "deviceId": "dev-1",
              "deviceName": "Phone",
              "receivedAt": 1_700_000_001_000.0,
              "sha256Verified": true,
            ]
          ],
        ],
      ])
    guard case .inboxChanged(let inbox) = inboxEvent else {
      Issue.record("Expected inboxChanged event")
      return
    }
    #expect(inbox.resolvedDir == "/Users/me/Downloads/Kettu")
    #expect(!inbox.isCustomDir)
    #expect(inbox.freeBytes == 412_000_000_000)
    #expect(inbox.canAsk == true)
    #expect(inbox.minFreeBytes == 536_870_912)
    #expect(inbox.recent.count == 1)
    #expect(inbox.recent[0].filename == "report.pdf")
    #expect(inbox.recent[0].deviceId == "dev-1")
    #expect(inbox.recent[0].deviceName == "Phone")
    #expect(inbox.recent[0].receivedAt == 1_700_000_001_000.0)
    #expect(inbox.recent[0].sha256Verified == true)

    // Shape from KettuAI/Kettu src/daemon/hosts.ts (daemon, v0.1.99 and dev: isCustomDir true, freeBytes null, canAsk false).
    let daemonInbox = try JSONDecoder().decode(
      HostInboxStatus.self,
      from: Data(
        #"{"resolvedDir":"/srv/drop","defaultDir":"/home/me/Downloads/Kettu","isCustomDir":true,"freeBytes":null,"requireConfirm":true,"canAsk":false,"minFreeBytes":536870912,"activeTransfers":1,"recent":[]}"#
          .utf8))
    #expect(daemonInbox.resolvedDir == "/srv/drop")
    #expect(daemonInbox.isCustomDir)
    #expect(daemonInbox.freeBytes == nil)
    #expect(daemonInbox.canAsk == false)
    #expect(daemonInbox.requireConfirm)
    #expect(daemonInbox.activeTransfers == 1)

    // Missing optional fields from older/minimal hosts (e.g. without canAsk or sha256Verified) do not fail.
    let v0159Inbox = try JSONDecoder().decode(
      HostInboxStatus.self,
      from: Data(
        #"{"resolvedDir":"/Users/me/Downloads/Kettu","defaultDir":"/Users/me/Downloads/Kettu","isCustomDir":false,"freeBytes":1000,"requireConfirm":false,"minFreeBytes":536870912,"activeTransfers":0,"recent":[{"transferId":"tr-2","filename":"a.pdf","savedPath":"/Users/me/Downloads/Kettu/a.pdf","sizeBytes":10,"deviceId":"d1","deviceName":"Phone","receivedAt":1}]}"#
          .utf8))
    #expect(v0159Inbox.canAsk == nil)
    #expect(v0159Inbox.recent[0].sha256Verified == nil)

    let minimalInbox = try JSONDecoder().decode(HostInboxStatus.self, from: Data("{}".utf8))
    #expect(minimalInbox.resolvedDir.isEmpty)
    #expect(!minimalInbox.isCustomDir)
    #expect(minimalInbox.freeBytes == nil)
    #expect(minimalInbox.recent.isEmpty)
  }
}

/// Answers one byte of a four byte file, then what a file deleted on the computer answers.
private struct VanishingFileChannel: HostChannel {
  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    if params["offset"]?.intValue ?? 0 > 0 { return ["kind": "not_found"] }
    return ["kind": "granted", "name": "a.txt", "size": 4, "offset": 0, "length": 1, "bytes": .bytes(Data("a".utf8))]
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct FileDownload {
  @Test("A file that goes away mid download fails instead of coming out short")
  func failsWhenTheFileGoesAway() async {
    await #expect(throws: HostRequestError.self) {
      _ = try await HostClient(channel: VanishingFileChannel()).downloadFileToTemp(path: "/tmp/a.txt")
    }
  }
}
