import KettuKit
import SwiftUI

/// The sessions and tasks a computer has outside any project, opened from Home's No project row:
/// the same page as a project's.
struct NoProjectPage: View {
  let host: HostModel

  var body: some View {
    ProjectPage(host: host, path: nil)
  }
}
