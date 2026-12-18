import KettuKit
import SwiftUI

// CGPath is immutable once built, so sharing it across threads is safe.
nonisolated struct VectorShape: Shape, @unchecked Sendable {
  let path: CGPath
  let viewBox: CGRect

  func path(in rect: CGRect) -> Path {
    let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
    let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
      .scaledBy(x: scale, y: scale)
      .translatedBy(x: -viewBox.midX, y: -viewBox.midY)
    return Path(path).applying(transform)
  }
}
