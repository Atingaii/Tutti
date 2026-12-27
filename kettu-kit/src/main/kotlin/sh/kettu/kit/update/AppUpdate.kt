package sh.kettu.kit.update

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.longOrNull
import sh.kettu.kit.core.primOrNull
import sh.kettu.kit.core.str
import java.net.URI
import java.security.MessageDigest
import java.util.Locale

/**
 * Android 端在线更新元数据（对应 `GET https://tutti.sparkon.cn/workspace/android/current.json`）。
 */
data class AndroidReleaseInfo(
    val version: String,
    val tag: String,
    val publishedAtMs: Long,
    val url: String,
    val sizeBytes: Long,
    val sha256: String?,
    val notes: String?,
) {
    /**
     * 按当前界面语言提取干净的更新说明条目列表（自动剥离 Markdown 列表符与粗体星号）。
     */
    fun localizedHighlights(chinese: Boolean): List<String> {
        val raw = notes?.trim().orEmpty()
        if (raw.isEmpty()) return emptyList()
        val section = extractLanguageSection(raw, chinese)
        val lines = section.lines()
            .map { it.trim() }
            .filter { it.isNotEmpty() && !it.startsWith("#") }
            .map { line ->
                line.removePrefix("- ")
                    .removePrefix("* ")
                    .removePrefix("• ")
                    .replace(BOLD_REGEX, "$1")
                    .replace("`", "")
                    .trim()
            }
            .filter { it.isNotEmpty() }
        return lines
    }

    companion object {
        private val BOLD_REGEX = Regex("\\*\\*([^*]+)\\*\\*")

        private fun extractLanguageSection(markdown: String, chinese: Boolean): String {
            val lines = markdown.lines()
            val zhHeaderIndex = lines.indexOfFirst {
                val lower = it.trim().lowercase(Locale.ROOT)
                lower.startsWith("## ") && (lower.contains("中文") || lower.contains("chinese"))
            }
            val enHeaderIndex = lines.indexOfFirst {
                val lower = it.trim().lowercase(Locale.ROOT)
                lower.startsWith("## ") && lower.contains("english")
            }
            if (zhHeaderIndex < 0 && enHeaderIndex < 0) return markdown
            return if (chinese && zhHeaderIndex >= 0) {
                val end = if (enHeaderIndex > zhHeaderIndex) enHeaderIndex else lines.size
                lines.subList(zhHeaderIndex + 1, end).joinToString("\n")
            } else if (!chinese && enHeaderIndex >= 0) {
                val end = if (zhHeaderIndex > enHeaderIndex) zhHeaderIndex else lines.size
                lines.subList(enHeaderIndex + 1, end).joinToString("\n")
            } else {
                markdown
            }
        }
    }
}

/**
 * Android 应用内在线更新核心工具：语义版本比较、元数据解析、来源白名单与 SHA-256 校验。
 */
object AppUpdateHelper {
    /** 生产环境 Android 更新检查地址。 */
    const val DEFAULT_LATEST_URL: String = "https://tutti.sparkon.cn/workspace/android/current.json"

    private const val TRUSTED_HOST: String = "tutti.sparkon.cn"
    private val SEMVER_REGEX = Regex(
        "^v?(\\d+)\\.(\\d+)\\.(\\d+)(?:-([0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?(?:\\+([0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?$",
    )
    private val SHA256_REGEX = Regex("^[0-9a-fA-F]{64}$")
    private val strictJson = Json { ignoreUnknownKeys = true; isLenient = false }

    private data class ParsedSemVer(
        val major: Long,
        val minor: Long,
        val patch: Long,
        val prerelease: List<String>,
    )

    private fun parseSemVer(version: String): ParsedSemVer? {
        val m = SEMVER_REGEX.matchEntire(version.trim()) ?: return null
        val major = m.groupValues[1].toLongOrNull() ?: return null
        val minor = m.groupValues[2].toLongOrNull() ?: return null
        val patch = m.groupValues[3].toLongOrNull() ?: return null
        val rawPre = m.groupValues[4]
        val prerelease = if (rawPre.isEmpty()) emptyList() else rawPre.split('.')
        return ParsedSemVer(major = major, minor = minor, patch = patch, prerelease = prerelease)
    }

    private fun isAllAsciiDigits(value: String): Boolean =
        value.isNotEmpty() && value.all { it in '0'..'9' }

    /** Compares two non-empty ASCII unsigned digit strings numerically without integer overflow. */
    private fun compareNumericStrings(a: String, b: String): Int {
        val normA = a.trimStart('0').ifEmpty { "0" }
        val normB = b.trimStart('0').ifEmpty { "0" }
        val lenDiff = normA.length.compareTo(normB.length)
        return if (lenDiff != 0) lenDiff else normA.compareTo(normB)
    }

    private fun compareParsedVersions(a: ParsedSemVer, b: ParsedSemVer): Int {
        a.major.compareTo(b.major).let { if (it != 0) return it }
        a.minor.compareTo(b.minor).let { if (it != 0) return it }
        a.patch.compareTo(b.patch).let { if (it != 0) return it }
        val preA = a.prerelease
        val preB = b.prerelease
        if (preA.isEmpty() && preB.isEmpty()) return 0
        if (preA.isEmpty()) return 1
        if (preB.isEmpty()) return -1
        // SemVer 2.0.0 section 11.4: compare dot-separated prerelease identifiers left to right.
        val shared = minOf(preA.size, preB.size)
        for (i in 0 until shared) {
            val idA = preA[i]
            val idB = preB[i]
            val numA = isAllAsciiDigits(idA)
            val numB = isAllAsciiDigits(idB)
            val diff = when {
                numA && numB -> compareNumericStrings(idA, idB)
                numA -> -1
                numB -> 1
                else -> idA.compareTo(idB)
            }
            if (diff != 0) return diff
        }
        return preA.size.compareTo(preB.size)
    }

    /**
     * 严格解析 `/android/latest.json` 响应体。
     * 为保证更新安全，默认仅接受 `https://tutti.sparkon.cn/...` 下载地址（单测可通过 [allowAnyHttpsHost] 放宽）。
     */
    fun parseLatestJson(
        jsonText: String,
        allowAnyHttpsHost: Boolean = false,
    ): AndroidReleaseInfo? {
        val root = try {
            strictJson.parseToJsonElement(jsonText) as? JsonObject
        } catch (_: Exception) {
            null
        } ?: return null

        val rawVersion = root.str("version")?.trim()?.removePrefix("v")?.takeIf { isValidVersion(it) }
            ?: return null
        val tag = root.str("tag")?.trim()?.takeIf { it.isNotEmpty() } ?: "v$rawVersion"
        val url = root.str("url")?.trim()?.takeIf { isTrustedDownloadUrl(it, allowAnyHttpsHost) }
            ?: return null
        val publishedAt = root["publishedAt"]?.primOrNull()?.longOrNull?.coerceAtLeast(0L) ?: 0L
        val size = root["size"]?.primOrNull()?.longOrNull?.coerceAtLeast(0L) ?: 0L
        val sha256Raw = root.str("sha256")?.trim()?.takeIf { it.isNotEmpty() }
        val sha256 = if (sha256Raw != null) {
            if (!SHA256_REGEX.matches(sha256Raw)) return null
            sha256Raw.lowercase(Locale.ROOT)
        } else {
            null
        }
        val notes = root.str("notes")?.trim()?.takeIf { it.isNotEmpty() }

        return AndroidReleaseInfo(
            version = rawVersion,
            tag = tag,
            publishedAtMs = publishedAt,
            url = url,
            sizeBytes = size,
            sha256 = sha256,
            notes = notes,
        )
    }

    /** 校验字符串是否为合法的 `x.y.z` 语义版本号。 */
    fun isValidVersion(version: String): Boolean = parseSemVer(version) != null

    /**
     * 按语义版本规则比较两个版本号：
     * 返回正数表示 [a] 高于 [b]，0 表示相等，负数表示 [a] 低于 [b]。
     */
    fun compareVersions(a: String, b: String): Int {
        val pa = parseSemVer(a) ?: return a.compareTo(b)
        val pb = parseSemVer(b) ?: return a.compareTo(b)
        return compareParsedVersions(pa, pb)
    }

    /** 判断远端版本 [remoteVersion] 是否严格高于本机版本 [currentVersion]。 */
    fun isNewer(remoteVersion: String, currentVersion: String): Boolean {
        val remote = parseSemVer(remoteVersion) ?: return false
        val current = parseSemVer(currentVersion) ?: return false
        return compareParsedVersions(remote, current) > 0
    }

    /** 校验下载地址协议与域名，防止重定向或篡改到非官方来源。 */
    fun isTrustedDownloadUrl(url: String, allowAnyHttpsHost: Boolean = false): Boolean {
        val uri = try {
            URI(url)
        } catch (_: Exception) {
            return false
        }
        if (!uri.scheme.equals("https", ignoreCase = true)) return false
        val host = uri.host?.lowercase(Locale.ROOT) ?: return false
        if (allowAnyHttpsHost) return host.isNotEmpty()
        return host == TRUSTED_HOST
    }

    /** 计算字节数组的 64 位小写 SHA-256 十六进制摘要。 */
    fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val sb = StringBuilder(digest.size * 2)
        for (b in digest) {
            sb.append(HEX[(b.toInt() ushr 4) and 0x0f])
            sb.append(HEX[b.toInt() and 0x0f])
        }
        return sb.toString()
    }

    /** 校验实际 SHA-256 摘要是否与预期一致（预期为空时拒绝通过以保证完整性）。 */
    fun verifySha256(actualHex: String, expectedHex: String?): Boolean {
        if (expectedHex.isNullOrBlank()) return false
        if (!SHA256_REGEX.matches(actualHex) || !SHA256_REGEX.matches(expectedHex)) return false
        return actualHex.equals(expectedHex, ignoreCase = true)
    }

    /** 构造符合 tutti.sparkon.cn 统计规范的客户端 User-Agent，避免命中爬虫过滤并区分应用内升级统计。 */
    fun buildUserAgent(version: String, abi: String): String {
        val cleanVersion = version.trim().removePrefix("v").ifEmpty { "0.0.0" }
        val cleanArch = abi.lowercase(Locale.ROOT)
            .replace('-', '_')
            .replace(Regex("[^a-z0-9_]"), "")
            .take(16)
            .ifEmpty { "arm64_v8a" }
        return "Tutti/$cleanVersion (android; $cleanArch)"
    }

    private const val HEX = "0123456789abcdef"
}
