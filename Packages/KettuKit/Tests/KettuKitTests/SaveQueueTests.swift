import Testing

@testable import KettuKit

/// Two quick changes of one list, as two taps on a slow connection send them.
@Suite @MainActor struct SaveQueueTests {
  private struct Refused: Error {}

  @MainActor private final class Computer {
    var stored = ["a", "b", "c"]
    var refuses: Set<Int> = []
    var asked = 0

    func save(_ list: [String]) async throws -> [String] {
      asked += 1
      let number = asked
      for _ in 0..<20 { await Task.yield() }
      if refuses.contains(number) { throw Refused() }
      stored = list
      return list
    }
  }

  private func removeTwo(refusing: Set<Int>) async -> (computer: [String], phone: [String], failed: [String]) {
    let computer = Computer()
    computer.refuses = refusing
    let queue = SaveQueue()
    var phone = computer.stored
    var failed: [String] = []
    let tasks = ["a", "b"].map { name in
      Task { @MainActor in
        do {
          try await queue.run("bot") { phone = try await computer.save(phone.filter { $0 != name }) }
        } catch {
          failed.append(name)
        }
      }
    }
    for task in tasks { await task.value }
    return (computer.stored, phone, failed)
  }

  @Test func bothChangesStay() async {
    let result = await removeTwo(refusing: [])
    #expect(result.computer == ["c"])
    #expect(result.phone == ["c"])
  }

  @Test func onlyTheFailedChangeGoesBack() async {
    let first = await removeTwo(refusing: [1])
    #expect(first.computer == ["a", "c"])
    #expect(first.phone == ["a", "c"])
    #expect(first.failed == ["a"])
    let second = await removeTwo(refusing: [2])
    #expect(second.computer == ["b", "c"])
    #expect(second.phone == ["b", "c"])
    #expect(second.failed == ["b"])
  }
}
