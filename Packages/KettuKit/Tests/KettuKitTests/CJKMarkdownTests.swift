import Foundation
import Testing

@testable import KettuKit

/// The desktop's `remark.test.ts` cases for CJK text and tildes, and those of the issues, read as
/// the thread parses a reply.
struct CJKMarkdownTests {
  private struct Read {
    var text = ""
    var links: [String] = []
    var bold: [String] = []
    var italic: [String] = []
    var struck: [String] = []
  }

  private func read(_ markdown: String) throws -> Read {
    let prepared = CJKMarkdown.prepare(MathMarkup.keepingLineBreaks(MathMarkup.prepare(markdown)))
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    let parsed = CJKMarkdown.strip(try AttributedString(markdown: prepared, options: options))
    var read = Read(text: String(parsed.characters))
    var linked: URL?
    for run in parsed.runs {
      let words = String(parsed[run.range].characters)
      if let link = run.link, link != linked { read.links.append(link.absoluteString) }
      linked = run.link
      let intent = run.inlinePresentationIntent ?? []
      if intent.contains(.stronglyEmphasized) { read.bold.append(words) }
      if intent.contains(.emphasized) { read.italic.append(words) }
      if intent.contains(.strikethrough) { read.struck.append(words) }
    }
    return read
  }

  @Test(arguments: [
    ("root@VM:~# curl x\nkettu: none\nroot@VM:~#", "root@VM:~# curl xkettu: noneroot@VM:~#"),
    ("Compare ~/a and ~/b before merging.", "Compare ~/a and ~/b before merging."),
    ("Latency stays ~10ms to ~20ms under load.", "Latency stays ~10ms to ~20ms under load."),
    ("耗时 1~2 天，内存 4~8G 就够。", "耗时 1~2 天，内存 4~8G 就够。"),
    ("版本 v1~v3 都支持，v5~v6 不支持。", "版本 v1~v3 都支持，v5~v6 不支持。"),
    ("好的~那我们开始吧~", "好的~那我们开始吧~"),
    ("cd ~user/dir 然后 ~other", "cd ~user/dir 然后 ~other"),
  ])
  func singleTildesStrikeNothing(markdown: String, shown: String) throws {
    let found = try read(markdown)
    #expect(found.struck.isEmpty)
    #expect(found.text.replacingOccurrences(of: "\n", with: "") == shown)
  }

  @Test(arguments: [
    ("Keep ~~explicit double tilde~~ struck through.", "explicit double tilde"),
    ("这是~~中文删除线~~。", "中文删除线"),
    ("还有~~删除线（括号）~~文本", "删除线（括号）"),
  ])
  func doubleTildesStrikeThrough(markdown: String, struck: String) throws {
    #expect(try read(markdown).struck == [struck])
  }

  @Test(arguments: [
    ("这是**重要（提示）**内容", "重要（提示）"),
    ("**注意：**请先备份。", "注意："),
    ("结论是**“不能删”**，原因如下。", "“不能删”"),
    ("这是**重点（必看）**内容。", "重点（必看）"),
    ("**重点：** 后面有空格就正常", "重点："),
    ("这一步**很关键（别跳过）**，然后继续。", "很关键（别跳过）"),
  ])
  func boldBesideCJKPunctuation(markdown: String, bold: String) throws {
    let found = try read(markdown)
    #expect(found.bold == [bold])
    #expect(!found.text.contains("*"))
    #expect(!found.text.unicodeScalars.contains(CJKMarkdown.marker))
  }

  @Test(arguments: [
    ("访问 https://example.com/docs。然后继续", ["https://example.com/docs"]),
    ("打开 https://example.com，就能看到。", ["https://example.com"]),
    ("地址：https://example.com/docs。然后登录。", ["https://example.com/docs"]),
    ("见 https://example.com/a（需要登录）。", ["https://example.com/a"]),
    ("下载：https://example.com/a.zip（约 3MB）", ["https://example.com/a.zip"]),
    ("官网(https://example.com)，欢迎。", ["https://example.com"]),
    ("页面上线了：**https://example.com**。", ["https://example.com"]),
    ("用任何浏览器打开 **https://example.com**，电脑、手机都可以。", ["https://example.com"]),
    ("**https://example.com/path?a=1&b=2**。", ["https://example.com/path?a=1&b=2"]),
    ("**https://example.com/wiki/Foo_(bar)**。", ["https://example.com/wiki/Foo_(bar)"]),
    ("访问 **https://example.com/docs/**！", ["https://example.com/docs/"]),
    ("访问 **www.example.com**。", ["http://www.example.com"]),
    ("请打开**https://example.com**查看，或**https://other.com**。", ["https://example.com", "https://other.com"]),
    ("访问 **http://127.0.0.1:8080**。", ["http://127.0.0.1:8080"]),
    ("**注意：https://example.com**。", ["https://example.com"]),
    ("（**https://a.com**）。***https://b.com***。", ["https://a.com", "https://b.com"]),
    ("页面上线了：**https://c.com**🎉", ["https://c.com"]),
    ("https://a.com/x和https://b.com/y", ["https://a.com/x", "https://b.com/y"]),
    ("看 https://a.com，https://b.com。", ["https://a.com", "https://b.com"]),
  ])
  func addressesEndBeforeCJKText(markdown: String, links: [String]) throws {
    let found = try read(markdown)
    #expect(found.links == links)
    #expect(!found.text.contains("*"))
  }

  @Test func emphasisStaysAroundAnAddress() throws {
    #expect(try read("**https://example.com**。").bold == ["https://example.com"])
    #expect(try read("*https://example.com*，").italic == ["https://example.com"])
    #expect(try read("~~https://example.com~~。").struck == ["https://example.com"])
  }

  /// A letter may belong to a path, as in a wiki page's name.
  @Test(arguments: [
    ("参考 https://zh.wikipedia.org/wiki/Portal:首页。", "https://zh.wikipedia.org/wiki/Portal:%E9%A6%96%E9%A1%B5"),
    (
      "**https://zh.wikipedia.org/wiki/中文_(消歧义)**。",
      "https://zh.wikipedia.org/wiki/%E4%B8%AD%E6%96%87_(%E6%B6%88%E6%AD%A7%E4%B9%89)"
    ),
    ("见 https://example.com/%E4%B8%AD。", "https://example.com/%E4%B8%AD"),
    ("**https://example.com/a*b~c**。", "https://example.com/a*b~c"),
    ("主页 https://example.com/~user。", "https://example.com/~user"),
    ("详见https://example.com/docs这里有说明", "https://example.com/docs%E8%BF%99%E9%87%8C%E6%9C%89%E8%AF%B4%E6%98%8E"),
  ])
  func pathsKeepTheirLetters(markdown: String, link: String) throws {
    #expect(try read(markdown).links == [link])
  }

  @Test(arguments: [
    "`https://a.com，**注意：**1~2~` 中文",
    "```\nhttps://a.com，**注意：**好~的~\n```",
    "说明：\n\n    https://a.com，**注意：**好~的~",
    "1. 运行：\n\n       cd ~/a~b",
    "> 引用：\n>\n>     cd ~/a~b",
    "> ```\n> 好~的~\n> ```",
    "- 项\n\n  ```sh\n  cd ~/a~b # 好，**注：**好\n  ```",
    "[官网](https://a.com/x，**y**~z~)",
    "<https://a.com/中，文~a~>，可用",
    "\\*\\*注意：\\*\\*请 \\~a\\~",
    "价格 $a~b$，公式 \\(x~y\\) 好",
    "[r]: https://a.com/，~x~",
    "plain English with **bold**, *italic* and https://example.com/a_(b). Done",
  ])
  func leftAsWritten(markdown: String) {
    let math = MathMarkup.prepare(markdown)
    #expect(CJKMarkdown.prepare(math) == math)
  }

  @Test func explicitLinksKeepTheirAddress() throws {
    #expect(try read("[官网](https://example.com)，可用。").links == ["https://example.com"])
    #expect(try read("链接 <https://example.com>，可用。").links == ["https://example.com"])
  }

  @Test(.timeLimit(.minutes(1))) func longTextsStayLinear() {
    let unmatched = String(repeating: "好` [ **注意：**请 https://a.com，~", count: 5000)
    #expect(!CJKMarkdown.prepare(unmatched).isEmpty)
  }
}
