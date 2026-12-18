import Foundation
import Testing

@testable import KettuKit

@Suite struct RelayUseTests {
  private let main = "https://relay.kettu.sh"
  private let hk = "https://hk.relay.kettu.sh"
  private let shanghaiIP = "https://203.0.113.10:7443"
  private let ownA = "https://relay.example.com"
  private let ownB = "https://203.0.113.7:7443"
  private let lan = DirectAddress(host: "192.168.1.8", port: 51760)

  @Test func ownRelayActiveWhileSignedInAndKettuRelayOn() {
    let use = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: ownA)
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.kettuOrigins.isEmpty)
    #expect(use.ownOrigins == [ownA])
    #expect(use.hasOwnRelay)
    #expect(use.summary == .own([ownA]))
    #expect(use.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])
  }

  @Test func ownRelayActiveEvenWhenKettuRelayToggleIsOff() {
    let use = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: ownA)
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.summary == .own([ownA]))
    #expect(use.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])
  }

  @Test func ownRelayActiveWhileSignedOutOrLocalOnly() {
    let use = RelayUse(
      isSignedIn: false,
      kettuRelayOn: false,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownB, region: nil, own: true), ownRelay: ownB)
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.summary == .own([ownB]))
    #expect(use.ownRelays == [OwnRelayStatus(origin: ownB, state: .inUse)])
    #expect(use.ownRelays.first?.name == "203.0.113.7:7443")
  }

  @Test func officialKettuRelayActiveIncludesMainDomainAndIPRegions() {
    let use = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: main, region: nil, own: false), ownRelay: nil),
        RelayHostSnapshot(state: .connected, reach: .relay(origin: hk, region: "Hong Kong", own: false), ownRelay: nil),
        // Bare-IP official regional nodes must never be misclassified as owner-hosted relays.
        RelayHostSnapshot(
          state: .connected, reach: .relay(origin: shanghaiIP, region: "Shanghai", own: false), ownRelay: nil),
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.ownOrigins.isEmpty)
    #expect(!use.hasOwnRelay)
    #expect(use.kettuOrigins == [main, hk, shanghaiIP])
    #expect(use.summary == .kettu([shanghaiIP, hk, main].sorted()))
  }

  @Test func unnamedBareIPOfficialRegionIsNeverMisclassifiedAsOwnRelay() {
    let unnamedOfficialIP = HostReach.relay(origin: shanghaiIP, region: nil, regionNames: [:], own: false)
    #expect(!RelayUse.isOwnReach(unnamedOfficialIP))

    let use = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: unnamedOfficialIP, ownRelay: nil)
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.kettuOrigins == [shanghaiIP])
    #expect(use.ownOrigins.isEmpty)
    #expect(!use.hasOwnRelay)
    #expect(use.ownRelays.isEmpty)
    #expect(use.summary == .kettu([shanghaiIP]))
  }

  @Test func directOnLANWithAndWithoutOwnRelayConfigured() {
    // Signed in + official on + direct (with own relay configured): no relay in use.
    let directWithOwnSignedIn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownA)],
      main: main)
    #expect(!directWithOwnSignedIn.isConnected)
    #expect(directWithOwnSignedIn.hasOwnRelay)
    #expect(directWithOwnSignedIn.summary == .standby)
    #expect(directWithOwnSignedIn.ownRelays == [OwnRelayStatus(origin: ownA, state: .standby)])

    // Signed out + direct (with own relay configured): no account required, stays standby.
    let directWithOwnSignedOut = RelayUse(
      isSignedIn: false,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownA)],
      main: main)
    #expect(directWithOwnSignedOut.summary == .standby)

    // Signed in + official off + direct (with own relay configured): own relay stays standby.
    let directWithOwnToggleOff = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownA)],
      main: main)
    #expect(directWithOwnToggleOff.summary == .standby)

    // Without own relay + direct: reflects standby / off / signedOut accurately.
    let directOfficialOn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil)],
      main: main)
    #expect(directOfficialOn.summary == .standby)

    let directOfficialOff = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil)],
      main: main)
    #expect(directOfficialOff.summary == .off)

    let directSignedOut = RelayUse(
      isSignedIn: false,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil)],
      main: main)
    #expect(directSignedOut.summary == .signedOut)
  }

  @Test func offlineNoHostsAndReconnectingStates() {
    // No hosts.
    #expect(RelayUse(isSignedIn: true, kettuRelayOn: true, hosts: [], main: main).summary == .standby)
    #expect(RelayUse(isSignedIn: true, kettuRelayOn: false, hosts: [], main: main).summary == .off)
    #expect(RelayUse(isSignedIn: false, kettuRelayOn: true, hosts: [], main: main).summary == .signedOut)

    // Reconnecting or offline own-relay hosts must not count as in-use.
    let reconnectingOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .reconnecting, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: ownA),
        RelayHostSnapshot(state: .hostOffline(since: nil), reach: .missed(relay: .hostOffline), ownRelay: ownB),
      ],
      main: main)
    #expect(!reconnectingOwn.isConnected)
    #expect(!reconnectingOwn.ownUnreachable)
    #expect(reconnectingOwn.summary == .standby)
    #expect(
      reconnectingOwn.ownRelays == [
        OwnRelayStatus(origin: ownB, state: .standby),
        OwnRelayStatus(origin: ownA, state: .standby),
      ])
  }

  @Test func unreachableSeparatesOwnAndKettuRelays() {
    // Unreachable own relay must not mark official relay unreachable.
    let ownUnreachable = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA)],
      main: main)
    #expect(!ownUnreachable.kettuUnreachable)
    #expect(ownUnreachable.ownUnreachable)
    #expect(ownUnreachable.summary == .unreachable)
    #expect(ownUnreachable.ownRelays == [OwnRelayStatus(origin: ownA, state: .unreachable)])

    // Own relay unreachable still reports unreachable even when signed out and official relay is off.
    let ownUnreachableSignedOut = RelayUse(
      isSignedIn: false,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA)],
      main: main)
    #expect(ownUnreachableSignedOut.summary == .unreachable)

    // Official relay unreachable while enabled -> unreachable.
    let kettuUnreachable = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: nil)],
      main: main)
    #expect(kettuUnreachable.kettuUnreachable)
    #expect(!kettuUnreachable.ownUnreachable)
    #expect(kettuUnreachable.summary == .unreachable)

    // Official relay unreachable while official toggle is off must not override off.
    let kettuUnreachableWhileOff = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: nil)],
      main: main)
    #expect(kettuUnreachableWhileOff.summary == .off)
  }

  @Test func multiHostCombinationsAndDeduplication() {
    // One host on own relay + one direct + one offline -> still reports own relay in use.
    let ownPlusDirectAndOffline = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: ownA),
        RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil),
        RelayHostSnapshot(state: .hostOffline(since: nil), reach: nil, ownRelay: nil),
      ],
      main: main)
    #expect(ownPlusDirectAndOffline.summary == .own([ownA]))

    // Two hosts on the same own relay with different trailing slashes -> normalized and deduplicated.
    let duplicateOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(
          state: .connected, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: ownA + "/"),
        RelayHostSnapshot(
          state: .connected, reach: .relay(origin: ownA + "/", region: nil, own: true), ownRelay: ownA),
      ],
      main: main)
    #expect(duplicateOwn.summary == .own([ownA]))
    #expect(duplicateOwn.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])

    // One host on official region + one on own relay -> both, without cross-contamination.
    let mixed = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: hk, region: "Hong Kong", own: false), ownRelay: nil),
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: ownA),
      ],
      main: main)
    #expect(mixed.kettuOrigins == [hk])
    #expect(mixed.ownOrigins == [ownA])
    #expect(mixed.summary == .both(kettu: [hk], own: [ownA]))

    // Multiple own relays sorted by inUse > unreachable > standby.
    let ownC = "https://z-relay.example.com"
    let orderedOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownB),
        RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA),
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownC, region: nil, own: true), ownRelay: ownC),
      ],
      main: main)
    #expect(orderedOwn.summary == .own([ownC]))
    #expect(
      orderedOwn.ownRelays == [
        OwnRelayStatus(origin: ownC, state: .inUse),
        OwnRelayStatus(origin: ownA, state: .unreachable),
        OwnRelayStatus(origin: ownB, state: .standby),
      ])
  }

  @Test func recognizesOwnReachWithoutMisclassifyingOfficialIPOrGalleryRegions() {
    #expect(!RelayUse.isOwnReach(.relay(origin: main, region: nil, own: false)))
    #expect(!RelayUse.isOwnReach(.relay(origin: hk, region: "Hong Kong", own: false)))
    #expect(!RelayUse.isOwnReach(.relay(origin: shanghaiIP, region: nil, own: false)))
    #expect(!RelayUse.isOwnReach(.relay(origin: shanghaiIP, region: "Shanghai", own: false)))
    #expect(RelayUse.isOwnReach(.relay(origin: ownA, region: nil, own: true)))
    #expect(RelayUse.isOwnReach(.relay(origin: ownB, region: nil, own: true)))
    #expect(!RelayUse.isOwnReach(.direct(lan)))

    // Legacy helper compatibility.
    #expect(!RelayUse.isOwnReach(origin: main, region: nil, main: main))
    #expect(!RelayUse.isOwnReach(origin: hk, region: "Hong Kong", main: main))
    #expect(!RelayUse.isOwnReach(origin: shanghaiIP, region: "Shanghai", main: main))
    #expect(!RelayUse.isOwnReach(origin: "https://jp.relay.example", region: "jp", main: main))
    #expect(RelayUse.isOwnReach(origin: ownA, region: nil, main: main))
    #expect(RelayUse.isOwnReach(origin: ownB, region: nil, main: main))
    #expect(RelayUse.isOwnReach(origin: "http://127.0.0.1:8799", region: nil, main: "http://127.0.0.1:8798"))

    // Even before HostInfo.ownRelay is synced, an explicit own: true reach identifies an own relay.
    let fallbackOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: nil)],
      main: main)
    #expect(fallbackOwn.summary == .own([ownA]))
    #expect(fallbackOwn.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])
  }

  @Test func dualRelayHostTracksBothOfficialAndOwnStates() {
    let viaOfficial = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(
          state: .connected, reach: .relay(origin: hk, region: "Hong Kong", own: false), ownRelay: ownA,
          usesKettuRelay: true)
      ],
      main: main)
    #expect(viaOfficial.summary == .kettu([hk]))
    #expect(viaOfficial.ownRelays == [OwnRelayStatus(origin: ownA, state: .standby)])
    #expect(!viaOfficial.kettuUnreachable && !viaOfficial.ownUnreachable)

    let viaOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(
          state: .connected, reach: .relay(origin: ownA, region: nil, own: true), ownRelay: ownA, usesKettuRelay: true)
      ],
      main: main)
    #expect(viaOwn.summary == .own([ownA]))
    #expect(viaOwn.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])

    let bothUnreachable = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(
          state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA, usesKettuRelay: true)
      ],
      main: main)
    #expect(bothUnreachable.ownUnreachable)
    #expect(bothUnreachable.kettuUnreachable)
    #expect(bothUnreachable.summary == .unreachable)
  }
}
