package sh.kettu.kit.account

import java.io.IOException
import java.util.Base64
import java.util.concurrent.TimeUnit
import okhttp3.Cookie
import okhttp3.RequestBody
import okio.BufferedSink
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import sh.kettu.kit.remote.DeviceKeyStore
import sh.kettu.kit.remote.HostRelay
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.KnownHostStore

/** The account cookie stays in the encrypted account store. Only relay grants leave this client. */
class TuttiWorkspace(
    private val device: DeviceKeyStore,
    private val hosts: KnownHostStore,
    private val version: String? = null,
) {
    companion object {
        const val ORIGIN = "https://tutti.sparkon.cn"
        private const val COOKIE = "__Host-tutti-workspace"
    }

    class Failure(val status: Int, val reason: String) : IOException(reason)
    data class Update(val machineId: String, val revision: Long?, val target: Long, val migration: Boolean, val state: String, val waiting: String? = null)
    internal data class Directory(
        val owner: SignedInAccount,
        val machines: List<KnownHost>,
        val ids: Map<String, String>,
        val updates: Map<String, Update>,
    )
    private val reports = kotlinx.coroutines.flow.MutableStateFlow<Map<String, Update>>(emptyMap())
    val updates: kotlinx.coroutines.flow.StateFlow<Map<String, Update>> = reports

    internal fun clear() { reports.value = emptyMap() }

    internal suspend fun revokeMachine(session: String, relayId: String, owner: String) {
        val snapshot = directory(session, bind = false)
        check(snapshot.owner.profile.id == owner)
        val id = snapshot.ids[relayId] ?: return
        require(id.matches(Regex("[a-f0-9-]{36}")))
        request("machines/$id", session, emptyMap(), "DELETE")
    }

    internal suspend fun update(session: String, id: String) {
        request("update-computer", session, mapOf("id" to id))
    }

    internal suspend fun bootstrap(session: String, id: String, start: suspend (String, String) -> Unit) {
        val reply = request("update-computer", session, mapOf("id" to id, "legacy" to "terminal"))
        val job = reply["job"]?.jsonPrimitive?.content ?: return
        try {
            start(reply.getValue("origin").jsonPrimitive.content, reply.getValue("key").jsonPrimitive.content)
        } catch (failure: Throwable) {
            withContext(kotlinx.coroutines.NonCancellable) {
                runCatching { request("update-computer", session, mapOf("id" to id, "failed" to job)) }
            }
            throw failure
        }
    }

    private val http = OkHttpClient.Builder()
        .followRedirects(false).followSslRedirects(false)
        .connectTimeout(6, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .callTimeout(30, TimeUnit.SECONDS)
        .retryOnConnectionFailure(true)
        .build()

    fun evictConnections() = http.connectionPool.evictAll()

    // Try the next route if connecting fails, but never replay a submitted password or code.
    private class SingleUse(private val delegate: RequestBody) : RequestBody() {
        override fun contentType() = delegate.contentType()
        override fun contentLength() = delegate.contentLength()
        override fun isOneShot() = true
        override fun writeTo(sink: BufferedSink) = delegate.writeTo(sink)
    }

    private suspend fun request(
        path: String,
        session: String? = null,
        fields: Map<String, String>? = null,
        method: String = "POST",
        onCookie: ((String) -> Unit)? = null,
    ): JsonObject = withContext(Dispatchers.IO) {
        val req = Request.Builder().url(ORIGIN + "/api/workspace" + if (path.isEmpty()) "" else "/$path")
            .header("Accept", "application/json")
            .header("Origin", ORIGIN)
            .header("User-Agent", "Tutti/1 (Android Mobile)")
        if (path.isEmpty() && version != null) {
            req.header("X-Tutti-Client", "android").header("X-Tutti-Version", version)
        }
        if (session != null) {
            val (id, cookie) = session.split(':', limit = 2)
            require(id.matches(Regex("[A-Za-z0-9_-]{1,64}")) && cookie.matches(Regex("[A-Za-z0-9_-]{43}")))
            req.header("Cookie", "$COOKIE=$cookie").header("X-Tutti-Session", id)
        }
        if (fields != null) {
            val json = buildJsonObject { fields.forEach { (name, value) -> put(name, value) } }
            val payload = json.toString().toRequestBody("application/json".toMediaType())
            req.method(method, if (path == "relay-token") payload else SingleUse(payload))
        }
        val call = http.newCall(req.build())
        if (path == "relay-token") call.timeout().timeout(8, TimeUnit.SECONDS)
        call.execute().use { response ->
            val body = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                val code = runCatching { Json.parseToJsonElement(body).jsonObject["error"]?.jsonPrimitive?.content }.getOrNull()
                throw Failure(response.code, code ?: "unavailable")
            }
            val result = runCatching { Json.parseToJsonElement(body).jsonObject }
                .getOrElse { throw Failure(response.code, "invalid_response") }
            if (onCookie != null) {
                val cookie = Cookie.parseAll(req.build().url, response.headers)
                    .singleOrNull { it.name == COOKIE && it.secure && it.httpOnly && it.hostOnly && it.path == "/" }
                    ?.value ?: throw Failure(response.code, "missing_session")
                val id = result["sessionId"]?.jsonPrimitive?.contentOrNull
                if (id == null || !id.matches(Regex("[A-Za-z0-9_-]{1,64}")) ||
                    !cookie.matches(Regex("[A-Za-z0-9_-]{43}"))) throw Failure(response.code, "invalid_session")
                onCookie("$id:$cookie")
            }
            result
        }
    }

    suspend fun sendCode(email: String, reset: Boolean, language: String): String {
        val purpose = if (reset) "reset" else "signup"
        val ticket = request("mobile-ticket", fields = mapOf("email" to email, "purpose" to purpose))
        return request(if (reset) "reset-code" else "registration-code",
            fields = mapOf("email" to email, "language" to language, "mobileTicket" to ticket.getValue("ticket").jsonPrimitive.content)
        ).getValue("challengeId").jsonPrimitive.content
    }

    suspend fun reset(fields: Map<String, String>) {
        request("reset-password", fields = fields)
    }

    private fun devicePublicKey(): String = try {
        Base64.getUrlEncoder().withoutPadding().encodeToString(device.key().publicKey)
    } catch (e: Exception) {
        throw Failure(0, "device_storage")
    }

    class SignInAttempt internal constructor(
        val url: String, val nonce: String, val clientId: String,
        internal val state: String, internal val verifier: String,
    )

    suspend fun beginSignIn(provider: String, native: Boolean): SignInAttempt {
        require(provider in setOf("google", "github") && (!native || provider == "google"))
        val encoder = Base64.getUrlEncoder().withoutPadding()
        val verifier = encoder.encodeToString(ByteArray(32).also { java.security.SecureRandom().nextBytes(it) })
        val challenge = encoder.encodeToString(java.security.MessageDigest.getInstance("SHA-256")
            .digest(verifier.toByteArray(Charsets.US_ASCII)))
        val data = request("oauth/start", fields = mapOf(
            "action" to "login", "provider" to provider, "challenge" to challenge,
            "client" to if (native) "android" else "app",
        ))
        val state = data.getValue("state").jsonPrimitive.content
        if (native) return SignInAttempt("", data.getValue("nonce").jsonPrimitive.content,
            data.getValue("clientId").jsonPrimitive.content, state, verifier)
        val url = data.getValue("url").jsonPrimitive.content
        val prefix = if (provider == "github") "https://github.com/login/oauth/authorize?"
            else "https://accounts.google.com/o/oauth2/v2/auth?"
        require(url.startsWith(prefix) && url.contains("state=$state") && url.contains("code_challenge=$challenge"))
        return SignInAttempt(url, "", "", state, verifier)
    }

    internal suspend fun completeSignIn(attempt: SignInAttempt, result: String): Pair<String, JsonObject> {
        val fields = if (attempt.url.isEmpty()) mapOf("ticket" to attempt.state, "idToken" to result)
            else mapOf("ticket" to result.trim().uppercase())
        var session = ""
        val response = request("oauth/finish", fields = fields + mapOf(
            "verifier" to attempt.verifier, "deviceKey" to devicePublicKey(),
        )) { session = it }
        return session to response
    }

    internal suspend fun login(register: Boolean, fields: Map<String, String>): Pair<String, JsonObject> {
        var session = ""
        val response = request(
            if (register) "register" else "login",
            fields = fields + ("deviceKey" to devicePublicKey()),
        ) { session = it }
        return session to response
    }

    internal suspend fun revoke(session: String) {
        request("logout", session, emptyMap())
    }

    internal suspend fun grant(session: String): RelayToken {
        val result = request("relay-token", session, emptyMap())
        return RelayToken(
            result.getValue("token").jsonPrimitive.content,
            result.getValue("expiresAt").jsonPrimitive.long,
            WorkspaceGrant.parse(result["relays"]),
            WorkspaceGrant.legs(result["mainLegs"]),
        )
    }

    internal suspend fun enroll(session: String): String {
        val result = request("enrollments", session, emptyMap())
        return result.getValue("token").jsonPrimitive.content
    }

    internal suspend fun directory(session: String, bind: Boolean): Directory {
        if (bind) {
            request("device-key", session, mapOf("key" to devicePublicKey()), "PUT")
        }
        return decodeDirectory(session, request("", session))
    }

    internal fun decodeDirectory(session: String, result: JsonObject): Directory {
        check(result.getValue("sessionId").jsonPrimitive.content == session.substringBefore(':'))
        val profile = result.getValue("account").jsonObject
        val owner = AccountProfile(
            id = profile.getValue("id").jsonPrimitive.content,
            email = profile.getValue("email").jsonPrimitive.content,
            name = profile["name"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }
                ?: profile["username"]?.jsonPrimitive?.contentOrNull,
            avatarUrl = profile["avatarUrl"]?.jsonPrimitive?.contentOrNull?.takeIf {
                it.length <= 7200 && it.startsWith("data:image/jpeg;base64,")
            },
        )
        val ids = mutableMapOf<String, String>()
        val updates = mutableMapOf<String, Update>()
        val machines = result.getValue("machines").jsonArray.map { item ->
            val row = item.jsonObject
            val relayId = row.getValue("relayId").jsonPrimitive.content
            val key = Base64.getUrlDecoder().decode(row.getValue("hostKey").jsonPrimitive.content)
            require(key.size == 32 && relayId.matches(Regex("[a-z2-7]{26}")))
            val id = row.getValue("id").jsonPrimitive.content
            ids[relayId] = id
            val report = (result["updates"] as? JsonObject)?.get(id) as? JsonObject
            if (report != null) {
                updates[relayId] = Update(id, report["revision"]?.jsonPrimitive?.longOrNull,
                    report.getValue("target").jsonPrimitive.long,
                    report.getValue("migration").jsonPrimitive.boolean,
                    report.getValue("state").jsonPrimitive.content, report["waiting"]?.jsonPrimitive?.contentOrNull)
            }
            KnownHost(name = row.getValue("name").jsonPrimitive.content, publicKey = key,
                platform = "linux", relay = HostRelay(relayId, listOf(ORIGIN)), accountId = owner.id)
        }
        return Directory(SignedInAccount(owner, "none"), machines, ids, updates)
    }

    internal fun apply(directory: Directory) {
        reports.value = directory.updates
        hosts.syncWorkspace(directory.owner.profile.id, directory.machines)
    }
}
