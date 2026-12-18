import KettuKit
import SwiftUI

/// The ring on a white disc, where a session's row has its agent's mark.
struct TaskMark: View {
  let task: TaskSummary
  var size: CGFloat = 28

  var body: some View {
    Bubble(size: size) { TaskRing(task: task, size: size * 0.62) }
  }
}
