package sh.kettu.kit.account

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.primOrNull
import sh.kettu.kit.core.str
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.executeCancellable
import java.io.ByteArrayOutputStream
import java.net.URI
import java.util.UUID
import java.util.concurrent.TimeUnit

/** HTTP request descriptor used by account and relay services so tests can inject fakes. */
data class AccountHttpRequest(
    val url: String,
    val method: String = "GET",
    val headers: Map<String, String> = emptyMap(),
    val body: ByteArray? = null,
    val contentType: String? = null,
    val timeoutMs: Long? = null,
    /** Optional leaf certificate SPKI SHA-256 base64url pin for bare-IP regional relays. */
    val pin: String? = null,
)

/** 账号服务 HTTP 响应抽象。 */
data class AccountHttpResponse(
    val statusCode: Int,
    val body: ByteArray,
    val headers: Map<String, String> = emptyMap(),
)

/** 执行单次 HTTP 请求的函数接口。 */
fun interface AccountHttpFetcher {
    suspend fun fetch(request: AccountHttpRequest): AccountHttpResponse
}

/**
 * Kettu 账号服务 HTTP 客户端（对照 iOS `Account/AccountService.swift` 与主机端 `account-api.ts`）。
 * 完整支持 OAuth 2.0 PKCE 授权 URL 构建、authorization_code 换 token、refresh 轮换、revoke 吊销、
 * `/api/v1/me`、`/api/v1/me/clients`、下线设备、`/api/v1/relay/token` 以及 `/api/v1/reports` multipart 问题报告上传。
 */
class AccountService(
    val baseUrl: String = PRODUCTION_URL,
    val clientId: String = DEFAULT_CLIENT_ID,
    val redirectUri: String = DEFAULT_REDIRECT_URI,
    private val fetcher: AccountHttpFetcher = defaultFetcher,
    private val nowMs: () -> Long = System::currentTimeMillis,
) {
    private val normalizedBase: String = baseUrl.trimEnd('/')

    /** 构建官网页面 URL（支持 `zh-CN` 与 `en` 路径前缀）。 */
    fun page(path: String, language: String): String {
        val prefix = if (language == "zh-CN") "/zh-CN" else ""
        return normalizedBase + prefix + path
    }

    /** 构建带 PKCE S256 参数的网页登录授权 URL。 */
    fun signInUrl(
        challenge: String,
        state: String,
        client: AccountClientInfo,
        language: String,
    ): String {
        val basePage = page("/signin/app/", language)
        val params = listOf(
            "client_id" to clientId,
            "redirect_uri" to redirectUri,
            "code_challenge" to challenge,
            "code_challenge_method" to "S256",
            "state" to state,
            "client_info" to client.json,
        )
        val query = params.joinToString("&") { (k, v) -> "${percentEncodeQuery(k)}=${percentEncodeQuery(v)}" }
        return "$basePage?$query"
    }

    /** 用网页回调的授权码与 PKCE verifier 换取访问令牌与刷新令牌。 */
    suspend fun exchangeCode(code: String, verifier: String): TokenSet = tokenRequest(
        mapOf(
            "grant_type" to "authorization_code",
            "client_id" to clientId,
            "code" to code,
            "redirect_uri" to redirectUri,
            "code_verifier" to verifier,
        ),
    )

    /** 用刷新令牌轮换获取新的访问令牌与刷新令牌。 */
    suspend fun refresh(refreshToken: String): TokenSet = tokenRequest(
        mapOf(
            "grant_type" to "refresh_token",
            "client_id" to clientId,
            "refresh_token" to refreshToken,
        ),
    )

    /** 吊销刷新令牌及其整个家族（RFC 7009）。 */
    suspend fun revoke(refreshToken: String, targetClientId: String = clientId) {
        postForm(
            "/api/oauth/revoke",
            mapOf(
                "token" to refreshToken,
                "token_type_hint" to "refresh_token",
                "client_id" to targetClientId,
            ),
        )
    }

    /** 吊销已代签发但未成功挂载的 daemon 凭证（`client_id = kettu-daemon`）。 */
    suspend fun revokeDaemon(refreshToken: String) {
        revoke(refreshToken = refreshToken, targetClientId = DAEMON_CLIENT_ID)
    }

    /** 以当前已登录账号的身份为一台 daemon 代签发独立凭证（`POST /api/v1/me/clients/daemon`）。 */
    suspend fun delegateDaemon(
        accessToken: String,
        info: DaemonClientInfo,
        mode: DaemonDelegationMode = DaemonDelegationMode.NEW,
        language: String = "en",
    ): DelegatedDaemon {
        val payload = JsonObject(
            mapOf(
                "client_info" to info.toJson(),
                "mode" to JsonPrimitive(mode.rawValue),
            ),
        )
        val rawBody = KettuJson.encodeToString(JsonObject.serializer(), payload).toByteArray(Charsets.UTF_8)
        val body = send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/me/clients/daemon",
                method = "POST",
                headers = mapOf(
                    "Authorization" to "Bearer $accessToken",
                    "Content-Type" to "application/json",
                    "Accept-Language" to language,
                ),
                body = rawBody,
                contentType = "application/json",
            ),
            path = "/api/v1/me/clients/daemon",
        ) ?: throw unexpected("/api/v1/me/clients/daemon")

        val familyId = body.str("familyId")?.takeIf { it.isNotEmpty() }
        val access = body.str("access_token")?.takeIf { it.isNotEmpty() }
        val refresh = body.str("refresh_token")?.takeIf { it.isNotEmpty() }
        val expiresInSec = (body as? JsonObject)?.get("expires_in")?.primOrNull()?.takeIf { !it.isString }?.doubleOrNull
        val accountObj = body.obj("account")
        val accId = accountObj?.str("id")?.takeIf { it.isNotEmpty() }
        val accEmail = accountObj?.str("email")?.takeIf { it.isNotEmpty() }
        val subStatus = body.obj("subscription")?.str("status")?.takeIf { it.isNotEmpty() }
        val nameElem = accountObj?.get("name")
        val avatarElem = accountObj?.get("avatarUrl")
        val nameValid = nameElem == null || nameElem is JsonNull || (nameElem.primOrNull()?.isString == true)
        val avatarValid = avatarElem == null || avatarElem is JsonNull || (avatarElem.primOrNull()?.isString == true)
        if (
            familyId == null ||
            access == null ||
            refresh == null ||
            expiresInSec == null ||
            accId == null ||
            accEmail == null ||
            subStatus == null ||
            !nameValid ||
            !avatarValid
        ) {
            throw unexpected("/api/v1/me/clients/daemon")
        }
        val effectiveMs = maxOf(0.0, expiresInSec - EXPIRY_MARGIN_SECONDS) * 1000.0
        return DelegatedDaemon(
            familyId = familyId,
            accessToken = access,
            refreshToken = refresh,
            accessExpiresAtMs = nowMs() + effectiveMs.toLong(),
            account = AccountProfile(
                id = accId,
                email = accEmail,
                name = accountObj.str("name")?.takeIf { it.isNotEmpty() },
                avatarUrl = accountObj.str("avatarUrl")?.takeIf { it.isNotEmpty() },
            ),
            subscription = subStatus,
        )
    }

    /** 获取当前登录账号档案、套餐与用量（`GET /api/v1/me`）。 */
    suspend fun me(accessToken: String, language: String): AccountReading {
        val body = send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/me",
                method = "GET",
                headers = mapOf(
                    "Authorization" to "Bearer $accessToken",
                    "Accept-Language" to language,
                ),
            ),
            path = "/api/v1/me",
        ) ?: throw unexpected("/api/v1/me")
        return AccountReading.fromJson(body, normalizedBase) ?: throw unexpected("/api/v1/me")
    }

    /** Alias reading `/api/v1/account` for deployments that serve account metadata at that endpoint. */
    suspend fun account(accessToken: String, language: String): AccountReading {
        val body = send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/account",
                method = "GET",
                headers = mapOf(
                    "Authorization" to "Bearer $accessToken",
                    "Accept-Language" to language,
                ),
            ),
            path = "/api/v1/account",
        ) ?: throw unexpected("/api/v1/account")
        return AccountReading.fromJson(body, normalizedBase) ?: throw unexpected("/api/v1/account")
    }

    /** 获取当前账号已登录的所有客户端列表（`GET /api/v1/me/clients`）。 */
    suspend fun clients(accessToken: String): List<AccountClient> {
        val body = send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/me/clients",
                method = "GET",
                headers = mapOf("Authorization" to "Bearer $accessToken"),
            ),
            path = "/api/v1/me/clients",
        )
        val list = (body as? JsonObject)?.get("clients") as? JsonArray ?: throw unexpected("/api/v1/me/clients")
        return list.mapNotNull { AccountClient.fromJson(it) }
    }

    /**
     * 更新当前已登录客户端在账号服务端的元数据（`PATCH /api/v1/me/clients/current`）。
     * 仅发送规范化后非空的字段；若没有任何有效字段则直接返回 null 不发起网络请求。
     */
    suspend fun updateCurrentClient(
        accessToken: String,
        patch: CurrentClientPatch,
    ): AccountClient? {
        val entries = LinkedHashMap<String, JsonElement>()
        AccountClientMetadata.normalizeClientName(patch.name)?.let { entries["name"] = JsonPrimitive(it) }
        AccountClientMetadata.normalizeClientField(patch.version)?.let { entries["version"] = JsonPrimitive(it) }
        AccountClientMetadata.normalizeClientField(patch.os)?.let { entries["os"] = JsonPrimitive(it) }
        AccountClientMetadata.normalizeClientField(patch.arch)?.let { entries["arch"] = JsonPrimitive(it) }
        AccountClientMetadata.normalizeDeviceId(patch.deviceId)?.let { entries["deviceId"] = JsonPrimitive(it) }
        if (entries.isEmpty()) return null

        val rawBody = KettuJson.encodeToString(JsonObject.serializer(), JsonObject(entries))
            .toByteArray(Charsets.UTF_8)
        val body = send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/me/clients/current",
                method = "PATCH",
                headers = mapOf(
                    "Authorization" to "Bearer $accessToken",
                    "Content-Type" to "application/json",
                ),
                body = rawBody,
                contentType = "application/json",
            ),
            path = "/api/v1/me/clients/current",
        )
        return body?.obj("client")?.let { AccountClient.fromJson(it) }
    }

    /** 在账号服务端强制下线指定客户端（`DELETE /api/v1/me/clients/{id}`）。 */
    suspend fun signOutClient(id: String, accessToken: String) {
        val encodedId = percentEncodeQuery(id)
        send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/me/clients/$encodedId",
                method = "DELETE",
                headers = mapOf("Authorization" to "Bearer $accessToken"),
            ),
            path = "/api/v1/me/clients",
        )
    }

    /** 换取仅用于连接 Kettu 中继的短期令牌（`POST /api/v1/relay/token`）。 */
    suspend fun relayToken(accessToken: String): RelayToken {
        val body = send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/relay/token",
                method = "POST",
                headers = mapOf("Authorization" to "Bearer $accessToken"),
                body = ByteArray(0),
            ),
            path = "/api/v1/relay/token",
        )
        val token = body.str("token")
        val expiresAt = (body as? JsonObject)?.get("expiresAt")?.primOrNull()?.takeIf { !it.isString }?.longOrNull
        if (token == null || token.toByteArray(Charsets.UTF_8).size !in 1..Relay.MAX_ACCESS_TOKEN || expiresAt == null || expiresAt < 0L) {
            throw unexpected("/api/v1/relay/token")
        }
        val bodyGroups = AccountReading.parseRelayGroups(body) ?: Relay.relayTokenGroups(token)
        return RelayToken(token = token, expiresAtMs = expiresAt, relayGroups = bodyGroups)
    }

    /**
     * 提交本设备问题诊断报告（`POST /api/v1/reports`，RFC 7578 `multipart/form-data`）。
     * 返回格式为 `KR-XXXXXX` 的报告编号。
     */
    suspend fun submitReport(
        accessToken: String,
        bundle: ByteArray,
        description: String,
        version: String,
        platform: String,
    ): String {
        val boundary = "kettu-${UUID.randomUUID()}"
        val multipartBody = buildMultipart(
            boundary = boundary,
            fields = listOf("description" to description, "version" to version, "platform" to platform),
            fileFieldName = "bundle",
            fileName = "report.zip",
            fileContentType = "application/zip",
            fileData = bundle,
        )
        val body = send(
            AccountHttpRequest(
                url = "$normalizedBase/api/v1/reports",
                method = "POST",
                headers = mapOf(
                    "Authorization" to "Bearer $accessToken",
                    "Content-Type" to "multipart/form-data; boundary=$boundary",
                ),
                body = multipartBody,
                contentType = "multipart/form-data; boundary=$boundary",
                timeoutMs = REPORT_UPLOAD_TIMEOUT_MS,
            ),
            path = "/api/v1/reports",
        )
        val id = body.str("id")
        if (id == null || !REPORT_ID_REGEX.matches(id)) {
            throw unexpected("/api/v1/reports")
        }
        return id
    }

    private suspend fun tokenRequest(fields: Map<String, String>): TokenSet {
        val body = postForm("/api/oauth/token", fields)
        val access = body.str("access_token")?.takeIf { it.isNotEmpty() }
        val refresh = body.str("refresh_token")?.takeIf { it.isNotEmpty() }
        val expiresInSec = (body as? JsonObject)?.get("expires_in")?.primOrNull()?.takeIf { !it.isString }?.doubleOrNull
        if (access == null || refresh == null || expiresInSec == null) {
            throw unexpected("/api/oauth/token")
        }
        val effectiveMs = maxOf(0.0, expiresInSec - EXPIRY_MARGIN_SECONDS) * 1000.0
        return TokenSet(
            accessToken = access,
            refreshToken = refresh,
            accessExpiresAtMs = nowMs() + effectiveMs.toLong(),
        )
    }

    private suspend fun postForm(path: String, fields: Map<String, String>): JsonElement? = send(
        AccountHttpRequest(
            url = normalizedBase + path,
            method = "POST",
            headers = mapOf("Content-Type" to "application/x-www-form-urlencoded"),
            body = formBody(fields),
            contentType = "application/x-www-form-urlencoded",
        ),
        path = path,
    )

    private suspend fun send(request: AccountHttpRequest, path: String): JsonElement? {
        val headers = LinkedHashMap<String, String>(request.headers.size + 1)
        headers.putAll(request.headers)
        headers["Accept"] = "application/json"
        val response = try {
            fetcher.fetch(request.copy(headers = headers))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            throw AccountNetworkException("无法连接账号服务 $normalizedBase: ${e.message ?: e.javaClass.simpleName}", e)
        }

        val parsed: JsonElement? = if (response.body.isEmpty()) {
            null
        } else {
            try {
                strictJson.parseToJsonElement(response.body.toString(Charsets.UTF_8))
            } catch (_: Exception) {
                null
            }
        }
        if (response.statusCode in 200..299) {
            if (response.body.isNotEmpty() && parsed !is JsonObject) {
                throw unexpected(path)
            }
            return parsed
        }
        val code = parsed.str("error")?.takeIf { it.isNotEmpty() }
            ?: throw AccountServiceException(
                code = "server_error",
                message = "$path 返回状态码 ${response.statusCode}",
                status = response.statusCode,
            )
        val message = parsed.str("error_description") ?: parsed.str("message") ?: code
        val reason = parsed.str("reason")?.takeIf { it.isNotEmpty() }
        val devices = (parsed as? JsonObject)?.get("devices")?.primOrNull()?.takeIf { !it.isString }?.intOrNull?.takeIf { it >= 0 }
        val maxDevices = (parsed as? JsonObject)?.get("maxDevices")?.primOrNull()?.takeIf { !it.isString }?.intOrNull?.takeIf { it >= 0 }
        throw AccountServiceException(
            code = code,
            message = message,
            status = response.statusCode,
            reason = reason,
            devices = devices,
            maxDevices = maxDevices,
        )
    }

    private fun unexpected(path: String): AccountServiceException =
        AccountServiceException(code = "server_error", message = "$path 返回了无法解析的数据", status = 200)

    companion object {
        /** 生产环境官网及账号 API 源地址。 */
        const val PRODUCTION_URL: String = "https://www.kettu.sh"

        /** 默认 Android 公开客户端 ID（构造时可覆盖以兼容其他客户端 ID）。 */
        const val DEFAULT_CLIENT_ID: String = "kettu-android"

        /** daemon 客户端 ID，用于撤销代签发的 daemon 凭证。 */
        const val DAEMON_CLIENT_ID: String = "kettu-daemon"

        /** 默认回调自定义 URI Scheme（RFC 8252 私有反向域名 Scheme）。 */
        const val DEFAULT_CALLBACK_SCHEME: String = "sh.kettu.android"

        /** 默认 OAuth 回调地址。 */
        const val DEFAULT_REDIRECT_URI: String = "sh.kettu.android:/signin/callback"

        /** 提前 60 秒视为访问令牌过期，容忍时钟偏移。 */
        const val EXPIRY_MARGIN_SECONDS: Double = 60.0

        private const val TIMEOUT_SECONDS: Long = 15L

        /** Upload timeout for multipart problem report bundles on slow mobile networks. */
        internal const val REPORT_UPLOAD_TIMEOUT_MS: Long = 120_000L
        private val REPORT_ID_REGEX = Regex("^KR-[0-9A-HJKMNP-TV-Z]{6}$")
        private val strictJson = Json { ignoreUnknownKeys = true; isLenient = false }

        /** 解析开发环境自定义的账号服务基地址（仅允许 http/https，拒绝 query 与 fragment，去除尾斜杠）。 */
        fun parseBase(text: String): String? {
            val trimmed = text.trim()
            val uri = try {
                URI(trimmed)
            } catch (_: Exception) {
                return null
            }
            val scheme = uri.scheme?.lowercase() ?: return null
            if (scheme != "https" && scheme != "http") return null
            if (uri.host.isNullOrEmpty()) return null
            if (uri.rawQuery != null || uri.rawFragment != null) return null
            var result = uri.toString()
            while (result.endsWith("/")) {
                result = result.dropLast(1)
            }
            return result
        }

        /** 按 `application/x-www-form-urlencoded` 格式编码表单字段（与 URLSearchParams 一致）。 */
        fun formBody(fields: Map<String, String>): ByteArray {
            val encoded = fields.entries.sortedBy { it.key }.joinToString("&") { (k, v) ->
                "${formEncode(k)}=${formEncode(v)}"
            }
            return encoded.toByteArray(Charsets.UTF_8)
        }

        /** 构造 RFC 7578 `multipart/form-data` 请求体（文本字段 + 单文件附件）。 */
        fun buildMultipart(
            boundary: String,
            fields: List<Pair<String, String>>,
            fileFieldName: String,
            fileName: String,
            fileContentType: String,
            fileData: ByteArray,
        ): ByteArray {
            val out = ByteArrayOutputStream(fileData.size + 512)
            for ((name, value) in fields) {
                out.write("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n".toByteArray(Charsets.UTF_8))
                out.write(value.toByteArray(Charsets.UTF_8))
                out.write("\r\n".toByteArray(Charsets.UTF_8))
            }
            out.write(
                ("--$boundary\r\nContent-Disposition: form-data; name=\"$fileFieldName\"; filename=\"$fileName\"\r\n" +
                    "Content-Type: $fileContentType\r\n\r\n").toByteArray(Charsets.UTF_8),
            )
            out.write(fileData)
            out.write("\r\n--$boundary--\r\n".toByteArray(Charsets.UTF_8))
            return out.toByteArray()
        }

        /** RFC 3986 查询参数百分号编码（确保 `+` 编码为 `%2B`，空格编码为 `%20`）。 */
        internal fun percentEncodeQuery(text: String): String {
            val bytes = text.toByteArray(Charsets.UTF_8)
            val sb = StringBuilder(bytes.size)
            for (b in bytes) {
                val c = b.toInt() and 0xff
                val unreserved = (c in 'A'.code..'Z'.code) ||
                    (c in 'a'.code..'z'.code) ||
                    (c in '0'.code..'9'.code) ||
                    c == '-'.code || c == '.'.code || c == '_'.code || c == '~'.code
                if (unreserved) {
                    sb.append(c.toChar())
                } else {
                    sb.append('%')
                    sb.append(HEX_UPPER[c ushr 4])
                    sb.append(HEX_UPPER[c and 0x0f])
                }
            }
            return sb.toString()
        }

        private fun formEncode(text: String): String {
            val bytes = text.toByteArray(Charsets.UTF_8)
            val sb = StringBuilder(bytes.size)
            for (b in bytes) {
                val c = b.toInt() and 0xff
                when {
                    c == ' '.code -> sb.append('+')
                    (c in 'A'.code..'Z'.code) ||
                        (c in 'a'.code..'z'.code) ||
                        (c in '0'.code..'9'.code) ||
                        c == '*'.code || c == '-'.code || c == '.'.code || c == '_'.code -> sb.append(c.toChar())
                    else -> {
                        sb.append('%')
                        sb.append(HEX_UPPER[c ushr 4])
                        sb.append(HEX_UPPER[c and 0x0f])
                    }
                }
            }
            return sb.toString()
        }

        private const val HEX_UPPER = "0123456789ABCDEF"

        @Volatile
        private var okHttpClientInitialized: Boolean = false

        // Default OkHttp client: redirects disabled so auth endpoints never follow unexpected redirects.
        private val okHttpClient: OkHttpClient by lazy {
            okHttpClientInitialized = true
            OkHttpClient.Builder()
                .followRedirects(false)
                .followSslRedirects(false)
                .connectTimeout(TIMEOUT_SECONDS, TimeUnit.SECONDS)
                .readTimeout(TIMEOUT_SECONDS, TimeUnit.SECONDS)
                .writeTimeout(TIMEOUT_SECONDS, TimeUnit.SECONDS)
                .build()
        }

        /** Evicts idle pooled connections after a network transition. */
        fun evictConnections() {
            if (okHttpClientInitialized) {
                okHttpClient.connectionPool.evictAll()
            }
        }

        internal val defaultFetcher: AccountHttpFetcher = AccountHttpFetcher { req ->
            val builder = Request.Builder().url(req.url)
            for ((k, v) in req.headers) {
                builder.header(k, v)
            }
            val body = req.body?.toRequestBody(req.contentType?.toMediaTypeOrNull())
            when (req.method.uppercase()) {
                "GET" -> builder.get()
                "DELETE" -> if (body != null) builder.delete(body) else builder.delete()
                "POST" -> builder.post(body ?: ByteArray(0).toRequestBody(null))
                else -> builder.method(req.method, body)
            }
            val client = req.timeoutMs?.let { ms ->
                okHttpClient.newBuilder()
                    .connectTimeout(ms, TimeUnit.MILLISECONDS)
                    .readTimeout(ms, TimeUnit.MILLISECONDS)
                    .writeTimeout(ms, TimeUnit.MILLISECONDS)
                    .callTimeout(ms, TimeUnit.MILLISECONDS)
                    .build()
            } ?: okHttpClient
            client.executeCancellable(builder.build()) { resp ->
                val respHeaders = LinkedHashMap<String, String>()
                for (name in resp.headers.names()) {
                    resp.headers[name]?.let { respHeaders[name] = it }
                }
                AccountHttpResponse(
                    statusCode = resp.code,
                    body = resp.body?.bytes() ?: ByteArray(0),
                    headers = respHeaders,
                )
            }
        }
    }
}
