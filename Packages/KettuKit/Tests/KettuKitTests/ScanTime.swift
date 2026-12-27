import Foundation

/// How long a scan of a hostile text may take, measured so that a busy machine does not fail a test.
enum ScanTime {
  /// Several times what the scans take on a slow machine. One that goes over its text again for
  /// each of its characters takes seconds.
  static let limitMs: Double = 300

  /// The milliseconds the fastest of up to five runs of `body` took. Other work on the machine slows
  /// down some runs, a scan that takes too long is slow in all of them. The first run within the
  /// limit is enough, and one far over it is not tried again.
  static func fastestMs(_ body: () -> Void) -> Double {
    var fastest = Double.infinity
    for _ in 0..<5 {
      let start = ContinuousClock.now
      body()
      fastest = min(fastest, (ContinuousClock.now - start) / .milliseconds(1))
      if fastest < limitMs || fastest > limitMs * 10 { break }
    }
    return fastest
  }
}
