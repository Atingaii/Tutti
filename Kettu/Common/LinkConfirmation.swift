import KettuKit
import Observation
import SwiftUI

/// A web link tapped in a reply, asked about before it opens: the site large, the whole address
/// under it with the site in bold. Only http and https ask; the page names where it really goes when
/// text before an @ makes it look like another site.
@MainActor
@Observable
final class LinkConfirmation {
  static let shared = LinkConfirmation()

  var pending: PendingLink?

  struct PendingLink: Identifiable {
    let id = UUID()
    let url: URL
  }

  /// Asks about a web link; anything else is not for this page.
  func ask(_ url: URL) -> Bool {
    guard url.scheme == "http" || url.scheme == "https", url.host() != nil else { return false }
    pending = PendingLink(url: url)
    return true
  }
}

extension View {
  /// Shows the confirmation for the link a reply asked about, once at the root.
  func linkConfirmation() -> some View {
    modifier(LinkConfirmationHost())
  }
}

private struct LinkConfirmationHost: ViewModifier {
  @State private var confirmation = LinkConfirmation.shared

  func body(content: Content) -> some View {
    content.sheet(item: $confirmation.pending) { link in
      LinkConfirmationSheet(url: link.url)
    }
  }
}

private struct LinkConfirmationSheet: View {
  let url: URL
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var height: CGFloat = 260
  @ScaledMetric(relativeTo: .title2) private var domainSize: CGFloat = 22

  /// The site, without a leading www.
  private var site: String {
    let host = url.host(percentEncoded: false) ?? ""
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }

  /// What a reader takes for the site when the address has a user part, as in
  /// `https://github.com@example.net`.
  private var lookalike: String? {
    guard let user = url.user(percentEncoded: false), !user.isEmpty else { return nil }
    return user
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Group {
          if let icon = SiteIcons.shared.icon(for: url) {
            Image(uiImage: icon).resizable().frame(width: 20, height: 20)
          } else {
            Image(icon: .globe).font(Typography.icon(16, .medium)).accessibilityHidden(true)
              .foregroundStyle(Palette.ink2)
          }
        }
        .frame(width: 40, height: 40)
        .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: site)
            .font(.system(size: domainSize, weight: .semibold))
            .tracking(-0.4)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.middle)
          Text("Open this link?")
            .font(.footnote)
            .foregroundStyle(Palette.ink3)
        }
      }
      Text(address)
        .font(Typography.mono(12.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .lineSpacing(2)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.top, 14)
      if let lookalike {
        HStack(alignment: .top, spacing: 8) {
          Image(icon: .alert).font(Typography.icon(13, .medium)).accessibilityHidden(
            true)
          Text("This link goes to \(site), not \(lookalike).")
        }
        .font(.footnote)
        .foregroundStyle(Palette.warning)
        .padding(.top, 10)
      }
      HStack(spacing: 10) {
        Button("Cancel") { dismiss() }
          .buttonStyle(.secondary(.large, fill: true))
        Button("Open") {
          dismiss()
          openURL(url)
        }
        .buttonStyle(.primary(.large, fill: true))
      }
      .padding(.top, 16)
    }
    .padding(.horizontal, 18)
    .padding(.top, 24)
    .padding(.bottom, 12)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { measured in
      guard measured > 0, GeometrySafety.valueChangedMeaningfully(from: height, to: measured) else { return }
      height = measured
    }
    .presentationDetents([.height(GeometrySafety.detentHeight(height, fallback: 260))])
    .presentationDragIndicator(.visible)
    .presentationBackground(Palette.card)
  }

  /// The whole address, the site in bold.
  private var address: AttributedString {
    var text = AttributedString(url.absoluteString)
    if let host = url.host(percentEncoded: true), let range = text.range(of: host) {
      text[range].font = Typography.mono(12.5, relativeTo: .footnote).weight(.semibold)
      text[range].foregroundColor = Palette.ink
    }
    return text
  }
}
