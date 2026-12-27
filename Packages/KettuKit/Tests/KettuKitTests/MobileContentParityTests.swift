import Foundation
import Testing

@testable import KettuKit

// Core protocol, model, and parser tests covering mobile content parity (remote delegations,
// file access, canonical decision wire payloads, control notes, market publish delete,
// workbook sheets, slide blank/elements/boxes, multi-hunk diffs, surface access extensions,
// Kettu inbox events, structured user senders, and bot workspace binary metadata).

@Suite struct RemoteDelegationProtocolTests {
  @Test func decodesStartedAndReportPhasesWithAllOutcomes() {
    let started = ThreadEntry(json: [
      "kind": "remote_delegation",
      "id": "rd-1",
      "delegationId": "del-1",
      "phase": "started",
      "targetHostId": "host-b",
      "targetHostName": "Mac Studio",
      "targetHostPlatform": "darwin",
      "targetSessionId": "sess-99",
      "targetProjectPath": "/Users/dev/app",
      "targetProjectName": "app",
      "targetAgentId": "codex",
      "targetAgentName": "Codex",
      "targetTitle": "Run integration suite",
      "promptPreview": "Run all tests on Mac Studio",
      "at": 1_765_000_000_000,
      "after": "a-1",
    ])
    guard case .remoteDelegation(let startEntry) = started else {
      Issue.record("Expected .remoteDelegation, got \(started)")
      return
    }
    #expect(startEntry.phase == .started)
    #expect(startEntry.delegationId == "del-1")
    #expect(startEntry.targetHostId == "host-b")
    #expect(startEntry.targetHostPlatform == "darwin")
    #expect(startEntry.targetProjectName == "app")
    #expect(startEntry.targetTitle == "Run integration suite")
    #expect(startEntry.promptPreview == "Run all tests on Mac Studio")

    for (rawOutcome, expected): (String, RemoteDelegationOutcome) in [
      ("completed", .completed),
      ("stopped", .stopped),
      ("failed", .failed),
      ("future_outcome", .other),
    ] {
      let report = ThreadEntry(json: [
        "kind": "remote_delegation",
        "id": .string("rd-\(rawOutcome)"),
        "delegationId": "del-1",
        "phase": "report",
        "targetHostId": nil,
        "targetHostName": "Mac Studio",
        "targetSessionId": "sess-99",
        "targetProjectPath": nil,
        "targetProjectName": nil,
        "targetAgentId": "codex",
        "targetAgentName": "Codex",
        "targetTitle": "Run integration suite",
        "outcome": .string(rawOutcome),
        "summary": "All 42 tests passed.",
        "error": rawOutcome == "failed" ? "Timeout" : nil,
        "at": 1_765_000_060_000,
        "after": nil,
      ])
      guard case .remoteDelegation(let entry) = report else {
        Issue.record("Expected .remoteDelegation for outcome \(rawOutcome)")
        return
      }
      #expect(entry.phase == .report)
      #expect(entry.targetHostId == nil)
      #expect(entry.outcome == expected)
      #expect(entry.summary == "All 42 tests passed.")
    }
  }
}

@Suite struct FileAccessProtocolTests {
  @Test func decodesToolWaitingSettledAndFallbackEntriesAndRPCs() async throws {
    let waiting = ThreadEntry(json: [
      "kind": "file_access",
      "id": "fa-1",
      "source": "tool",
      "requestId": 7,
      "paths": ["/Users/alice/Desktop/report.pdf"],
      "access": "read",
      "reason": "Inspect Q4 numbers",
      "hasDirectory": false,
      "outcome": nil,
      "after": "a-2",
    ])
    guard case .fileAccess(let waitEntry) = waiting else {
      Issue.record("Expected waiting .fileAccess")
      return
    }
    #expect(waitEntry.isWaitingTool)
    #expect(waitEntry.allowsSingleFile)
    #expect(!waitEntry.isSettledTool)
    #expect(!waitEntry.isActiveFallback)

    let inboxRows = InboxRequestRow.rows(
      entries: [waiting], askedAt: ["fa-1": 5_000], suggestions: nil, fallbackAskedAt: 1_000)
    #expect(inboxRows.count == 1)
    #expect(inboxRows.first?.entryId == "fa-1")
    #expect(inboxRows.first?.askedAt == 5_000)

    let copied = ThreadEntry(json: [
      "kind": "file_access",
      "id": "fa-2",
      "source": "tool",
      "requestId": 8,
      "paths": ["/Users/alice/Desktop/report.pdf"],
      "access": "read",
      "reason": "Inspect",
      "hasDirectory": false,
      "outcome": "copied",
      "copied": [
        [
          "originalPath": "/Users/alice/Desktop/report.pdf",
          "copiedPath": "/tmp/session/report.pdf",
          "name": "report.pdf",
        ]
      ],
      "reopened": true,
      "after": nil,
    ])
    guard case .fileAccess(let copiedEntry) = copied else {
      Issue.record("Expected settled .fileAccess")
      return
    }
    #expect(copiedEntry.isSettledTool)
    #expect(copiedEntry.outcome == .copied)
    #expect(copiedEntry.copied?.first?.name == "report.pdf")
    #expect(copiedEntry.reopened == true)

    let activeFallback = ThreadEntry(json: [
      "kind": "file_access",
      "id": "fa-3",
      "source": "fallback",
      "requestId": 0,
      "paths": ["~/Documents/notes.md"],
      "access": "write",
      "reason": "",
      "hasDirectory": false,
      "outcome": nil,
      "dismissed": false,
      "after": nil,
    ])
    let dismissedFallback = ThreadEntry(json: [
      "kind": "file_access",
      "id": "fa-4",
      "source": "fallback",
      "requestId": 0,
      "paths": ["~/Documents/notes.md"],
      "access": "write",
      "reason": "",
      "hasDirectory": false,
      "outcome": nil,
      "dismissed": true,
      "after": nil,
    ])
    guard case .fileAccess(let fbActive) = activeFallback,
      case .fileAccess(let fbDismissed) = dismissedFallback
    else {
      Issue.record("Expected fallback .fileAccess entries")
      return
    }
    #expect(fbActive.isActiveFallback)
    #expect(!fbActive.isWaitingTool)
    #expect(!fbActive.allowsSingleFile)
    #expect(!fbDismissed.isActiveFallback)

    let channel = CallRecorder()
    let client = HostClient(channel: channel)
    try await client.declineFileAccess("s-1", entryId: "fa-1")
    try await client.dismissFileAccessFallback("s-1", entryId: "fa-3")
    #expect(channel.requests.count == 2)
    #expect(channel.requests[0].method == "fileAccess.decline")
    #expect(channel.requests[0].params == ["sessionId": "s-1", "entryId": "fa-1"])
    #expect(channel.requests[1].method == "fileAccess.dismissFallback")
    #expect(channel.requests[1].params == ["sessionId": "s-1", "entryId": "fa-3"])
  }

  @Test func classifiesProtectedPathsAcrossMacOSLocations() {
    let home = "/Users/alice"

    let wechat = FileAccessPathClassifier.describeFileAccessPath(
      "~/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/wxid_abc123/msg/file/2026-12/invoice.pdf",
      homeDir: home)
    #expect(wechat.category == .otherApp)
    #expect(wechat.appName == "WeChat")
    #expect(wechat.name == "invoice.pdf")
    #expect(wechat.crumbs == ["msg", "file", "2026-12"])

    // Self container is excluded from protected classification.
    #expect(
      FileAccessPathClassifier.classifyProtectedPath(
        "/Users/alice/Library/Containers/sh.kettu.desktop/Data/file.txt", homeDir: home) == nil)

    let icloud = FileAccessPathClassifier.describeFileAccessPath(
      "/Users/alice/Library/Mobile Documents/com~apple~CloudDocs/Finance/budget.xlsx", homeDir: home)
    #expect(icloud.category == .icloud)
    #expect(icloud.name == "budget.xlsx")
    #expect(icloud.crumbs == ["Finance"])

    let desktop = FileAccessPathClassifier.describeFileAccessPath("/Users/alice/Desktop/sub/slide.pptx")
    #expect(desktop.category == .desktop)
    #expect(desktop.name == "slide.pptx")
    #expect(desktop.crumbs == ["sub"])

    let volume = FileAccessPathClassifier.describeFileAccessPath(
      "/Volumes/BackupDrive/Archives/2026.zip", homeDir: home)
    #expect(volume.category == .volumes)
    #expect(volume.name == "2026.zip")
    #expect(volume.crumbs == ["BackupDrive", "Archives"])

    let safari = FileAccessPathClassifier.describeFileAccessPath("~/Library/Safari/Bookmarks.plist", homeDir: home)
    #expect(safari.category == .safari)
    #expect(safari.name == "Bookmarks.plist")

    let mail = FileAccessPathClassifier.describeFileAccessPath("~/Library/Mail/V10/", homeDir: home)
    #expect(mail.category == .mail)
    #expect(mail.isDirectory)

    let generic = FileAccessPathClassifier.describeFileAccessPath("/etc/hosts", homeDir: home)
    #expect(generic.category == .protected)
    #expect(generic.name == "hosts")
  }
}

@Suite struct CanonicalDecisionWireTests {
  @Test func decodesCanonicalDesktopDecisionWireSchema() {
    let raw: JSONObject = [
      "kind": "decision",
      "id": "dec-wire-1",
      "format": 1,
      "version": 2,
      "title": "Pick landing hero",
      "context": "Choose between the two hero compositions.",
      "compare": "side",
      "blocking": false,
      "status": "answered",
      "fallbackMarkdown": "## Pick landing hero",
      "at": 1_765_100_000_000,
      "after": "a-9",
      "options": [
        [
          "id": "opt-img",
          "label": "Minimal hero",
          "summary": "Clean dark headline",
          "then": "Implement minimal hero",
          "recommended": true,
          "preview": [
            "kind": "image",
            "blob": "aaaa1111",
            "mimeType": "image/svg+xml",
            "pngBlob": "pppp1111",
            "width": 1200,
            "height": 800,
          ],
        ],
        [
          "id": "opt-png-only",
          "label": "PNG only",
          "summary": "No source blob",
          "then": "Use raster image",
          "preview": [
            "kind": "image",
            "pngBlob": "pppp2222",
          ],
        ],
        [
          "id": "opt-art",
          "label": "Canvas frame",
          "summary": "Rendered frame",
          "then": "Apply canvas frame",
          "preview": [
            "kind": "artifact",
            "artifactId": "art-42",
            "artifactVersion": 5,
            "frame": "frame-hero",
            "pngBlob": "pppp3333",
            "width": 1440,
            "height": 900,
          ],
        ],
        [
          "id": "opt-html",
          "label": "Interactive HTML",
          "summary": "Stored in htmlBlob",
          "then": "Adopt HTML layout",
          "preview": [
            "kind": "html",
            "htmlBlob": "hhhh4444",
            "pngBlob": "pppp4444",
            "width": 720,
            "height": 480,
          ],
        ],
      ],
      "answer": [
        "kind": "pick",
        "optionId": "opt-img",
        "optionLabel": "Minimal hero",
        "note": "Looks crisp",
        "answeredAt": 1_765_100_005_000,
        "device": ["id": "dev-9", "name": "iPad"],
        "pendingDispatch": true,
      ],
      "fallbackImages": [
        [
          "optionId": "opt-html",
          "label": "Interactive HTML",
          "image": ["kind": "image", "mimeType": "image/png", "blob": "fb4444"],
        ]
      ],
      "history": [
        [
          "version": 1,
          "title": "Pick landing hero",
          "context": "Initial round",
          "options": [],
          "compare": "swipe",
          "status": "answered",
          "answer": [
            "kind": "revise",
            "note": "Make font larger",
            "answeredAt": 1_765_099_000_000,
          ],
          "fallbackMarkdown": "## Round 1",
          "at": 1_765_098_000_000,
        ]
      ],
    ]

    let entry = ThreadEntry(json: raw)
    guard case .decision(let decision) = entry else {
      Issue.record("Expected canonical .decision, got \(entry)")
      return
    }
    #expect(decision.version == 2)
    #expect(decision.context == "Choose between the two hero compositions.")
    #expect(decision.prompt == decision.context)
    #expect(decision.blocking == false)
    #expect(decision.isBlockingWaiting == false)
    #expect(decision.fallbackMarkdown == "## Pick landing hero")

    // Previews prefer `pngBlob` when present and survive missing `blob` on image previews.
    #expect(decision.options[0].preview?.imageBlobHash == "pppp1111")
    #expect(decision.options[1].preview?.imageBlobHash == "pppp2222")
    #expect(decision.options[2].preview?.artifactReference?.artifactId == "art-42")
    #expect(decision.options[2].preview?.artifactReference?.version == 5)
    #expect(decision.options[2].preview?.artifactReference?.frame == "frame-hero")
    #expect(decision.options[2].preview?.imageBlobHash == "pppp3333")
    #expect(decision.options[3].preview?.htmlBlobHash == "hhhh4444")
    #expect(decision.options[3].preview?.imageBlobHash == "pppp4444")

    // Answer fields & pendingDispatch undo window.
    #expect(decision.answer?.optionLabel == "Minimal hero")
    #expect(decision.answer?.answeredAt == 1_765_100_005_000)
    #expect(decision.answer?.device?.id == "dev-9")
    #expect(decision.answer?.device?.name == "iPad")
    #expect(decision.canUndo(nowMs: 9_999_999_999_999) == true)

    // Canonical fallbackImages matched by optionId.
    let fb = decision.fallbackImage(for: decision.options[3], at: 3)
    #expect(fb?.optionId == "opt-html")
    #expect(fb?.blobId == "fb4444")

    // History snapshot without explicit `id` synthesizes `v<version>`.
    #expect(decision.history?.count == 1)
    #expect(decision.history?.first?.id == "v1")
    #expect(decision.history?.first?.context == "Initial round")
  }
}

@Suite struct ControlNoteAndMarketPublishTests {
  @Test func decodesControlNoteUsedAndMarketPublishDelete() {
    let used = ThreadEntry(json: [
      "kind": "control_note",
      "id": "cn-1",
      "surface": "terminal",
      "event": "used",
      "name": "zsh",
      "after": nil,
    ])
    guard case .controlNote(let note) = used else {
      Issue.record("Expected .controlNote")
      return
    }
    #expect(note.surface == .terminal)
    #expect(note.event == .used(name: "zsh"))

    var del: JSONObject = [
      "kind": "market_publish",
      "id": "mp-del-1",
      "action": "delete",
      "item": [
        "name": "Private Tool",
        "slug": "private-tool",
        "kind": "plugin",
        "harness": nil,
        "description": "Internal plugin",
      ],
      "listingId": "lst-9",
      "version": nil,
      "previous": nil,
      "installs": 0,
      "visibility": "private",
      "notes": nil,
      "adds": [["label": "channels", "items": ["telegram"]]],
      "runs": [],
      "manifest": nil,
      "folder": "",
      "files": [],
      "bytes": 0,
      "changes": nil,
      "publisher": nil,
      "plugin": [
        "script": ["entry": "index.js", "api": 1],
        "permissions": ["network"],
        "notes": ["Runs background poller"],
      ],
      "expiresAt": 1_765_200_000_000,
      "outcome": ["kind": "deleting"],
      "after": nil,
    ]
    guard case .marketPublish(let deleting) = ThreadEntry(json: del) else {
      Issue.record("Expected deleting .marketPublish")
      return
    }
    #expect(deleting.action == .delete)
    #expect(deleting.outcome == .deleting)
    #expect(deleting.plugin?.permissions == ["network"])
    #expect(deleting.expiresAt == 1_765_200_000_000)

    del["outcome"] = ["kind": "deleted"]
    guard case .marketPublish(let deleted) = ThreadEntry(json: del) else {
      Issue.record("Expected deleted .marketPublish")
      return
    }
    #expect(deleted.outcome == .deleted)
  }
}

@Suite struct WorkbookAndSlidesParityTests {
  @Test func parsesWorkbookCellsStylesFormatsMergesAndNumberFormatting() throws {
    let json = """
      {
        "title": "Q4 Plan",
        "styles": {
          "header": { "bold": true, "fill": "#d0ebff", "align": "center" },
          "money": { "format": "$#,##0.00", "align": "right" }
        },
        "sheets": [
          {
            "name": "Summary",
            "columns": { "A": 140, "B": 110 },
            "rows": { "1": 36 },
            "merges": ["A1:B1"],
            "freeze": { "rows": 1, "columns": 1 },
            "formats": [
              { "range": "A2:B2", "style": "header" },
              { "range": "B3:B4", "style": "money" }
            ],
            "cells": {
              "A1": { "v": "Q4 Budget", "s": { "bold": true, "size": 16 } },
              "A2": "Item",
              "B2": "Amount",
              "A3": "Cloud",
              "B3": 1250.5,
              "A4": "Total",
              "B4": { "v": 1250.5, "f": "=SUM(B3:B3)", "s": { "bold": true } },
              "C3": "=B3*2",
              "D3": { "v": 0.425, "s": { "format": "0.0%" } }
            }
          },
          {
            "name": "Notes",
            "cells": { "A1": true }
          }
        ]
      }
      """
    let book = try Workbook.parse(Data(json.utf8))
    #expect(book.title == "Q4 Plan")
    #expect(book.sheets.count == 2)
    #expect(ArtifactTypeName.sheet.entry == "workbook.json")
    #expect(ArtifactTypeName.sheet.format == 1)

    let sheet = book.sheets[0]
    let resolved = book.resolveCells(in: sheet)
    let byAt = Dictionary(uniqueKeysWithValues: resolved.map { (CellAt(row: $0.row, col: $0.col), $0) })

    // B4 inherits range style `money` AND overrides with inline `bold: true`.
    let b4 = byAt[CellAt(row: 3, col: 1)]
    #expect(b4?.formula == "=SUM(B3:B3)")
    #expect(b4?.style.bold == true)
    #expect(b4?.style.format == "$#,##0.00")
    #expect(b4?.displayText == "$1,250.50")

    // Scalar formula string becomes formula.
    let c3 = byAt[CellAt(row: 2, col: 2)]
    #expect(c3?.formula == "=B3*2")
    #expect(c3?.displayText == "=B3*2")

    // Percentage number formatting.
    let d3 = byAt[CellAt(row: 2, col: 3)]
    #expect(d3?.displayText == "42.5%")

    // Used range & address helpers.
    let used = Workbook.usedRange(of: resolved, merges: sheet.merges)
    #expect(used == CellRange(r1: 0, c1: 0, r2: 3, c2: 3))
    #expect(Workbook.columnName(0) == "A")
    #expect(Workbook.columnName(26) == "AA")
    #expect(Workbook.columnIndex("AA") == 26)
    #expect(Workbook.parseCell("$B$4") == CellAt(row: 3, col: 1))
    #expect(Workbook.parseRange("B4:A1") == CellRange(r1: 0, c1: 0, r2: 3, c2: 1))
  }

  @Test func parsesSlideBlankLayoutBoxesAndFreeformElements() throws {
    let json = """
      {
        "theme": "light",
        "aspect": "16:9",
        "slides": [
          {
            "layout": "blank",
            "notes": "Custom canvas slide",
            "elements": [
              { "type": "text", "x": 80, "y": 60, "w": 600, "h": 90, "text": "Freeform Title", "role": "title", "size": 44, "bold": true, "color": "#1b1e23", "align": "center" },
              { "type": "image", "x": 700, "y": 100, "w": 480, "h": 360, "image": "images/diagram.png", "alt": "Diagram" },
              { "type": "shape", "x": 80, "y": 200, "w": 300, "h": 120, "shape": "round-rect", "fill": "#d0ebff", "line": "#1f6feb", "text": "Callout" },
              { "type": "table", "x": 80, "y": 360, "w": 500, "h": 200, "rows": [["K", "V"], ["A", "1"]], "size": 18 }
            ]
          },
          {
            "layout": "title",
            "title": "Moved Title",
            "boxes": {
              "title": { "x": 100, "y": 120, "w": 800, "h": 160 }
            }
          },
          {
            "layout": "future_layout"
          }
        ]
      }
      """
    let deck = try SlideDeck.parse(Data(json.utf8))
    #expect(deck.slides.count == 3)
    #expect(deck.slides[0].layout == .blank)
    #expect(deck.slides[0].notes == "Custom canvas slide")
    #expect(deck.slides[0].elements?.count == 4)
    #expect(deck.slides[0].images == ["images/diagram.png"])
    #expect(deck.slides[1].boxes?["title"] == SlideBox(x: 100, y: 120, w: 800, h: 160))
    #expect(deck.slides[2].layout == .blank)
  }

  @Test func resolvesFreeElementAndLayoutSlideTableFontSizes() {
    // Freeform element tables honor explicit positive finite sizes regardless of row count.
    #expect(SlideTableSizing.fontSize(explicitSize: 13, bodyRowCount: 3, isFreeElement: true) == 13)
    #expect(SlideTableSizing.fontSize(explicitSize: 32, bodyRowCount: 15, isFreeElement: true) == 32)
    // Freeform element tables default to desktop's ELEMENT_TABLE_SIZE (20) when size is absent or invalid.
    #expect(SlideTableSizing.fontSize(explicitSize: nil, bodyRowCount: 3, isFreeElement: true) == 20)
    #expect(SlideTableSizing.fontSize(explicitSize: 0, bodyRowCount: 3, isFreeElement: true) == 20)
    #expect(SlideTableSizing.fontSize(explicitSize: -8, bodyRowCount: 3, isFreeElement: true) == 20)
    #expect(SlideTableSizing.fontSize(explicitSize: .nan, bodyRowCount: 3, isFreeElement: true) == 20)
    #expect(SlideTableSizing.fontSize(explicitSize: .infinity, bodyRowCount: 3, isFreeElement: true) == 20)
    // Layout tables stay at 25 for <= 10 body rows and drop to 20 above 10 rows.
    #expect(SlideTableSizing.fontSize(explicitSize: nil, bodyRowCount: 4, isFreeElement: false) == 25)
    #expect(SlideTableSizing.fontSize(explicitSize: nil, bodyRowCount: 10, isFreeElement: false) == 25)
    #expect(SlideTableSizing.fontSize(explicitSize: nil, bodyRowCount: 11, isFreeElement: false) == 20)
  }
}

@Suite struct DiffSurfaceEventAndBotParityTests {
  @Test func decodesMultiHunkDiffAndAggregatesLineCountsAndLineNumbers() throws {
    let raw: JSONValue = [
      "type": "diff",
      "path": "Sources/App.swift",
      "oldText": "",
      "newText": "",
      "oldLineCount": 120,
      "newLineCount": 123,
      "hunks": [
        [
          "oldStart": 10,
          "newStart": 10,
          "oldText": "let a = 1\nlet b = 2\n",
          "newText": "let a = 1\nlet b = 20\nlet c = 30\n",
        ],
        [
          "oldStart": 95,
          "newStart": 96,
          "oldText": "return false\n",
          "newText": "return true\n",
          "atEnd": true,
        ],
      ],
    ]
    let content = try raw.decode(as: ToolContent.self)
    guard case .diff(let diff) = content else {
      Issue.record("Expected .diff")
      return
    }
    #expect(diff.segments.count == 2)
    #expect(!diff.isCreated)
    let counts = diff.lineCounts
    #expect(counts.added == 3)
    #expect(counts.removed == 2)

    let secondLineDiff = diff.segments[1].lineDiff(context: 1)
    #expect(secondLineDiff.lines.first?.oldNumber == 95)
    #expect(secondLineDiff.lines.last?.newNumber == 96)
    #expect(secondLineDiff.hunks.first?.oldStart == 95)
    #expect(secondLineDiff.hunks.first?.newStart == 96)
  }

  @Test func decodesSurfaceAccessUploadTargetAndPasswords() {
    let uploadEntry = ThreadEntry(json: [
      "kind": "surface_access",
      "id": "sa-upload",
      "surface": "browser",
      "targetId": "tab-1",
      "targetName": "Upload Portal",
      "browserUpload": [
        "url": "https://upload.example.com/submit",
        "files": [
          ["path": "/Users/alice/doc.pdf", "name": "doc.pdf", "size": 4096]
        ],
      ],
      "decision": nil,
    ])
    guard case .surfaceAccess(let upload) = uploadEntry else {
      Issue.record("Expected .surfaceAccess upload")
      return
    }
    #expect(upload.browserUpload?.url == "https://upload.example.com/submit")
    #expect(upload.browserUpload?.files.first?.name == "doc.pdf")
    #expect(upload.browserUpload?.files.first?.size == 4096)

    let targetEntry = ThreadEntry(json: [
      "kind": "surface_access",
      "id": "sa-term",
      "surface": "terminal",
      "targetId": "term-1",
      "targetName": "zsh",
      "passwords": true,
      "browserTarget": true,
      "decision": "allow",
    ])
    guard case .surfaceAccess(let term) = targetEntry else {
      Issue.record("Expected .surfaceAccess terminal")
      return
    }
    #expect(term.passwords == true)
    #expect(term.browserTarget == true)
  }

  @Test func decodesInboxAnswerEventStructuredUserSendersAndBotBinaryFields() throws {
    let inboxUser = ThreadEntry(json: [
      "kind": "user",
      "id": "u-inbox",
      "kettu": true,
      "content": [["type": "text", "text": "raw prompt"]],
      "from": [
        "sessionId": "s-1",
        "title": "Main",
        "event": [
          "kind": "inbox_answer",
          "inboxId": "inb-1",
          "inboxKind": "choose",
          "title": "Deploy target",
          "label": "Staging",
          "note": "Go ahead",
        ],
      ],
    ])
    guard case .user(let inboxEntry) = inboxUser else {
      Issue.record("Expected .user")
      return
    }
    #expect(
      inboxEntry.kettuEvent
        == .inboxAnswer(
          inboxId: "inb-1", inboxKind: "choose", title: "Deploy target", label: "Staging", note: "Go ahead"))
    #expect(inboxEntry.kettuEvent?.isKettuDivider == false)

    let handoffUser = ThreadEntry(json: [
      "kind": "user",
      "id": "u-handoff",
      "content": [["type": "text", "text": "done"]],
      "from": [
        "sessionId": "bot-main-1",
        "title": "Ops Bot",
        "hostId": "h-2",
        "hostName": "Build Mac",
        "bot": ["id": "bot-1", "name": "Ops Bot", "level": "read"],
        "handoff": [
          "id": "ho-1",
          "botId": "bot-1",
          "name": "Ops Bot",
          "title": "Check logs",
          "status": "completed",
          "result": "No errors found.",
          "tookMs": 12_500,
          "files": [["name": "summary.md", "path": "reports/summary.md", "bytes": 512]],
        ],
      ],
      "channel": [
        "channelKey": "plugin:tg:main",
        "title": "Telegram",
        "chatTitle": "Release Room",
        "quoted": ["authorLabel": "Bob", "text": "Can we ship?"],
      ],
    ])
    guard case .user(let hoEntry) = handoffUser else {
      Issue.record("Expected .user with handoff and channel")
      return
    }
    #expect(hoEntry.from?.hostName == "Build Mac")
    #expect(hoEntry.from?.bot?.name == "Ops Bot")
    #expect(hoEntry.from?.handoff?.status == .completed)
    #expect(hoEntry.from?.handoff?.files?.first?.name == "summary.md")
    #expect(hoEntry.channel?.title == "Telegram")
    #expect(hoEntry.channel?.chatTitle == "Release Room")
    #expect(hoEntry.channel?.quoted?.authorLabel == "Bob")

    let wsFile = try JSONValue.object([
      "path": "images/chart.png",
      "content": "",
      "truncated": false,
      "size": 24_576,
      "binary": true,
      "workspacePath": "/Users/alice/.kettu/bots/bot-1/workspace",
      "mediaFile": [
        "kind": "image",
        "mimeType": "image/png",
        "size": 24_576,
        "name": "chart.png",
      ],
    ]).decode(as: BotWorkspaceFileContent.self)
    #expect(wsFile.binary == true)
    #expect(wsFile.workspacePath == "/Users/alice/.kettu/bots/bot-1/workspace")
    #expect(wsFile.mediaFile?.kind == .image)

    // Hardened enum fallbacks prevent valid entries from collapsing into `.unsupported`.
    let futureNotice = ThreadEntry(json: [
      "kind": "notice", "id": "n-future", "severity": "critical", "title": "Heads up",
    ])
    guard case .notice(let notice) = futureNotice else {
      Issue.record("Expected hardened .notice")
      return
    }
    #expect(notice.severity == .info)

    let futureTurnEnd = ThreadEntry(json: [
      "kind": "turn_end", "id": "te-future", "stopReason": "pause_turn", "durationMs": 500,
    ])
    guard case .turnEnd(let turnEnd) = futureTurnEnd else {
      Issue.record("Expected hardened .turnEnd")
      return
    }
    #expect(turnEnd.stopReason == .endTurn)
  }
}
