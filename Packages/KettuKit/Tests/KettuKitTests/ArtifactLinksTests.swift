import Testing

@testable import KettuKit

private let artifactId = "art_01J9Z3K4V5W6X7Y8Z9A0B1C2D3"

@Test func artifactLinksNameTheirArtifact() {
  let link = "kettu://artifact/\(artifactId)"
  let places = [
    "", "/page/canvas-2", "/frame/p_ab12", "/section/risks", "/section/risks/3-ship", "/slide/4",
    "/node/refund/check", "/range/Sheet%201/B4:D6", "/file/docs/pricing.html",
  ]
  for place in places { #expect(Artifacts.id(link: link + place) == artifactId, "\(place)") }
}

@Test func otherLinksNameNoArtifact() {
  let link = "kettu://artifact/\(artifactId)"
  let others = [
    "kettu://artifact/", "kettu://artifact/art_123", "kettu://artifact/\(artifactId.lowercased())",
    "kettu://session/\(artifactId)", "https://artifact/\(artifactId)", "\(link)/", "\(link)/page",
    "\(link)/page/a/b", "\(link)/delete/now", "\(link)?version=1", "\(link)#top", "\(link)/file//a.html",
  ]
  for other in others { #expect(Artifacts.id(link: other) == nil, "\(other)") }
}
