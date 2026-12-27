import Foundation

// Links to an artifact, or to a place in it, which the artifact tools give an agent to write in a
// reply: `kettu://artifact/<id>`, then `/<kind>/…` for a place. Rules follow the hosts' own
// `artifact-links.ts`. The text is an agent's, so it is not trusted: a link only ever names an
// artifact of the thread's computer.

extension Artifacts {
  /// The artifact a link names, else nil. A place in it is checked for its form only, as the
  /// viewer opens the whole artifact; a query or a fragment makes it no link.
  public static func id(link: String) -> String? {
    let prefix = "kettu://artifact/"
    guard link.utf8.count <= 2000, link.hasPrefix(prefix), !link.contains(where: { $0 == "?" || $0 == "#" })
    else { return nil }
    let parts = link.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
    guard let id = parts.first, id.hasPrefix("art_"), id.utf8.count == 30,
      id.utf8.dropFirst(4).allSatisfy({ "0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8.contains($0) })
    else { return nil }
    guard parts.count > 1 else { return String(id) }
    let count = parts.count - 2
    let fits =
      switch parts[1] {
      case "page", "frame", "slide": count == 1
      case "section": count == 1 || count == 2
      case "node", "range": count == 2
      case "file": count >= 1
      default: false
      }
    return fits && parts.dropFirst(2).allSatisfy({ !$0.isEmpty }) ? String(id) : nil
  }
}
