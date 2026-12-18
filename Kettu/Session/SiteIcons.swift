import KettuKit
import Observation
import UIKit

/// The icons of the sites that links and remote MCP servers point to, loaded from Google's favicon
/// service as `SiteIcon` allows, without cookies, falling back from a subdomain to its registrable
/// domain when the subdomain has no icon, and kept in the device's caches: an icon for a month and
/// a missing-icon answer for a day.
@Observable
final class SiteIcons {
  static let shared = SiteIcons()

  /// Drawn as links show them, by full site host, each observed on its own.
  @ObservationIgnored private let icons = ObservedByKey<String, UIImage>()
  @ObservationIgnored private var order: [String] = []
  private static let maxKept = 200
  /// Sites currently being loaded so duplicate callers share one load.
  @ObservationIgnored private var loading: Set<String> = []
  /// Incremented on `clear()` so in-flight loads do not populate stale icons.
  @ObservationIgnored private var generation = 0
  /// Where the icons are kept on disk.
  static let folder = URL.cachesDirectory.appending(path: "SiteIcons", directoryHint: .isDirectory)
  @ObservationIgnored private let store: SiteIconStore

  private init() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 10
    let session = URLSession(configuration: configuration)
    let isValidImage: SiteIconStore.Validator = { UIImage(data: $0) != nil }
    self.store = SiteIconStore(
      folder: SiteIcons.folder,
      validate: isValidImage,
      fetch: SiteIconStore.urlSessionFetcher(session: session, validate: isValidImage))
  }

  /// The icon of a link's site, once it is loaded.
  func icon(for link: URL) -> UIImage? {
    SiteIcon.site(of: link).flatMap { icons[$0] }
  }

  /// Loads the icons of the links' sites not in memory yet: from the caches, else the service,
  /// falling back to each site's registrable domain when the full host has no icon.
  func load(_ links: [URL]) async {
    for link in links {
      guard let site = SiteIcon.site(of: link) else { continue }
      if icons[site] != nil { continue }
      guard loading.insert(site).inserted else { continue }
      let gen = generation
      defer { if generation == gen { loading.remove(site) } }
      guard let data = await store.load(for: link), generation == gen else { continue }
      let image = await Task.detached(priority: .utility) { () -> UIImage? in
        UIImage(data: data).map(Self.drawn)
      }.value
      guard generation == gen, let image else { continue }
      storeIcon(site, image)
    }
  }

  /// Forgets all cached icons in memory and cancels in-flight loads.
  func clear() async {
    generation += 1
    loading.removeAll()
    for site in order { icons[site] = nil }
    order.removeAll()
    await store.clear()
  }

  private func storeIcon(_ site: String, _ image: UIImage) {
    icons[site] = image
    order.removeAll { $0 == site }
    order.append(site)
    while order.count > Self.maxKept {
      let old = order.removeFirst()
      icons[old] = nil
    }
  }

  /// 16 points with 3-point corners.
  private nonisolated static func drawn(_ image: UIImage) -> UIImage {
    let size = CGSize(width: 16, height: 16)
    return UIGraphicsImageRenderer(size: size).image { _ in
      UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3).addClip()
      image.draw(in: CGRect(origin: .zero, size: size))
    }
  }
}
