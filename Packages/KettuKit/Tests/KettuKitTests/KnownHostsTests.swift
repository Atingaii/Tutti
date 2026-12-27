import Foundation
import Synchronization
import Testing

@testable import KettuKit

final class MemorySecrets: SecretStore {
  let secrets = Mutex<[String: Data]>([:])
  let adds = Mutex(0)

  func read(account: String) throws -> Data? { secrets.withLock { $0[account] } }

  func add(_ secret: Data, account: String) throws -> Data {
    adds.withLock { $0 += 1 }
    return secrets.withLock { secrets in
      if let kept = secrets[account] { return kept }
      secrets[account] = secret
      return secret
    }
  }

  func write(_ secret: Data, account: String) throws { secrets.withLock { $0[account] = secret } }

  func delete(account: String) throws { secrets.withLock { $0[account] = nil } }
}

@Suite struct DeviceKeys {
  @Test func makesTheKeyOnFirstUseAndKeepsIt() throws {
    let secrets = MemorySecrets()
    let key = try DeviceKeyStore(store: secrets).key()
    #expect(secrets.adds.withLock { $0 } == 1)
    #expect(try DeviceKeyStore(store: secrets).key().publicKey == key.publicKey)
    #expect(secrets.adds.withLock { $0 } == 1)
  }

  @Test func givesEveryCallerTheSameKey() async throws {
    let store = DeviceKeyStore(store: MemorySecrets())
    let keys = try await withThrowingTaskGroup(of: Data.self) { group in
      for _ in 0..<8 { group.addTask { try store.key().publicKey } }
      return try await group.reduce(into: Set<Data>()) { $0.insert($1) }
    }
    #expect(keys.count == 1)
  }
}

@Suite struct KnownHosts {
  private func file() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "kettu-\(UUID())/known-hosts.json")
  }

  @Test func keepsHostsAcrossLaunchesByTheirKey() throws {
    let file = file()
    let store = KnownHostStore(file: file)
    #expect(store.hosts.isEmpty)
    let key = NoiseKeyPair().publicKey
    var host = KnownHost(name: "Studio", publicKey: key, addresses: [DirectAddress(host: "192.168.1.20", port: 47123)])
    try store.save(host)
    host.name = "Studio 2"
    try store.save(host)
    try store.save(KnownHost(name: "dev-box", publicKey: NoiseKeyPair().publicKey, addresses: []))
    let reopened = KnownHostStore(file: file)
    #expect(reopened.hosts.map(\.name) == ["Studio 2", "dev-box"])
    #expect(reopened.hosts.first == host)

    try reopened.remove(host.id)
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["dev-box"])
  }

  @Test func namesAHostAsTheHostsNameADevice() {
    // The same derivation as a device's id on the host: SHA-256's first 16 bytes, in hex.
    let host = KnownHost(name: "Studio", publicKey: Data(repeating: 1, count: 32), addresses: [])
    #expect(host.id == "72cd6e8422c407fb6d098690f1130b7d")
  }

  @Test func keepsAHostThatRemovedThisDeviceAsRemoved() throws {
    let file = file()
    let store = KnownHostStore(file: file)
    var host = KnownHost(name: "Studio", publicKey: NoiseKeyPair().publicKey, addresses: [])
    try store.save(host)
    #expect(KnownHostStore(file: file).hosts.first?.wasRemoved == false)
    host.wasRemoved = true
    try store.save(host)
    #expect(KnownHostStore(file: file).hosts.first?.wasRemoved == true)
  }

  @Test func readsAFileWrittenBeforeHostsWereKeptAsRemoved() throws {
    let file = file()
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let key = Data(repeating: 1, count: 32).base64EncodedString()
    let json = #"{"version":1,"hosts":[{"name":"Studio","publicKey":"\#(key)","addresses":[],"platform":"darwin"}]}"#
    try Data(json.utf8).write(to: file)
    let hosts = KnownHostStore(file: file).hosts
    #expect(hosts.map(\.name) == ["Studio"])
    #expect(hosts.first?.platform == "darwin")
    #expect(hosts.first?.wasRemoved == false)
  }

  private let studioKey = Data(repeating: 1, count: 32)
  private let oldBoxKey = Data(repeating: 2, count: 32)

  private func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  private func record(_ name: String, _ key: Data, extra: String = "") -> String {
    #"{"name":"\#(name)","publicKey":"\#(key.base64EncodedString())","addresses":[]\#(extra)}"#
  }

  /// A good record, then one whose route a newer app wrote, which this one cannot read.
  private func writeOneBadRecord(to file: URL) throws {
    let bad = record("Old box", oldBoxKey, extra: #","relayRoutePreference":"warp","later":{"n":7,"on":true}"#)
    try write(#"{"version":1,"hosts":[\#(record("Studio", studioKey)),\#(bad)]}"#, to: file)
  }

  private func records(in file: URL) throws -> [JSONValue] {
    let json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
    guard case .array(let records)? = json["hosts"] else { return [] }
    return records
  }

  private func copies(of file: URL) throws -> [Data] {
    let folder = file.deletingLastPathComponent()
    return try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0 != file.lastPathComponent }
      .map { try Data(contentsOf: folder.appending(path: $0)) }
  }

  @Test func listsTheOthersAndKeepsABadRecordThroughSavesAndRemovals() throws {
    let file = file()
    try writeOneBadRecord(to: file)
    let bad = try records(in: file)[1]
    let store = KnownHostStore(file: file)
    #expect(store.hosts.map(\.name) == ["Studio"])
    #expect(store.issue == .records(1))

    var studio = try #require(store.hosts.first)
    studio.name = "Studio 2"
    try store.save(studio)
    #expect(try records(in: file).last == bad)
    try store.save(KnownHost(name: "dev-box", publicKey: Data(repeating: 3, count: 32), addresses: []))
    try store.remove(studio.id)
    #expect(try records(in: file).contains(bad))
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["dev-box"])
    #expect(KnownHostStore(file: file).issue == .records(1))
  }

  @Test func dropsABadRecordOnceItsComputerIsPairedAgain() throws {
    let file = file()
    try writeOneBadRecord(to: file)
    let store = KnownHostStore(file: file)
    try store.save(KnownHost(name: "Old box", publicKey: oldBoxKey, addresses: []))
    #expect(store.issue == nil)
    #expect(try records(in: file).count == 2)
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["Studio", "Old box"])
  }

  @Test func removesOnlyTheBadRecordsWhenAsked() throws {
    let file = file()
    try writeOneBadRecord(to: file)
    let store = KnownHostStore(file: file)
    try store.removeUnreadable()
    #expect(store.issue == nil)
    #expect(try records(in: file).count == 1)
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["Studio"])
  }

  @Test func keepsTheNoticeWhenRemovingBadRecordsCannotBeSaved() throws {
    let file = file()
    try writeOneBadRecord(to: file)
    let store = KnownHostStore(file: file)
    let folder = file.deletingLastPathComponent().path
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
    #expect(throws: (any Error).self) { try store.removeUnreadable() }
    #expect(store.issue == .records(1))
  }

  @Test func neverSavesOverAFileCutShortAndKeepsACopy() throws {
    let file = file()
    let cut = #"{"version":1,"hosts":[\#(record("Studio", studioKey)),{"name":"Old"#
    try write(cut, to: file)
    let store = KnownHostStore(file: file)
    #expect(store.hosts.isEmpty)
    #expect(store.issue == .file(copyKept: true))
    #expect(try copies(of: file) == [Data(cut.utf8)])

    #expect(throws: KnownHostStore.Unread.self) {
      try store.save(KnownHost(name: "Studio", publicKey: studioKey, addresses: []))
    }
    #expect(throws: KnownHostStore.Unread.self) {
      try store.save(KnownHost(name: "New", publicKey: Data(repeating: 3, count: 32), addresses: []))
    }
    #expect(throws: KnownHostStore.Unread.self) { try store.removeUnreadable() }
    store.reload()
    #expect(try Data(contentsOf: file) == Data(cut.utf8))
    #expect(try copies(of: file) == [Data(cut.utf8)])

    // Put right, it is read by trying again, and what was paired meanwhile is added.
    try write(#"{"version":1,"hosts":[\#(record("Studio", studioKey))]}"#, to: file)
    store.reload()
    #expect(store.issue == nil)
    #expect(store.hosts.map(\.name) == ["Studio", "New"])
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["Studio", "New"])
  }

  @Test func readsAFileItCouldNotReadAtFirstBeforeSaving() throws {
    let file = file()
    try write(#"{"version":1,"hosts":[\#(record("Studio", studioKey))]}"#, to: file)
    let original = try Data(contentsOf: file)
    let allow: (Int) throws -> Void = {
      try FileManager.default.setAttributes([.posixPermissions: $0], ofItemAtPath: file.path)
    }
    try allow(0o000)
    defer { try? allow(0o600) }
    let store = KnownHostStore(file: file)
    #expect(store.hosts.isEmpty)
    #expect(store.issue == .file(copyKept: false))
    #expect(throws: KnownHostStore.Unread.self) {
      try store.save(KnownHost(name: "New", publicKey: Data(repeating: 3, count: 32), addresses: []))
    }

    try allow(0o600)
    #expect(try Data(contentsOf: file) == original)
    // A new pairing: the save reads what is there first, and adds to it.
    try store.save(KnownHost(name: "New", publicKey: Data(repeating: 3, count: 32), addresses: []))
    var studio = try #require(store.hosts.first)
    studio.name = "Studio 2"
    try store.save(studio)
    #expect(store.issue == nil)
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["Studio 2", "New"])
  }

  private func permit(_ mode: Int, _ url: URL) throws {
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
  }

  @Test func startsOverOnceACopyIsKeptAndSavesNewPairings() throws {
    let file = file()
    try write("{cut", to: file)
    let store = KnownHostStore(file: file)
    #expect(store.issue == .file(copyKept: true))
    try store.startOver()
    #expect(store.issue == nil)
    #expect(store.hosts.isEmpty)
    #expect(try records(in: file).isEmpty)
    #expect(try copies(of: file) == [Data("{cut".utf8)])
    try store.save(KnownHost(name: "New", publicKey: studioKey, addresses: []))
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["New"])
  }

  @Test func startsOverWithWhatWasPairedWhileTheFileCouldNotBeRead() throws {
    let file = file()
    try write("{cut", to: file)
    let store = KnownHostStore(file: file)
    var studio = KnownHost(name: "Studio", publicKey: studioKey, addresses: [])
    let gone = KnownHost(name: "Old box", publicKey: oldBoxKey, addresses: [])
    #expect(throws: KnownHostStore.Unread.self) { try store.save(studio) }
    #expect(throws: KnownHostStore.Unread.self) { try store.save(gone) }
    studio.name = "Studio 2"
    #expect(throws: KnownHostStore.Unread.self) { try store.save(studio) }
    #expect(throws: KnownHostStore.Unread.self) { try store.remove(gone.id) }
    #expect(try Data(contentsOf: file) == Data("{cut".utf8))

    try store.startOver()
    #expect(store.issue == nil)
    #expect(store.hosts.map(\.name) == ["Studio 2"])
    #expect(KnownHostStore(file: file).hosts.map(\.name) == ["Studio 2"])
    #expect(try copies(of: file) == [Data("{cut".utf8)])
  }

  @Test func doesNotStartOverWithoutACopy() throws {
    let file = file()
    try write("{cut", to: file)
    let folder = file.deletingLastPathComponent()
    try permit(0o500, folder)
    defer { try? permit(0o700, folder) }
    let store = KnownHostStore(file: file)
    #expect(store.issue == .file(copyKept: false))
    #expect(throws: KnownHostStore.NoCopy.self) { try store.startOver() }
    #expect(try Data(contentsOf: file) == Data("{cut".utf8))
    #expect(store.issue == .file(copyKept: false))
  }

  @Test func keepsACopyOfWhatIsThereNowBeforeStartingOver() throws {
    let file = file()
    try write("{cut", to: file)
    let store = KnownHostStore(file: file)
    try write("{changed", to: file)
    try store.startOver()
    #expect(try Set(copies(of: file)) == [Data("{cut".utf8), Data("{changed".utf8)])
    #expect(try records(in: file).isEmpty)
  }

  @Test func leavesTheFileWhenItsLostCopyCannotBeKeptAgain() throws {
    let file = file()
    try write("{cut", to: file)
    let store = KnownHostStore(file: file)
    let folder = file.deletingLastPathComponent()
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name != file.lastPathComponent {
      try FileManager.default.removeItem(at: folder.appending(path: name))
    }
    try permit(0o500, folder)
    defer { try? permit(0o700, folder) }
    #expect(throws: KnownHostStore.NoCopy.self) { try store.startOver() }
    #expect(try Data(contentsOf: file) == Data("{cut".utf8))
    #expect(store.issue == .file(copyKept: false))
  }

  @Test func keepsTheFileAndTheNoticeWhenStartingOverCannotBeSaved() throws {
    let file = file()
    try write("{cut", to: file)
    let store = KnownHostStore(file: file)
    let folder = file.deletingLastPathComponent()
    try permit(0o500, folder)
    defer { try? permit(0o700, folder) }
    #expect(throws: (any Error).self) { try store.startOver() }
    #expect(try Data(contentsOf: file) == Data("{cut".utf8))
    #expect(store.issue == .file(copyKept: true))
  }

  @Test func readsAFilePutRightInsteadOfStartingOver() throws {
    let file = file()
    try write("{cut", to: file)
    let store = KnownHostStore(file: file)
    let right = #"{"version":1,"hosts":[\#(record("Studio", studioKey))]}"#
    try write(right, to: file)
    try store.startOver()
    #expect(store.issue == nil)
    #expect(store.hosts.map(\.name) == ["Studio"])
    #expect(try Data(contentsOf: file) == Data(right.utf8))
  }

  @Test func doesNotStartOverAFileThatCannotBeReadNow() throws {
    let file = file()
    try write("{cut", to: file)
    let store = KnownHostStore(file: file)
    try permit(0o000, file)
    defer { try? permit(0o600, file) }
    #expect(throws: (any Error).self) { try store.startOver() }
    try permit(0o600, file)
    #expect(try Data(contentsOf: file) == Data("{cut".utf8))
  }

  @Test func persistsRelayRoutePreferenceAndDefaultsLegacyEntriesToFollow() throws {
    let file = file()
    let store = KnownHostStore(file: file)
    var host = KnownHost(
      name: "Dual Host", publicKey: NoiseKeyPair().publicKey, addresses: [], relayRoutePreference: .own)
    try store.save(host)
    #expect(KnownHostStore(file: file).hosts.first?.relayRoutePreference == .own)

    host.relayRoutePreference = .official
    try store.save(host)
    #expect(KnownHostStore(file: file).hosts.first?.relayRoutePreference == .official)

    host.relayRoutePreference = .preferOfficial
    try store.save(host)
    #expect(KnownHostStore(file: file).hosts.first?.relayRoutePreference == .preferOfficial)

    host.relayRoutePreference = .preferCommunity
    try store.save(host)
    #expect(KnownHostStore(file: file).hosts.first?.relayRoutePreference == .preferCommunity)

    host.relayRoutePreference = .preferOwn(origin: "https://relay.example.com")
    try store.save(host)
    #expect(
      KnownHostStore(file: file).hosts.first?.relayRoutePreference == .preferOwn(origin: "https://relay.example.com"))

    host.relayRoutePreference = .auto
    try store.save(host)
    #expect(KnownHostStore(file: file).hosts.first?.relayRoutePreference == .auto)

    // Legacy file written before relayRoutePreference existed defaults to `.follow`.
    let legacyFile = self.file()
    try FileManager.default.createDirectory(
      at: legacyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    let key = Data(repeating: 2, count: 32).base64EncodedString()
    let json = #"{"version":1,"hosts":[{"name":"Legacy","publicKey":"\#(key)","addresses":[]}]}"#
    try Data(json.utf8).write(to: legacyFile)
    #expect(KnownHostStore(file: legacyFile).hosts.first?.relayRoutePreference == .follow)
  }

  @Test func classifiesOfficialRelayUsageWithoutMisclassifyingDirectOrOwnOnlyHosts() {
    let main = "https://relay.kettu.sh"
    let id = Relay.hostId(publicKey: Data(repeating: 7, count: 32))
    let ownOnly = HostRelay(id: id, urls: ["https://own.example.com"])
    let v4OwnOnly = HostRelay(id: id, urls: [], own: OwnRelayEndpoint(url: "https://own.example.com"))
    let officialOnly = HostRelay(id: id, urls: [main])
    let dual = HostRelay(id: id, urls: [main], own: OwnRelayEndpoint(url: "https://own.example.com"))
    let directOnly: HostRelay? = nil

    #expect(directOnly?.usesOfficialRelay(main: main) ?? false == false)
    #expect(!ownOnly.usesOfficialRelay(main: main))
    #expect(!v4OwnOnly.usesOfficialRelay(main: main))
    #expect(officialOnly.usesOfficialRelay(main: main))
    #expect(dual.usesOfficialRelay(main: main))
  }
}
