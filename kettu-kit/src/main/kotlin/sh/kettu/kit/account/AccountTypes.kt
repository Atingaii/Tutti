package sh.kettu.kit.account

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.longOrNull
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.jsonObjNullable
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.primOrNull
import sh.kettu.kit.core.str
import sh.kettu.kit.remote.Base64Url
import sh.kettu.kit.remote.CryptoPrimitives
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayGroup
import java.net.URI
import java.time.Instant

/**
 * 本应用当前登录的 Kettu 账号状态（登录是可选的，未登录时仍可纯直连主机）。
 */
sealed class AccountStatus {
    /**
     * 未登录状态。
     * - [reason]：非用户主动退出时服务端结束登录态的原因；
     * - [failure]：最近一次登录流程未能完成的原因。
     */
    data class SignedOut(
        val reason: SignedOutReason? = null,
        val failure: SignInFailure? = null,
    ) : AccountStatus()

    /** 已打开网页授权页，等待回调返回授权码。 */
    data object SigningIn : AccountStatus()

    /** 已登录并持有账号档案信息。 */
    data class SignedIn(val account: SignedInAccount) : AccountStatus()

    /** 已登录时返回账号对象，否则返回 null。 */
    val accountOrNull: SignedInAccount?
        get() = (this as? SignedIn)?.account

    companion object {
        /** 无错误与原因的普通未登录状态。 */
        val PlainSignedOut: AccountStatus = SignedOut(reason = null, failure = null)
    }
}

/** 服务端最近返回的已登录账号完整信息。 */
@Serializable
data class SignedInAccount(
    val profile: AccountProfile,
    /** 订阅状态（无订阅时通常为 `"none"`）。 */
    val subscription: String,
    val plan: AccountPlan? = null,
    val usage: AccountUsage? = null,
    /** Relay node groups entitled for this account (`official` and/or `community`); null defaults to `[COMMUNITY]`. */
    val relayGroups: List<RelayGroup>? = null,
) {
    /** Effective relay groups entitled for this account (defaults to community-only when omitted). */
    val effectiveRelayGroups: List<RelayGroup>
        get() = relayGroups?.takeIf { it.isNotEmpty() } ?: listOf(RelayGroup.COMMUNITY)

    /** True when this account is entitled to use paid Official Relay nodes (Pro tier). */
    val hasOfficialRelayEntitlement: Boolean
        get() = RelayGroup.OFFICIAL in effectiveRelayGroups
}

/** 账号基本资料。 */
@Serializable
data class AccountProfile(
    val id: String,
    val email: String,
    /** 昵称，清空后为 null，此时以邮箱作为展示名。 */
    val name: String? = null,
    /** 拼接站点源地址后的绝对头像 URL，无头像时为 null。 */
    val avatarUrl: String? = null,
) {
    /** 优先展示昵称，否则回退为邮箱。 */
    val displayName: String
        get() = name ?: email
}

/** 账号所属套餐与配额上限。 */
@Serializable
data class AccountPlan(
    val id: String,
    val name: String,
    /** Null when an active quota grant lifts the device limit. */
    val maxDevices: Int?,
    val storageBytes: Long,
)

/** 账号当前套餐已使用量。 */
@Serializable
data class AccountUsage(
    val devices: Int,
    val storageBytes: Long,
)

/** 非本机主动登出时，登录态失效的原因分类。 */
enum class SignedOutReason(val rawValue: String) {
    /** 在账号网页端手动下线了本设备。 */
    ACCOUNT_PAGE("account-page"),

    /** 管理员结束了本设备登录态。 */
    ADMIN("admin"),

    /** 账号已被停用。 */
    DISABLED("disabled"),

    /** 刷新令牌被重复使用，服务端为保护安全吊销了整个令牌家族。 */
    REUSED("reused"),

    /** 登录已过期。 */
    EXPIRED("expired"),

    /** 服务端不再认识该登录态（如账号已注销）。 */
    INVALID("invalid");

    companion object {
        fun fromServiceReason(serviceReason: String?): SignedOutReason = when (serviceReason) {
            "signed_out_from_account_page" -> ACCOUNT_PAGE
            "signed_out_by_admin" -> ADMIN
            "account_disabled" -> DISABLED
            "refresh_token_reused", "authorization_code_reused" -> REUSED
            "expired" -> EXPIRED
            else -> INVALID
        }
    }
}

/** 登录流程失败原因分类。 */
enum class SignInFailure(val rawValue: String) {
    /** 无法连通账号服务。 */
    NETWORK("network"),

    /** 账号服务返回业务错误或不可识别响应。 */
    SERVICE("service"),

    /** 账号已停用。 */
    DISABLED("disabled"),

    /** 已登录设备数达到套餐上限，需在网页端下线旧设备。 */
    DEVICE_LIMIT("device-limit"),

    /** 本地无法打开网页授权流程。 */
    LOCAL("local");

    companion object {
        fun fromError(error: Throwable): SignInFailure = when (error) {
            is AccountNetworkException -> NETWORK
            is AccountServiceException -> when {
                error.code == "device_limit" -> DEVICE_LIMIT
                error.code == "account_disabled" || error.reason == "account_disabled" -> DISABLED
                else -> SERVICE
            }
            else -> LOCAL
        }
    }
}

/** `GET /api/v1/me` 解析结果。 */
data class AccountReading(
    val account: SignedInAccount,
    /**
     * True when the response explicitly provided `avatarUrl` and either cleared it (`null` / blank)
     * or resolved it to a valid HTTP(S) URL. False when `avatarUrl` was omitted or contained an
     * unparseable/non-HTTP string so profile refresh does not clobber a previously stored avatar.
     */
    val avatarUrlAuthoritative: Boolean = true,
    /** True when the response explicitly included `name` (`null`, empty, or string). */
    val nameAuthoritative: Boolean = true,
) {
    companion object {
        /** 从 `/api/v1/me` JSON 解析账号档案，并将相对头像路径基于 [baseUrl] 转为绝对 URL。 */
        fun fromJson(json: JsonElement?, baseUrl: String): AccountReading? {
            val accountObj = json.obj("account") ?: return null
            val id = accountObj.str("id")?.takeIf { it.isNotEmpty() } ?: return null
            val email = accountObj.str("email")?.takeIf { it.isNotEmpty() } ?: return null
            val subscription = json.obj("subscription")?.str("status")?.takeIf { it.isNotEmpty() } ?: return null

            val hasNameField = "name" in accountObj
            val hasAvatarField = "avatarUrl" in accountObj
            val nameElem = accountObj["name"]
            val avatarElem = accountObj["avatarUrl"]
            val nameValid = nameElem == null || nameElem is JsonNull || (nameElem.primOrNull()?.isString == true)
            val avatarValid = avatarElem == null || avatarElem is JsonNull || (avatarElem.primOrNull()?.isString == true)
            if (!nameValid || !avatarValid) return null

            val name = accountObj.str("name")?.takeIf { it.isNotEmpty() }
            val avatarRaw = accountObj.str("avatarUrl")?.trim()?.takeIf { it.isNotEmpty() }
            val avatarUrl = avatarRaw?.let { resolveUrl(baseUrl, it) }
            val avatarUrlAuthoritative = hasAvatarField && (avatarRaw == null || avatarUrl != null)
            val relayGroups = parseRelayGroups(json)

            return AccountReading(
                account = SignedInAccount(
                    profile = AccountProfile(id = id, email = email, name = name, avatarUrl = avatarUrl),
                    subscription = subscription,
                    plan = parsePlan(json.obj("plan")),
                    usage = parseUsage(json.obj("usage")),
                    relayGroups = relayGroups,
                ),
                avatarUrlAuthoritative = avatarUrlAuthoritative,
                nameAuthoritative = hasNameField,
            )
        }

        internal fun parseRelayGroups(json: JsonElement?): List<RelayGroup>? {
            val obj = json as? JsonObject ?: return null
            val raw = obj["relayGroups"]
                ?: obj["relay_groups"]
                ?: obj.obj("account")?.get("relayGroups")
                ?: obj.obj("account")?.get("relay_groups")
                ?: obj.obj("subscription")?.get("relayGroups")
                ?: obj.obj("subscription")?.get("relay_groups")
            return Relay.parseRelayGroups(raw)?.takeIf { it.isNotEmpty() }
        }

        private fun resolveUrl(baseUrl: String, relative: String): String? = try {
            val resolved = URI(baseUrl.trimEnd('/') + "/").resolve(relative)
            val scheme = resolved.scheme?.lowercase()
            if ((scheme == "https" || scheme == "http") && !resolved.host.isNullOrEmpty() && resolved.rawUserInfo == null) {
                resolved.toString()
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }

        private fun nonNegativeCount(elem: JsonElement?): Long? {
            val prim = elem.primOrNull() ?: return null
            if (prim.isString) return null
            val value = prim.longOrNull ?: return null
            return if (value >= 0L) value else null
        }

        private fun parsePlan(obj: JsonObject?): AccountPlan? {
            if (obj == null) return null
            val id = obj.str("id")?.takeIf { it.isNotEmpty() } ?: return null
            val name = obj.str("name")?.takeIf { it.isNotEmpty() } ?: return null
            val rawDevices = obj["maxDevices"] ?: return null
            val devices: Int? = if (rawDevices is JsonNull) {
                null
            } else {
                nonNegativeCount(rawDevices)?.toInt() ?: return null
            }
            val storage = nonNegativeCount(obj["storageBytes"]) ?: return null
            return AccountPlan(id = id, name = name, maxDevices = devices, storageBytes = storage)
        }

        private fun parseUsage(obj: JsonObject?): AccountUsage? {
            if (obj == null) return null
            val devices = nonNegativeCount(obj["devices"]) ?: return null
            val storage = nonNegativeCount(obj["storageBytes"]) ?: return null
            return AccountUsage(devices = devices.toInt(), storageBytes = storage)
        }
    }
}

/** 账号下已登录的一台客户端设备（来自 `GET /api/v1/me/clients`）。 */
data class AccountClient(
    val id: String,
    val kind: Kind?,
    val name: String,
    val os: String,
    val version: String?,
    val lastUsedAtMs: Long?,
    val current: Boolean,
    val arch: String? = null,
) {
    enum class Kind(val rawValue: String) {
        DESKTOP("desktop"),
        DAEMON("daemon"),
        IOS("ios"),
        ANDROID("android"),
        HARMONYOS("harmonyos"),
        WEB("web");

        companion object {
            fun fromRawValue(value: String?): Kind? =
                entries.firstOrNull { it.rawValue == value }
        }
    }

    /** 是否为可配对的电脑端主机（桌面客户端或守护进程）。 */
    val isComputer: Boolean
        get() = kind == Kind.DESKTOP || kind == Kind.DAEMON

    companion object {
        fun fromJson(json: JsonElement?): AccountClient? {
            val id = json.str("id")?.takeIf { it.isNotEmpty() } ?: return null
            val name = json.str("name") ?: return null
            return AccountClient(
                id = id,
                kind = Kind.fromRawValue(json.str("kind")),
                name = name,
                os = json.str("os") ?: "",
                version = json.str("version")?.takeIf { it.isNotEmpty() },
                lastUsedAtMs = json.str("lastUsedAt")?.let { parseIso8601Ms(it) },
                current = json.bool("current") == true,
                arch = json.str("arch")?.takeIf { it.isNotEmpty() },
            )
        }

        private fun parseIso8601Ms(text: String): Long? = try {
            Instant.parse(text).toEpochMilli()
        } catch (_: Exception) {
            null
        }
    }
}

/** OAuth 2.0 PKCE 校验码对（RFC 7636 S256：43 字符随机 verifier 与 SHA-256 base64url challenge）。 */
data class PKCE(
    val verifier: String,
    val challenge: String,
) {
    companion object {
        /** 随机生成新的 PKCE 校验码对。 */
        fun generate(): PKCE = fromVerifier(randomToken(32))

        /** 根据指定 verifier 派生 S256 challenge。 */
        fun fromVerifier(verifier: String): PKCE {
            val challenge = Base64Url.encode(CryptoPrimitives.sha256(verifier.toByteArray(Charsets.UTF_8)))
            return PKCE(verifier = verifier, challenge = challenge)
        }
    }
}

/** 生成指定随机字节数的无填充 base64url 令牌（用于 state、PKCE verifier 等）。 */
fun randomToken(bytes: Int): String = Base64Url.encode(CryptoPrimitives.randomBytes(bytes))

/** Short-lived relay-only token (~1h TTL) without account management privileges. */
data class RelayToken(
    val token: String,
    val expiresAtMs: Long,
    val routes: List<WorkspaceGrant> = emptyList(),
    val mainLegs: Map<String, Int> = emptyMap(),
    /** Relay node groups entitled by this token (`official` and/or `community`); null defaults to `[COMMUNITY]`. */
    val relayGroups: List<RelayGroup>? = null,
) {
    /** Effective relay groups entitled by this token (defaults to community-only when omitted). */
    val effectiveRelayGroups: List<RelayGroup>
        get() = relayGroups?.takeIf { it.isNotEmpty() }
            ?: Relay.relayTokenGroups(token)
            ?: listOf(RelayGroup.COMMUNITY)
}

/** OAuth 令牌交换/刷新返回的访问令牌与轮换刷新令牌。 */
data class TokenSet(
    val accessToken: String,
    val refreshToken: String,
    val accessExpiresAtMs: Long,
)

/** 账号服务返回的结构化业务错误（携带稳定错误码、HTTP 状态码与可选 reason / 设备限额详情）。 */
class AccountServiceException(
    val code: String,
    override val message: String,
    val status: Int,
    val reason: String? = null,
    val devices: Int? = null,
    val maxDevices: Int? = null,
) : Exception(message)

/** 代签发 daemon 凭证的请求模式：`NEW` 严格校验设备额度，`EXISTING` 用于存量已配对设备平滑补登。 */
enum class DaemonDelegationMode(val rawValue: String) {
    NEW("new"),
    EXISTING("existing"),
}

/** daemon 随 Welcome 上报的客户端元数据，用于云端代签发独立设备凭证。 */
data class DaemonClientInfo(
    val name: String,
    val os: String,
    val arch: String,
    val version: String?,
    val user: String? = null,
) {
    /** 转为代签发接口所需的 `client_info` JSON 对象。 */
    fun toJson(): JsonObject {
        val entries = LinkedHashMap<String, JsonElement>()
        entries["kind"] = JsonPrimitive("daemon")
        entries["name"] = JsonPrimitive(name.trim().take(100).ifEmpty { "unknown" })
        entries["os"] = JsonPrimitive(os.trim().take(40).ifEmpty { "unknown" })
        entries["arch"] = JsonPrimitive(arch.trim().take(40).ifEmpty { "unknown" })
        entries["version"] = version?.take(40)?.let { JsonPrimitive(it) } ?: JsonNull
        val trimmedUser = user?.trim()?.take(40)
        if (!trimmedUser.isNullOrEmpty()) {
            entries["user"] = JsonPrimitive(trimmedUser)
        }
        return JsonObject(entries)
    }
}

/** 云端为 daemon 代签发的独立凭证与账号快照（`POST /api/v1/me/clients/daemon`）。 */
data class DelegatedDaemon(
    val familyId: String,
    val accessToken: String,
    val refreshToken: String,
    val accessExpiresAtMs: Long,
    val account: AccountProfile,
    val subscription: String,
)

/** 账号服务网络不可达或请求超时异常。 */
class AccountNetworkException(
    override val message: String,
    cause: Throwable? = null,
) : Exception(message, cause)

/** 当前未登录账号，无法调用需鉴权接口。 */
class AccountNotSignedInException : Exception("当前未登录 Kettu 账号")

/** 用户主动取消了网页登录流程。 */
class SignInCancelledException : Exception("用户取消了登录")

/**
 * 发送给 `PATCH /api/v1/me/clients/current` 的客户端元数据更新补丁（所有字段均为可选，仅发送规范化后非空的字段）。
 */
data class CurrentClientPatch(
    val name: String? = null,
    val version: String? = null,
    val os: String? = null,
    val arch: String? = null,
    val deviceId: String? = null,
)

/**
 * 客户端元数据字段规范化工具，严格对齐账号服务端 `PATCH /api/v1/me/clients/current` 校验约束：
 * - 去除首尾空白、控制字符与双向覆盖字符（BiDi override / isolate）；
 * - 按 UTF-16 代码单元截断且不拆分代理对（`name` 上限 64，`version`/`os`/`arch` 上限 40）；
 * - `deviceId` 需满足 16..64 位 ASCII 字母/数字/连字符/下划线。
 */
object AccountClientMetadata {
    const val MAX_PATCH_NAME: Int = 64
    const val MAX_FIELD: Int = 40

    private val DEVICE_ID_REGEX = Regex("^[A-Za-z0-9_-]{16,64}$")

    /** 规范化客户端展示名；剔除非法字符后若为空则返回 null。 */
    fun normalizeClientName(name: String?): String? = normalizeText(name, MAX_PATCH_NAME)

    /** 规范化短元数据字段（`version` / `os` / `arch`）；剔除非法字符后若为空则返回 null。 */
    fun normalizeClientField(value: String?): String? = normalizeText(value, MAX_FIELD)

    /** 校验并规范化安装级 `deviceId`；缺失或格式不合法时返回 null。 */
    fun normalizeDeviceId(value: String?): String? {
        val trimmed = value?.trim() ?: return null
        return trimmed.takeIf { DEVICE_ID_REGEX.matches(it) }
    }

    private fun isDisallowedCodePoint(cp: Int): Boolean =
        Character.getType(cp) == Character.CONTROL.toInt() ||
            cp in 0x202A..0x202E ||
            cp in 0x2066..0x2069

    private fun normalizeText(raw: String?, maxUtf16Length: Int): String? {
        val trimmed = raw?.trim() ?: return null
        if (trimmed.isEmpty()) return null
        val sb = StringBuilder(minOf(trimmed.length, maxUtf16Length))
        var i = 0
        while (i < trimmed.length) {
            val cp = trimmed.codePointAt(i)
            val charCount = Character.charCount(cp)
            i += charCount
            if (isDisallowedCodePoint(cp)) continue
            if (sb.length + charCount > maxUtf16Length) break
            sb.appendCodePoint(cp)
        }
        return sb.toString().trim().takeIf { it.isNotEmpty() }
    }
}

/**
 * 账号设备管理页面展示的本机客户端信息，按服务端字段长度限制自动裁剪。
 */
data class AccountClientInfo(
    val name: String,
    val os: String,
    val arch: String,
    val version: String?,
    val kind: String = "android",
) {
    val normalizedName: String = cut(name, 100)
    val normalizedOs: String = cut(os, 40)
    val normalizedArch: String = cut(arch, 40)
    val normalizedVersion: String? = version?.take(40)

    /** 序列化为网页授权参数 `client_info` 的 JSON 字符串。 */
    val json: String
        get() {
            val obj = jsonObjNullable(
                "kind" to kind,
                "name" to normalizedName,
                "os" to normalizedOs,
                "arch" to normalizedArch,
                "version" to normalizedVersion,
            )
            return KettuJson.encodeToString(JsonObject.serializer(), obj)
        }

    companion object {
        private fun cut(text: String, max: Int): String {
            val trimmed = text.trim().take(max)
            return trimmed.ifEmpty { "unknown" }
        }
    }
}
