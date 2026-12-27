import Foundation
import Synchronization

/// Runs work serially on an on-demand `Thread` configured with a large stack (default 8 MB),
/// isolating deeply recursive framework serialization (such as MetricKit's
/// `MXDiagnosticPayload.jsonRepresentation()`) from 512 KB libdispatch worker threads and the
/// 1 MB iOS main thread. The thread exits cleanly once queued work drains.
public final class LargeStackWorker: Sendable {
  public static let defaultStackSize = 8 * 1024 * 1024
  private static let minStackSize = 512 * 1024
  private static let pageSize = 4096

  /// Shared serial worker used by MetricKit crash and metric report serialization.
  public static let shared = LargeStackWorker(name: "sh.kettu.metrickit.serialize")

  private struct State {
    var queue: [@Sendable () -> Void] = []
    var running = false
  }

  public let stackSize: Int
  public let name: String
  private let state = Mutex(State())

  public init(stackSize: Int = LargeStackWorker.defaultStackSize, name: String = "sh.kettu.large-stack") {
    self.stackSize = Self.normalizedStackSize(stackSize)
    self.name = name
  }

  /// Normalizes `requested` up to a valid 4 KB page multiple of at least 512 KB.
  public static func normalizedStackSize(_ requested: Int) -> Int {
    let clamped = max(minStackSize, requested)
    let remainder = clamped % pageSize
    return remainder == 0 ? clamped : clamped + (pageSize - remainder)
  }

  /// Enqueues `work` to execute off the caller's thread on the large-stack worker thread.
  public func enqueue(_ work: @escaping @Sendable () -> Void) {
    let shouldSpawn = state.withLock { state -> Bool in
      state.queue.append(work)
      if state.running { return false }
      state.running = true
      return true
    }
    guard shouldSpawn else { return }
    let thread = Thread { [weak self] in
      self?.drain()
    }
    thread.name = name
    thread.qualityOfService = .utility
    thread.stackSize = stackSize
    thread.start()
  }

  /// Synchronously executes `work` on a dedicated large-stack thread and returns its result.
  public static func runSync<T: Sendable>(
    stackSize: Int = LargeStackWorker.defaultStackSize,
    name: String = "sh.kettu.large-stack.sync",
    _ work: @escaping @Sendable () -> T
  ) -> T {
    let resultBox = Mutex<T?>(nil)
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
      let value = work()
      resultBox.withLock { $0 = value }
      done.signal()
    }
    thread.name = name
    thread.qualityOfService = .utility
    thread.stackSize = normalizedStackSize(stackSize)
    thread.start()
    done.wait()
    return resultBox.withLock { $0! }
  }

  private func drain() {
    while true {
      let next: (@Sendable () -> Void)? = state.withLock { state in
        if state.queue.isEmpty {
          state.running = false
          return nil
        }
        return state.queue.removeFirst()
      }
      guard let next else { return }
      next()
    }
  }
}

/// Iterative, O(1) C-stack-depth safeguards for MetricKit diagnostic JSON payloads whose recursive
/// `MXCallStackTree` `subFrames` chains can otherwise overflow stack-limited parsers and serializers.
public enum DiagnosticPayloadSafety {
  /// Maximum nested `subFrames` depth retained per call stack frame chain.
  public static let defaultMaxSubFrameDepth = 64
  /// Maximum total JSON container (`{` / `[`) nesting depth retained anywhere in a payload.
  /// Sized above `defaultMaxSubFrameDepth * 2 + 16` so normal 64-frame call stacks are never clipped.
  public static let defaultMaxContainerDepth = 200

  /// Computes the maximum `{` / `[` nesting depth of a JSON UTF-8 buffer iteratively in O(N) time
  /// and O(1) call-stack depth.
  public static func maxJSONNestingDepth(of data: Data) -> Int {
    data.withUnsafeBytes { raw in
      guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
      let count = raw.count
      var i = 0
      var depth = 0
      var maxDepth = 0
      var inString = false
      while i < count {
        let b = bytes[i]
        if inString {
          if b == 0x5C {  // '\'
            i += 2
            continue
          }
          if b == 0x22 {  // '"'
            inString = false
          }
        } else {
          switch b {
          case 0x22:  // '"'
            inString = true
          case 0x7B, 0x5B:  // '{', '['
            depth += 1
            if depth > maxDepth { maxDepth = depth }
          case 0x7D, 0x5D:  // '}', ']'
            if depth > 0 { depth -= 1 }
          default:
            break
          }
        }
        i += 1
      }
      return maxDepth
    }
  }

  /// Bounds deeply nested MetricKit `subFrames` arrays and arbitrary JSON container nesting
  /// iteratively without recursion.
  ///
  /// Payloads whose total nesting depth is already within `min(maxSubFrameDepth, maxContainerDepth)`
  /// are returned unchanged in a single linear scan with zero allocations. Deeper `subFrames`
  /// arrays are replaced with `[]` alongside `"subFramesTruncated":true` and
  /// `"truncatedSubFramesCount":<n>` on the parent frame so diagnostics remain valid JSON and
  /// safe for any downstream `JSONSerialization` call.
  public static func sanitizeDiagnosticJSON(
    _ data: Data,
    maxSubFrameDepth: Int = defaultMaxSubFrameDepth,
    maxContainerDepth: Int = defaultMaxContainerDepth
  ) -> Data {
    let subLimit = max(1, maxSubFrameDepth)
    let containerLimit = max(subLimit * 2 + 16, maxContainerDepth)
    let observedDepth = maxJSONNestingDepth(of: data)
    guard observedDepth > subLimit else { return data }

    return data.withUnsafeBytes { raw in
      guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return data }
      guard
        let rewritten = rewriteJSON(
          bytes: bytes, count: raw.count, maxSubFrameDepth: subLimit, maxContainerDepth: containerLimit)
      else {
        return data
      }
      return rewritten
    }
  }

  // MARK: - Iterative JSON rewriter

  private enum Frame {
    case object(expectingKey: Bool, pendingSubFrames: Bool, subFrameDepth: Int)
    case array(isSubFrames: Bool, subFrameDepth: Int)

    var subFrameDepth: Int {
      switch self {
      case .object(_, _, let depth), .array(_, let depth): depth
      }
    }
  }

  /// ASCII bytes of `"subFrames"`.
  private static let subFramesLiteral: [UInt8] = Array("\"subFrames\"".utf8)
  private static let truncatedTailBytes: [UInt8] = Array(
    "],\"subFramesTruncated\":true,\"truncatedSubFramesCount\":".utf8)
  private static let emptyArrayOpen: UInt8 = 0x5B  // '['
  private static let nullBytes: [UInt8] = Array("null".utf8)

  private static func rewriteJSON(
    bytes: UnsafePointer<UInt8>,
    count: Int,
    maxSubFrameDepth: Int,
    maxContainerDepth: Int
  ) -> Data? {
    var out = Data()
    out.reserveCapacity(min(count, 256 * 1024))
    var stack: [Frame] = []
    stack.reserveCapacity(64)

    var i = 0
    while i < count {
      skipWhitespace(bytes, count: count, index: &i, copyTo: &out)
      guard i < count else { break }

      let b = bytes[i]
      switch b {
      case 0x7D:  // '}'
        guard case .object = stack.last else { return nil }
        stack.removeLast()
        out.append(b)
        i += 1

      case 0x5D:  // ']'
        guard case .array = stack.last else { return nil }
        stack.removeLast()
        out.append(b)
        i += 1

      case 0x2C:  // ','
        if let lastIndex = stack.indices.last, case .object(_, _, let depth) = stack[lastIndex] {
          stack[lastIndex] = .object(expectingKey: true, pendingSubFrames: false, subFrameDepth: depth)
        }
        out.append(b)
        i += 1

      case 0x3A:  // ':'
        out.append(b)
        i += 1

      case 0x22:  // '"'
        let start = i
        guard scanStringEnd(bytes, count: count, index: &i) else { return nil }
        out.append(bytes.advanced(by: start), count: i - start)
        if let lastIndex = stack.indices.last,
          case .object(let expectingKey, _, let depth) = stack[lastIndex]
        {
          if expectingKey {
            let isSubFrames = equalsBytes(bytes.advanced(by: start), length: i - start, literal: subFramesLiteral)
            stack[lastIndex] = .object(expectingKey: false, pendingSubFrames: isSubFrames, subFrameDepth: depth)
          } else {
            stack[lastIndex] = .object(expectingKey: false, pendingSubFrames: false, subFrameDepth: depth)
          }
        }

      case 0x5B:  // '['
        let currentDepth = stack.last?.subFrameDepth ?? 0
        let isSubFramesValue: Bool
        if let lastIndex = stack.indices.last,
          case .object(_, let pendingSubFrames, let depth) = stack[lastIndex]
        {
          isSubFramesValue = pendingSubFrames
          stack[lastIndex] = .object(expectingKey: false, pendingSubFrames: false, subFrameDepth: depth)
        } else {
          isSubFramesValue = false
        }

        if isSubFramesValue && currentDepth >= maxSubFrameDepth {
          guard let omitted = skipBalancedContainer(bytes, count: count, index: &i) else { return nil }
          out.append(emptyArrayOpen)
          if omitted > 0 {
            out.append(contentsOf: truncatedTailBytes)
            out.append(contentsOf: String(omitted).utf8)
          } else {
            out.append(0x5D)  // ']'
          }
        } else if stack.count >= maxContainerDepth {
          guard skipBalancedContainer(bytes, count: count, index: &i) != nil else { return nil }
          out.append(contentsOf: nullBytes)
        } else {
          out.append(b)
          stack.append(.array(isSubFrames: isSubFramesValue, subFrameDepth: currentDepth))
          i += 1
        }

      case 0x7B:  // '{'
        let nextSubFrameDepth: Int
        if let lastIndex = stack.indices.last {
          switch stack[lastIndex] {
          case .object(_, _, let depth):
            stack[lastIndex] = .object(expectingKey: false, pendingSubFrames: false, subFrameDepth: depth)
            nextSubFrameDepth = depth
          case .array(let isSubFrames, let depth):
            nextSubFrameDepth = isSubFrames ? depth + 1 : depth
          }
        } else {
          nextSubFrameDepth = 0
        }

        if stack.count >= maxContainerDepth {
          guard skipBalancedContainer(bytes, count: count, index: &i) != nil else { return nil }
          out.append(contentsOf: nullBytes)
        } else {
          out.append(b)
          stack.append(.object(expectingKey: true, pendingSubFrames: false, subFrameDepth: nextSubFrameDepth))
          i += 1
        }

      default:
        // Primitive token: number, true, false, null.
        let start = i
        while i < count {
          let c = bytes[i]
          if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x2C || c == 0x7D || c == 0x5D || c == 0x3A {
            break
          }
          i += 1
        }
        guard i > start else { return nil }
        out.append(bytes.advanced(by: start), count: i - start)
        if let lastIndex = stack.indices.last,
          case .object(_, _, let depth) = stack[lastIndex]
        {
          stack[lastIndex] = .object(expectingKey: false, pendingSubFrames: false, subFrameDepth: depth)
        }
      }
    }

    guard stack.isEmpty else { return nil }
    return out
  }

  private static func skipWhitespace(
    _ bytes: UnsafePointer<UInt8>, count: Int, index: inout Int, copyTo out: inout Data
  ) {
    let start = index
    while index < count {
      let c = bytes[index]
      if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
        index += 1
      } else {
        break
      }
    }
    if index > start {
      out.append(bytes.advanced(by: start), count: index - start)
    }
  }

  /// Advances `index` past a JSON string starting at `"`, returning false if unterminated.
  private static func scanStringEnd(_ bytes: UnsafePointer<UInt8>, count: Int, index: inout Int) -> Bool {
    guard index < count, bytes[index] == 0x22 else { return false }
    index += 1
    while index < count {
      let c = bytes[index]
      if c == 0x5C {  // '\'
        index += 2
        if index > count { return false }
        continue
      }
      if c == 0x22 {  // '"'
        index += 1
        return true
      }
      index += 1
    }
    return false
  }

  /// Iteratively skips a balanced `{...}` or `[...]` value starting at `index`, returning the
  /// number of JSON objects (`{`) encountered inside the skipped container, or `nil` if malformed.
  private static func skipBalancedContainer(_ bytes: UnsafePointer<UInt8>, count: Int, index: inout Int) -> Int? {
    guard index < count, bytes[index] == 0x5B || bytes[index] == 0x7B else { return nil }
    var depth = 0
    var objectCount = 0
    var inString = false
    while index < count {
      let c = bytes[index]
      if inString {
        if c == 0x5C {
          index += 2
          if index > count { return nil }
          continue
        }
        if c == 0x22 {
          inString = false
        }
      } else {
        switch c {
        case 0x22:
          inString = true
        case 0x7B:  // '{'
          depth += 1
          objectCount += 1
        case 0x5B:  // '['
          depth += 1
        case 0x7D, 0x5D:  // '}', ']'
          depth -= 1
          if depth == 0 {
            index += 1
            return objectCount
          }
          if depth < 0 { return nil }
        default:
          break
        }
      }
      index += 1
    }
    return nil
  }

  private static func equalsBytes(_ ptr: UnsafePointer<UInt8>, length: Int, literal: [UInt8]) -> Bool {
    guard length == literal.count else { return false }
    for idx in 0..<length where ptr[idx] != literal[idx] {
      return false
    }
    return true
  }
}
