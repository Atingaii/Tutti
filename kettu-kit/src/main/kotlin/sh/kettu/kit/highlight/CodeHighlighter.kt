package sh.kettu.kit.highlight

import java.util.Locale

// ============================================================================
// 纯 Kotlin 高性能无 JNI 多语言语法高亮词法分析器
// 供代码查看器、Markdown 代码块与 Diff 查看器共用
// ============================================================================

/** 语法高亮词元类别。 */
enum class HighlightTokenType(val captureName: String) {
    KEYWORD("keyword"),
    TYPE("type"),
    STRING("string"),
    NUMBER("number"),
    COMMENT("comment"),
    FUNCTION("function"),
    PROPERTY("property"),
    OPERATOR("operator"),
    PUNCTUATION("punctuation"),
    TAG("tag"),
    ATTR("attribute"),
}

/** 单个高亮区间（左闭右开 `[start, end)`，UTF-16 索引与 Kotlin/Compose `AnnotatedString` 完全一致）。 */
data class HighlightSpan(
    val start: Int,
    val end: Int,
    val type: HighlightTokenType,
) {
    /** 区间长度。 */
    val length: Int get() = end - start

    /** 兼容 tree-sitter 风格的 capture 名称（例如 `keyword`、`string`）。 */
    val name: String get() = type.captureName
}

/** 支持的编程语言枚举（覆盖 iOS 全部 12 种及 Kotlin/Java/Markdown/SQL/C/C++）。 */
enum class CodeLanguage(val id: String) {
    KOTLIN("kotlin"),
    JAVA("java"),
    SWIFT("swift"),
    TYPESCRIPT("typescript"),
    TSX("tsx"),
    JAVASCRIPT("javascript"),
    PYTHON("python"),
    GO("go"),
    RUST("rust"),
    JSON("json"),
    YAML("yaml"),
    BASH("bash"),
    CSS("css"),
    HTML("html"),
    MARKDOWN("markdown"),
    SQL("sql"),
    C("c"),
    CPP("cpp");

    companion object {
        /** 根据文件路径或文件名推断语言；无法识别返回 null。 */
        fun fromPath(path: String): CodeLanguage? {
            val fileName = path.substringAfterLast('/').substringAfterLast('\\').lowercase(Locale.ROOT)
            val dot = fileName.lastIndexOf('.')
            val ext = if (dot > 0 && dot < fileName.length - 1) fileName.substring(dot + 1) else ""
            return when (ext) {
                "kt", "kts" -> KOTLIN
                "java" -> JAVA
                "swift" -> SWIFT
                "ts", "mts", "cts", "ets" -> TYPESCRIPT
                "tsx" -> TSX
                "js", "mjs", "cjs", "jsx" -> JAVASCRIPT
                "py", "pyi" -> PYTHON
                "go" -> GO
                "rs" -> RUST
                "json", "jsonc", "jsonl" -> JSON
                "yml", "yaml" -> YAML
                "sh", "bash", "zsh", "fish" -> BASH
                "css", "scss", "less" -> CSS
                "html", "htm", "xml", "svg" -> HTML
                "md", "markdown", "mdx" -> MARKDOWN
                "sql" -> SQL
                "c", "h" -> C
                "cc", "cpp", "cxx", "hpp", "hxx", "hh" -> CPP
                else -> when (fileName) {
                    ".bashrc", ".zshrc", ".profile", ".bash_profile", "makefile", "dockerfile" -> BASH
                    else -> null
                }
            }
        }

        /** 根据 Markdown 围栏语言标签或语言名推断语言；无法识别返回 null。 */
        fun fromName(name: String?): CodeLanguage? {
            val key = name?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
            return when (key) {
                "kt", "kts", "kotlin" -> KOTLIN
                "java" -> JAVA
                "swift" -> SWIFT
                "ts", "mts", "cts", "ets", ".ets", "arkts", "typescript" -> TYPESCRIPT
                "tsx" -> TSX
                "js", "jsx", "javascript", "mjs", "cjs" -> JAVASCRIPT
                "py", "python", "python3" -> PYTHON
                "go", "golang" -> GO
                "rs", "rust" -> RUST
                "json", "jsonc", "json5" -> JSON
                "yml", "yaml" -> YAML
                "sh", "bash", "zsh", "shell", "console", "shellsession", "shell-session", "terminal" -> BASH
                "css", "scss", "less" -> CSS
                "html", "htm", "xml", "svg" -> HTML
                "md", "markdown", "mdx" -> MARKDOWN
                "sql", "sqlite", "postgres", "postgresql", "mysql" -> SQL
                "c" -> C
                "c++", "cpp", "cxx", "cc", "hpp" -> CPP
                else -> entries.firstOrNull { it.id == key }
            }
        }
    }
}

/**
 * 纯 Kotlin 单趟零回溯词法高亮器，线程安全、无状态、无 JNI 依赖。
 * 输出的所有 [HighlightSpan] 严格按起始位置升序、互不重叠且边界合法。
 */
object CodeHighlighter {

    /**
     * 对源码执行语法高亮并返回有序、不重叠的 [HighlightSpan] 列表。
     * @param code 待高亮源码文本。
     * @param language 目标语言；为 null 时返回空列表（纯文本展示）。
     */
    fun highlight(code: String, language: CodeLanguage?): List<HighlightSpan> {
        if (code.isEmpty() || language == null) return emptyList()
        return when (language) {
            CodeLanguage.JSON -> scanJson(code)
            CodeLanguage.YAML -> scanYaml(code)
            CodeLanguage.HTML -> scanHtml(code)
            CodeLanguage.CSS -> scanCss(code)
            CodeLanguage.MARKDOWN -> scanMarkdown(code)
            CodeLanguage.SQL -> scanSql(code)
            CodeLanguage.BASH -> scanBash(code)
            CodeLanguage.PYTHON -> scanPython(code)
            CodeLanguage.KOTLIN -> scanCLike(code, KOTLIN_SPEC)
            CodeLanguage.JAVA -> scanCLike(code, JAVA_SPEC)
            CodeLanguage.SWIFT -> scanCLike(code, SWIFT_SPEC)
            CodeLanguage.TYPESCRIPT -> scanCLike(code, TS_SPEC)
            CodeLanguage.TSX -> scanCLike(code, TSX_SPEC)
            CodeLanguage.JAVASCRIPT -> scanCLike(code, JS_SPEC)
            CodeLanguage.GO -> scanCLike(code, GO_SPEC)
            CodeLanguage.RUST -> scanCLike(code, RUST_SPEC)
            CodeLanguage.C -> scanCLike(code, C_SPEC)
            CodeLanguage.CPP -> scanCLike(code, CPP_SPEC)
        }
    }

    /** 便捷重载：通过围栏语言名或文件路径自动识别语言并高亮。 */
    fun highlight(code: String, languageOrPath: String?): List<HighlightSpan> {
        val lang = CodeLanguage.fromName(languageOrPath) ?: languageOrPath?.let { CodeLanguage.fromPath(it) }
        return highlight(code, lang)
    }

    // ------------------------------------------------------------------------
    // 类 C / 现代通用语言扫描器（Kotlin / Java / Swift / TS / TSX / JS / Go / Rust / C / C++）
    // ------------------------------------------------------------------------

    private data class CLikeSpec(
        val keywords: Set<String>,
        val builtinTypes: Set<String>,
        val nestedBlockComments: Boolean = false,
        val tripleQuotes: Boolean = false,
        val backtickStrings: Boolean = false,
        val singleQuoteStrings: Boolean = false,
        val rawStringsRust: Boolean = false,
        val preprocessorHash: Boolean = false,
        val annotationsAt: Boolean = false,
        val lifetimesRust: Boolean = false,
        val jsxTags: Boolean = false,
    )

    private fun scanCLike(text: String, spec: CLikeSpec): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        var prevNonWs: Char = '\u0000'
        var prevWasDot = false
        var prevKeyword: String? = null

        fun emit(start: Int, end: Int, type: HighlightTokenType) {
            if (end > start) out.add(HighlightSpan(start, end, type))
        }

        while (i < n) {
            val ch = text[i]
            if (ch.isWhitespace()) {
                i++
                continue
            }

            // 单行注释 //
            if (ch == '/' && i + 1 < n && text[i + 1] == '/') {
                val start = i
                i += 2
                while (i < n && text[i] != '\n') i++
                emit(start, i, HighlightTokenType.COMMENT)
                continue
            }

            // 块注释 /* ... */（Swift / Kotlin / Rust 支持嵌套）
            if (ch == '/' && i + 1 < n && text[i + 1] == '*') {
                val start = i
                i += 2
                var depth = 1
                while (i < n && depth > 0) {
                    if (spec.nestedBlockComments && text[i] == '/' && i + 1 < n && text[i + 1] == '*') {
                        depth++
                        i += 2
                    } else if (text[i] == '*' && i + 1 < n && text[i + 1] == '/') {
                        depth--
                        i += 2
                    } else {
                        i++
                    }
                }
                emit(start, i, HighlightTokenType.COMMENT)
                continue
            }

            // C / C++ 预处理指令（行首 #include / #define 等）或 Rust 属性 #[...]
            if (ch == '#') {
                if (spec.preprocessorHash && isLineStart(text, i)) {
                    val start = i
                    i++
                    while (i < n && (text[i] == ' ' || text[i] == '\t')) i++
                    while (i < n && isIdentPart(text[i])) i++
                    emit(start, i, HighlightTokenType.KEYWORD)
                    prevNonWs = '#'
                    prevWasDot = false
                    prevKeyword = null
                    continue
                } else if (spec.lifetimesRust && i + 1 < n && (text[i + 1] == '[' || (text[i + 1] == '!' && i + 2 < n && text[i + 2] == '['))) {
                    val start = i
                    i += if (text[i + 1] == '!') 3 else 2
                    var depth = 1
                    while (i < n && depth > 0) {
                        when (text[i]) {
                            '[' -> depth++
                            ']' -> depth--
                        }
                        i++
                    }
                    emit(start, i, HighlightTokenType.ATTR)
                    prevNonWs = ']'
                    prevWasDot = false
                    prevKeyword = null
                    continue
                }
            }

            // 注解 / 属性（Kotlin / Java / Swift / TS 装饰器 @Name）
            if (spec.annotationsAt && ch == '@' && i + 1 < n && isIdentStart(text[i + 1])) {
                val start = i
                i++
                while (i < n && isIdentPart(text[i])) i++
                emit(start, i, HighlightTokenType.ATTR)
                prevNonWs = '@'
                prevWasDot = false
                prevKeyword = null
                continue
            }

            // Rust 原始字符串 r#"..."#
            if (spec.rawStringsRust && ch == 'r' && i + 1 < n && (text[i + 1] == '"' || text[i + 1] == '#')) {
                val start = i
                var j = i + 1
                var hashes = 0
                while (j < n && text[j] == '#') {
                    hashes++
                    j++
                }
                if (j < n && text[j] == '"') {
                    j++
                    while (j < n) {
                        if (text[j] == '"') {
                            var k = j + 1
                            var matched = 0
                            while (matched < hashes && k < n && text[k] == '#') {
                                matched++
                                k++
                            }
                            if (matched == hashes) {
                                j = k
                                break
                            }
                        }
                        j++
                    }
                    emit(start, j, HighlightTokenType.STRING)
                    i = j
                    prevNonWs = '"'
                    prevWasDot = false
                    prevKeyword = null
                    continue
                }
            }

            // 三引号多行字符串 """..."""
            if (spec.tripleQuotes && ch == '"' && i + 2 < n && text[i + 1] == '"' && text[i + 2] == '"') {
                val start = i
                i += 3
                while (i < n) {
                    if (text[i] == '"' && i + 2 < n && text[i + 1] == '"' && text[i + 2] == '"') {
                        i += 3
                        break
                    }
                    i++
                }
                emit(start, i, HighlightTokenType.STRING)
                prevNonWs = '"'
                prevWasDot = false
                prevKeyword = null
                continue
            }

            // 双引号字符串
            if (ch == '"') {
                val start = i
                i = scanQuotedString(text, i, '"', allowMultiline = false)
                emit(start, i, HighlightTokenType.STRING)
                prevNonWs = '"'
                prevWasDot = false
                prevKeyword = null
                continue
            }

            // 反引号字符串（JS/TS 模板字符串 / Go 原始字符串）
            if (spec.backtickStrings && ch == '`') {
                val start = i
                i = scanQuotedString(text, i, '`', allowMultiline = true, allowEscape = spec != GO_SPEC)
                emit(start, i, HighlightTokenType.STRING)
                prevNonWs = '`'
                prevWasDot = false
                prevKeyword = null
                continue
            }

            // 单引号字符/字符串 或 Rust 生命周期 'a
            if (ch == '\'') {
                if (spec.lifetimesRust) {
                    // 区分字符字面量 'x' / '\n' 与生命周期 'static / 'a
                    val isCharLit = (i + 2 < n && text[i + 1] != '\\' && text[i + 2] == '\'') ||
                        (i + 1 < n && text[i + 1] == '\\')
                    if (!isCharLit && i + 1 < n && isIdentStart(text[i + 1])) {
                        val start = i
                        i++
                        while (i < n && isIdentPart(text[i])) i++
                        emit(start, i, HighlightTokenType.ATTR)
                        prevNonWs = 'a'
                        prevWasDot = false
                        prevKeyword = null
                        continue
                    }
                }
                val start = i
                i = scanQuotedString(text, i, '\'', allowMultiline = false)
                emit(start, i, HighlightTokenType.STRING)
                prevNonWs = '\''
                prevWasDot = false
                prevKeyword = null
                continue
            }

            // JSX/TSX 闭合或开放标签快速识别（如 <Component ...> / </div>）
            if (spec.jsxTags && ch == '<' && i + 1 < n && (text[i + 1] == '/' || text[i + 1].isLetter()) &&
                prevNonWs in setOf('\u0000', '(', '{', '[', '=', ':', ',', '?', ';', '>', '!', '&', '|')
            ) {
                val tagStart = i
                val isClosing = text[i + 1] == '/'
                var j = i + if (isClosing) 2 else 1
                val nameStart = j
                while (j < n && (isIdentPart(text[j]) || text[j] == '.' || text[j] == '-')) j++
                if (j > nameStart) {
                    val tagName = text.substring(nameStart, j)
                    val after = if (j < n) text[j] else '\u0000'
                    if (after == '>' || after == '/' || after.isWhitespace()) {
                        emit(tagStart, nameStart, HighlightTokenType.PUNCTUATION)
                        emit(nameStart, j, if (tagName[0].isUpperCase()) HighlightTokenType.TYPE else HighlightTokenType.TAG)
                        i = j
                        prevNonWs = tagName.last()
                        prevWasDot = false
                        prevKeyword = null
                        continue
                    }
                }
            }

            // 数字字面量（十进制 / 0x / 0b / 0o / 科学计数法 / 下划线分隔）
            if (ch.isDigit() || (ch == '.' && i + 1 < n && text[i + 1].isDigit())) {
                val start = i
                i = scanNumber(text, i)
                emit(start, i, HighlightTokenType.NUMBER)
                prevNonWs = '0'
                prevWasDot = false
                prevKeyword = null
                continue
            }

            // 标识符、关键字、类型名、函数调用与属性访问
            if (isIdentStart(ch)) {
                val start = i
                i++
                while (i < n && isIdentPart(text[i])) i++
                val word = text.substring(start, i)
                val nextNonWsIdx = skipHorizontalWs(text, i)
                val nextChar = if (nextNonWsIdx < n) text[nextNonWsIdx] else '\u0000'

                val tokenType = when {
                    word in spec.keywords -> HighlightTokenType.KEYWORD
                    word in spec.builtinTypes -> HighlightTokenType.TYPE
                    // Rust 宏 foo!
                    spec.lifetimesRust && i < n && text[i] == '!' -> HighlightTokenType.FUNCTION
                    // 函数定义或调用
                    prevKeyword in FUNC_DECL_KEYWORDS -> HighlightTokenType.FUNCTION
                    prevKeyword in TYPE_DECL_KEYWORDS -> HighlightTokenType.TYPE
                    nextChar == '(' -> HighlightTokenType.FUNCTION
                    prevWasDot -> HighlightTokenType.PROPERTY
                    word[0].isUpperCase() && word.any { it.isLowerCase() } -> HighlightTokenType.TYPE
                    else -> null
                }
                if (tokenType != null) emit(start, i, tokenType)
                prevKeyword = if (tokenType == HighlightTokenType.KEYWORD) word else null
                prevNonWs = word.last()
                prevWasDot = false
                continue
            }

            // 标点与运算符
            if (ch in PUNCTUATION_CHARS) {
                emit(i, i + 1, HighlightTokenType.PUNCTUATION)
                prevWasDot = ch == '.'
                prevNonWs = ch
                prevKeyword = null
                i++
                continue
            }
            if (ch in OPERATOR_CHARS) {
                val start = i
                i++
                while (i < n && text[i] in OPERATOR_CHARS && !(text[i] == '/' && i + 1 < n && (text[i + 1] == '/' || text[i + 1] == '*'))) {
                    i++
                }
                emit(start, i, HighlightTokenType.OPERATOR)
                prevWasDot = false
                prevNonWs = text[i - 1]
                prevKeyword = null
                continue
            }

            i++
        }
        return out
    }

    // ------------------------------------------------------------------------
    // Python 扫描器
    // ------------------------------------------------------------------------

    private fun scanPython(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        var prevWasDot = false
        var prevKeyword: String? = null

        fun emit(start: Int, end: Int, type: HighlightTokenType) {
            if (end > start) out.add(HighlightSpan(start, end, type))
        }

        while (i < n) {
            val ch = text[i]
            if (ch.isWhitespace()) {
                i++
                continue
            }
            if (ch == '#') {
                val start = i
                while (i < n && text[i] != '\n') i++
                emit(start, i, HighlightTokenType.COMMENT)
                continue
            }
            if (ch == '@' && i + 1 < n && isIdentStart(text[i + 1])) {
                val start = i
                i++
                while (i < n && (isIdentPart(text[i]) || text[i] == '.')) i++
                emit(start, i, HighlightTokenType.ATTR)
                prevWasDot = false
                prevKeyword = null
                continue
            }
            // 字符串前缀 f/r/b/u
            val strPrefixLen = pythonStringPrefixLen(text, i)
            if (strPrefixLen >= 0) {
                val start = i
                val quotePos = i + strPrefixLen
                val quote = text[quotePos]
                if (quotePos + 2 < n && text[quotePos + 1] == quote && text[quotePos + 2] == quote) {
                    i = quotePos + 3
                    while (i < n) {
                        if (text[i] == '\\') {
                            i += 2
                            continue
                        }
                        if (text[i] == quote && i + 2 < n && text[i + 1] == quote && text[i + 2] == quote) {
                            i += 3
                            break
                        }
                        i++
                    }
                } else {
                    i = scanQuotedString(text, quotePos, quote, allowMultiline = false)
                }
                emit(start, i, HighlightTokenType.STRING)
                prevWasDot = false
                prevKeyword = null
                continue
            }
            if (ch.isDigit() || (ch == '.' && i + 1 < n && text[i + 1].isDigit())) {
                val start = i
                i = scanNumber(text, i)
                emit(start, i, HighlightTokenType.NUMBER)
                prevWasDot = false
                prevKeyword = null
                continue
            }
            if (isIdentStart(ch)) {
                val start = i
                i++
                while (i < n && isIdentPart(text[i])) i++
                val word = text.substring(start, i)
                val nextIdx = skipHorizontalWs(text, i)
                val nextChar = if (nextIdx < n) text[nextIdx] else '\u0000'
                val tokenType = when {
                    word in PYTHON_KEYWORDS -> HighlightTokenType.KEYWORD
                    word in PYTHON_TYPES -> HighlightTokenType.TYPE
                    prevKeyword == "def" -> HighlightTokenType.FUNCTION
                    prevKeyword == "class" -> HighlightTokenType.TYPE
                    nextChar == '(' -> HighlightTokenType.FUNCTION
                    prevWasDot -> HighlightTokenType.PROPERTY
                    word[0].isUpperCase() && word.any { it.isLowerCase() } -> HighlightTokenType.TYPE
                    else -> null
                }
                if (tokenType != null) emit(start, i, tokenType)
                prevKeyword = if (tokenType == HighlightTokenType.KEYWORD) word else null
                prevWasDot = false
                continue
            }
            if (ch in PUNCTUATION_CHARS) {
                emit(i, i + 1, HighlightTokenType.PUNCTUATION)
                prevWasDot = ch == '.'
                prevKeyword = null
                i++
                continue
            }
            if (ch in OPERATOR_CHARS) {
                val start = i
                i++
                while (i < n && text[i] in OPERATOR_CHARS) i++
                emit(start, i, HighlightTokenType.OPERATOR)
                prevWasDot = false
                prevKeyword = null
                continue
            }
            i++
        }
        return out
    }

    private fun pythonStringPrefixLen(text: String, i: Int): Int {
        val n = text.length
        if (text[i] == '"' || text[i] == '\'') return 0
        var j = i
        while (j < n && j - i < 2 && text[j] in "rRuUbBfF") j++
        return if (j > i && j < n && (text[j] == '"' || text[j] == '\'')) j - i else -1
    }

    // ------------------------------------------------------------------------
    // JSON 扫描器
    // ------------------------------------------------------------------------

    private fun scanJson(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        while (i < n) {
            val ch = text[i]
            if (ch.isWhitespace()) {
                i++
                continue
            }
            // JSONC 注释支持
            if (ch == '/' && i + 1 < n && text[i + 1] == '/') {
                val start = i
                while (i < n && text[i] != '\n') i++
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            if (ch == '/' && i + 1 < n && text[i + 1] == '*') {
                val start = i
                i += 2
                while (i < n && !(text[i] == '*' && i + 1 < n && text[i + 1] == '/')) i++
                if (i + 1 < n) i += 2
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            if (ch == '"') {
                val start = i
                i = scanQuotedString(text, i, '"', allowMultiline = false)
                var j = i
                while (j < n && text[j].isWhitespace()) j++
                val isKey = j < n && text[j] == ':'
                out.add(HighlightSpan(start, i, if (isKey) HighlightTokenType.PROPERTY else HighlightTokenType.STRING))
                continue
            }
            if (ch == '-' && i + 1 < n && text[i + 1].isDigit() || ch.isDigit()) {
                val start = i
                if (ch == '-') i++
                i = scanNumber(text, i)
                out.add(HighlightSpan(start, i, HighlightTokenType.NUMBER))
                continue
            }
            if (ch.isLetter()) {
                val start = i
                while (i < n && text[i].isLetter()) i++
                val word = text.substring(start, i)
                if (word == "true" || word == "false" || word == "null") {
                    out.add(HighlightSpan(start, i, HighlightTokenType.KEYWORD))
                }
                continue
            }
            if (ch in "{}[],:") {
                out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
            }
            i++
        }
        return out
    }

    // ------------------------------------------------------------------------
    // YAML 扫描器
    // ------------------------------------------------------------------------

    private fun scanYaml(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        while (i < n) {
            val lineStart = i
            var lineEnd = text.indexOf('\n', lineStart)
            if (lineEnd < 0) lineEnd = n
            scanYamlLine(text, lineStart, lineEnd, out)
            i = if (lineEnd < n) lineEnd + 1 else n
        }
        return out
    }

    private fun scanYamlLine(text: String, start: Int, end: Int, out: MutableList<HighlightSpan>) {
        var i = start
        while (i < end && (text[i] == ' ' || text[i] == '\t')) i++
        if (i >= end) return
        if (text[i] == '#') {
            out.add(HighlightSpan(i, end, HighlightTokenType.COMMENT))
            return
        }
        val trimmed = text.substring(i, end).trimEnd()
        if (trimmed == "---" || trimmed == "...") {
            out.add(HighlightSpan(i, i + 3, HighlightTokenType.PUNCTUATION))
            return
        }
        // 列表项前缀 `- `
        if (text[i] == '-' && (i + 1 == end || text[i + 1] == ' ')) {
            out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
            i++
            while (i < end && text[i] == ' ') i++
        }
        if (i >= end) return
        if (text[i] == '#') {
            out.add(HighlightSpan(i, end, HighlightTokenType.COMMENT))
            return
        }
        // 查找 `key:` 分隔符（排除引号内冒号）
        val colonIdx = findYamlKeyColon(text, i, end)
        if (colonIdx >= 0) {
            out.add(HighlightSpan(i, colonIdx, HighlightTokenType.PROPERTY))
            out.add(HighlightSpan(colonIdx, colonIdx + 1, HighlightTokenType.PUNCTUATION))
            i = colonIdx + 1
            while (i < end && text[i] == ' ') i++
        }
        if (i >= end) return
        scanYamlValue(text, i, end, out)
    }

    private fun findYamlKeyColon(text: String, start: Int, end: Int): Int {
        if (text[start] == '"' || text[start] == '\'' || text[start] == '{' || text[start] == '[') return -1
        for (j in start until end) {
            if (text[j] == '#') return -1
            if (text[j] == ':' && (j + 1 == end || text[j + 1] == ' ' || text[j + 1] == '\t')) {
                return j
            }
        }
        return -1
    }

    private fun scanYamlValue(text: String, start: Int, end: Int, out: MutableList<HighlightSpan>) {
        var i = start
        // 切出尾部注释
        var commentPos = -1
        var inSingle = false
        var inDouble = false
        var k = i
        while (k < end) {
            val c = text[k]
            if (c == '\\' && inDouble) {
                k += 2
                continue
            }
            if (c == '"' && !inSingle) inDouble = !inDouble
            else if (c == '\'' && !inDouble) inSingle = !inSingle
            else if (c == '#' && !inSingle && !inDouble && (k == start || text[k - 1] == ' ' || text[k - 1] == '\t')) {
                commentPos = k
                break
            }
            k++
        }
        val valEnd = if (commentPos >= 0) commentPos else end
        var trimmedEnd = valEnd
        while (trimmedEnd > i && text[trimmedEnd - 1].isWhitespace()) trimmedEnd--

        if (trimmedEnd > i) {
            val raw = text.substring(i, trimmedEnd)
            val first = raw[0]
            when {
                first == '"' || first == '\'' -> out.add(HighlightSpan(i, trimmedEnd, HighlightTokenType.STRING))
                first == '|' || first == '>' -> out.add(HighlightSpan(i, i + 1, HighlightTokenType.OPERATOR))
                first == '&' || first == '*' -> out.add(HighlightSpan(i, trimmedEnd, HighlightTokenType.ATTR))
                raw.lowercase(Locale.ROOT) in YAML_KEYWORDS -> out.add(HighlightSpan(i, trimmedEnd, HighlightTokenType.KEYWORD))
                YAML_NUMBER_REGEX.matches(raw) -> out.add(HighlightSpan(i, trimmedEnd, HighlightTokenType.NUMBER))
                else -> out.add(HighlightSpan(i, trimmedEnd, HighlightTokenType.STRING))
            }
        }
        if (commentPos >= 0) {
            out.add(HighlightSpan(commentPos, end, HighlightTokenType.COMMENT))
        }
    }

    // ------------------------------------------------------------------------
    // Bash / Shell 扫描器
    // ------------------------------------------------------------------------

    private fun scanBash(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        var atCommandPos = true
        while (i < n) {
            val ch = text[i]
            if (ch == '\n') {
                atCommandPos = true
                i++
                continue
            }
            if (ch.isWhitespace()) {
                i++
                continue
            }
            if (ch == '#' && (i == 0 || text[i - 1].isWhitespace() || text[i - 1] in ";|&(")) {
                val start = i
                while (i < n && text[i] != '\n') i++
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            if (ch == '"' || ch == '\'' || ch == '`') {
                val start = i
                i = scanQuotedString(text, i, ch, allowMultiline = true, allowEscape = ch != '\'')
                out.add(HighlightSpan(start, i, HighlightTokenType.STRING))
                atCommandPos = false
                continue
            }
            if (ch == '$') {
                val start = i
                i++
                if (i < n && text[i] == '{') {
                    while (i < n && text[i] != '}') i++
                    if (i < n) i++
                } else if (i < n && (isIdentStart(text[i]) || text[i].isDigit() || text[i] in "@*#?$!-")) {
                    i++
                    while (i < n && isIdentPart(text[i])) i++
                }
                out.add(HighlightSpan(start, i, HighlightTokenType.PROPERTY))
                atCommandPos = false
                continue
            }
            if (ch == '-' && !atCommandPos && i + 1 < n && (text[i + 1] == '-' || text[i + 1].isLetter())) {
                val start = i
                i++
                while (i < n && (isIdentPart(text[i]) || text[i] == '-')) i++
                out.add(HighlightSpan(start, i, HighlightTokenType.ATTR))
                continue
            }
            if (ch.isDigit() && (i == 0 || text[i - 1].isWhitespace() || text[i - 1] in "=([{,")) {
                val start = i
                i = scanNumber(text, i)
                out.add(HighlightSpan(start, i, HighlightTokenType.NUMBER))
                atCommandPos = false
                continue
            }
            if (ch in "|&;<>") {
                val start = i
                i++
                while (i < n && text[i] in "|&<>") i++
                out.add(HighlightSpan(start, i, HighlightTokenType.OPERATOR))
                atCommandPos = text[start] in "|&;"
                continue
            }
            if (ch in "()[]{}") {
                out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
                if (ch in "({") atCommandPos = true
                i++
                continue
            }
            if (isIdentStart(ch)) {
                val start = i
                while (i < n && (isIdentPart(text[i]) || text[i] == '-')) i++
                val word = text.substring(start, i)
                when {
                    i < n && text[i] == '=' -> {
                        out.add(HighlightSpan(start, i, HighlightTokenType.PROPERTY))
                        out.add(HighlightSpan(i, i + 1, HighlightTokenType.OPERATOR))
                        i++
                        atCommandPos = false
                    }
                    word in BASH_KEYWORDS -> {
                        out.add(HighlightSpan(start, i, HighlightTokenType.KEYWORD))
                        atCommandPos = word in setOf("then", "do", "else", "elif")
                    }
                    atCommandPos -> {
                        out.add(HighlightSpan(start, i, HighlightTokenType.FUNCTION))
                        atCommandPos = false
                    }
                    else -> atCommandPos = false
                }
                continue
            }
            i++
        }
        return out
    }

    // ------------------------------------------------------------------------
    // HTML / XML 扫描器
    // ------------------------------------------------------------------------

    private fun scanHtml(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        while (i < n) {
            if (text[i] != '<') {
                i++
                continue
            }
            // HTML 注释 <!-- ... -->
            if (text.startsWith("<!--", i)) {
                val start = i
                val close = text.indexOf("-->", i + 4)
                i = if (close >= 0) close + 3 else n
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            // <!DOCTYPE ...>
            if (i + 1 < n && text[i + 1] == '!') {
                val start = i
                val close = text.indexOf('>', i + 2)
                i = if (close >= 0) close + 1 else n
                out.add(HighlightSpan(start, i, HighlightTokenType.KEYWORD))
                continue
            }
            // 标签 <tag attr="val"> 或 </tag>
            val isClosing = i + 1 < n && text[i + 1] == '/'
            val openEnd = i + if (isClosing) 2 else 1
            if (openEnd < n && text[openEnd].isLetter()) {
                out.add(HighlightSpan(i, openEnd, HighlightTokenType.PUNCTUATION))
                var j = openEnd
                while (j < n && (isIdentPart(text[j]) || text[j] == '-' || text[j] == ':')) j++
                out.add(HighlightSpan(openEnd, j, HighlightTokenType.TAG))
                i = j
                while (i < n && text[i] != '>') {
                    if (text[i].isWhitespace()) {
                        i++
                        continue
                    }
                    if (text[i] == '/' && i + 1 < n && text[i + 1] == '>') {
                        out.add(HighlightSpan(i, i + 2, HighlightTokenType.PUNCTUATION))
                        i += 2
                        break
                    }
                    if (text[i] == '=') {
                        out.add(HighlightSpan(i, i + 1, HighlightTokenType.OPERATOR))
                        i++
                        continue
                    }
                    if (text[i] == '"' || text[i] == '\'') {
                        val s = i
                        i = scanQuotedString(text, i, text[i], allowMultiline = true)
                        out.add(HighlightSpan(s, i, HighlightTokenType.STRING))
                        continue
                    }
                    if (isIdentStart(text[i]) || text[i] == '@' || text[i] == ':') {
                        val s = i
                        i++
                        while (i < n && (isIdentPart(text[i]) || text[i] in "-:.@")) i++
                        out.add(HighlightSpan(s, i, HighlightTokenType.ATTR))
                        continue
                    }
                    i++
                }
                if (i < n && text[i] == '>') {
                    out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
                    i++
                }
                continue
            }
            i++
        }
        return out
    }

    // ------------------------------------------------------------------------
    // CSS / SCSS 扫描器
    // ------------------------------------------------------------------------

    private fun scanCss(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        var braceDepth = 0
        while (i < n) {
            val ch = text[i]
            if (ch.isWhitespace()) {
                i++
                continue
            }
            if (ch == '/' && i + 1 < n && text[i + 1] == '*') {
                val start = i
                i += 2
                while (i < n && !(text[i] == '*' && i + 1 < n && text[i + 1] == '/')) i++
                if (i + 1 < n) i += 2
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            if (ch == '/' && i + 1 < n && text[i + 1] == '/') {
                val start = i
                while (i < n && text[i] != '\n') i++
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            if (ch == '"' || ch == '\'') {
                val start = i
                i = scanQuotedString(text, i, ch, allowMultiline = false)
                out.add(HighlightSpan(start, i, HighlightTokenType.STRING))
                continue
            }
            if (ch == '@') {
                val start = i
                i++
                while (i < n && (isIdentPart(text[i]) || text[i] == '-')) i++
                out.add(HighlightSpan(start, i, HighlightTokenType.KEYWORD))
                continue
            }
            if (ch == '{') {
                braceDepth++
                out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
                i++
                continue
            }
            if (ch == '}') {
                if (braceDepth > 0) braceDepth--
                out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
                i++
                continue
            }
            if (ch == '#' && i + 1 < n && text[i + 1].isHexDigit()) {
                val start = i
                i++
                while (i < n && text[i].isHexDigit()) i++
                out.add(HighlightSpan(start, i, if (braceDepth > 0) HighlightTokenType.NUMBER else HighlightTokenType.ATTR))
                continue
            }
            if (ch.isDigit() || (ch == '.' && braceDepth > 0 && i + 1 < n && text[i + 1].isDigit())) {
                val start = i
                i = scanNumber(text, i)
                while (i < n && (text[i].isLetter() || text[i] == '%')) i++
                out.add(HighlightSpan(start, i, HighlightTokenType.NUMBER))
                continue
            }
            if (ch == '.' && braceDepth == 0 && i + 1 < n && (isIdentStart(text[i + 1]) || text[i + 1] == '-')) {
                val start = i
                i++
                while (i < n && (isIdentPart(text[i]) || text[i] == '-')) i++
                out.add(HighlightSpan(start, i, HighlightTokenType.ATTR))
                continue
            }
            if (isIdentStart(ch) || (ch == '-' && i + 1 < n && (text[i + 1] == '-' || text[i + 1].isLetter()))) {
                val start = i
                i++
                while (i < n && (isIdentPart(text[i]) || text[i] == '-')) i++
                val nextIdx = skipHorizontalWs(text, i)
                val nextChar = if (nextIdx < n) text[nextIdx] else '\u0000'
                val token = when {
                    nextChar == '(' -> HighlightTokenType.FUNCTION
                    braceDepth > 0 && nextChar == ':' -> HighlightTokenType.PROPERTY
                    braceDepth == 0 -> HighlightTokenType.TAG
                    else -> HighlightTokenType.KEYWORD
                }
                out.add(HighlightSpan(start, i, token))
                continue
            }
            if (ch in ":;,()") {
                out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
            }
            i++
        }
        return out
    }

    // ------------------------------------------------------------------------
    // SQL 扫描器
    // ------------------------------------------------------------------------

    private fun scanSql(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        while (i < n) {
            val ch = text[i]
            if (ch.isWhitespace()) {
                i++
                continue
            }
            if (ch == '-' && i + 1 < n && text[i + 1] == '-') {
                val start = i
                while (i < n && text[i] != '\n') i++
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            if (ch == '/' && i + 1 < n && text[i + 1] == '*') {
                val start = i
                i += 2
                while (i < n && !(text[i] == '*' && i + 1 < n && text[i + 1] == '/')) i++
                if (i + 1 < n) i += 2
                out.add(HighlightSpan(start, i, HighlightTokenType.COMMENT))
                continue
            }
            if (ch == '\'' || ch == '"') {
                val start = i
                val quote = ch
                i++
                while (i < n) {
                    if (text[i] == quote) {
                        if (i + 1 < n && text[i + 1] == quote) {
                            i += 2
                            continue
                        }
                        i++
                        break
                    }
                    i++
                }
                out.add(HighlightSpan(start, i, if (quote == '\'') HighlightTokenType.STRING else HighlightTokenType.PROPERTY))
                continue
            }
            if (ch.isDigit()) {
                val start = i
                i = scanNumber(text, i)
                out.add(HighlightSpan(start, i, HighlightTokenType.NUMBER))
                continue
            }
            if (isIdentStart(ch)) {
                val start = i
                while (i < n && isIdentPart(text[i])) i++
                val word = text.substring(start, i)
                val upper = word.uppercase(Locale.ROOT)
                val nextIdx = skipHorizontalWs(text, i)
                val nextChar = if (nextIdx < n) text[nextIdx] else '\u0000'
                when {
                    upper in SQL_KEYWORDS -> out.add(HighlightSpan(start, i, HighlightTokenType.KEYWORD))
                    upper in SQL_TYPES -> out.add(HighlightSpan(start, i, HighlightTokenType.TYPE))
                    nextChar == '(' -> out.add(HighlightSpan(start, i, HighlightTokenType.FUNCTION))
                }
                continue
            }
            if (ch in "(),;.") {
                out.add(HighlightSpan(i, i + 1, HighlightTokenType.PUNCTUATION))
            } else if (ch in OPERATOR_CHARS) {
                val start = i
                while (i < n && text[i] in OPERATOR_CHARS) i++
                out.add(HighlightSpan(start, i, HighlightTokenType.OPERATOR))
                continue
            }
            i++
        }
        return out
    }

    // ------------------------------------------------------------------------
    // Markdown 扫描器
    // ------------------------------------------------------------------------

    private fun scanMarkdown(text: String): List<HighlightSpan> {
        val out = ArrayList<HighlightSpan>(text.length / 8 + 8)
        val n = text.length
        var i = 0
        var inFence = false
        while (i < n) {
            val lineStart = i
            var lineEnd = text.indexOf('\n', lineStart)
            if (lineEnd < 0) lineEnd = n
            val line = text.substring(lineStart, lineEnd)
            val trimmed = line.trimStart()
            val indent = line.length - trimmed.length

            if (trimmed.startsWith("```") || trimmed.startsWith("~~~")) {
                out.add(HighlightSpan(lineStart + indent, lineEnd, HighlightTokenType.COMMENT))
                inFence = !inFence
            } else if (inFence) {
                out.add(HighlightSpan(lineStart, lineEnd, HighlightTokenType.STRING))
            } else if (trimmed.startsWith("#")) {
                out.add(HighlightSpan(lineStart + indent, lineEnd, HighlightTokenType.KEYWORD))
            } else if (trimmed.startsWith(">")) {
                out.add(HighlightSpan(lineStart + indent, lineEnd, HighlightTokenType.COMMENT))
            } else {
                // 行内反引号代码与链接
                var j = lineStart
                if (trimmed.startsWith("- ") || trimmed.startsWith("* ") || trimmed.startsWith("+ ")) {
                    out.add(HighlightSpan(lineStart + indent, lineStart + indent + 1, HighlightTokenType.PUNCTUATION))
                    j = lineStart + indent + 2
                }
                while (j < lineEnd) {
                    if (text[j] == '`') {
                        val close = text.indexOf('`', j + 1)
                        if (close in (j + 1) until lineEnd) {
                            out.add(HighlightSpan(j, close + 1, HighlightTokenType.STRING))
                            j = close + 1
                            continue
                        }
                    } else if (text[j] == '[') {
                        val closeBracket = text.indexOf("](", j + 1)
                        if (closeBracket in (j + 1) until lineEnd) {
                            val closeParen = text.indexOf(')', closeBracket + 2)
                            if (closeParen in (closeBracket + 2) until lineEnd) {
                                out.add(HighlightSpan(j, closeBracket + 1, HighlightTokenType.ATTR))
                                out.add(HighlightSpan(closeBracket + 1, closeParen + 1, HighlightTokenType.STRING))
                                j = closeParen + 1
                                continue
                            }
                        }
                    }
                    j++
                }
            }
            i = if (lineEnd < n) lineEnd + 1 else n
        }
        return out
    }

    // ------------------------------------------------------------------------
    // 基础字符扫描工具函数
    // ------------------------------------------------------------------------

    private fun scanQuotedString(
        text: String,
        start: Int,
        quote: Char,
        allowMultiline: Boolean,
        allowEscape: Boolean = true,
    ): Int {
        val n = text.length
        var i = start + 1
        while (i < n) {
            val c = text[i]
            if (allowEscape && c == '\\') {
                i = minOf(n, i + 2)
                continue
            }
            if (c == quote) return i + 1
            if (!allowMultiline && c == '\n') return i
            i++
        }
        return n
    }

    private fun scanNumber(text: String, start: Int): Int {
        val n = text.length
        var i = start
        if (text[i] == '0' && i + 1 < n && text[i + 1] in "xXbBoO") {
            i += 2
            while (i < n && (text[i].isHexDigit() || text[i] == '_')) i++
        } else {
            while (i < n && (text[i].isDigit() || text[i] == '_')) i++
            if (i < n && text[i] == '.' && i + 1 < n && text[i + 1].isDigit()) {
                i++
                while (i < n && (text[i].isDigit() || text[i] == '_')) i++
            }
            if (i < n && (text[i] == 'e' || text[i] == 'E')) {
                i++
                if (i < n && (text[i] == '+' || text[i] == '-')) i++
                while (i < n && (text[i].isDigit() || text[i] == '_')) i++
            }
        }
        // 数字后缀（如 10L、3.14f、100u64）
        while (i < n && (text[i].isLetter() || text[i].isDigit())) i++
        return i
    }

    private fun isLineStart(text: String, pos: Int): Boolean {
        var k = pos - 1
        while (k >= 0 && (text[k] == ' ' || text[k] == '\t')) k--
        return k < 0 || text[k] == '\n'
    }

    private fun skipHorizontalWs(text: String, pos: Int): Int {
        var k = pos
        while (k < text.length && (text[k] == ' ' || text[k] == '\t')) k++
        return k
    }

    private fun isIdentStart(c: Char): Boolean = c.isLetter() || c == '_' || c == '$'
    private fun isIdentPart(c: Char): Boolean = c.isLetterOrDigit() || c == '_' || c == '$'
    private fun Char.isHexDigit(): Boolean = this in '0'..'9' || this in 'a'..'f' || this in 'A'..'F'

    private val PUNCTUATION_CHARS = setOf('(', ')', '{', '}', '[', ']', ',', ';', '.')
    private val OPERATOR_CHARS = setOf('+', '-', '*', '/', '%', '=', '!', '<', '>', '&', '|', '^', '~', '?', ':')
    private val FUNC_DECL_KEYWORDS = setOf("fun", "func", "function", "fn", "def")
    private val TYPE_DECL_KEYWORDS = setOf("class", "interface", "object", "struct", "enum", "protocol", "trait", "type", "typealias", "extension")
    private val YAML_KEYWORDS = setOf("true", "false", "null", "~", "yes", "no", "on", "off")
    private val YAML_NUMBER_REGEX = Regex("""^[+-]?(?:0x[0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)$""")

    // ------------------------------------------------------------------------
    // 各语言关键字与内建类型表
    // ------------------------------------------------------------------------

    private val KOTLIN_SPEC = CLikeSpec(
        keywords = setOf(
            "as", "break", "class", "continue", "do", "else", "false", "for", "fun", "if", "in",
            "interface", "is", "null", "object", "package", "return", "super", "this", "throw",
            "true", "try", "typealias", "typeof", "val", "var", "when", "while", "by", "catch",
            "constructor", "delegate", "dynamic", "field", "file", "finally", "get", "import",
            "init", "param", "property", "receiver", "set", "setparam", "value", "where",
            "abstract", "actual", "annotation", "companion", "const", "crossinline", "data",
            "enum", "expect", "external", "final", "infix", "inline", "inner", "internal",
            "lateinit", "noinline", "open", "operator", "out", "override", "private", "protected",
            "public", "reified", "sealed", "suspend", "tailrec", "vararg",
        ),
        builtinTypes = setOf(
            "Any", "Unit", "Nothing", "Boolean", "Byte", "Short", "Int", "Long", "Float", "Double",
            "Char", "String", "UByte", "UShort", "UInt", "ULong", "List", "MutableList", "Set",
            "MutableSet", "Map", "MutableMap", "Pair", "Triple", "Array", "Sequence", "Flow",
        ),
        nestedBlockComments = true,
        tripleQuotes = true,
        annotationsAt = true,
    )

    private val JAVA_SPEC = CLikeSpec(
        keywords = setOf(
            "abstract", "assert", "boolean", "break", "byte", "case", "catch", "char", "class",
            "const", "continue", "default", "do", "double", "else", "enum", "extends", "final",
            "finally", "float", "for", "goto", "if", "implements", "import", "instanceof", "int",
            "interface", "long", "native", "new", "null", "package", "private", "protected",
            "public", "record", "return", "sealed", "short", "static", "strictfp", "super",
            "switch", "synchronized", "this", "throw", "throws", "transient", "true", "false",
            "try", "var", "void", "volatile", "while", "yield", "permits",
        ),
        builtinTypes = setOf("String", "Object", "Integer", "Long", "Double", "Boolean", "List", "Map", "Set", "Optional"),
        tripleQuotes = true,
        annotationsAt = true,
    )

    private val SWIFT_SPEC = CLikeSpec(
        keywords = setOf(
            "actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch",
            "class", "continue", "default", "defer", "deinit", "do", "else", "enum", "extension",
            "fallthrough", "false", "fileprivate", "for", "func", "get", "guard", "if", "import",
            "in", "indirect", "infix", "init", "inout", "internal", "is", "isolated", "lazy", "let",
            "mutating", "nil", "nonisolated", "nonmutating", "open", "operator", "optional",
            "override", "package", "postfix", "prefix", "private", "protocol", "public", "repeat",
            "required", "rethrows", "return", "self", "Self", "set", "some", "static", "struct",
            "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias", "unowned",
            "var", "weak", "where", "while",
        ),
        builtinTypes = setOf(
            "Int", "Int64", "UInt", "Double", "Float", "Bool", "String", "Character", "Data",
            "Date", "URL", "UUID", "Array", "Dictionary", "Set", "Optional", "Void", "Never", "Error",
        ),
        nestedBlockComments = true,
        tripleQuotes = true,
        annotationsAt = true,
    )

    private val JS_KEYWORDS = setOf(
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "false", "finally", "for", "from",
        "function", "get", "if", "import", "in", "instanceof", "let", "new", "null", "of", "return",
        "set", "static", "super", "switch", "this", "throw", "true", "try", "typeof", "undefined",
        "var", "void", "while", "with", "yield",
    )

    private val TS_EXTRA_KEYWORDS = setOf(
        "abstract", "as", "asserts", "declare", "enum", "implements", "infer", "interface", "is",
        "keyof", "module", "namespace", "override", "private", "protected", "public", "readonly",
        "satisfies", "type",
    )

    private val TS_TYPES = setOf(
        "string", "number", "boolean", "bigint", "symbol", "any", "unknown", "never", "object",
        "Array", "Record", "Promise", "Partial", "Required", "Readonly", "Map", "Set", "Date", "Error",
    )

    private val JS_SPEC = CLikeSpec(
        keywords = JS_KEYWORDS,
        builtinTypes = setOf("Array", "Object", "Promise", "Map", "Set", "Date", "RegExp", "Error"),
        backtickStrings = true,
        singleQuoteStrings = true,
        jsxTags = true,
    )

    private val TS_SPEC = CLikeSpec(
        keywords = JS_KEYWORDS + TS_EXTRA_KEYWORDS,
        builtinTypes = TS_TYPES,
        backtickStrings = true,
        singleQuoteStrings = true,
        annotationsAt = true,
    )

    private val TSX_SPEC = TS_SPEC.copy(jsxTags = true)

    private val GO_SPEC = CLikeSpec(
        keywords = setOf(
            "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough",
            "for", "func", "go", "goto", "if", "import", "interface", "map", "package", "range",
            "return", "select", "struct", "switch", "type", "var", "true", "false", "nil", "iota",
        ),
        builtinTypes = setOf(
            "any", "bool", "byte", "comparable", "complex64", "complex128", "error", "float32",
            "float64", "int", "int8", "int16", "int32", "int64", "rune", "string", "uint", "uint8",
            "uint16", "uint32", "uint64", "uintptr",
        ),
        backtickStrings = true,
    )

    private val RUST_SPEC = CLikeSpec(
        keywords = setOf(
            "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum",
            "extern", "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod",
            "move", "mut", "pub", "ref", "return", "self", "Self", "static", "struct", "super",
            "trait", "true", "type", "unsafe", "use", "where", "while",
        ),
        builtinTypes = setOf(
            "bool", "char", "str", "i8", "i16", "i32", "i64", "i128", "isize", "u8", "u16", "u32",
            "u64", "u128", "usize", "f32", "f64", "String", "Vec", "Option", "Result", "Box", "Arc", "Rc",
        ),
        nestedBlockComments = true,
        rawStringsRust = true,
        lifetimesRust = true,
    )

    private val C_KEYWORDS = setOf(
        "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else",
        "enum", "extern", "float", "for", "goto", "if", "inline", "int", "long", "register",
        "restrict", "return", "short", "signed", "sizeof", "static", "struct", "switch", "typedef",
        "union", "unsigned", "void", "volatile", "while", "NULL", "true", "false",
    )

    private val C_TYPES = setOf(
        "size_t", "ssize_t", "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t",
        "uint32_t", "uint64_t", "bool", "FILE",
    )

    private val C_SPEC = CLikeSpec(
        keywords = C_KEYWORDS,
        builtinTypes = C_TYPES,
        preprocessorHash = true,
    )

    private val CPP_SPEC = CLikeSpec(
        keywords = C_KEYWORDS + setOf(
            "alignas", "alignof", "bool", "catch", "class", "co_await", "co_return", "co_yield",
            "concept", "consteval", "constexpr", "constinit", "delete", "explicit", "export",
            "friend", "mutable", "namespace", "new", "noexcept", "nullptr", "operator", "private",
            "protected", "public", "requires", "static_assert", "template", "this", "throw", "try",
            "typename", "using", "virtual", "override", "final",
        ),
        builtinTypes = C_TYPES + setOf("string", "vector", "map", "unordered_map", "set", "unique_ptr", "shared_ptr", "optional", "string_view"),
        preprocessorHash = true,
    )

    private val PYTHON_KEYWORDS = setOf(
        "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class",
        "continue", "def", "del", "elif", "else", "except", "finally", "for", "from", "global",
        "if", "import", "in", "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return",
        "try", "while", "with", "yield", "match", "case",
    )

    private val PYTHON_TYPES = setOf(
        "int", "float", "str", "bool", "bytes", "list", "dict", "set", "tuple", "object", "type",
        "Any", "Optional", "Union", "List", "Dict", "Set", "Tuple", "Sequence", "Callable",
    )

    private val BASH_KEYWORDS = setOf(
        "if", "then", "else", "elif", "fi", "case", "esac", "for", "select", "while", "until",
        "do", "done", "in", "function", "time", "export", "local", "readonly", "unset", "return",
        "exit", "break", "continue", "source", "set", "trap",
    )

    private val SQL_KEYWORDS = setOf(
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE",
        "CREATE", "TABLE", "INDEX", "VIEW", "DROP", "ALTER", "ADD", "COLUMN", "JOIN", "INNER",
        "LEFT", "RIGHT", "FULL", "OUTER", "ON", "AS", "AND", "OR", "NOT", "IN", "IS", "NULL",
        "LIKE", "BETWEEN", "EXISTS", "DISTINCT", "ORDER", "BY", "GROUP", "HAVING", "LIMIT",
        "OFFSET", "UNION", "ALL", "CASE", "WHEN", "THEN", "ELSE", "END", "PRIMARY", "KEY",
        "FOREIGN", "REFERENCES", "UNIQUE", "DEFAULT", "CHECK", "CONSTRAINT", "ASC", "DESC",
        "BEGIN", "COMMIT", "ROLLBACK", "TRANSACTION", "WITH", "RECURSIVE", "RETURNING", "TRUE", "FALSE",
    )

    private val SQL_TYPES = setOf(
        "INT", "INTEGER", "BIGINT", "SMALLINT", "TINYINT", "REAL", "FLOAT", "DOUBLE", "DECIMAL",
        "NUMERIC", "BOOLEAN", "BOOL", "CHAR", "VARCHAR", "TEXT", "BLOB", "DATE", "TIME",
        "TIMESTAMP", "DATETIME", "UUID", "JSON", "JSONB",
    )
}
