import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Suite("MetricKit diagnostic payload stack safety (#312)")
struct DiagnosticPayloadSafetyTests {
  /// Builds a MetricKit-shaped crash diagnostic JSON payload with `depth` nested `subFrames`
  /// iteratively so constructing the test input never overflows the test thread's stack.
  private static func makeNestedCallStackJSON(depth: Int, includeSiblingMetadata: Bool = true) -> Data {
    var json =
      "{\"timeStampEnd\":\"2026-12-15T12:00:00Z\",\"crashDiagnostics\":[{\"callStackTree\":{\"callStacks\":[{\"threadAttributed\":true,\"callStackRootFrames\":["
    for level in 0...depth {
      json += "{\"binaryName\":\"Kettu\",\"offsetIntoBinaryTextSegment\":\(1000 + level)"
      if includeSiblingMetadata && level == 0 {
        json += ",\"note\":\"contains \\\"subFrames\\\" and { [ ] } in string\""
      }
      if level < depth {
        json += ",\"subFrames\":["
      }
    }
    for _ in 0..<depth {
      json += "}]"
    }
    json += "}]}],\"callStackPerThread\":true}}]}"
    return Data(json.utf8)
  }

  @Test("Returns shallow payloads byte-for-byte unchanged via O(N) fast path")
  func shallowPayloadsStayUntouched() throws {
    let input = Self.makeNestedCallStackJSON(depth: 12)
    let depth = DiagnosticPayloadSafety.maxJSONNestingDepth(of: input)
    #expect(depth <= DiagnosticPayloadSafety.defaultMaxSubFrameDepth)

    let output = DiagnosticPayloadSafety.sanitizeDiagnosticJSON(input)
    #expect(output == input)
    #expect((try JSONSerialization.jsonObject(with: output) as? [String: Any]) != nil)
  }

  @Test("Iteratively bounds deeply nested subFrames (5,000 levels) and stays valid JSON")
  func boundsDeeplyNestedSubFramesWithoutStackOverflow() throws {
    let deepDepth = 5_000
    let input = Self.makeNestedCallStackJSON(depth: deepDepth)
    #expect(DiagnosticPayloadSafety.maxJSONNestingDepth(of: input) > deepDepth)

    // Execute on a 512 KB stack (matching MetricKit's libdispatch queue) to prove the sanitizer
    // itself is strictly iterative with O(1) C-stack depth.
    let output = LargeStackWorker.runSync(stackSize: 512 * 1024, name: "test.small-stack") {
      DiagnosticPayloadSafety.sanitizeDiagnosticJSON(input, maxSubFrameDepth: 64)
    }

    let boundedDepth = DiagnosticPayloadSafety.maxJSONNestingDepth(of: output)
    #expect(boundedDepth <= 150)

    // Bounded JSON must parse cleanly with standard NSJSONSerialization even on a small stack.
    let parsedValid = LargeStackWorker.runSync(stackSize: 512 * 1024, name: "test.parse-small-stack") {
      (try? JSONSerialization.jsonObject(with: output) as? [String: Any]) != nil
    }
    #expect(parsedValid)

    // Verify top frames are preserved and the truncation marker records the exact omitted count.
    let root = try #require(try JSONSerialization.jsonObject(with: output) as? [String: Any])
    let diagnostics = try #require(root["crashDiagnostics"] as? [[String: Any]])
    let tree = try #require(diagnostics.first?["callStackTree"] as? [String: Any])
    let stacks = try #require(tree["callStacks"] as? [[String: Any]])
    let rootFrames = try #require(stacks.first?["callStackRootFrames"] as? [[String: Any]])
    var frame = try #require(rootFrames.first)
    #expect(frame["note"] as? String == "contains \"subFrames\" and { [ ] } in string")

    var traversed = 0
    while let subs = frame["subFrames"] as? [[String: Any]], let next = subs.first {
      traversed += 1
      frame = next
    }
    #expect(traversed == 64)
    #expect(frame["subFramesTruncated"] as? Bool == true)
    #expect(frame["truncatedSubFramesCount"] as? Int == deepDepth - 64)
  }

  @Test("Caps arbitrary non-subFrames JSON nesting depth iteratively")
  func capsArbitraryDeepContainers() throws {
    let depth = 1_500
    let json = String(repeating: "{\"a\":", count: depth) + "1" + String(repeating: "}", count: depth)
    let data = Data(json.utf8)

    let sanitized = LargeStackWorker.runSync(stackSize: 512 * 1024) {
      DiagnosticPayloadSafety.sanitizeDiagnosticJSON(data, maxSubFrameDepth: 32, maxContainerDepth: 80)
    }
    #expect(DiagnosticPayloadSafety.maxJSONNestingDepth(of: sanitized) <= 80)
    #expect((try JSONSerialization.jsonObject(with: sanitized) as? [String: Any]) != nil)
  }

  @Test("Handles malformed JSON without crashing or mutating input")
  func handlesMalformedJSONGracefully() {
    let broken = Data((String(repeating: "{\"subFrames\":[", count: 200) + "\"unterminated").utf8)
    let output = DiagnosticPayloadSafety.sanitizeDiagnosticJSON(broken, maxSubFrameDepth: 16)
    #expect(output == broken)
  }

  @Test("LargeStackWorker executes on an 8 MB stack thread in FIFO order")
  func largeStackWorkerExecutesOnConfiguredLargeStack() {
    let reportedStack = LargeStackWorker.runSync(stackSize: LargeStackWorker.defaultStackSize) {
      Thread.current.stackSize
    }
    #expect(reportedStack >= 4 * 1024 * 1024)

    let worker = LargeStackWorker(stackSize: 4 * 1024 * 1024, name: "test.worker")
    let order = Mutex<[Int]>([])
    let allDone = DispatchSemaphore(value: 0)
    for idx in 0..<5 {
      worker.enqueue {
        #expect(Thread.current.stackSize >= 4 * 1024 * 1024)
        let done = order.withLock { list -> Bool in
          list.append(idx)
          return list.count == 5
        }
        if done { allDone.signal() }
      }
    }
    #expect(allDone.wait(timeout: .now() + 5) == .success)
    #expect(order.withLock { $0 } == [0, 1, 2, 3, 4])
  }
}
