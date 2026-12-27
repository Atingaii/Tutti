import Foundation
import Testing

@testable import KettuKit

@Suite struct HomeOpeningTests {
  private func arrival(_ states: ConnectionState...) -> HostArrival {
    var arrival = HostArrival()
    for state in states { arrival.stateChanged(state) }
    return arrival
  }

  private func opening(_ arrivals: HostArrival..., online: Bool = true) -> HomeOpening {
    .of(arrivals.map { (false, $0) }, deviceOnline: online)
  }

  @Test func theFirstConnectionShowsTheLoadingRows() {
    #expect(opening(arrival()) == .loading)
    #expect(opening(arrival(.connecting)) == .loading)
    // Connected, with the lists on their way.
    #expect(opening(arrival(.connecting, .connected)) == .loading)
  }

  @Test func computersThatWereAllMissedSaySo() {
    let off = arrival(.connecting, .hostOffline(since: nil))
    let lost = arrival(.connecting, .unreachable)
    #expect(opening(off) == .missed)
    #expect(opening(off, lost) == .missed)
    #expect(opening(off, arrival(.connecting)) == .loading)
  }

  @Test func retryShowsTheLoadingRowsUntilItsRoundEnds() {
    var host = arrival(.connecting, .unreachable)
    host.retried()
    #expect(opening(host) == .loading)
    // Missed the same way, so the channel says no new state.
    host.roundMissed()
    #expect(opening(host) == .missed)
    host.retried()
    host.stateChanged(.hostOffline(since: nil))
    #expect(opening(host) == .missed)
    host.retried()
    host.stateChanged(.connected)
    #expect(opening(host) == .loading)
  }

  @Test func roundsTheChannelMakesByItselfChangeNothing() {
    var host = arrival(.connecting, .unreachable)
    for state: ConnectionState in [.hostOffline(since: nil), .unreachable, .reconnecting, .unreachable] {
      host.stateChanged(state)
      #expect(opening(host) == .missed)
      host.roundMissed()
      #expect(opening(host) == .missed)
    }
  }

  @Test func aChannelThatKeepsMissingItsHostEndsEachRetry() async throws {
    let key = NoiseKeyPair()
    var timing = RemoteChannel.Timing()
    timing.backoff = .milliseconds(20)
    timing.maxBackoff = .milliseconds(20)
    let channel = RemoteChannel(
      host: KnownHost(
        name: "Away", publicKey: NoiseKeyPair().publicKey, addresses: [DirectAddress(host: "127.0.0.1", port: 1)]),
      client: ClientInfo(version: "1.0.0", platform: "ios"), deviceKey: { key }, timing: timing,
      connect: { _ in throw URLError(.cannotConnectToHost) })
    var host = HostArrival()
    var shown: [HomeOpening] = [opening(host)]
    var rounds = 0
    for await message in channel.messages() {
      switch message {
      case .state(let state): host.stateChanged(state)
      case .waiting:
        rounds += 1
        host.roundMissed()
      default: continue
      }
      if shown.last != opening(host) { shown.append(opening(host)) }
      if rounds == 3 {
        rounds += 1
        host.retried()
        shown.append(opening(host))
        await channel.retry()
      }
      if rounds == 6 { break }
    }
    await channel.stop()
    #expect(shown == [.loading, .missed, .loading, .missed])
  }

  @Test func aListOnAnyComputerShowsTheLists() {
    let off = arrival(.unreachable)
    #expect(HomeOpening.of([(true, off), (false, off)], deviceOnline: true) == .lists)
    #expect(HomeOpening.of([(true, off), (false, arrival())], deviceOnline: true) == .lists)
    #expect(HomeOpening.of([(true, off)], deviceOnline: false) == .lists)
  }

  @Test func withoutANetworkOnlyTheNoticeStands() {
    #expect(opening(arrival(.connecting), arrival(.unreachable), online: false) == .deviceOffline)
  }
}
