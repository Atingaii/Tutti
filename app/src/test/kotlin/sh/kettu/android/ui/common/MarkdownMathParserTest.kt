package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class MarkdownMathParserTest {

    private fun extractInlineMath(nodes: List<InlineMdNode>): List<String> {
        val out = ArrayList<String>()
        fun walk(list: List<InlineMdNode>) {
            for (node in list) {
                when (node) {
                    is InlineMdNode.Math -> out.add(node.latex)
                    is InlineMdNode.Bold -> walk(node.children)
                    is InlineMdNode.Italic -> walk(node.children)
                    is InlineMdNode.Strike -> walk(node.children)
                    else -> Unit
                }
            }
        }
        walk(nodes)
        return out
    }

    @Test
    fun `parses both issue 644 Markdown examples into exact inline LaTeX spans`() {
        val example1 = listOf(
            "- **答案**：**\$(n-1)!/2\$**",
            "- **两步去重口诀**：",
            "  - 固定起点：剩下 \$n-1\$ 个城市全排列，有 \$(n-1)!\$ 种；",
            "  - 无向图：顺时针（\$A\\to B\\to C\\to D\\to A\$）和逆时针（\$A\\to D\\to C\\to B\\to A\$）是同一条回路，除以 2 得 \$(n-1)!/2\$。",
            "- **区分**：问**回路数**写精确公式 \$(n-1)!/2\$；问**时间复杂度**才写 \$O(n!)\$。",
        ).joinToString("\n")

        val blocks1 = parseMarkdownBlocks(example1)
        assertEquals(1, blocks1.size)
        val list1 = blocks1.single() as MdBlock.BulletList
        assertEquals(5, list1.entries.size)
        assertEquals(0, list1.entries[0].depth)
        assertEquals(1, list1.entries[2].depth)
        assertEquals(1, list1.entries[3].depth)

        val allMath1 = list1.entries.flatMap { extractInlineMath(parseInlineMarkdown(it.text)) }
        assertEquals(
            listOf(
                "(n-1)!/2",
                "n-1",
                "(n-1)!",
                "A\\to B\\to C\\to D\\to A",
                "A\\to D\\to C\\to B\\to A",
                "(n-1)!/2",
                "(n-1)!/2",
                "O(n!)",
            ),
            allMath1,
        )

        val example2 = listOf(
            "1. \$T(n) = 4T(n/2) + n\$ 的时间复杂度是多少？",
            "2. \$T(n) = 2T(n/2) + n/3\$ 的时间复杂度是多少？",
        ).joinToString("\n")

        val blocks2 = parseMarkdownBlocks(example2)
        assertEquals(1, blocks2.size)
        val list2 = blocks2.single() as MdBlock.BulletList
        assertTrue(list2.ordered)
        val allMath2 = list2.entries.flatMap { extractInlineMath(parseInlineMarkdown(it.text)) }
        assertEquals(
            listOf(
                "T(n) = 4T(n/2) + n",
                "T(n) = 2T(n/2) + n/3",
            ),
            allMath2,
        )
    }

    @Test
    fun `streaming incremental parser matches full parse and keeps unclosed math as plain text`() {
        val full = listOf(
            "- **答案**：**\$(n-1)!/2\$**",
            "",
            "$$",
            "T(n) = 4T(n/2) + n \\implies T(n) = \\Theta(n^2)",
            "$$",
            "",
            "\\[",
            "\\frac{(n-1)!}{2}",
            "\\]",
            "",
            "1. \$T(n) = 2T(n/2) + n/3\$ 的时间复杂度是多少？",
        ).joinToString("\n")

        val parser = IncrementalMarkdownParser()
        var prefix = ""
        for (chunk in full.chunked(9)) {
            prefix += chunk
            val inc = parser.parse(prefix, streaming = true)
            val whole = parseMarkdownBlocks(prefix, streaming = true)
            assertEquals(whole, inc, "mismatch at streaming prefix length ${prefix.length}")
        }
        val finalBlocks = parser.parse(full, streaming = false)
        assertEquals(parseMarkdownBlocks(full, streaming = false), finalBlocks)
        assertEquals(2, finalBlocks.count { it is MdBlock.MathBlock })

        // Unclosed inline $ and display $$ while streaming must stay readable text, never drop content.
        val unclosedInline = parseInlineMarkdown("计算 \$T(n) = 4T(n/2")
        assertEquals(listOf(InlineMdNode.Text("计算 \$T(n) = 4T(n/2")), unclosedInline)

        val unclosedDisplay = parseMarkdownBlocks("$$\n\\sqrt{1 + \\frac{2}{", streaming = true)
        assertTrue(unclosedDisplay.none { it is MdBlock.MathBlock })
    }

    @Test
    fun `protects currency amounts, escaped dollars, and code spans while splitting syntax errors`() {
        val currency = parseInlineMarkdown("Cost is \$10 and \$20, range \$10-\$20, escaped \\\$x\\\$, code `\$O(m)\$`.")
        assertEquals(emptyList<String>(), extractInlineMath(currency))

        val (validPrefix, errorTail) = splitMathErrorSource("\\frac{1}{", errorStart = 8)
        assertEquals("\\frac{1}", validPrefix)
        assertEquals("{", errorTail)

        val (emptyPrefix, wholeTail) = splitMathErrorSource("\\unknowncmd{x}", errorStart = -1)
        assertEquals("", emptyPrefix)
        assertEquals("\\unknowncmd{x}", wholeTail)
    }

    @Test
    fun `parses html br line breaks in table cells and inline markdown while protecting code and math`() {
        val tableMarkdown = listOf(
            "| 题目 | 第 1 步：\$a,\\; b,\\; f(n)\$ | 第 2 步：左边 \$n^{\\log_b a}\$ | 第 3 步：左 vs 右 | 答案 |",
            "|---|---|---|---|---|",
            "| **主定理（一）**<br>\$T(n) = T(n/2) + 1\$ | \$a=1,\\; b=2,\\; f=1\$ | \$n^{\\log_2 1} = n^0 = 1\$ | \$1\$ vs \$1\$ | \$O(\\log n)\$ |",
            "| **主定理（三）**<br/>\$T(n) = 2T(n/2) + n^2\$ | \$a=2,\\; b=2,\\; f=n^2\$ | \$n^{\\log_2 2} = n\$ | \$n\$ vs \$n^2\$ | \$O(n^2)\$ |",
        ).joinToString("\n")

        val blocks = parseMarkdownBlocks(tableMarkdown)
        assertEquals(1, blocks.size)
        val table = blocks.single() as MdBlock.Table
        assertEquals(5, table.headers.size)
        assertEquals(2, table.rows.size)

        val cell1 = parseInlineMarkdown(table.rows[0][0])
        assertEquals(
            listOf(
                InlineMdNode.Bold(listOf(InlineMdNode.Text("主定理（一）"))),
                InlineMdNode.Text("\n"),
                InlineMdNode.Math("T(n) = T(n/2) + 1"),
            ),
            cell1,
        )

        val cell2 = parseInlineMarkdown(table.rows[1][0])
        assertEquals(
            listOf(
                InlineMdNode.Bold(listOf(InlineMdNode.Text("主定理（三）"))),
                InlineMdNode.Text("\n"),
                InlineMdNode.Math("T(n) = 2T(n/2) + n^2"),
            ),
            cell2,
        )

        // Variant <br> spellings and emphasis-wrapped breaks convert to newline, while code/math/other tags stay literal.
        assertEquals(
            listOf(InlineMdNode.Text("a\nb\nc\nd")),
            parseInlineMarkdown("a<br>b<br />c<BR/>d"),
        )
        assertEquals(
            listOf(InlineMdNode.Bold(listOf(InlineMdNode.Text("line1\nline2")))),
            parseInlineMarkdown("**line1<br>line2**"),
        )
        assertEquals(
            listOf(
                InlineMdNode.Text("code "),
                InlineMdNode.Code("<br>"),
                InlineMdNode.Text(" math "),
                InlineMdNode.Math("a<br>b"),
                InlineMdNode.Text(" tag <breaking>"),
            ),
            parseInlineMarkdown("code `<br>` math \$a<br>b\$ tag <breaking>"),
        )
    }

    @Test
    fun `computeTableColumnWidthsDp expands wide formula columns and keeps compact columns bounded`() {
        val tableMarkdown = listOf(
            "| 题目 | 第 1 步：\$a,\\; b,\\; f(n)\$ | 第 2 步：左边 \$n^{\\log_b a}\$ | 第 3 步：左 vs 右 | 答案 |",
            "|---|---|---|---|---|",
            "| **主定理（一）**<br>\$T(n) = T(n/2) + 1\$ | \$a=1,\\; b=2,\\; f=1\$ | \$n^{\\log_2 1} = n^0 = 1\$ | \$1\$ vs \$1\$ | \$O(\\log n)\$ |",
            "| **主定理（三）**<br>\$T(n) = 2T(n/2) + n^2\$ | \$a=2,\\; b=2,\\; f=n^2\$ | \$n^{\\log_2 2} = n\$ | \$n\$ vs \$n^2\$ | \$O(n^2)\$ |",
        ).joinToString("\n")
        val table = parseMarkdownBlocks(tableMarkdown).single() as MdBlock.Table
        val widths = computeTableColumnWidthsDp(table, fontScale = 1f)
        assertEquals(5, widths.size)
        // Column 0 contains `$T(n) = 2T(n/2) + n^2$` on its own line after `<br>` and must expand past 120dp.
        assertTrue(widths[0] > 150f && widths[0] <= 240f, "col 0 width was ${widths[0]}")
        // Column 1 and Column 2 contain headers + formulas and expand cleanly past 120dp.
        assertTrue(widths[1] > 140f && widths[1] <= 240f, "col 1 width was ${widths[1]}")
        assertTrue(widths[2] > 135f && widths[2] <= 240f, "col 2 width was ${widths[2]}")
        // Column 4 (`答案` / `$O(\log n)$`) stays narrower than wide formula columns.
        assertTrue(widths[4] in 88f..120f, "col 4 width was ${widths[4]}")
    }
}
