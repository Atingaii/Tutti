import Testing

@testable import KettuKit

@Suite("Routine host selection")
struct RoutineHostSelectionTests {
  @Test("Keeps chosen computer when it goes offline while another is connected")
  func keepsChosenWhenOffline() {
    let hosts: [(id: String, isConnected: Bool)] = [("a", true), ("b", false)]
    #expect(Routine.selectedHostId(chosenId: "b", hosts: hosts) == "b")
  }

  @Test("Falls back to first connected computer when chosen computer was removed")
  func fallsBackWhenRemoved() {
    let hosts: [(id: String, isConnected: Bool)] = [("a", false), ("c", true)]
    #expect(Routine.selectedHostId(chosenId: "b", hosts: hosts) == "c")
  }

  @Test("Returns nil when no computer is chosen and none are connected")
  func nilWhenNoneConnected() {
    let hosts: [(id: String, isConnected: Bool)] = [("a", false), ("b", false)]
    #expect(Routine.selectedHostId(chosenId: nil, hosts: hosts) == nil)
  }

  @Test("Returns nil when chosen computer was removed and remaining ones are offline")
  func nilWhenRemovedAndOthersOffline() {
    let hosts: [(id: String, isConnected: Bool)] = [("a", false)]
    #expect(Routine.selectedHostId(chosenId: "b", hosts: hosts) == nil)
  }

  @Test("Picks first connected computer when none was chosen")
  func picksFirstConnectedWhenUnset() {
    let hosts: [(id: String, isConnected: Bool)] = [("a", false), ("b", true), ("c", true)]
    #expect(Routine.selectedHostId(chosenId: nil, hosts: hosts) == "b")
  }

  @Test("Does not reset place on reconnect after user picked values while offline")
  func keepsManualOfflineChoicesOnReconnect() {
    // Opened on offline host: no reset yet.
    #expect(!Routine.shouldResetPlace(hostId: "b", isConnected: false, placedHostId: nil))
    // User manually chose project/agent/option while offline -> placedHostId becomes "b".
    // When host reconnects, manual choices are preserved.
    #expect(!Routine.shouldResetPlace(hostId: "b", isConnected: true, placedHostId: "b"))
    // If nothing was picked while offline, reconnecting populates defaults.
    #expect(Routine.shouldResetPlace(hostId: "b", isConnected: true, placedHostId: nil))
    // Switching to another connected host still resets defaults.
    #expect(Routine.shouldResetPlace(hostId: "a", isConnected: true, placedHostId: "b"))
  }
}
