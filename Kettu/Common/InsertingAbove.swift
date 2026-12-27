import SwiftUI

/// Runs a change that puts rows into a `List` above those on screen, which stay where they are, a
/// scroll under way included.
///
/// Many rows added by a change without an animation make the list load anew: it makes every row on
/// screen again, forgets how tall the others are and loses its place. One that lasts no time makes
/// it insert the rows instead.
func insertingAbove(_ change: () -> Void) {
  withAnimation(.linear(duration: 0), change)
}
