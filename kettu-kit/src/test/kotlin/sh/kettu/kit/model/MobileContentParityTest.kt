package sh.kettu.kit.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.util.Base64

class MobileContentParityTest {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    private fun decodeEntry(raw: String): ThreadEntry =
        ThreadEntry.fromJson(json.parseToJsonElement(raw) as JsonObject)

    // ========================================================================
    // 1. RemoteDelegationEntry
    // ========================================================================

    @Test
    fun `decodes remote_delegation started and report entries`() {
        val started = decodeEntry(
            """
            {
              "kind": "remote_delegation",
              "id": "rd_1",
              "at": 1734000000000,
              "delegationId": "del_42",
              "phase": "started",
              "targetHostId": "host_mac_studio",
              "targetHostName": "Mac Studio",
              "targetHostPlatform": "darwin",
              "targetSessionId": "sess_remote_1",
              "targetProjectPath": "/Users/alice/work/app",
              "targetProjectName": "app",
              "targetAgentId": "claude-code",
              "targetAgentName": "Claude Code",
              "targetTitle": "Fix build pipeline"
            }
            """.trimIndent(),
        )
        assertTrue(started is ThreadEntry.RemoteDelegation)
        val startedEntry = (started as ThreadEntry.RemoteDelegation).entry
        assertEquals("del_42", startedEntry.delegationId)
        assertEquals("started", startedEntry.phase)
        assertEquals("host_mac_studio", startedEntry.targetHostId)
        assertEquals("Mac Studio", startedEntry.targetHostName)
        assertEquals("darwin", startedEntry.targetHostPlatform)
        assertEquals("sess_remote_1", startedEntry.targetSessionId)
        assertEquals("Fix build pipeline", startedEntry.targetTitle)
        assertNull(started.toPendingRequest())

        val report = decodeEntry(
            """
            {
              "kind": "remote_delegation",
              "id": "rd_2",
              "at": 1734000060000,
              "delegationId": "del_42",
              "phase": "report",
              "targetHostId": "host_mac_studio",
              "targetHostName": "Mac Studio",
              "targetSessionId": "sess_remote_1",
              "targetAgentId": "claude-code",
              "targetAgentName": "Claude Code",
              "targetTitle": "Fix build pipeline",
              "outcome": "failed",
              "summary": "Ran tests and hit a compile failure.",
              "error": "Exit code 1"
            }
            """.trimIndent(),
        ) as ThreadEntry.RemoteDelegation
        assertEquals("report", report.entry.phase)
        assertEquals("failed", report.entry.outcome)
        assertEquals("Exit code 1", report.entry.error)
        assertEquals("Ran tests and hit a compile failure.", report.entry.summary)
    }

    // ========================================================================
    // 2. FileAccessEntry & describeFileAccessPath
    // ========================================================================

    @Test
    fun `decodes file_access waiting tool, settled outcomes, and fallback entries`() {
        val waiting = decodeEntry(
            """
            {
              "kind": "file_access",
              "id": "fa_1",
              "at": 1734000000000,
              "source": "tool",
              "after": "tool_10",
              "paths": ["/Users/alice/Desktop/report.pdf"],
              "access": "read",
              "hasDirectory": false,
              "outcome": null
            }
            """.trimIndent(),
        ) as ThreadEntry.FileAccess
        assertTrue(waiting.entry.isWaiting)
        assertTrue(waiting.entry.isToolSource)
        assertEquals(FileAccessMode.READ, waiting.entry.access)
        val pending = waiting.toPendingRequest()
        assertTrue(pending is ThreadRequest.FileAccess)
        assertEquals("fa_1", pending!!.id)

        val copied = decodeEntry(
            """
            {
              "kind": "file_access",
              "id": "fa_2",
              "at": 1734000010000,
              "source": "tool",
              "paths": ["/Users/alice/Documents/notes.txt"],
              "access": "read",
              "hasDirectory": false,
              "outcome": "copied",
              "copied": [
                {
                  "originalPath": "/Users/alice/Documents/notes.txt",
                  "copiedPath": "/tmp/kettu/notes.txt",
                  "name": "notes.txt"
                }
              ]
            }
            """.trimIndent(),
        ) as ThreadEntry.FileAccess
        assertFalse(copied.entry.isWaiting)
        assertEquals(FileAccessOutcome.Copied, copied.entry.outcome)
        assertEquals("notes.txt", copied.entry.copied?.firstOrNull()?.name)
        assertNull(copied.toPendingRequest())

        val fallback = decodeEntry(
            """
            {
              "kind": "file_access",
              "id": "fa_3",
              "at": 1734000020000,
              "source": "fallback",
              "paths": ["/Users/alice/Downloads/archive.zip"],
              "access": "write",
              "hasDirectory": false,
              "outcome": null,
              "dismissed": false
            }
            """.trimIndent(),
        ) as ThreadEntry.FileAccess
        assertTrue(fallback.entry.isFallbackSource)
        assertFalse(fallback.entry.isWaiting)
        assertNull(fallback.toPendingRequest())

        val futureOutcome = decodeEntry(
            """
            {
              "kind": "file_access",
              "id": "fa_4",
              "at": 1734000030000,
              "source": "tool",
              "paths": ["/Users/alice/Desktop/a.txt"],
              "access": "read",
              "outcome": "future_outcome_v9"
            }
            """.trimIndent(),
        ) as ThreadEntry.FileAccess
        assertFalse(futureOutcome.entry.isWaiting)
        assertEquals(FileAccessOutcome.Other("future_outcome_v9"), futureOutcome.entry.outcome)
    }

    @Test
    fun `classifies macOS protected file access paths accurately`() {
        val home = inferFileAccessHomeDir(listOf("/Users/alice/Desktop/deck.pptx"))
        assertEquals("/Users/alice", home)

        val desktop = describeFileAccessPath("~/Desktop/Q4/deck.pptx", home)
        assertEquals(FileAccessCategory.DESKTOP, desktop.category)
        assertEquals("deck.pptx", desktop.name)
        assertEquals(listOf("Q4"), desktop.crumbs)
        assertFalse(desktop.isDirectory)

        val icloud = describeFileAccessPath(
            "/Users/alice/Library/Mobile Documents/com~apple~CloudDocs/Work/budget.xlsx",
            home,
        )
        assertEquals(FileAccessCategory.ICLOUD, icloud.category)
        assertEquals("budget.xlsx", icloud.name)
        assertEquals(listOf("Work"), icloud.crumbs)

        val volume = describeFileAccessPath("/Volumes/BackupDrive/Photos/2026/", home)
        assertEquals(FileAccessCategory.VOLUMES, volume.category)
        assertEquals("2026", volume.name)
        assertEquals(listOf("BackupDrive", "Photos", "2026"), volume.crumbs)
        assertTrue(volume.isDirectory)

        val volumeFile = describeFileAccessPath("/Volumes/BackupDrive/Photos/img.jpg", home)
        assertEquals(FileAccessCategory.VOLUMES, volumeFile.category)
        assertEquals("img.jpg", volumeFile.name)
        assertEquals(listOf("BackupDrive", "Photos"), volumeFile.crumbs)
        assertFalse(volumeFile.isDirectory)

        val wechat = describeFileAccessPath(
            "/Users/alice/Library/Containers/com.tencent.xinWeChat/Data/Documents/chat.pdf",
            home,
        )
        assertEquals(FileAccessCategory.OTHER_APP, wechat.category)
        assertEquals("WeChat", wechat.appName)
        assertEquals("chat.pdf", wechat.name)

        val mail = describeFileAccessPath("/Users/alice/Library/Mail/V10/INBOX", home)
        assertEquals(FileAccessCategory.MAIL, mail.category)

        val messages = describeFileAccessPath("/Users/alice/Library/Messages/chat.db", home)
        assertEquals(FileAccessCategory.MESSAGES, messages.category)

        val safari = describeFileAccessPath("/Users/alice/Library/Safari/Bookmarks.plist", home)
        assertEquals(FileAccessCategory.SAFARI, safari.category)

        val generic = describeFileAccessPath("/private/var/db/secret.bin", home)
        assertEquals(FileAccessCategory.PROTECTED, generic.category)
        assertEquals("secret.bin", generic.name)
    }

    // ========================================================================
    // 3. DecisionEntry wire-schema parity + legacy compatibility
    // ========================================================================

    @Test
    fun `decodes desktop DecisionEntry wire schema with pngBlob, context, ContentRef fallbackImages, and history without id`() {
        val raw = """
            {
              "kind": "decision",
              "id": "dec_1",
              "at": 1734000000000,
              "version": 2,
              "title": "Pick header layout",
              "context": "Compare the updated hero headers",
              "blocking": false,
              "compare": "swipe",
              "status": "answered",
              "fallbackMarkdown": "Fallback text",
              "options": [
                {
                  "id": "opt_img",
                  "label": "Image option",
                  "summary": "Crisp image",
                  "recommended": true,
                  "preview": {
                    "kind": "image",
                    "blob": "blob_img_1",
                    "mimeType": "image/webp",
                    "pngBlob": "blob_img_png_1",
                    "width": 1200,
                    "height": 800,
                    "alt": "Header A"
                  }
                },
                {
                  "id": "opt_art",
                  "label": "Artifact option",
                  "summary": "Live page",
                  "preview": {
                    "kind": "artifact",
                    "artifactId": "art_42",
                    "artifactVersion": 3,
                    "frame": "hero",
                    "pngBlob": "blob_art_png_2"
                  }
                },
                {
                  "id": "opt_html",
                  "label": "HTML option",
                  "summary": "Inline card",
                  "preview": {
                    "kind": "html",
                    "htmlBlob": "blob_html_3",
                    "pngBlob": "blob_html_png_3"
                  }
                }
              ],
              "fallbackImages": [
                {
                  "optionId": "opt_art",
                  "label": "Artifact fallback",
                  "image": {
                    "kind": "image",
                    "mimeType": "image/png",
                    "blob": "blob_fb_art"
                  }
                }
              ],
              "answer": {
                "kind": "pick",
                "optionId": "opt_img",
                "optionLabel": "Image option",
                "answeredAt": 1734000050000,
                "pendingDispatch": true,
                "device": {
                  "id": "dev_mac_1",
                  "name": "MacBook Pro"
                }
              },
              "history": [
                {
                  "version": 1,
                  "title": "Old header layout",
                  "context": "Initial draft",
                  "at": 1733999900000
                }
              ]
            }
        """.trimIndent()

        val entry = decodeEntry(raw) as ThreadEntry.Decision
        val d = entry.entry
        assertEquals(2, d.version)
        assertEquals("Compare the updated hero headers", d.effectiveContext)
        assertFalse(d.blocking)
        assertEquals("Fallback text", d.fallbackMarkdown)

        val imgPreview = d.options[0].preview as DecisionOptionPreview.Image
        assertEquals("blob_img_1", imgPreview.blob)
        assertEquals("image/webp", imgPreview.mimeType)
        assertEquals("blob_img_png_1", imgPreview.pngBlob)
        assertEquals("blob_img_png_1", imgPreview.effectivePngBlob)

        val artPreview = d.options[1].preview as DecisionOptionPreview.Artifact
        assertEquals("art_42", artPreview.artifactId)
        assertEquals(3, artPreview.artifactVersion)
        assertEquals("hero", artPreview.frame)
        assertEquals("blob_art_png_2", artPreview.effectivePngBlob)

        val htmlPreview = d.options[2].preview as DecisionOptionPreview.Html
        assertEquals("blob_html_3", htmlPreview.htmlBlob)
        assertEquals("blob_html_png_3", htmlPreview.effectivePngBlob)

        val fb = d.fallbackImageFor("opt_art", 1)
        assertNotNull(fb)
        assertEquals("blob_fb_art", fb!!.effectiveBlobId)

        val ans = d.answer!!
        assertEquals(1734000050000.0, ans.at)
        assertEquals("Image option", ans.optionLabel)
        assertEquals(true, ans.pendingDispatch)
        assertEquals("dev_mac_1", ans.device?.id)
        assertTrue(d.canUndo(nowMs = 9999999999999.0))

        assertEquals(1, d.history?.size)
        assertEquals("v1", d.history!![0].id)
        assertEquals("Initial draft", d.history!![0].context)

        // Non-blocking waiting decision must NOT become a docked blocking request.
        val nonBlockingWaiting = d.copy(status = DecisionStatus.WAITING, answer = null, blocking = false)
        assertNull(ThreadEntry.Decision(nonBlockingWaiting).toPendingRequest())
        val blockingWaiting = d.copy(status = DecisionStatus.WAITING, answer = null, blocking = true)
        assertTrue(ThreadEntry.Decision(blockingWaiting).toPendingRequest() is ThreadRequest.Decision)
    }

    @Test
    fun `keeps backward compatibility with legacy DecisionEntry JSON`() {
        val raw = """
            {
              "kind": "decision",
              "id": "dec_legacy",
              "at": 1734000000000,
              "title": "Legacy pick",
              "prompt": "Choose A or B",
              "status": "waiting",
              "options": [
                {
                  "id": "a",
                  "label": "A",
                  "summary": "First",
                  "preview": { "kind": "image", "blobId": "legacy_blob", "mime": "image/jpeg" }
                }
              ],
              "fallbackImages": [
                { "blobId": "fb_legacy", "mime": "image/png" }
              ]
            }
        """.trimIndent()
        val entry = decodeEntry(raw) as ThreadEntry.Decision
        assertEquals("Choose A or B", entry.entry.effectiveContext)
        assertTrue(entry.entry.blocking)
        assertEquals("legacy_blob", entry.entry.options[0].preview?.effectivePngBlob)
        assertEquals("fb_legacy", entry.entry.fallbackImageFor("a", 0)?.effectiveBlobId)
        assertTrue(entry.toPendingRequest() is ThreadRequest.Decision)
    }

    // ========================================================================
    // 4. ControlNote, MarketPublish, ProjectMcp, RoutineChange, ContentRef
    // ========================================================================

    @Test
    fun `decodes control_note used event and tolerates unknown events`() {
        val used = decodeEntry(
            """
            {
              "kind": "control_note",
              "id": "cn_1",
              "at": 1734000000000,
              "surface": "terminal",
              "event": "used",
              "name": "zsh"
            }
            """.trimIndent(),
        ) as ThreadEntry.ControlNote
        assertEquals(ControlSurface.TERMINAL, used.entry.surface)
        assertEquals(ControlNoteEntry.Event.Used("zsh"), used.entry.event)

        val unknown = decodeEntry(
            """
            {
              "kind": "control_note",
              "id": "cn_2",
              "at": 1734000000000,
              "surface": "browser",
              "event": "future_control_event"
            }
            """.trimIndent(),
        ) as ThreadEntry.ControlNote
        assertEquals(ControlNoteEntry.Event.Other("future_control_event"), unknown.entry.event)
    }

    @Test
    fun `decodes market_publish delete, deleting, deleted, held findings, and unknown outcomes`() {
        val deleting = decodeEntry(
            """
            {
              "kind": "market_publish",
              "id": "mp_1",
              "at": 1734000000000,
              "action": "delete",
              "listingId": "lst_9",
              "item": { "kind": "skill", "slug": "helper", "name": "Helper", "description": "Private skill" },
              "visibility": "private",
              "outcome": { "kind": "deleting" }
            }
            """.trimIndent(),
        ) as ThreadEntry.MarketPublish
        assertEquals(MarketPublishEntry.Action.DELETE, deleting.entry.action)
        assertEquals("lst_9", deleting.entry.listingId)
        assertEquals(MarketPublishEntry.Outcome.Deleting, deleting.entry.outcome)
        assertNull(deleting.toPendingRequest())

        val deleted = decodeEntry(
            """
            {
              "kind": "market_publish",
              "id": "mp_2",
              "at": 1734000000000,
              "action": "delete",
              "item": { "kind": "skill", "slug": "helper", "name": "Helper", "description": "Private skill" },
              "visibility": "private",
              "outcome": { "kind": "deleted" }
            }
            """.trimIndent(),
        ) as ThreadEntry.MarketPublish
        assertEquals(MarketPublishEntry.Outcome.Deleted, deleted.entry.outcome)

        val held = decodeEntry(
            """
            {
              "kind": "market_publish",
              "id": "mp_3",
              "at": 1734000000000,
              "action": "publish",
              "item": { "kind": "plugin", "slug": "p", "name": "Plugin", "description": "Desc" },
              "visibility": "public",
              "outcome": {
                "kind": "published",
                "handle": "alice",
                "version": "1.2.0",
                "held": true,
                "holdReason": "Manual review",
                "findings": [
                  { "severity": "warning", "rule": "network_access", "message": "Network permission requested" }
                ]
              }
            }
            """.trimIndent(),
        ) as ThreadEntry.MarketPublish
        val heldOut = held.entry.outcome as MarketPublishEntry.Outcome.Held
        assertEquals("Manual review", heldOut.holdReason)
        assertEquals(1, heldOut.findings.size)
        assertEquals("Network permission requested", heldOut.findings[0].message)
        assertEquals("network_access", heldOut.findings[0].rule)
    }

    @Test
    fun `project_mcp with notice=true is excluded from pending requests and routine_change unknown outcome never stays pending`() {
        val noticeMcp = decodeEntry(
            """
            {
              "kind": "project_mcp",
              "id": "pm_1",
              "at": 1734000000000,
              "servers": [{ "name": "linear", "target": "npx linear-mcp" }],
              "items": [{ "kind": "server", "name": "linear", "target": "npx linear-mcp" }],
              "files": [".mcp.json"],
              "selfRun": ["linear"],
              "notice": true
            }
            """.trimIndent(),
        ) as ThreadEntry.ProjectMcp
        assertEquals(true, noticeMcp.entry.notice)
        assertEquals(listOf(".mcp.json"), noticeMcp.entry.files)
        assertEquals(listOf("linear"), noticeMcp.entry.selfRun)
        assertEquals(1, noticeMcp.entry.items?.size)
        assertNull(noticeMcp.toPendingRequest())

        val routineUnknown = decodeEntry(
            """
            {
              "kind": "routine_change",
              "id": "rc_1",
              "at": 1734000000000,
              "action": "update",
              "routine": {
                "name": "Nightly check",
                "schedule": { "kind": "every", "minutes": 60, "from": 0 },
                "agentId": "claude-code",
                "projectPath": "/tmp/app",
                "prompt": "Run checks"
              },
              "expiresAt": 1734000600000,
              "outcome": { "kind": "future_settled_state" }
            }
            """.trimIndent(),
        ) as ThreadEntry.RoutineChange
        assertEquals(RoutineChangeEntry.Outcome.Ended, routineUnknown.entry.outcome)
        assertNull(routineUnknown.toPendingRequest())

        val malformedAtt = json.decodeFromString(
            ContentRef.serializer(),
            """{ "kind": "attachment", "broken": true }""",
        )
        assertTrue(malformedAtt is ContentRef.Unsupported)
    }

    // ========================================================================
    // 5. Workbook.parse & Sheet ArtifactKind
    // ========================================================================

    @Test
    fun `parses workbook json with scalar, formula, rich cells, styles, range formats, merges, freeze, filter, and charts`() {
        val raw = """
            {
              "title": "Q4 Budget",
              "styles": {
                "header": { "bold": true, "fill": "#1E7E4E", "color": "#FFFFFF", "align": "center" },
                "money": { "format": "${'$'}#,##0.00", "align": "right" }
              },
              "sheets": [
                {
                  "name": "Summary",
                  "columns": { "A": 180, "B": 120 },
                  "rows": { "1": 36 },
                  "freeze": { "rows": 1, "columns": 1 },
                  "merges": ["A1:B1"],
                  "formats": [
                    { "range": "B2:B4", "style": "money" }
                  ],
                  "cells": {
                    "A1": { "v": "Q4 Revenue", "s": "header" },
                    "A2": "North",
                    "B2": 1250.5,
                    "A3": "South",
                    "B3": 800,
                    "A4": "Total",
                    "B4": { "v": 2050.5, "f": "=SUM(B2:B3)", "s": { "bold": true } },
                    "C4": "=B4*2"
                  },
                  "filter": {
                    "range": "A1:B4",
                    "columns": {
                      "A": { "values": ["North", "South"], "blank": false }
                    }
                  },
                  "charts": [
                    { "type": "bar", "data": "A2:B3", "at": "D2", "title": "By Region" }
                  ]
                }
              ]
            }
        """.trimIndent()

        val wb = Workbook.parse(raw)
        assertEquals("Q4 Budget", wb.title)
        assertEquals(1, wb.sheets.size)
        val sheet = wb.sheets[0]
        assertEquals("Summary", sheet.name)
        assertEquals(180, sheet.columns["A"])
        assertEquals(36, sheet.rows["1"])
        assertEquals(SheetFreeze(rows = 1, columns = 1), sheet.freeze)
        assertEquals(1, sheet.parsedMerges.size)
        assertEquals(SheetRange(0, 0, 0, 1), sheet.parsedMerges[0])
        assertEquals(1, sheet.charts.size)
        assertEquals("By Region", sheet.charts[0].title)
        assertNotNull(sheet.filter)

        assertEquals("Q4 Revenue", sheet.cells["A1"]?.displayText())
        assertEquals("800", sheet.cells["B3"]?.displayText())
        assertEquals("2050.5", sheet.cells["B4"]?.displayText())
        assertEquals("=SUM(B2:B3)", sheet.cells["B4"]?.formula)
        assertEquals("=B4*2", sheet.cells["C4"]?.formula)

        // Range format "money" merges under cell inline bold style on B4.
        val b4Style = sheet.resolveCellStyle(3, 1, wb.styles)
        assertEquals(true, b4Style?.bold)
        assertEquals("right", b4Style?.align)

        val (origins, covered) = sheet.buildMergeIndex()
        assertTrue(SheetAddress(0, 0) in origins)
        assertTrue(SheetAddress(0, 1) in covered)

        assertEquals("A", Workbook.columnName(0))
        assertEquals("Z", Workbook.columnName(25))
        assertEquals("AA", Workbook.columnName(26))
        assertEquals(26, Workbook.columnIndex("AA"))
        assertEquals(ArtifactTypeName.SHEET.entry, "workbook.json")
    }

    // ========================================================================
    // 6. SlideSerializer blank layout + elements + boxes
    // ========================================================================

    @Test
    fun `decodes blank slide layout, freeform elements, boxes, and resolves slide title`() {
        val raw = """
            {
              "title": "Deck",
              "theme": "dark",
              "aspect": "16:9",
              "slides": [
                {
                  "layout": "blank",
                  "notes": "Speaker note",
                  "boxes": {
                    "hero": { "x": 40, "y": 40, "w": 600, "h": 120 }
                  },
                  "elements": [
                    { "type": "shape", "x": 20, "y": 20, "w": 1240, "h": 680, "shape": "round-rect", "fill": "#1F242D" },
                    { "type": "text", "x": 60, "y": 60, "w": 800, "h": 100, "text": "Quarterly Roadmap", "role": "title", "bold": true, "size": 44 },
                    { "type": "image", "x": 60, "y": 200, "w": 500, "h": 300, "image": "assets/chart.png", "alt": "Chart" },
                    { "type": "table", "x": 600, "y": 200, "w": 560, "h": 300, "rows": [["Metric", "Target"], ["Latency", "<100ms"]] }
                  ]
                },
                {
                  "layout": "future_custom_layout",
                  "elements": [
                    { "type": "text", "x": 40, "y": 40, "w": 500, "h": 80, "text": "Fallback slide" }
                  ]
                }
              ]
            }
        """.trimIndent()

        val deck = SlideDeck.parse(raw)
        assertEquals(2, deck.slides.size)
        val first = deck.slides[0]
        assertEquals(Slide.Layout.Blank, first.layout)
        assertEquals("Speaker note", first.notes)
        assertEquals(SlideBox(40.0, 40.0, 600.0, 120.0), first.boxes["hero"])
        assertEquals(4, first.elements.size)
        assertEquals(listOf("assets/chart.png"), first.images)

        val second = deck.slides[1]
        assertEquals(Slide.Layout.Blank, second.layout)
        assertEquals(1, second.elements.size)

        val resolved = KettuLink.resolveSlideIndex(
            deck.slides,
            KettuLink.Artifact.Place.Slide(1, "quarterly-roadmap"),
        )
        assertEquals(0, resolved)
    }

    // ========================================================================
    // 7. Multi-hunk ToolContent.Diff
    // ========================================================================

    @Test
    fun `decodes multi-hunk ToolContent Diff and computes accurate line stats and hunks`() {
        val raw = """
            {
              "kind": "tool",
              "id": "t_diff",
              "at": 1734000000000,
              "title": "Edit",
              "toolKind": "edit",
              "status": "completed",
              "content": [
                {
                  "type": "diff",
                  "path": "src/App.kt",
                  "oldText": "line 1\nold 2",
                  "newText": "line 1\nnew 2",
                  "oldStart": 10,
                  "newStart": 10,
                  "atStart": false,
                  "atEnd": false,
                  "oldLineCount": 200,
                  "newLineCount": 202,
                  "hunks": [
                    {
                      "oldText": "val a = 1\nval b = 2",
                      "newText": "val a = 1\nval b = 20\nval c = 30",
                      "oldStart": 10,
                      "newStart": 10
                    },
                    {
                      "oldText": "return false",
                      "newText": "return true",
                      "oldStart": 120,
                      "newStart": 121
                    }
                  ]
                }
              ]
            }
        """.trimIndent()

        val entry = decodeEntry(raw) as ThreadEntry.Tool
        val diffBlock = entry.entry.content.first() as ToolContent.Diff
        assertEquals(2, diffBlock.hunks?.size)
        assertEquals(200, diffBlock.oldLineCount)
        assertEquals(202, diffBlock.newLineCount)

        val computed = diffBlock.computeLineDiff()
        assertEquals(3, computed.insertions)
        assertEquals(2, computed.deletions)
        assertEquals(2, computed.hunks.size)
        assertEquals(10, computed.hunks[0].oldStart)
        assertEquals(120, computed.hunks[1].oldStart)
        assertEquals(121, computed.hunks[1].newStart)
    }

    // ========================================================================
    // 8. SurfaceAccess, FromKettuEvent, FromSession, UserEntry.channel, BotWorkspaceFileContent
    // ========================================================================

    @Test
    fun `decodes surface_access browserUpload, inbox_answer kettuEvent, enriched FromSession, and BotWorkspaceFileContent`() {
        val uploadEntry = decodeEntry(
            """
            {
              "kind": "surface_access",
              "id": "sa_1",
              "at": 1734000000000,
              "surface": "browser",
              "targetId": "tab_1",
              "targetName": "Upload portal",
              "browserTarget": true,
              "passwords": true,
              "browserUpload": {
                "url": "https://upload.example.com/submit",
                "files": [
                  { "path": "/Users/alice/Desktop/invoice.pdf", "size": 4096 }
                ]
              }
            }
            """.trimIndent(),
        ) as ThreadEntry.SurfaceAccess
        assertEquals(true, uploadEntry.entry.browserTarget)
        assertEquals(true, uploadEntry.entry.passwords)
        assertEquals("https://upload.example.com/submit", uploadEntry.entry.browserUpload?.url)
        assertEquals(4096L, uploadEntry.entry.browserUpload?.files?.firstOrNull()?.size)

        val userEntry = decodeEntry(
            """
            {
              "kind": "user",
              "id": "u_1",
              "at": 1734000000000,
              "content": [{ "kind": "text", "text": "Hello" }],
              "kettu": true,
              "from": {
                "sessionId": "sess_origin",
                "title": "Coordinator",
                "hostId": "host_2",
                "hostName": "Linux Box",
                "bot": { "id": "bot_1", "name": "OpsBot", "level": "write" },
                "event": {
                  "kind": "inbox_answer",
                  "inboxId": "inb_1",
                  "inboxKind": "question",
                  "title": "Deploy target",
                  "label": "Staging",
                  "note": "Ship tonight"
                },
                "handoff": {
                  "id": "ho_1",
                  "botId": "bot_1",
                  "name": "OpsBot",
                  "title": "Nightly checks",
                  "status": "completed",
                  "tookMs": 4500,
                  "result": "Done",
                  "files": [{ "name": "report.md", "path": "notes/report.md", "bytes": 512 }]
                }
              },
              "channel": {
                "channelKey": "telegram",
                "title": "Telegram",
                "chatTitle": "Ops Group",
                "senderLabel": "Alice",
                "quoted": { "authorLabel": "OpsBot", "text": "Should I proceed?" }
              }
            }
            """.trimIndent(),
        ) as ThreadEntry.User
        val ev = userEntry.entry.kettuEvent as FromKettuEvent.InboxAnswer
        assertEquals("Staging", ev.label)
        assertEquals("Ship tonight", ev.note)
        assertEquals("Linux Box", userEntry.entry.from?.hostName)
        assertEquals("OpsBot", userEntry.entry.from?.bot?.name)
        assertEquals("completed", userEntry.entry.from?.handoff?.status)
        assertEquals("Done", userEntry.entry.from?.handoff?.result)
        assertEquals("Telegram", userEntry.entry.channel?.title)
        assertEquals("Should I proceed?", userEntry.entry.channel?.quoted?.text)

        val wsFile = json.decodeFromString(
            BotWorkspaceFileContent.serializer(),
            """
            {
              "path": "notes/chart.png",
              "binary": true,
              "workspacePath": "/Users/alice/.kettu/bots/bot_1/workspace",
              "mediaFile": {
                "kind": "image",
                "mimeType": "image/png",
                "size": 12345,
                "name": "chart.png"
              }
            }
            """.trimIndent(),
        )
        assertEquals("/Users/alice/.kettu/bots/bot_1/workspace", wsFile.workspacePath)
        assertEquals(MediaKind.IMAGE, wsFile.mediaFile?.kind)
        assertEquals("image/png", wsFile.mediaFile?.mimeType)
    }

    // ========================================================================
    // 9. KettuLink kettu://provider/import
    // ========================================================================

    @Test
    fun `parses provider import deep links with preset, base64url data, query overrides, and fragment api key`() {
        val presetLink = KettuLink.parse(
            "kettu://provider/import?preset=deepseek&route=cn&name=My%20DeepSeek#key=sk-secret-123",
        ) as KettuLink.ProviderImport
        assertEquals("deepseek", presetLink.draft.presetId)
        assertEquals("cn", presetLink.draft.routeId)
        assertEquals("My DeepSeek", presetLink.draft.name)
        assertEquals("sk-secret-123", presetLink.draft.apiKey)
        assertFalse(presetLink.draft.toString().contains("sk-secret-123"))

        val payloadJson = """
            {
              "name": "Acme Relay",
              "endpoints": {
                "chat": "https://api.acme.example/v1",
                "anthropic": "https://api.acme.example/anthropic"
              },
              "authKind": "x-api-key",
              "headers": {
                "X-Team": "mobile",
                "Authorization": "should-be-stripped"
              },
              "models": ["claude-sonnet-4-6", "gpt-5"],
              "currency": "usd"
            }
        """.trimIndent()
        val encoded = Base64.getUrlEncoder().withoutPadding().encodeToString(payloadJson.toByteArray(Charsets.UTF_8))
        val customLink = KettuLink.parse(
            "kettu://provider/import?data=$encoded#key=sk-live-999",
        ) as KettuLink.ProviderImport
        assertEquals("Acme Relay", customLink.draft.name)
        assertEquals("https://api.acme.example/v1", customLink.draft.endpoints?.chat)
        assertEquals("https://api.acme.example/anthropic", customLink.draft.endpoints?.anthropic)
        assertEquals(ProviderAuthKind.X_API_KEY, customLink.draft.authKind)
        assertEquals(mapOf("X-Team" to "mobile"), customLink.draft.headers)
        assertEquals(listOf("claude-sonnet-4-6", "gpt-5"), customLink.draft.models)
        assertEquals("USD", customLink.draft.currency)
        assertEquals("sk-live-999", customLink.draft.apiKey)

        // Missing target -> INVALID_PROVIDER_IMPORT
        assertEquals(
            KettuLink.InvalidReason.INVALID_PROVIDER_IMPORT,
            (KettuLink.parse("kettu://provider/import?name=NoEndpoint") as KettuLink.Invalid).reason,
        )
        // Non-http(s) endpoint -> INVALID_PROVIDER_IMPORT
        assertEquals(
            KettuLink.InvalidReason.INVALID_PROVIDER_IMPORT,
            (KettuLink.parse("kettu://provider/import?baseUrl=javascript:alert(1)") as KettuLink.Invalid).reason,
        )
    }
}
