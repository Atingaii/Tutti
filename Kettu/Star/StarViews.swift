import KettuKit
import SwiftUI

/// GitHub's mark.
struct GitHubMark: View {
  var size: CGFloat = 16

  var body: some View {
    VectorShape(path: githubMark, viewBox: CGRect(x: 0, y: 0, width: 16, height: 16))
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

enum StarInk {
  /// The ask's warm gradient, fox orange to amber.
  static let warm = LinearGradient(
    colors: [Palette.attDot, Palette.limitWarn], startPoint: .leading, endPoint: .trailing)
}

/// The one Star button every place shares: the hollow star and Star, a spinner while it stars,
/// then the star filled in fox orange and Starred, with a burst when it was starred here. ↗ when
/// it opens the repository in Safari instead.
struct StarButton: View {
  var small = false
  var wide = false
  @Environment(AppModel.self) private var app
  @Environment(\.openURL) private var openURL

  var body: some View {
    let phase = app.star.phase(app)
    let browser = app.star.via(app) == nil
    Button {
      Task { await app.star.star(app) { openURL($0) } }
    } label: {
      HStack(spacing: 6) {
        if phase == .starring {
          ProgressView().controlSize(.mini)
        } else {
          StarGlyph(on: phase == .starred, size: small ? 15 : 17)
        }
        switch phase {
        case .idle: Text("Star")
        case .starring: Text("Starring…")
        case .starred: Text("Starred")
        }
        if browser && phase == .idle {
          Image(icon: .external).font(Typography.icon(small ? 13 : 15)).foregroundStyle(Palette.faint)
        }
      }
      .foregroundStyle(phase == .starring ? Palette.ink2 : Palette.ink)
      .frame(maxWidth: wide ? .infinity : nil)
      .fixedSize(horizontal: !wide, vertical: false)
    }
    .buttonStyle(.secondary(small ? .small : .regular, fill: wide))
    .disabled(phase != .idle)
    .accessibilityHint(browser ? Text("Opens the repository in Safari") : Text(verbatim: ""))
  }
}

/// The fox-orange star, hollow until starred; it pops and throws a burst of small stars when the
/// star was made while it is on screen.
struct StarGlyph: View {
  let on: Bool
  var size: CGFloat = 14
  @Environment(AppModel.self) private var app
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var seen: Int?
  @State private var thrown = false

  var body: some View {
    Image(icon: on ? .starFill : .star)
      .font(Typography.icon(size))
      .foregroundStyle(Palette.attDot)
      .scaleEffect(thrown && !reduceMotion ? 1.25 : 1)
      .overlay {
        if !reduceMotion {
          ForEach(0..<8, id: \.self) { index in
            let angle = Double(index) * .pi / 4 + (index.isMultiple(of: 2) ? 0.2 : -0.1)
            let reach = thrown ? (index.isMultiple(of: 2) ? 20.0 : 14.0) : 0
            Image(icon: .star)
              .font(.system(size: index.isMultiple(of: 3) ? 8 : 6))
              .foregroundStyle(index.isMultiple(of: 2) ? Palette.limitWarn : Palette.attDot)
              .offset(x: cos(angle) * reach, y: sin(angle) * reach)
              .opacity(thrown ? 0 : 1)
              .opacity(seen.map { app.star.burst > $0 } ?? false ? 1 : 0)
          }
        }
      }
      .onAppear { seen = app.star.burst }
      .onChange(of: app.star.burst) { _, _ in
        guard !reduceMotion else { return }
        thrown = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.55)) { thrown = true }
      }
  }
}

/// The one-time card under the account in You (`.starcard`): GitHub's mark and the repository, the
/// ask with its last half in a warm gradient, and a Star button over a soft fox glow at the card's
/// bottom. The whole card is not a button.
struct StarCard: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let done = app.star.phase(app) == .starred
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        GitHubMark(size: 17)
        Text(verbatim: "Atingaii/Tutti").font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
        Spacer(minLength: 0)
        if !done {
          Button {
            app.star.dismiss(app)
          } label: {
            RoundIcon(icon: .close, size: 26).contentShape(Circle())
          }
          .buttonStyle(.plain)
          .padding(.trailing, -4)
          .accessibilityLabel("Close")
        }
      }
      .frame(minHeight: 26)
      Group {
        if done {
          Text("Thanks for the star!").fontWeight(.medium).foregroundStyle(StarInk.warm)
        } else {
          Text(
            "\(Text("If you like Tutti, "))\(Text("give it a star.").fontWeight(.medium).foregroundStyle(StarInk.warm))"
          )
        }
      }
      .font(Typography.scaled(16, relativeTo: .callout))
      .contentTransition(.opacity)
      .padding(.top, 6)
      .padding(.bottom, 12)
      StarButton(wide: true)
    }
    .padding(.top, 11)
    .padding(.horizontal, 14)
    .padding(.bottom, 14)
    .background {
      GeometryReader { geo in
        Ellipse()
          .fill(
            RadialGradient(
              colors: [Palette.fox.opacity(done ? 0.5 : 0.38), Palette.fox.opacity(0)], center: .center,
              startRadius: 0, endRadius: 52)
          )
          .scaleEffect(x: geo.size.width * 0.88 / 104, y: 1)
          .frame(width: 104, height: 104)
          .blur(radius: 8)
          .position(x: geo.size.width / 2, y: geo.size.height)
      }
      .background(Palette.card)
    }
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .raised(.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .animation(.easeInOut(duration: 0.3), value: done)
  }
}

extension StarPrompt {
  /// Where the card's Star goes, under it in You: which computer's GitHub CLI, or Safari.
  func cardViaText(_ app: AppModel) -> Text {
    if let host = via(app) {
      Text("Stars with the GitHub CLI on \(host.displayName).")
    } else {
      Text("None of your computers online has GitHub CLI signed in, so Star opens the repository in Safari.")
    }
  }

  /// Where Star goes in About and Help.
  func viaText(_ app: AppModel) -> Text {
    if let host = via(app) {
      Text("Star uses the GitHub CLI on \(host.displayName).")
    } else {
      Text("Star opens the repository in Safari, since none of your computers online has GitHub CLI signed in.")
    }
  }
}

/// New session's quiet line over the composer while nothing is typed: GitHub's mark, a short
/// line, a small Star and a faint close that always shows, since a phone has no hover.
struct StarLine: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let done = app.star.phase(app) == .starred
    HStack(spacing: 7) {
      GitHubMark(size: 14).foregroundStyle(Palette.ink3)
      Group {
        if done { Text("Thanks for the star!") } else { Text("Tutti is free and open source.") }
      }
      .font(.footnote).foregroundStyle(.tertiary).lineLimit(1)
      StarButton(small: true)
      if !done {
        Button {
          app.star.dismiss(app)
        } label: {
          Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.faint)
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
      }
    }
    .frame(maxWidth: .infinity)
  }
}

/// The block at the end of onboarding: GitHub's mark, Kettu is free and open source, and Star.
/// Not starring goes on as usual.
struct StarBlock: View {
  var body: some View {
    HStack(spacing: 12) {
      GitHubMark(size: 17)
        .frame(width: 30, height: 30)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      VStack(alignment: .leading, spacing: 1) {
        Text("Tutti is free and open source").fontWeight(.medium)
        Text("A star on GitHub helps others find it.").font(.subheadline).foregroundStyle(.secondary)
      }
      Spacer(minLength: 6)
      StarButton(small: true)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .hairlineCard(radius: 16)
  }
}
