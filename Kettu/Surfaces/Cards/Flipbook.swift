import KettuKit
import SwiftUI

// The system freezes SwiftUI's animations in a Live Activity and draws it again only when its
// content changes. What does run on by itself there is a timer's text. `KettuBeat.ttf`
// (`tools/island-beat`) writes a timer as one square that is there in even seconds and gone in odd
// ones, so a timer that began a part of a second later is a mask that opens that much later. Pages
// under such masks turn by themselves, with no push and the app closed.

extension EnvironmentValues {
  /// How the pages turn. Only the widget extension sets it, for the closed island: the font is not
  /// in the app, and every other place holds still.
  @Entry var islandMotion = IslandMotion.still
}

/// Plays pictures in a round that starts over every `IslandMotion.round` seconds. `picture` draws
/// one from where in the round it stands, from 0 up to 1, and `still` what stands there when
/// nothing may move.
///
/// Every page takes a timer or two, and the system refuses an activity of more than 2 MB and ends it.
/// So check the size of the archive before adding pages or places that use this ("Moving pictures in
/// the island" in `docs/development.md`).
struct Flipbook<Picture: View, Still: View>: View {
  let size: CGFloat
  /// Room around the picture for what sways out of its square.
  var margin: CGFloat = 0
  /// The pages after which more would show nothing new.
  var most = Int.max
  /// Each picture hides the one before by itself, as one of the same shapes in solid colors does.
  var covers = false
  @ViewBuilder let picture: (Double) -> Picture
  @ViewBuilder let still: Still
  @Environment(\.islandMotion) private var motion
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  /// Timers are drawn a frame apart even when they are due together. So a page comes this much before
  /// the last one goes: for a moment there are two, and never none.
  private static var overlap: TimeInterval { 1 / 30 }

  private var side: CGFloat { size + margin * 2 }
  private var pages: Int { min(motion.pages, most) }

  var body: some View {
    if motion == .still || reduceMotion || isLuminanceReduced {
      still
    } else {
      let half = pages / 2
      // Even to the second, so an activity drawn again goes on where it was.
      let round = TimeInterval(IslandMotion.round)
      let start = Date(
        timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate / round).rounded(.down) * round - 60)
      ZStack {
        if covers {
          page(0)
          ForEach(1..<half, id: \.self) { turn(to: $0, from: start) }
          // A mask stays open for one second, half a round. The second half lies over the first as one
          // sheet, and is taken away when the round starts over.
          ZStack {
            page(half)
            ForEach((half + 1)..<(half * 2), id: \.self) { turn(to: $0, from: start) }
          }
          .compositingGroup()
          .mask { beat(half, from: start) }
        } else {
          ForEach(0..<pages, id: \.self) { alone($0, from: start) }
        }
      }
      .compositingGroup()
      .frame(width: size, height: size)
    }
  }

  private func turn(to index: Int, from start: Date) -> some View {
    page(index).mask { beat(index, from: start) }
  }

  /// A page that does not cover the others goes when the next one has come: its second mask is the
  /// next page's beat a second early, so it shuts just as that one opens. Nothing here is cut with a
  /// blend mode. A Mac draws the closed island in its menu bar, and a cut it leaves out shows the
  /// beat's squares as they are, solid white and blinking.
  private func alone(_ index: Int, from start: Date) -> some View {
    turn(to: index, from: start).mask { beat(index + 1, from: start, late: Self.overlap - 1) }
  }

  private func page(_ index: Int) -> some View {
    picture(Double(index) / Double(pages)).frame(width: side, height: side)
  }

  private func beat(_ index: Int, from start: Date, late: TimeInterval = 0) -> some View {
    Beat(start: start.addingTimeInterval(Double(index * IslandMotion.round) / Double(pages) + late), side: side)
  }
}

/// A square that is there for one second and gone for the next, from `start` on.
private struct Beat: View {
  let start: Date
  let side: CGFloat

  var body: some View {
    Text(start, style: .timer)
      .font(.custom("KettuBeat-Regular", fixedSize: side))
      // The font knows these digits only.
      .environment(\.locale, Locale(identifier: "en_US_POSIX"))
      .multilineTextAlignment(.trailing)
      .lineLimit(1)
      // A timer keeps room for all its digits; only the last one is drawn, at the end.
      .frame(width: side * 9, height: side, alignment: .trailing)
      .frame(width: side, height: side, alignment: .trailing)
      .clipped()
  }
}

/// The running dots, going round where the island moves.
struct IslandDots: View {
  let size: CGFloat
  @Environment(\.islandMotion) private var motion

  var body: some View {
    // Eight dots stand round the edge, so sixteen pages show every step of going round twice. With
    // fewer it goes round once, or the eye could not follow it.
    let steps = 16
    let rounds = motion.pages >= steps ? 2.0 : 1.0
    Flipbook(size: size, most: steps, covers: true) { at in
      StillDots(size: size, shades: DotMatrix.chase(at: at * rounds), isSolid: true)
    } still: {
      StillDots(size: size)
    }
  }
}

/// A Bot's face in the island. At work it sways where the island moves; every other face holds
/// still, since it says something that stays.
struct IslandFace: View {
  let key: String?
  let mood: BotMood
  let size: CGFloat
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks

  var body: some View {
    if mood == .working {
      let shape = faces.face(key)?.shape ?? .tile
      // Read once for all the pages, which the archive then keeps once too.
      let picture = faces.image(key, mood, white: inks.isWhite, points: FaceView.side(size, shape))
      let face = FaceView(key: key, mood: mood, size: size, badge: false, picture: picture)
      Flipbook(size: size, margin: 2) { at in
        let turn = at * 2 * .pi
        if shape == .figure {
          face
            .scaleEffect(y: 1 + 0.05 * sin(turn * 2), anchor: .bottom)
            .rotationEffect(.degrees(5 * sin(turn)))
            .offset(y: size * 0.036 * cos(turn * 2))
        } else {
          // A tile would look loose if it swayed: it breathes.
          face.scaleEffect(0.95 + 0.05 * cos(turn * 2))
        }
      } still: {
        face
      }
    } else {
      FaceView(key: key, mood: mood, size: size, badge: false)
    }
  }
}
