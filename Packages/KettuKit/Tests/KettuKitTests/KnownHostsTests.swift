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

  @Test func startsEmptyFromAFileItCannotRead() throws {
    let file = file()
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("{nope".utf8).write(to: file)
    #expect(KnownHostStore(file: file).hosts.isEmpty)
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
