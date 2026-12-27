import Foundation
import Synchronization
import Testing

@testable import KettuKit

struct MediaAndFileLinkTests {
  // MARK: - Markdown preprocessing (spaced local destinations)

  @Test func prepareMarkdownWrapsSpacedLocalImagesAndLinks() {
    let input = """
      Inline image: ![shot](/Users/alice/My Shots/qa-1.jpg)
      Relative spaced image: ![grid](./output images/qa-2.png)
      Home spaced image: ![home](~/Desktop/My Folder/preview.webp)
      Spaced relative file: ![spu](SPU 01/qa-1.jpg)
      Spaced link: [qa-1.jpg](/Users/alice/My Shots/qa-1.jpg)
      Spaced file URI: [qa-1.jpg](file:///Users/alice/My Shots/qa-1.jpg)
      """
    let prepared = MediaReferences.prepareMarkdown(input)
    #expect(prepared.contains("![shot](</Users/alice/My Shots/qa-1.jpg>)"))
    #expect(prepared.contains("![grid](<./output images/qa-2.png>)"))
    #expect(prepared.contains("![home](<~/Desktop/My Folder/preview.webp>)"))
    #expect(prepared.contains("![spu](<SPU 01/qa-1.jpg>)"))
    #expect(prepared.contains("[qa-1.jpg](</Users/alice/My Shots/qa-1.jpg>)"))
    #expect(prepared.contains("[qa-1.jpg](<file:///Users/alice/My Shots/qa-1.jpg>)"))
  }

  @Test func prepareMarkdownLeavesCodeAndStandardLinksUntouched() {
    let input = """
      Web link with title: [Kettu](https://kettu.sh "Kettu Home")
      Inline code: `![shot](/Users/alice/My Shots/qa-1.jpg)`
      ```markdown
      ![shot](/Users/alice/My Shots/qa-1.jpg)
      ```
          ![indented](/Users/alice/My Shots/qa-1.jpg)
      """
    let prepared = MediaReferences.prepareMarkdown(input)
    #expect(prepared == input)
  }

  @Test func prepareMarkdownEscapesWindowsBackslashesBeforePunctuation() {
    let input = #"![win](C:\Users\alice\My Shots\!qa-1.jpg)"#
    let prepared = MediaReferences.prepareMarkdown(input)
    #expect(prepared == #"![win](<C:\Users\alice\My Shots\\!qa-1.jpg>)"#)
  }

  // MARK: - Inline media extraction & path resolution

  @Test func extractsExplicitImagesWithSpacesAndCJK() {
    let markdown = """
      ![图1](/Users/alice/中文目录/qa-1.jpg)
      ![图2](/Users/alice/My Shots/qa-2.png)
      ![图3](./sub/qa-3.webp)
      ![图4](file:///Users/alice/%E4%B8%AD%E6%96%87/qa-4.jpg)
      ![图5](SPU 01/qa-5.jpg)
      [qa-6.jpg](file:///Users/alice/中文 目录/qa-6.jpg)
      """
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(
      refs == [
        MediaReference(path: "/Users/alice/中文目录/qa-1.jpg", origin: .image),
        MediaReference(path: "/Users/alice/My Shots/qa-2.png", origin: .image),
        MediaReference(path: "./sub/qa-3.webp", origin: .image),
        MediaReference(path: "file:///Users/alice/%E4%B8%AD%E6%96%87/qa-4.jpg", origin: .image),
        MediaReference(path: "SPU 01/qa-5.jpg", origin: .image),
        MediaReference(path: "file:///Users/alice/%E4%B8%AD%E6%96%87%20%E7%9B%AE%E5%BD%95/qa-6.jpg", origin: .text),
      ])
  }

  @Test func ignoresGlobPatternsInInlineCodeAndLinks() {
    let markdown = """
      Checked all `qa-*.jpg` collages and `img_?.png` files, plus [wildcards](out/qa-*.jpg).
      Real file: `out/qa-1.jpg`.
      """
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(refs == [MediaReference(path: "out/qa-1.jpg", origin: .text)])
    #expect(MediaReferences.path("qa-*.jpg") == nil)
    #expect(MediaReferences.path("shot_?.png") == nil)
  }

  @Test func qualifiesBareFilenamesWithPrecedingInlineFolder() {
    let markdown = "Saved in `/tmp/spu-01/`: `qa-1.jpg`, `qa-2.jpg`."
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(
      refs == [
        MediaReference(path: "/tmp/spu-01/qa-1.jpg", origin: .text),
        MediaReference(path: "/tmp/spu-01/qa-2.jpg", origin: .text),
      ])
  }

  @Test func extractsMediaLinksFromMarkdownTables() {
    let markdown = """
      | SPU | Link |
      | --- | --- |
      | SPU-1 | [qa-1.jpg](spu1/qa-1.jpg) |
      | SPU-2 | [qa-1.jpg](/Users/alice/中文/spu2/qa-1.jpg) |
      | SPU-3 | [qa-1.jpg](file:///Users/alice/My%20Shots/spu3/qa-1.jpg) |
      """
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(
      refs == [
        MediaReference(path: "spu1/qa-1.jpg", origin: .text),
        MediaReference(path: "/Users/alice/中文/spu2/qa-1.jpg", origin: .text),
        MediaReference(path: "file:///Users/alice/My%20Shots/spu3/qa-1.jpg", origin: .text),
      ])
  }

  @Test func extractsHiddenFolderFileURILinksInNestedLists() {
    let markdown = """
      - **高清静态并排对比图**：
        - 英文首屏（浅色）：[compare-en-light-hero.png](file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-en-light-hero.png)
        - 英文首屏（深色）：[compare-en-dark-hero.png](file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-en-dark-hero.png)
        - 下载表与正文（英文 / 中文）：[compare-en-body.png](file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-en-body.png) · [compare-zh-body.png](file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-zh-body.png)
      """
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(
      refs == [
        MediaReference(
          path: "file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-en-light-hero.png",
          origin: .text),
        MediaReference(
          path: "file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-en-dark-hero.png",
          origin: .text),
        MediaReference(
          path: "file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-en-body.png",
          origin: .text),
        MediaReference(
          path: "file:///Users/alice/DevProjects/KettuAI/.kettu-review/readme-compare/compare-zh-body.png",
          origin: .text),
      ])
  }

  @Test func explicitImageOriginWinsOverTextMention() {
    let markdown = """
      Generated `spu1/qa-1.jpg`.

      ![Preview](./spu1/qa-1.jpg)
      """
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(refs.count == 1)
    #expect(refs[0].origin == .image)
    #expect(MediaReferences.sameFile(refs[0].path) == "spu1/qa-1.jpg")
  }

  @Test func ignoresRemoteWebImagesAndNonLocalFileHosts() {
    let markdown = """
      ![web](https://example.com/photo.png)
      ![proto](//cdn.example.com/photo.png)
      ![unc](file://evil.example/share/photo.png)
      [mail](mailto:test@example.com)
      """
    #expect(MediaReferences.references(inMarkdown: markdown).isEmpty)
  }

  @Test func readCandidatesCoverRawAndPercentEncodedForms() {
    let encodedFileURI = "file:///Users/alice/%E4%B8%AD%E6%96%87/My%20Shots/qa-1.jpg"
    let fileCandidates = MediaReferences.readCandidates(for: encodedFileURI)
    #expect(fileCandidates.first == encodedFileURI)
    #expect(fileCandidates.contains("/Users/alice/中文/My Shots/qa-1.jpg"))
    #expect(fileCandidates.contains("file:///Users/alice/中文/My Shots/qa-1.jpg"))

    let hashFileURI = "file:///Users/alice/a%23b/qa-1.jpg"
    let hashCandidates = MediaReferences.readCandidates(for: hashFileURI)
    #expect(hashCandidates.first == hashFileURI)
    #expect(hashCandidates.contains("/Users/alice/a#b/qa-1.jpg"))
    // Must not produce an unencoded `file:` URI containing `#` that would truncate the URL path.
    #expect(!hashCandidates.contains("file:///Users/alice/a#b/qa-1.jpg"))

    let rawCJKPath = "/Users/alice/中文目录/My Shots/qa-1.jpg"
    let pathCandidates = MediaReferences.readCandidates(for: rawCJKPath)
    #expect(pathCandidates.first == rawCJKPath)
    #expect(pathCandidates.contains("/Users/alice/%E4%B8%AD%E6%96%87%E7%9B%AE%E5%BD%95/My%20Shots/qa-1.jpg"))
  }

  @Test func failureVisibilityMatchesOriginRules() {
    #expect(!MediaReferences.shouldHideFailure(origin: .image, path: "qa-1.jpg"))
    #expect(MediaReferences.shouldHideFailure(origin: .text, path: "qa-1.jpg"))
    #expect(MediaReferences.shouldHideFailure(origin: .text, path: "/Users/alice/qa-1.jpg"))
    #expect(MediaReferences.shouldHideFailure(origin: .tool, path: "qa-1.jpg"))
    #expect(MediaReferences.shouldHideFailure(origin: .tool, path: "/qa-1.jpg"))
    #expect(!MediaReferences.shouldHideFailure(origin: .tool, path: "out/qa-1.jpg"))
  }

  // MARK: - Local file-path link wrapping & classification

  @Test func wrapsAndUnwrapsLocalLinksWhileSkippingWebURLs() {
    let rel = URL(string: "spu1/qa-1.jpg")!
    let wrappedRel = LocalFileLink.wrap(rel)
    #expect(wrappedRel?.scheme == LocalFileLink.scheme)
    #expect(wrappedRel.flatMap(LocalFileLink.unwrap) == "spu1/qa-1.jpg")

    let fileURL = URL(string: "file:///Users/alice/%E4%B8%AD%E6%96%87/qa-1.jpg")!
    let wrappedFile = LocalFileLink.wrap(fileURL)
    #expect(wrappedFile?.scheme == LocalFileLink.scheme)
    #expect(wrappedFile.flatMap(LocalFileLink.unwrap) == "file:///Users/alice/%E4%B8%AD%E6%96%87/qa-1.jpg")
    #expect(wrappedFile.flatMap(LocalFileLink.displayPath) == "/Users/alice/中文/qa-1.jpg")

    let web = URL(string: "https://github.com/KettuAI/Kettu/issues/2916")!
    #expect(LocalFileLink.wrap(web) == nil)
    #expect(LocalFileLink.unwrap(web) == nil)
    #expect(!LocalFileLink.isLocalURL(web))

    let mail = URL(string: "mailto:hi@kettu.sh")!
    #expect(LocalFileLink.wrap(mail) == nil)
    #expect(!LocalFileLink.isLocalURL(mail))

    let anchor = URL(string: "#section-1")!
    #expect(LocalFileLink.wrap(anchor) == nil)
  }

  @Test func classifiesImageVideoAndAudioFileLinks() {
    let project = "/Users/alice/work/shop"

    #expect(
      LocalFileLink.classify("spu1/qa-1.jpg", projectPath: project)
        == .media(path: "spu1/qa-1.jpg", kind: .image))
    #expect(
      LocalFileLink.classify("./spu1/qa-1.PNG", projectPath: project)
        == .media(path: "./spu1/qa-1.PNG", kind: .image))
    #expect(
      LocalFileLink.classify("/Users/alice/Desktop/中文/qa-1.jpg", projectPath: project)
        == .media(path: "/Users/alice/Desktop/中文/qa-1.jpg", kind: .image))
    #expect(
      LocalFileLink.classify("file:///Users/alice/My%20Shots/qa-1.jpg#L1", projectPath: project)
        == .media(path: "file:///Users/alice/My%20Shots/qa-1.jpg", kind: .image))
    #expect(
      LocalFileLink.classify("demos/run.mp4", projectPath: project)
        == .media(path: "demos/run.mp4", kind: .video))
    #expect(
      LocalFileLink.classify("audio/clip.mp3", projectPath: project)
        == .audio(path: "audio/clip.mp3"))
    #expect(
      LocalFileLink.classify("diagrams/flow.svg", projectPath: project)
        == .media(path: "diagrams/flow.svg", kind: .image))
  }

  @Test func classifiesProjectTextFilesWithLineNumbersAndEnforcesBoundaries() {
    let project = "/Users/alice/work/shop"

    #expect(
      LocalFileLink.classify("scripts/qa.py:42", projectPath: project)
        == .projectFile(relativePath: "scripts/qa.py", line: 42))
    #expect(
      LocalFileLink.classify("./scripts/qa.py#L10-L25", projectPath: project)
        == .projectFile(relativePath: "scripts/qa.py", line: 10))
    #expect(
      LocalFileLink.classify("/Users/alice/work/shop/docs/验收明细.md", projectPath: project)
        == .projectFile(relativePath: "docs/验收明细.md", line: nil))
    #expect(
      LocalFileLink.classify("file:///Users/alice/work/shop/My%20Notes/plan.md#L7", projectPath: project)
        == .projectFile(relativePath: "My Notes/plan.md", line: 7))

    // Security boundaries: traversal, outside project, remote file URI, UNC, glob, directory.
    #expect(
      LocalFileLink.classify("../../etc/passwd", projectPath: project)
        == .unreadable(path: "../../etc/passwd", reason: .traversal))
    #expect(
      LocalFileLink.classify("/etc/passwd", projectPath: project)
        == .unreadable(path: "/etc/passwd", reason: .outsideProject))
    #expect(
      LocalFileLink.classify("~/notes.md", projectPath: project)
        == .unreadable(path: "~/notes.md", reason: .outsideProject))
    #expect(
      LocalFileLink.classify("file://evil.example/share/qa-1.jpg", projectPath: project)
        == .unreadable(path: "file://evil.example/share/qa-1.jpg", reason: .invalid))
    #expect(
      LocalFileLink.classify(#"\\server\share\qa-1.jpg"#, projectPath: project)
        == .unreadable(path: #"\\server\share\qa-1.jpg"#, reason: .invalid))
    #expect(
      LocalFileLink.classify("qa-*.jpg", projectPath: project)
        == .unreadable(path: "qa-*.jpg", reason: .invalid))
    #expect(
      LocalFileLink.classify("docs/", projectPath: project)
        == .unreadable(path: "docs/", reason: .invalid))
    #expect(LocalFileLink.classify("https://example.com/qa-1.jpg", projectPath: project) == nil)
  }

  @Test func classifiesWindowsProjectPathsCaseInsensitively() {
    let project = #"C:\Users\Alice\Shop"#
    #expect(
      LocalFileLink.classify(#"file:///c:/users/alice/shop/docs/readme.md#L3"#, projectPath: project)
        == .projectFile(relativePath: "docs/readme.md", line: 3))
    #expect(
      LocalFileLink.classify(#"D:\Other\secret.txt"#, projectPath: project)
        == .unreadable(path: #"D:\Other\secret.txt"#, reason: .outsideProject))
  }

  @Test func resolvesRelativePathsInsidePreviewedMarkdownFiles() {
    let project = "/Users/alice/work/shop"
    #expect(
      LocalFileLink.resolveRelativeMedia("./img/qa-1.jpg", relativeToFile: "docs/report.md", projectPath: project)
        == "docs/img/qa-1.jpg")
    #expect(
      LocalFileLink.resolveRelativeMedia("../assets/qa-1.jpg", relativeToFile: "docs/report.md", projectPath: project)
        == "assets/qa-1.jpg")
    #expect(
      LocalFileLink.resolveRelativeMedia("../../outside.jpg", relativeToFile: "docs/report.md", projectPath: project)
        == nil)
    #expect(
      LocalFileLink.classify("../scripts/qa.py:12", projectPath: project, relativeToFile: "docs/report.md")
        == .projectFile(relativePath: "scripts/qa.py", line: 12))
  }

  // MARK: - MediaRead RPC decoding & candidate fallback

  private final class MediaStubChannel: HostChannel, @unchecked Sendable {
    private let requestedPaths = Mutex<[String]>([])
    private let responder: @Sendable (String) -> JSONValue

    init(responder: @escaping @Sendable (String) -> JSONValue) {
      self.responder = responder
    }

    var paths: [String] { requestedPaths.withLock { $0 } }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      #expect(method == "media.read")
      let path = params["path"]?.stringValue ?? ""
      requestedPaths.withLock { $0.append(path) }
      return responder(path)
    }

    func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
  }

  @Test func mediaReadCandidatesRecoverFromForbiddenEncodedPath() async throws {
    let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let channel = MediaStubChannel { path in
      // Simulate host authorizing the raw UTF-8 local path mentioned in the thread.
      if path == "/Users/alice/中文/qa-1.jpg" {
        return .object([
          "kind": .string("granted"),
          "media": .object([
            "name": .string("qa-1.jpg"),
            "kind": .string("image"),
            "mimeType": .string("image/png"),
            "size": .int(pngBytes.count),
            "width": .int(100),
            "height": .int(100),
          ]),
          "offset": .int(0),
          "length": .int(pngBytes.count),
          "bytes": .bytes(pngBytes),
        ])
      }
      return .object(["kind": .string("forbidden")])
    }
    let client = HostClient(channel: channel)
    let encodedURI = "file:///Users/alice/%E4%B8%AD%E6%96%87/qa-1.jpg"
    let answer = try await client.readMediaWithFallback(
      projectPath: "/Users/alice/work/shop", path: encodedURI, sessionId: "s-1", length: 1024)
    guard case .granted(let media, _, _, let bytes) = answer else {
      Issue.record("Expected media.read fallback candidate to succeed")
      return
    }
    #expect(media.name == "qa-1.jpg")
    #expect(bytes == pngBytes)
    #expect(channel.paths == [encodedURI, "/Users/alice/中文/qa-1.jpg"])
  }

  @Test func mediaReadWithFallbackPrefersNotFoundOverForbidden() async throws {
    let channel = MediaStubChannel { path in
      if path == "/Users/alice/中文/missing.jpg" {
        return .object(["kind": .string("not_found")])
      }
      return .object(["kind": .string("forbidden")])
    }
    let client = HostClient(channel: channel)
    let answer = try await client.readMediaWithFallback(
      projectPath: "/Users/alice/work/shop",
      path: "file:///Users/alice/%E4%B8%AD%E6%96%87/missing.jpg",
      sessionId: "s-1",
      length: 1024)
    #expect(answer == .notFound)
  }

  @Test func mediaReadWithFallbackReturnsForbiddenWhenAllCandidatesForbidden() async throws {
    let channel = MediaStubChannel { _ in .object(["kind": .string("forbidden")]) }
    let client = HostClient(channel: channel)
    let answer = try await client.readMediaWithFallback(
      projectPath: "/Users/alice/work/shop",
      path: "file:///Users/alice/%E4%B8%AD%E6%96%87/secret.jpg",
      sessionId: "s-1",
      length: 1024)
    #expect(answer == .forbidden)
  }

  // MARK: - 块级目录作用域、等价路径归一化与视频分片缓存

  @Test func inlineFolderDoesNotLeakAcrossMarkdownBlocks() {
    let markdown = """
      源文件放在 `launch/video/src/`。

      严格沿用 `kettu-ios-zh.mp4` 同款真机比例。

      - 输出目录 `/tmp/shots/`
      - 另一列表项 `clip.mp4`
      """
    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(
      refs == [
        MediaReference(path: "kettu-ios-zh.mp4", origin: .text),
        MediaReference(path: "clip.mp4", origin: .text),
      ])
  }

  @Test func sameFileInProjectUnifiesAbsoluteFileURIAndRelativeForms() {
    let project = "/Users/alice/Dev/sample-app"
    let abs = "/Users/alice/Dev/sample-app/assets/style-a.png"
    let uri = "file:///Users/alice/Dev/sample-app/assets/style-a.png"
    let rel = "assets/style-a.png"
    let dotRel = "./assets/style-a.png"

    #expect(MediaReferences.sameFile(abs, in: project) == "assets/style-a.png")
    #expect(MediaReferences.sameFile(uri, in: project) == "assets/style-a.png")
    #expect(MediaReferences.sameFile(rel, in: project) == "assets/style-a.png")
    #expect(MediaReferences.sameFile(dotRel, in: project) == "assets/style-a.png")

    // Paths outside the project remain absolute and accept unencoded CJK file URIs.
    let rawChineseURI = "file:///Users/alice/中文目录/demo-clip-zh.mp4"
    #expect(MediaReferences.sameFile(rawChineseURI, in: project) == "/Users/alice/中文目录/demo-clip-zh.mp4")
    #expect(MediaReferences.displayName(for: rawChineseURI) == "demo-clip-zh.mp4")
    let candidates = MediaReferences.readCandidates(for: rawChineseURI)
    #expect(candidates.contains("/Users/alice/中文目录/demo-clip-zh.mp4"))
    #expect(candidates.contains("file:///Users/alice/%E4%B8%AD%E6%96%87%E7%9B%AE%E5%BD%95/demo-clip-zh.mp4"))
  }

  @Test func mediaRangeReaderCachesResolvedCandidateAcrossVideoChunks() async throws {
    let chunk = Data(repeating: 0xAB, count: 16)

    final class RangeChannel: HostChannel, @unchecked Sendable {
      private let requested = Mutex<[(path: String, offset: Int?, length: Int?)]>([])
      private let responder: @Sendable (String, Int?, Int?) -> JSONValue

      init(responder: @escaping @Sendable (String, Int?, Int?) -> JSONValue) {
        self.responder = responder
      }

      var calls: [(path: String, offset: Int?, length: Int?)] {
        requested.withLock { $0 }
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        #expect(method == "media.read")
        let path = params["path"]?.stringValue ?? ""
        let offset = params["offset"]?.intValue
        let length = params["length"]?.intValue
        requested.withLock { $0.append((path, offset, length)) }
        return responder(path, offset, length)
      }

      func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
    }

    let channel = RangeChannel { path, offset, _ in
      // 模拟主机只认线程原文中的未编码本地路径，编码后的 file URI 返回 forbidden。
      if path == "/Users/alice/中文/kettu-ios-zh.mp4" {
        return .object([
          "kind": .string("granted"),
          "media": .object([
            "name": .string("kettu-ios-zh.mp4"),
            "kind": .string("video"),
            "mimeType": .string("video/mp4"),
            "size": .int(64),
          ]),
          "offset": .int(offset ?? 0),
          "length": .int(chunk.count),
          "bytes": .bytes(chunk),
        ])
      }
      return .object(["kind": .string("forbidden")])
    }

    let client = HostClient(channel: channel)
    let encodedURI = "file:///Users/alice/%E4%B8%AD%E6%96%87/kettu-ios-zh.mp4"
    let reader = MediaRangeReader(
      client: client, projectPath: "/Users/alice/Dev/sample-app", path: encodedURI, sessionId: "s-video")

    // 首个分片触发回退探测，命中未编码路径并缓存。
    let first = try await reader.read(offset: 0, length: 16)
    guard case .granted(let media, 0, 16, _) = first else {
      Issue.record("Expected first video chunk to succeed via fallback candidate")
      return
    }
    #expect(media.mimeType == "video/mp4")
    #expect(reader.resolvedPath == "/Users/alice/中文/kettu-ios-zh.mp4")

    // 后续分片直接复用已缓存路径，不再重复试探失败的编码 URI。
    _ = try await reader.read(offset: 16, length: 16)
    _ = try await reader.read(offset: 32, length: 16)
    _ = try await reader.read(offset: 48, length: 16)

    let calls = channel.calls
    #expect(
      calls.map(\.path) == [
        encodedURI,
        "/Users/alice/中文/kettu-ios-zh.mp4",
        "/Users/alice/中文/kettu-ios-zh.mp4",
        "/Users/alice/中文/kettu-ios-zh.mp4",
        "/Users/alice/中文/kettu-ios-zh.mp4",
      ])
    #expect(calls.map(\.offset) == [0, 0, 16, 32, 48])
  }

  @Test func mediaRangeReaderDoesNotDoubleRequestSingleCandidateOnNotFound() async throws {
    let channel = MediaStubChannel { _ in .object(["kind": .string("not_found")]) }
    let client = HostClient(channel: channel)
    let reader = MediaRangeReader(
      client: client, projectPath: "/Users/alice/work", path: "launch/video/kettu-ios-zh.mp4", sessionId: "s-1")
    let answer = try await reader.read(offset: 0, length: 0)
    #expect(answer == .notFound)
    #expect(reader.resolvedPath == nil)
    #expect(channel.paths == ["launch/video/kettu-ios-zh.mp4"])
  }

  @Test func videoRangeRequestHandlesInfoOnlyFixedRangeOpenEndAndOverflow() {
    // 纯元信息探测（dataRequest == nil）只需请求 0 字节，避免多余字节传输。
    let infoOnly = VideoRangeRequest.make(
      requestedOffset: nil, requestedLength: nil, requestsAllDataToEnd: false, wantsInformation: true)
    #expect(!infoOnly.hasDataRequest)
    #expect(infoOnly.nextChunkLength(at: 0, informed: false, partSize: 1024) == 0)
    #expect(infoOnly.nextChunkLength(at: 0, informed: true, partSize: 1024) == nil)

    // 固定范围请求按 partSize 准确分块并在到达 end 后停止。
    let fixed = VideoRangeRequest.make(
      requestedOffset: 100, requestedLength: 2500, requestsAllDataToEnd: false, wantsInformation: false)
    #expect(fixed.nextChunkLength(at: 100, informed: true, partSize: 1024) == 1024)
    #expect(fixed.nextChunkLength(at: 1124, informed: true, partSize: 1024) == 1024)
    #expect(fixed.nextChunkLength(at: 2148, informed: true, partSize: 1024) == 452)
    #expect(fixed.nextChunkLength(at: 2600, informed: true, partSize: 1024) == nil)

    // 读到结尾与大偏移溢出场景均按 partSize 正常切分不崩溃。
    let toEnd = VideoRangeRequest.make(
      requestedOffset: 0, requestedLength: 2, requestsAllDataToEnd: true, wantsInformation: true)
    #expect(toEnd.end == nil)
    #expect(toEnd.nextChunkLength(at: 40_000_000, informed: true, partSize: 1024 * 1024) == 1024 * 1024)

    let overflowed = VideoRangeRequest.make(
      requestedOffset: Int64.max - 10, requestedLength: Int.max, requestsAllDataToEnd: false, wantsInformation: false)
    #expect(overflowed.end == nil)
  }

  @Test func mediaViewerOrderDeduplicatesFiltersGoneAndProbesNearestFirstWithConcurrencyCap() async {
    let project = "/Users/alice/Dev/sample-app"
    let conversation = [
      "/Users/alice/Dev/sample-app/media/video/preview-cover.jpg",
      "/tmp/sample-demo-env/sim-now.png",
      "/Users/alice/Dev/sample-app/assets/style-a.png",
      "/Users/alice/Dev/sample-app/assets/style-b.png",
      "file:///Users/alice/Dev/sample-app/assets/style-a.png",
      "file:///Users/alice/Dev/sample-app/assets/style-b.png",
      "demo-clip-zh.mp4",
    ]
    let clicked = "file:///Users/alice/Dev/sample-app/assets/style-a.png"
    let key: (String) -> String = { MediaReferences.sameFile($0, in: project) }

    // Simulate chat stream probe marking a bare video filename as missing.
    let target = MediaViewerOrder.targetList(
      conversationItems: conversation,
      selected: clicked,
      key: key,
      knownGoneKeys: ["demo-clip-zh.mp4"])

    // Deduplicate style-a/b while keeping clicked file URI for zoom transition and dropping missing clip.
    #expect(
      target.items == [
        "/Users/alice/Dev/sample-app/media/video/preview-cover.jpg",
        "/tmp/sample-demo-env/sim-now.png",
        "file:///Users/alice/Dev/sample-app/assets/style-a.png",
        "/Users/alice/Dev/sample-app/assets/style-b.png",
      ])
    #expect(target.index == 2)

    // Probe nearest neighbors first: +1, -1, -2.
    let order = MediaViewerOrder.probeOrder(in: target.items, around: target.index)
    #expect(
      order == [
        "/Users/alice/Dev/sample-app/assets/style-b.png",
        "/tmp/sample-demo-env/sim-now.png",
        "/Users/alice/Dev/sample-app/media/video/preview-cover.jpg",
      ])

    // Filter out gone /tmp screenshot while preserving initial and current items.
    let visible = MediaViewerOrder.visibleItems(
      from: target.items,
      id: { $0 },
      initial: clicked,
      current: clicked,
      gone: ["/tmp/sample-demo-env/sim-now.png"])
    #expect(visible.count == 3)
    #expect(!visible.contains("/tmp/sample-demo-env/sim-now.png"))

    // Keep explicitly clicked gone item so the viewer can render a clear error state.
    let clickedGone = MediaViewerOrder.targetList(
      conversationItems: conversation,
      selected: "demo-clip-zh.mp4",
      key: key,
      knownGoneKeys: ["demo-clip-zh.mp4"])
    #expect(clickedGone.items[clickedGone.index] == "demo-clip-zh.mp4")

    // 验证并发限流探测：10 个目标限制并发为 3，峰值并发不得超过 3，且 unknown 不会误判为 gone。
    let state = Mutex<(active: Int, peak: Int, gone: [Int])>((0, 0, []))
    await MediaViewerOrder.probeAvailability(
      items: Array(0..<10),
      maxConcurrency: 3,
      probe: { idx in
        state.withLock {
          $0.active += 1
          $0.peak = max($0.peak, $0.active)
        }
        try? await Task.sleep(for: .milliseconds(15))
        state.withLock { $0.active -= 1 }
        if idx % 3 == 0 { return .gone }
        if idx % 3 == 1 { return .available }
        return .unknown
      },
      onResult: { idx, result in
        if result == .gone { state.withLock { $0.gone.append(idx) } }
      })
    let summary = state.withLock { $0 }
    #expect(summary.peak <= 3)
    #expect(summary.peak >= 2)
    #expect(Set(summary.gone) == Set([0, 3, 6, 9]))
  }

  @Test func mediaViewerOrderWindowSelectionAndNeighborPreloadBoundaries() {
    #expect(MediaViewerOrder.windowRange(count: 0, center: 0, radius: 1) == nil)
    #expect(MediaViewerOrder.windowRange(count: 1, center: 0, radius: 1) == 0...0)
    #expect(MediaViewerOrder.windowRange(count: 7, center: 0, radius: 1) == 0...1)
    #expect(MediaViewerOrder.windowRange(count: 7, center: 6, radius: 1) == 5...6)
    #expect(MediaViewerOrder.windowRange(count: 7, center: 3, radius: 3) == 0...6)
    #expect(MediaViewerOrder.windowRange(count: 10, center: 99, radius: 2) == 7...9)
    #expect(MediaViewerOrder.windowRange(count: 10, center: -5, radius: -2) == 0...0)

    // Reconcile selection keeps current anchored when earlier phantom items are pruned.
    let pruned = ["qa-1.jpg", "qa-2.jpg", "qa-3.jpg"]
    let kept = MediaViewerOrder.reconcileSelection(in: pruned, id: { $0 }, current: "qa-2.jpg", initial: "qa-1.jpg")
    #expect(kept?.id == "qa-2.jpg")
    #expect(kept?.index == 1)

    let fallbackInitial = MediaViewerOrder.reconcileSelection(
      in: pruned, id: { $0 }, current: "gone.jpg", initial: "qa-3.jpg")
    #expect(fallbackInitial?.id == "qa-3.jpg")
    #expect(fallbackInitial?.index == 2)

    let fallbackFirst = MediaViewerOrder.reconcileSelection(
      in: pruned, id: { $0 }, current: "gone.jpg", initial: "also-gone.jpg")
    #expect(fallbackFirst?.id == "qa-1.jpg")
    #expect(fallbackFirst?.index == 0)
    #expect(MediaViewerOrder.reconcileSelection(in: [String](), id: { $0 }, current: "a", initial: "a") == nil)

    // Neighbor preloading skips unprobed session files until confirmed or probe completes.
    #expect(MediaViewerOrder.shouldPreloadNeighbor(isSessionFile: false, cachedAvailability: nil, probeFinished: false))
    #expect(
      !MediaViewerOrder.shouldPreloadNeighbor(isSessionFile: true, cachedAvailability: nil, probeFinished: false))
    #expect(
      !MediaViewerOrder.shouldPreloadNeighbor(isSessionFile: true, cachedAvailability: .unknown, probeFinished: false))
    #expect(
      MediaViewerOrder.shouldPreloadNeighbor(isSessionFile: true, cachedAvailability: .available, probeFinished: false))
    #expect(
      !MediaViewerOrder.shouldPreloadNeighbor(isSessionFile: true, cachedAvailability: .gone, probeFinished: true))
    #expect(
      MediaViewerOrder.shouldPreloadNeighbor(isSessionFile: true, cachedAvailability: nil, probeFinished: true))
  }

  // MARK: - ui gallery media extraction

  @Test func extractsLocalMediaFromUiGalleryCardsInDocumentOrder() {
    let markdown = """
      Before prose `shots/before.png` and `shots/shared.png`.

      ```ui gallery
      title: Sidebar states
      | File | Caption | Size |
      |---|---|---|
      | /Users/alice/captures/sidebar-12797-light.png | Light | 272×820 |
      | `shots/shared.png` | Shared with earlier prose | 390×844 |
      | [Spaced](/Users/alice/My Shots/view 1.png) | Spaced path | |
      | ![Bracketed](</Users/alice/中文 目录/shot (2).webp>) | Bracketed CJK | |
      | file:///Users/alice/My%20Shots/uri.jpg | File URI | |
      | https://example.com/remote.png | Remote web URL skipped | |
      | http://example.com/other.jpg | HTTP skipped | |
      | shots/readme.md | Non-media skipped | |
      | shots/glob-*.png | Glob skipped | |
      ```

      After image ![After](shots/after.png).
      """

    let refs = MediaReferences.references(inMarkdown: markdown)
    #expect(
      refs == [
        MediaReference(path: "shots/before.png", origin: .text),
        MediaReference(path: "shots/shared.png", origin: .image),
        MediaReference(path: "/Users/alice/captures/sidebar-12797-light.png", origin: .image),
        MediaReference(path: "/Users/alice/My Shots/view 1.png", origin: .image),
        MediaReference(path: "/Users/alice/中文 目录/shot (2).webp", origin: .image),
        MediaReference(path: "file:///Users/alice/My%20Shots/uri.jpg", origin: .image),
        MediaReference(path: "shots/after.png", origin: .image),
      ])
    #expect(MediaReferences.inMarkdown(markdown) == refs.map(\.path))
  }

  @Test func ignoresUiGalleryInsideCodeFenceAndOrdinaryCodeBlocks() {
    let markdown = """
      ````markdown
      ```ui gallery
      | File | Caption |
      |---|---|
      | /Users/alice/nested/fake.png | Nested example |
      ```
      ````

      ```swift
      let path = "/Users/alice/code/ignored.png"
      ```

      ```ui files
      | Path | Note |
      |---|---|
      | shots/file-card.png | Files card is not a gallery |
      ```

      <!--
      ```ui gallery
      | File | Caption |
      |---|---|
      | shots/commented.png | Hidden in HTML comment |
      ```
      -->
      """
    #expect(MediaReferences.references(inMarkdown: markdown).isEmpty)
  }

  @Test func extractsUiGalleryWithTildeFenceAndMultipleConsecutiveGalleries() {
    let markdown = """
      ~~~ui gallery
      | File | Caption |
      |---|---|
      | shots/one.png | One |
      ~~~

      ```UI GALLERY
      | File | Caption |
      |---|---|
      | /Users/alice/My Shots/sidebar 1.png | Raw spaced absolute |
      | My Folder/screen 2.png | Raw spaced relative |
      | ~/Desktop/My Shots/home.png | Home spaced |
      | C:\\Users\\alice\\shot.png | Windows drive |
      ```

      ~~~markdown
      ```ui gallery
      | File | Caption |
      |---|---|
      | shots/nested-in-tilde.png | Ignored |
      ```
      ~~~
      """
    #expect(
      MediaReferences.references(inMarkdown: markdown) == [
        MediaReference(path: "shots/one.png", origin: .image),
        MediaReference(path: "/Users/alice/My Shots/sidebar 1.png", origin: .image),
        MediaReference(path: "My Folder/screen 2.png", origin: .image),
        MediaReference(path: "~/Desktop/My Shots/home.png", origin: .image),
        MediaReference(path: #"C:\Users\alice\shot.png"#, origin: .image),
      ])
  }
}
