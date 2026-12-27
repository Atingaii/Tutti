package sh.kettu.kit.account

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.SecretStore
import java.net.URI
import java.net.URLDecoder
import java.security.MessageDigest

/**
 * 持久化保存本机登录态（仅存 refreshToken 与最近拉取的账号档案，accessToken 只保存在内存中）。
 */
class AccountStore(
    private val store: SecretStore,
) {
    @Serializable
    internal data class Stored(
        val refreshToken: String,
        val account: SignedInAccount,
    )

    internal fun read(): Stored? {
        val raw = store.read(ITEM_KEY) ?: return null
        return KettuJson.decodeFromString(Stored.serializer(), raw.toString(Charsets.UTF_8))
    }

    internal fun write(stored: Stored) {
        val bytes = KettuJson.encodeToString(Stored.serializer(), stored).toByteArray(Charsets.UTF_8)
        store.write(bytes, ITEM_KEY)
    }

    internal fun remove() {
        store.delete(ITEM_KEY)
    }

    /** A browser sign-in waiting for its callback: its PKCE verifier and state. */
    @Serializable
    internal data class PendingSignIn(
        val verifier: String,
        val state: String,
    )

    internal fun readPending(): PendingSignIn? {
        val raw = store.read(PENDING_KEY) ?: return null
        return KettuJson.decodeFromString(PendingSignIn.serializer(), raw.toString(Charsets.UTF_8))
    }

    internal fun writePending(pending: PendingSignIn) {
        val bytes = KettuJson.encodeToString(PendingSignIn.serializer(), pending).toByteArray(Charsets.UTF_8)
        store.write(bytes, PENDING_KEY)
    }

    internal fun removePending() {
        store.delete(PENDING_KEY)
    }

    companion object {
        const val ITEM_KEY: String = "kettu-account"
        const val PENDING_KEY: String = "kettu-account-sign-in"
    }
}

/**
 * Kettu 账号状态管理器（对照 iOS `Account/KettuAccount.swift`）：
 * - 通过 PKCE 拉起浏览器登录并在回调后校验 `state`、换取令牌并拉取 `/api/v1/me`；
 * - 并发安全的单飞（single-flight）刷新机制，防止旧刷新令牌被重复使用触发家族吊销；
 * - 通过 [status] `StateFlow` 实时向 UI 与中继服务广播登录状态变更。
 */
class KettuAccount(
    private val service: AccountService,
    private val store: AccountStore,
    private val clientProvider: () -> AccountClientInfo,
    private val language: () -> String = { "en" },
    private val nowMs: () -> Long = System::currentTimeMillis,
    val workspace: TuttiWorkspace? = null,
) {
    /** 兼容静态 [AccountClientInfo] 构造入口。 */
    constructor(
        service: AccountService,
        store: AccountStore,
        client: AccountClientInfo,
        language: () -> String = { "en" },
        nowMs: () -> Long = System::currentTimeMillis,
    ) : this(
        service = service,
        store = store,
        clientProvider = { client },
        language = language,
        nowMs = nowMs,
    )

    private data class CachedAccess(val token: String, val expiresAtMs: Long)
    private class SignedOutMidflightException : Exception()

    /** 待同步或已同步到账号服务端的本机客户端元数据快照。 */
    private data class ClientMetadataTarget(
        val generation: Long,
        val accountId: String,
        val name: String,
        val version: String?,
        val os: String?,
        val arch: String?,
    )

    /** 最近一次由 `GET /api/v1/me/clients` 或 `PATCH /api/v1/me/clients/current` 观察到的服务端本机状态。 */
    private data class ReportedClientState(
        val generation: Long,
        val accountId: String,
        val name: String,
        val version: String?,
        val os: String?,
        val arch: String?,
    )

    private val mutex = Mutex()
    private val backgroundScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private var stored: AccountStore.Stored?
    private var access: CachedAccess? = null
    private var refreshing: CompletableDeferred<String>? = null
    /** 标记内存中已有较新的 refreshToken/档案但磁盘写盘曾经失败，需在后续操作中补写。 */
    private var dirtyStored: Boolean = false

    /** 每次切换账号、取消或登出递增，用于丢弃过期并发请求的返回结果。 */
    private var generation: Long = 0L

    /** State parameter of an active in-process browser sign-in, used to match callbacks before consuming them. */
    @Volatile
    private var activeSignInState: String? = null

    /** 客户端元数据同步去重与串行队列状态（对齐桌面端 `syncClientName()`）。 */
    private var syncedClientMetadata: ClientMetadataTarget? = null
    private var reportedClientState: ReportedClientState? = null
    private var desiredClientMetadata: ClientMetadataTarget? = null
    private var inFlightClientMetadata: ClientMetadataTarget? = null
    private var syncingClientMetadata: CompletableDeferred<Unit>? = null
    private var clientMetadataSyncUnsupportedGen: Long? = null
    private var clientMetadataSyncVersion: Long = 0L
    private var lastSyncedClient: AccountClient? = null

    private val _status: MutableStateFlow<AccountStatus>

    /** 当前账号状态流。 */
    val status: StateFlow<AccountStatus>
        get() = _status.asStateFlow()

    /** 兼容 iOS `statuses()` 语义的状态流。 */
    fun statuses(): Flow<AccountStatus> = status

    init {
        stored = try {
            store.read()
        } catch (_: Exception) {
            null
        }
        val initial = stored?.let { AccountStatus.SignedIn(it.account) } ?: AccountStatus.PlainSignedOut
        _status = MutableStateFlow(initial)
    }

    /** 构造指定语言下的官网路径（如 `/account/`、`/account/devices/`）。 */
    fun page(path: String): String {
        if (workspace == null) return service.page(path, language())
        val repo = "https://github.com/Atingaii/Tutti"
        return when (path) {
            "/download/", "/changelog/" -> "$repo/releases/latest"
            "/docs/", "/privacy/" -> if (language() == "zh-CN") "$repo/blob/main/README.zh-CN.md" else "$repo#readme"
            else -> TuttiWorkspace.ORIGIN
        }
    }

    /**
     * 执行完整网页 OAuth 2.0 PKCE 登录流程：
     * [openWeb] 负责拉起系统浏览器/Custom Tabs 并返回最终重定向回来的回调 URI 字符串；
     * 用户主动取消请抛出 [SignInCancelledException]。
     */
    suspend fun signIn(openWeb: suspend (url: String) -> String): AccountStatus {
        val (signingGen, pkce, state, signInUrl) = mutex.withLock {
            if (_status.value !is AccountStatus.SignedOut) return _status.value
            val p = PKCE.generate()
            val s = randomToken(24)
            generation += 1L
            val gen = generation
            activeSignInState = s
            setStatusLocked(AccountStatus.SigningIn)
            val url = service.signInUrl(challenge = p.challenge, state = s, client = clientProvider(), language = language())
            Quadruple(gen, p, s, url)
        }
        // Kept until its callback is read, so one that comes after Android ended the app still signs in.
        keepPending(AccountStore.PendingSignIn(verifier = pkce.verifier, state = state))

        val callbackUrl = try {
            openWeb(signInUrl)
        } catch (e: Throwable) {
            if (activeSignInState == state) activeSignInState = null
            // A caller that went away, as a page closed with its activity, leaves the callback to completeSignIn.
            if (e !is CancellationException) dropPending()
            return mutex.withLock {
                if (generation != signingGen) return@withLock _status.value
                if (e is SignInCancelledException || e is CancellationException) {
                    setStatusLocked(AccountStatus.PlainSignedOut)
                } else {
                    setStatusLocked(AccountStatus.SignedOut(reason = null, failure = SignInFailure.LOCAL))
                }
            }
        }
        if (activeSignInState == state) activeSignInState = null
        dropPending()
        return finishSignIn(signingGen, pkce.verifier, state, callbackUrl)
    }

    /** True when [rawUri] matches this account service's canonical OAuth redirect URI. */
    fun isCallbackAddress(rawUri: String): Boolean =
        Companion.isCallbackAddress(rawUri, service.redirectUri)

    /**
     * True when [rawUri] is a canonical OAuth callback whose `state` matches the in-process
     * browser sign-in currently waiting in [signIn].
     */
    fun matchesActiveSignIn(rawUri: String): Boolean {
        val expectedState = activeSignInState ?: return false
        return matchesExpectedCallback(rawUri, expectedState)
    }

    /**
     * Completes a sign-in whose callback came with no sign-in waiting for it, as after Android
     * ended the app while the browser was open, with the verifier and state kept when it started;
     * null when no such sign-in was started, the callback does not match the pending state, or
     * another sign-in is under way.
     */
    suspend fun completeSignIn(callbackUrl: String): AccountStatus? {
        if (workspace != null) return null
        if (!isCallbackAddress(callbackUrl)) return null
        val query = parseQueryParams(callbackUrl)
        val incomingState = query["state"]?.takeIf { it.isNotEmpty() } ?: return null
        if (query["code"].isNullOrEmpty() && query["error"].isNullOrEmpty()) return null

        val pending = withContext(Dispatchers.IO) { runCatching { store.readPending() }.getOrNull() } ?: return null
        if (!constantTimeEquals(incomingState, pending.state)) return null

        val signingGen = mutex.withLock {
            if (_status.value !is AccountStatus.SignedOut) return null
            generation += 1L
            setStatusLocked(AccountStatus.SigningIn)
            generation
        }
        dropPending()
        return finishSignIn(signingGen, pending.verifier, pending.state, callbackUrl)
    }

    private fun matchesExpectedCallback(rawUri: String, expectedState: String): Boolean {
        if (!isCallbackAddress(rawUri)) return false
        val query = parseQueryParams(rawUri)
        val incomingState = query["state"]?.takeIf { it.isNotEmpty() } ?: return false
        if (query["code"].isNullOrEmpty() && query["error"].isNullOrEmpty()) return false
        return constantTimeEquals(incomingState, expectedState)
    }

    private suspend fun keepPending(pending: AccountStore.PendingSignIn) {
        withContext(NonCancellable + Dispatchers.IO) { runCatching { store.writePending(pending) } }
    }

    private suspend fun dropPending() {
        withContext(NonCancellable + Dispatchers.IO) { runCatching { store.removePending() } }
    }

    private suspend fun finishSignIn(signingGen: Long, verifier: String, state: String, callbackUrl: String): AccountStatus {
        val query = parseQueryParams(callbackUrl)
        val callbackError = mutex.withLock<AccountStatus?> {
            if (generation != signingGen) return@withLock _status.value
            if (query["state"] != state) {
                return@withLock setStatusLocked(AccountStatus.SignedOut(reason = null, failure = SignInFailure.SERVICE))
            }
            when (query["error"]) {
                null -> null
                "access_denied" -> setStatusLocked(AccountStatus.PlainSignedOut)
                "device_limit" -> setStatusLocked(AccountStatus.SignedOut(reason = null, failure = SignInFailure.DEVICE_LIMIT))
                else -> setStatusLocked(AccountStatus.SignedOut(reason = null, failure = SignInFailure.SERVICE))
            }
        }
        if (callbackError != null) return callbackError

        val code = query["code"]?.takeIf { it.isNotEmpty() }
            ?: return mutex.withLock {
                if (generation != signingGen) _status.value
                else setStatusLocked(AccountStatus.SignedOut(reason = null, failure = SignInFailure.SERVICE))
            }

        var exchanged: TokenSet? = null
        return try {
            val tokens = service.exchangeCode(code, verifier)
            exchanged = tokens
            val reading = service.me(tokens.accessToken, language())
            mutex.withLock {
                if (generation != signingGen) throw SignedOutMidflightException()
                keepLocked(tokens, reading.account)
                _status.value
            }
        } catch (e: Throwable) {
            val refreshToRevoke = exchanged?.refreshToken
            if (refreshToRevoke != null) {
                backgroundScope.launch { runCatching { service.revoke(refreshToRevoke) } }
            }
            mutex.withLock {
                if (generation != signingGen) return@withLock _status.value
                if (e is SignedOutMidflightException || e is CancellationException) {
                    setStatusLocked(AccountStatus.PlainSignedOut)
                } else {
                    setStatusLocked(AccountStatus.SignedOut(reason = null, failure = SignInFailure.fromError(e)))
                }
            }
        }
    }

    /** 放弃进行中的登录流程，丢弃之后才到达的回调。 */
    suspend fun cancelSignIn() {
        mutex.withLock {
            if (_status.value !is AccountStatus.SigningIn) return
            generation += 1L
            activeSignInState = null
            setStatusLocked(AccountStatus.PlainSignedOut)
        }
        dropPending()
    }

    /** 登出当前账号：立即原子清空本地登录态并递增 generation，避免与并发刷新竞态导致登出失效；旧令牌与在途新令牌均异步吊销。 */
    private val directoryLock = Mutex()

    suspend fun loginWorkspace(register: Boolean, fields: Map<String, String>) =
        establishWorkspace { it.login(register, fields) }

    suspend fun completeSignIn(attempt: TuttiWorkspace.SignInAttempt, result: String) =
        establishWorkspace { it.completeSignIn(attempt, result) }

    private suspend fun establishWorkspace(
        acquire: suspend (TuttiWorkspace) -> Pair<String, kotlinx.serialization.json.JsonObject>,
    ) = withContext(Dispatchers.IO) {
        val api = requireNotNull(workspace)
        val start = mutex.withLock { generation }
        val (session, response) = acquire(api)
        try {
            // Older services bind the device and read the computer list in separate requests.
            val directory = if ("machines" in response) api.decodeDirectory(session, response)
                else api.directory(session, bind = true)
            mutex.withLock {
                if (start != generation) throw SignedOutMidflightException()
                api.apply(directory)
                keepLocked(TokenSet("", session, 0), directory.owner)
            }
        } catch (failure: Throwable) {
            withContext(NonCancellable) { runCatching { api.revoke(session) } }
            throw failure
        }
    }

    private suspend fun <T> withWorkspace(block: suspend (TuttiWorkspace, String) -> T): T {
        val (start, session) = mutex.withLock {
            generation to (stored?.refreshToken ?: throw AccountNotSignedInException())
        }
        try {
            val result = block(requireNotNull(workspace), session)
            mutex.withLock { if (start != generation) throw SignedOutMidflightException() }
            return result
        } catch (e: TuttiWorkspace.Failure) {
            if (e.status == 401) mutex.withLock {
                if (generation == start) {
                    forgetStateLocked(SignedOutReason.EXPIRED)
                    withContext(Dispatchers.IO) { store.remove() }
                }
            }
            throw e
        }
    }

    suspend fun bootstrapComputer(id: String, start: suspend (String, String) -> Unit) {
        withWorkspace { api, session -> api.bootstrap(session, id, start) }
        directory()
    }

    suspend fun revokeComputer(relayId: String, owner: String) {
        withWorkspace { api, session -> api.revokeMachine(session, relayId, owner) }
        directory()
    }

    suspend fun updateComputer(id: String) {
        withWorkspace { api, session -> api.update(session, id) }
        directory()
    }

    suspend fun enrollment(): String = withWorkspace { api, session -> api.enroll(session) }

    private suspend fun directory(): TuttiWorkspace.Directory = directoryLock.withLock {
        withContext(Dispatchers.IO) {
            withWorkspace { api, session ->
                val snapshot = api.directory(session, bind = false)
                mutex.withLock {
                    val current = stored ?: throw AccountNotSignedInException()
                    check(current.refreshToken == session && current.account.profile.id == snapshot.owner.profile.id)
                    api.apply(snapshot)
                }
                snapshot
            }
        }
    }

    suspend fun signOut() {
        val tokenToRevoke = mutex.withLock {
            if (_status.value is AccountStatus.SigningIn) {
                generation += 1L
                activeSignInState = null
                setStatusLocked(AccountStatus.PlainSignedOut)
                return
            }
            val currentToken = stored?.refreshToken
            // 立即递增 generation 并清空本地登录态：
            // 若此时有在途 refresh，它返回后检测到 refreshGen != generation 会自动 revoke 刚换出的新令牌，绝不覆盖登出态。
            generation += 1L
            stored = null
            access = null
            dirtyStored = false
            resetClientMetadataSyncLocked()
            setStatusLocked(AccountStatus.PlainSignedOut)
            currentToken
        }
        withContext(Dispatchers.IO) {
            runCatching { store.remove() }
        }
        if (tokenToRevoke != null) {
            runCatching { workspace?.revoke(tokenToRevoke) ?: service.revoke(tokenToRevoke) }
        }
    }

    /** 刷新并同步最新账号档案（`/api/v1/me`）；若登录态已被服务端结束则更新为对应的 `SignedOutReason`。 */
    suspend fun check(): AccountStatus {
        if (workspace != null) {
            try { directory() } catch (e: CancellationException) { throw e } catch (_: Exception) { }
            return _status.value
        }
        val checkingGen = mutex.withLock {
            if (stored == null || _status.value !is AccountStatus.SignedIn) return _status.value
            generation
        }
        return try {
            var token = accessTokenOrThrow(refused = null)
            val reading = try {
                service.me(token, language())
            } catch (e: AccountServiceException) {
                if (e.code == "invalid_token") {
                    token = accessTokenOrThrow(refused = token)
                    service.me(token, language())
                } else {
                    throw e
                }
            }
            val toPersist = mutex.withLock {
                val kept = stored
                if (checkingGen != generation || kept == null) return@withLock null
                val mergedAccount = mergeCheckedAccount(kept.account, reading)
                if (kept.account != mergedAccount) {
                    val updated = kept.copy(account = mergedAccount)
                    stored = updated
                    setStatusLocked(AccountStatus.SignedIn(mergedAccount))
                    updated
                } else if (dirtyStored) {
                    kept
                } else {
                    null
                }
            }
            if (toPersist != null) {
                val written = writeStoredWithRetry(toPersist)
                mutex.withLock {
                    if (checkingGen == generation && stored == toPersist) {
                        dirtyStored = !written
                    }
                }
            }
            val stillSameGen = mutex.withLock { checkingGen == generation && stored != null }
            if (stillSameGen) {
                syncClientMetadata()
            }
            _status.value
        } catch (e: Throwable) {
            handleError(e, expectedGen = checkingGen)
            _status.value
        }
    }

    /**
     * 获取账号下已登录客户端列表；若服务端返回的当前设备元数据（`name`/`version`/`os`/`arch`）
     * 与本机最新状态不一致，则自动触发去重同步并将更新后的本机条目反映到返回列表中。
     */
    suspend fun clients(): List<AccountClient> {
        if (workspace != null) {
            val snapshot = directory()
            return snapshot.machines.map { machine ->
                AccountClient(snapshot.ids.getValue(machine.relay!!.id), AccountClient.Kind.DAEMON,
                    machine.name, "linux", machine.version, null, false)
            }
        }
        val (startGen, accountId, startSyncVersion) = mutex.withLock {
            val kept = stored
            if (kept == null || _status.value !is AccountStatus.SignedIn) {
                throw AccountNotSignedInException()
            }
            Triple(generation, kept.account.profile.id, clientMetadataSyncVersion)
        }
        val list = authorized { token ->
            service.clients(token)
        }
        val info = runCatching { clientProvider() }.getOrNull()
        val shouldSync = mutex.withLock {
            if (generation != startGen || stored?.account?.profile?.id != accountId) {
                false
            } else {
                if (clientMetadataSyncVersion == startSyncVersion) {
                    val current = list.firstOrNull { it.current }
                    val reportedName = current?.let { AccountClientMetadata.normalizeClientName(it.name) }
                    if (current != null && reportedName != null) {
                        reportedClientState = ReportedClientState(
                            generation = startGen,
                            accountId = accountId,
                            name = reportedName,
                            version = AccountClientMetadata.normalizeClientField(current.version),
                            os = AccountClientMetadata.normalizeClientField(current.os),
                            arch = AccountClientMetadata.normalizeClientField(current.arch),
                        )
                    }
                }
                val target = resolveClientMetadataTarget(startGen, accountId, info, nameOverride = null)
                target != null &&
                    clientMetadataSyncUnsupportedGen != startGen &&
                    !isClientMetadataSyncedLocked(target)
            }
        }
        if (shouldSync) {
            syncClientMetadata()
            val updatedCurrent = mutex.withLock {
                if (generation == startGen && stored?.account?.profile?.id == accountId) {
                    lastSyncedClient
                } else {
                    null
                }
            }
            if (updatedCurrent != null) {
                return list.map { if (it.current) updatedCurrent else it }
            }
        }
        return list
    }

    /**
     * 将本机最新客户端元数据（`name`/`version`/`os`/`arch`）同步至 `PATCH /api/v1/me/clients/current`：
     * - 相同登录代内对一致的元数据快照去重，避免重复请求；
     * - 并发改名时按单飞队列串行收敛至最新目标快照；
     * - 旧版账号服务返回 404/405 时按登录代标记不支持并静默降级，网络异常同样静默降级。
     */
    suspend fun syncClientMetadata(nameOverride: String? = null) {
        if (workspace != null) return
        val (gen, accountId) = mutex.withLock {
            val kept = stored
            if (kept == null || _status.value !is AccountStatus.SignedIn) return
            if (clientMetadataSyncUnsupportedGen == generation) return
            generation to kept.account.profile.id
        }
        val info = runCatching { clientProvider() }.getOrNull()
        val target = resolveClientMetadataTarget(gen, accountId, info, nameOverride) ?: return

        val (waiter, shouldStartDrain) = mutex.withLock {
            if (
                stored == null ||
                _status.value !is AccountStatus.SignedIn ||
                generation != gen ||
                stored?.account?.profile?.id != accountId ||
                clientMetadataSyncUnsupportedGen == gen
            ) {
                return
            }
            if (isClientMetadataSyncedLocked(target)) return
            val existing = syncingClientMetadata
            if (existing != null) {
                if (!(desiredClientMetadata == null && inFlightClientMetadata == target)) {
                    desiredClientMetadata = target
                }
                existing to false
            } else {
                val created = CompletableDeferred<Unit>()
                desiredClientMetadata = target
                syncingClientMetadata = created
                created to true
            }
        }
        if (!shouldStartDrain) {
            waiter.await()
            return
        }
        drainClientMetadataSync(waiter)
    }

    private suspend fun drainClientMetadataSync(deferred: CompletableDeferred<Unit>) {
        try {
            while (true) {
                val target = mutex.withLock {
                    val next = desiredClientMetadata ?: return@withLock null
                    desiredClientMetadata = null
                    if (
                        stored == null ||
                        _status.value !is AccountStatus.SignedIn ||
                        generation != next.generation ||
                        stored?.account?.profile?.id != next.accountId ||
                        clientMetadataSyncUnsupportedGen == next.generation
                    ) {
                        return@withLock null
                    }
                    if (isClientMetadataSyncedLocked(next)) return@withLock null
                    inFlightClientMetadata = next
                    clientMetadataSyncVersion += 1L
                    next
                } ?: break

                try {
                    val updated = authorized { token ->
                        service.updateCurrentClient(
                            accessToken = token,
                            patch = CurrentClientPatch(
                                name = target.name,
                                version = target.version,
                                os = target.os,
                                arch = target.arch,
                            ),
                        )
                    }
                    mutex.withLock {
                        if (generation == target.generation && stored?.account?.profile?.id == target.accountId) {
                            syncedClientMetadata = target
                            reportedClientState = ReportedClientState(
                                generation = target.generation,
                                accountId = target.accountId,
                                name = target.name,
                                version = target.version,
                                os = target.os,
                                arch = target.arch,
                            )
                            if (updated != null) {
                                lastSyncedClient = updated
                            }
                        }
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: AccountNotSignedInException) {
                    break
                } catch (e: AccountServiceException) {
                    if (e.status == 404 || e.status == 405) {
                        mutex.withLock {
                            if (generation == target.generation) {
                                clientMetadataSyncUnsupportedGen = target.generation
                            }
                        }
                        break
                    }
                    // 其他服务端错误静默降级，保留未同步状态待后续重试
                } catch (_: Throwable) {
                    // 网络异常等静默降级，不中断主流程
                } finally {
                    withContext(NonCancellable) {
                        mutex.withLock {
                            if (inFlightClientMetadata == target) {
                                inFlightClientMetadata = null
                            }
                        }
                    }
                }
            }
        } finally {
            withContext(NonCancellable) {
                mutex.withLock {
                    if (syncingClientMetadata === deferred) {
                        syncingClientMetadata = null
                    }
                }
                deferred.complete(Unit)
            }
        }
    }

    private fun resolveClientMetadataTarget(
        generation: Long,
        accountId: String,
        info: AccountClientInfo?,
        nameOverride: String?,
    ): ClientMetadataTarget? {
        val name = AccountClientMetadata.normalizeClientName(nameOverride ?: info?.name) ?: return null
        return ClientMetadataTarget(
            generation = generation,
            accountId = accountId,
            name = name,
            version = AccountClientMetadata.normalizeClientField(info?.version),
            os = AccountClientMetadata.normalizeClientField(info?.os),
            arch = AccountClientMetadata.normalizeClientField(info?.arch),
        )
    }

    private fun isClientMetadataSyncedLocked(target: ClientMetadataTarget): Boolean {
        if (syncedClientMetadata == target) return true
        val reported = reportedClientState ?: return false
        if (reported.generation != target.generation || reported.accountId != target.accountId) {
            return false
        }
        if (reported.name != target.name) return false
        if (target.version != null && reported.version != target.version) return false
        if (target.os != null && reported.os != target.os) return false
        if (target.arch != null && reported.arch != target.arch) return false
        return true
    }

    private fun resetClientMetadataSyncLocked() {
        syncedClientMetadata = null
        reportedClientState = null
        desiredClientMetadata = null
        inFlightClientMetadata = null
        clientMetadataSyncUnsupportedGen = null
        lastSyncedClient = null
        clientMetadataSyncVersion += 1L
    }

    /** 下线账号下的某个客户端。 */
    suspend fun signOutClient(id: String) = authorized { token ->
        service.signOutClient(id, token)
    }

    /** 获取短期中继令牌；当 `/api/v1/me` 未返回 `relayGroups` 时将令牌中的分组权限同步回已登录账号。 */
    suspend fun relayToken(): RelayToken {
        if (workspace != null) return withWorkspace { api, session -> api.grant(session) }
        val startGen = mutex.withLock { generation }
        val result = authorized { token ->
            service.relayToken(token)
        }
        val tokenGroups = result.relayGroups?.takeIf { it.isNotEmpty() }
            ?: Relay.relayTokenGroups(result.token)?.takeIf { it.isNotEmpty() }
        if (tokenGroups != null) {
            val toPersist = mutex.withLock {
                val kept = stored
                if (startGen != generation || kept == null) return@withLock null
                if (kept.account.relayGroups == null) {
                    val updatedAccount = kept.account.copy(relayGroups = tokenGroups)
                    val updated = kept.copy(account = updatedAccount)
                    stored = updated
                    setStatusLocked(AccountStatus.SignedIn(updatedAccount))
                    updated
                } else {
                    null
                }
            }
            if (toPersist != null) {
                val written = writeStoredWithRetry(toPersist)
                mutex.withLock {
                    if (startGen == generation && stored == toPersist) {
                        dirtyStored = !written
                    }
                }
            }
        }
        return result
    }

    /** 以当前登录账号的身份为一台未登录的 daemon 代签发独立凭证。 */
    suspend fun delegateDaemon(
        info: DaemonClientInfo,
        mode: DaemonDelegationMode = DaemonDelegationMode.NEW,
    ): DelegatedDaemon = authorized { token ->
        service.delegateDaemon(token, info, mode, language())
    }

    /** 撤销已代签发但未成功挂载的 daemon 凭证，立即归还设备额度。 */
    suspend fun revokeDaemon(refreshToken: String) {
        service.revokeDaemon(refreshToken)
    }

    /** 提交问题诊断报告并返回报告编号（如 `KR-XXXXXX`）。 */
    suspend fun submitReport(
        bundle: ByteArray,
        description: String,
        version: String,
        platform: String,
    ): String = authorized { token ->
        service.submitReport(token, bundle, description, version, platform)
    }

    /**
     * 获取当前有效的访问令牌；若已过期或与 [refused] 相同则串行刷新。
     * 未登录或网络失败返回 null；若服务端吊销了登录态则自动登出。
     */
    suspend fun accessToken(refused: String? = null): String? {
        val startGen = mutex.withLock {
            if (stored == null || _status.value !is AccountStatus.SignedIn) return null
            generation
        }
        return try {
            accessTokenOrThrow(refused)
        } catch (e: Throwable) {
            handleError(e, expectedGen = startGen)
            null
        }
    }

    private suspend fun <T> authorized(block: suspend (accessToken: String) -> T): T {
        val startGen = mutex.withLock {
            if (stored == null || _status.value !is AccountStatus.SignedIn) throw AccountNotSignedInException()
            generation
        }
        return try {
            val token = accessTokenOrThrow(refused = null)
            try {
                block(token)
            } catch (e: AccountServiceException) {
                // `/api/v1/me` rejects expired bearer tokens with `invalid_token`, while
                // `/api/v1/reports` (via `requireBearer`) rejects them with `unauthorized`.
                if (e.code == "invalid_token" || e.code == "unauthorized") {
                    block(accessTokenOrThrow(refused = token))
                } else {
                    throw e
                }
            }
        } catch (_: SignedOutMidflightException) {
            throw AccountNotSignedInException()
        } catch (e: Throwable) {
            handleError(e, expectedGen = startGen)
            throw e
        }
    }

    private suspend fun accessTokenOrThrow(refused: String?): String {
        if (workspace != null) throw AccountNotSignedInException()
        val deferred: CompletableDeferred<String> = mutex.withLock {
            val current = access
            if (current != null && current.token != refused && current.expiresAtMs > nowMs()) {
                return current.token
            }
            val inFlight = refreshing
            if (inFlight != null) {
                inFlight
            } else {
                val rt = stored?.refreshToken ?: throw SignedOutMidflightException()
                val refreshGen = generation
                val created = CompletableDeferred<String>()
                refreshing = created
                // 必须在独立的 backgroundScope 中执行 Refresh Token 轮转：
                // OAuth 刷新令牌为单次使用，若直接跑在调用方协程（如 UI LaunchedEffect 或重连任务），
                // 用户按返回键/切后台取消调用方协程会导致新 refreshToken 未落盘而旧 token 已在服务端作废，
                // 下次打开立刻触发 refresh_token_reused 吊销整个登录态。
                backgroundScope.launch {
                    try {
                        val tokens = service.refresh(rt)
                        val newAccess = withContext(NonCancellable) {
                            mutex.withLock {
                                val kept = stored
                                if (refreshGen != generation || kept == null) {
                                    backgroundScope.launch { runCatching { service.revoke(tokens.refreshToken) } }
                                    throw SignedOutMidflightException()
                                }
                                val updated = kept.copy(refreshToken = tokens.refreshToken)
                                stored = updated
                                access = CachedAccess(tokens.accessToken, tokens.accessExpiresAtMs)
                                val written = writeStoredWithRetry(updated)
                                dirtyStored = !written
                                tokens.accessToken
                            }
                        }
                        created.complete(newAccess)
                    } catch (e: Throwable) {
                        created.completeExceptionally(e)
                    } finally {
                        withContext(NonCancellable) {
                            mutex.withLock {
                                if (refreshing === created) refreshing = null
                            }
                        }
                    }
                }
                created
            }
        }
        return deferred.await()
    }

    /** 在 IO 线程持久化账号刷新令牌，遇到底层密钥库瞬态抖动时短重试最多 3 次，返回是否成功落盘。 */
    private suspend fun writeStoredWithRetry(updated: AccountStore.Stored): Boolean =
        withContext(Dispatchers.IO) {
            for (attempt in 0 until 3) {
                try {
                    store.write(updated)
                    return@withContext true
                } catch (_: Throwable) {
                    if (attempt < 2) delay(50L * (attempt + 1))
                }
            }
            false
        }

    private fun mergeCheckedAccount(previous: SignedInAccount, reading: AccountReading): SignedInAccount {
        val incoming = reading.account
        if (previous.profile.id != incoming.profile.id) return incoming
        val mergedProfile = incoming.profile.copy(
            name = if (reading.nameAuthoritative) incoming.profile.name else previous.profile.name,
            avatarUrl = if (reading.avatarUrlAuthoritative) incoming.profile.avatarUrl else previous.profile.avatarUrl,
        )
        return if (mergedProfile == incoming.profile) incoming else incoming.copy(profile = mergedProfile)
    }

    private fun keepLocked(tokens: TokenSet, account: SignedInAccount) {
        val kept = AccountStore.Stored(refreshToken = tokens.refreshToken, account = account)
        store.write(kept)
        generation += 1L
        stored = kept
        dirtyStored = false
        access = CachedAccess(tokens.accessToken, tokens.accessExpiresAtMs)
        resetClientMetadataSyncLocked()
        setStatusLocked(AccountStatus.SignedIn(account))
    }

    /** 仅在错误对应当前 generation 时执行登出，防止旧请求迟到错误误踢刚登录的新账号。 */
    private suspend fun handleError(error: Throwable, expectedGen: Long) {
        val serviceErr = error as? AccountServiceException ?: return
        val shouldRemove = mutex.withLock {
            if (expectedGen != generation) return@withLock false
            when (serviceErr.code) {
                "invalid_grant" -> {
                    forgetStateLocked(SignedOutReason.fromServiceReason(serviceErr.reason))
                    true
                }
                "account_disabled" -> {
                    forgetStateLocked(SignedOutReason.DISABLED)
                    true
                }
                "invalid_token" -> {
                    forgetStateLocked(SignedOutReason.INVALID)
                    true
                }
                else -> false
            }
        }
        if (shouldRemove) {
            withContext(Dispatchers.IO) {
                runCatching { store.remove() }
            }
        }
    }

    private fun forgetStateLocked(reason: SignedOutReason?) {
        workspace?.clear()
        generation += 1L
        stored = null
        access = null
        dirtyStored = false
        resetClientMetadataSyncLocked()
        setStatusLocked(AccountStatus.SignedOut(reason = reason, failure = null))
    }

    private fun setStatusLocked(next: AccountStatus): AccountStatus {
        if (_status.value != next) {
            _status.value = next
        }
        return _status.value
    }

    private data class Quadruple<A, B, C, D>(val first: A, val second: B, val third: C, val fourth: D)

    companion object {
        /**
         * Returns true only when [rawUri] has the exact scheme, authority, and path of
         * [expectedRedirectUri] (defaulting to [AccountService.DEFAULT_REDIRECT_URI]).
         */
        fun isCallbackAddress(
            rawUri: String,
            expectedRedirectUri: String = AccountService.DEFAULT_REDIRECT_URI,
        ): Boolean {
            val trimmed = rawUri.trim()
            if (trimmed.isEmpty() || trimmed.any { it.code <= 0x1F || it.code == 0x7F }) return false
            val incoming = runCatching { URI(trimmed) }.getOrNull() ?: return false
            val expected = runCatching { URI(expectedRedirectUri.trim()) }.getOrNull() ?: return false
            val incomingScheme = incoming.scheme ?: return false
            val expectedScheme = expected.scheme ?: return false
            if (!incomingScheme.equals(expectedScheme, ignoreCase = true)) return false
            val incomingAuth = incoming.rawAuthority.orEmpty()
            val expectedAuth = expected.rawAuthority.orEmpty()
            if (!incomingAuth.equals(expectedAuth, ignoreCase = true)) return false
            val incomingPath = incoming.rawPath.orEmpty().trimEnd('/')
            val expectedPath = expected.rawPath.orEmpty().trimEnd('/')
            return incomingPath == expectedPath
        }

        private fun constantTimeEquals(a: String, b: String): Boolean =
            MessageDigest.isEqual(a.toByteArray(Charsets.UTF_8), b.toByteArray(Charsets.UTF_8))

        internal fun parseQueryParams(url: String): Map<String, String> {
            val rawQuery = try {
                URI(url).rawQuery
            } catch (_: Exception) {
                url.substringAfter('?', "").substringBefore('#').takeIf { it.isNotEmpty() }
            } ?: return emptyMap()
            val out = LinkedHashMap<String, String>()
            for (part in rawQuery.split('&')) {
                if (part.isEmpty()) continue
                val eq = part.indexOf('=')
                val rawKey = if (eq >= 0) part.substring(0, eq) else part
                val rawVal = if (eq >= 0) part.substring(eq + 1) else ""
                val key = runCatching { URLDecoder.decode(rawKey.replace("+", "%20"), Charsets.UTF_8.name()) }.getOrNull() ?: continue
                val value = runCatching { URLDecoder.decode(rawVal.replace("+", "%20"), Charsets.UTF_8.name()) }.getOrNull() ?: ""
                if (key !in out) {
                    out[key] = value
                }
            }
            return out
        }
    }
}
