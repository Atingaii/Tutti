// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "KettuKit",
  defaultLocalization: "en",
  // macOS only so `swift test` runs on the host; the app is iOS only.
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [
    .library(name: "KettuKit", targets: ["KettuKit"]),
    .library(name: "KettuHighlight", targets: ["KettuHighlight"]),
    .library(name: "KettuTerminal", targets: ["KettuTerminal"]),
    .library(name: "KettuP2P", targets: ["KettuP2P"]),
  ],
  dependencies: [
    // 1.19 and later run a build plugin on the library, which Xcode and CI would have to trust.
    .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.18.0"),
    .package(
      url: "https://github.com/tree-sitter/swift-tree-sitter", revision: "08ef81eb8620617b55b08868126707ad72bf754f"),
    .package(url: "https://github.com/HaishinKit/libdatachannel-xcframework", exact: "0.25.0"),
    // Later releases of the JavaScript, Python, YAML and CSS grammars add their scanner only when
    // the manifest runs in the package's folder, which SwiftPM does not do, and fail to link.
    .package(url: "https://github.com/tree-sitter/tree-sitter-typescript", exact: "0.23.2"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-javascript", exact: "0.23.1"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-python", exact: "0.23.6"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-go", exact: "0.25.0"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-rust", exact: "0.24.2"),
    // Its plain tags lack the generated parser.
    .package(url: "https://github.com/alex-pinkus/tree-sitter-swift", exact: "0.7.4-with-generated-files"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-json", exact: "0.24.8"),
    .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-yaml", exact: "0.7.0"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-bash", exact: "0.25.1"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-css", exact: "0.23.2"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-html", exact: "0.23.2"),
  ],
  targets: [
    .target(name: "KettuKit", resources: [.process("Resources")]),
    .target(
      name: "KettuHighlight",
      dependencies: [
        .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
        .product(name: "TreeSitterTypeScript", package: "tree-sitter-typescript"),
        .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
        .product(name: "TreeSitterPython", package: "tree-sitter-python"),
        .product(name: "TreeSitterGo", package: "tree-sitter-go"),
        .product(name: "TreeSitterRust", package: "tree-sitter-rust"),
        .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
        .product(name: "TreeSitterJSON", package: "tree-sitter-json"),
        .product(name: "TreeSitterYAML", package: "tree-sitter-yaml"),
        .product(name: "TreeSitterBash", package: "tree-sitter-bash"),
        .product(name: "TreeSitterCSS", package: "tree-sitter-css"),
        .product(name: "TreeSitterHTML", package: "tree-sitter-html"),
      ]),
    .target(
      name: "KettuTerminal",
      dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm", condition: .when(platforms: [.iOS]))]),
    .target(
      name: "KettuP2P",
      dependencies: [
        "KettuKit",
        .product(name: "libdatachannel", package: "libdatachannel-xcframework"),
      ]),
    .testTarget(
      name: "KettuKitTests", dependencies: ["KettuKit", "KettuHighlight", "KettuP2P"], resources: [.copy("Resources")]),
  ]
)
