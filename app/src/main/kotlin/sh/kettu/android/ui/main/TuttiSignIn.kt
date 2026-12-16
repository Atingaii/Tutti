package cn.sparkon.tutti.ui.main

import androidx.browser.customtabs.CustomTabsIntent
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.NoCredentialException
import androidx.core.net.toUri
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import android.content.ClipData
import android.content.ClipboardManager
import android.os.PersistableBundle
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.R
import cn.sparkon.tutti.system.AppUpdateState
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.KettuStrings
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import sh.kettu.kit.account.TuttiWorkspace

private enum class Mode { Login, Register, Reset }

private fun tr(en: String, zh: String) = if (KettuStrings.isChinese()) zh else en

@Composable
private fun WorkspaceForm(content: @Composable ColumnScope.() -> Unit) {
    Surface(Modifier.fillMaxSize()) {
        Box(Modifier.safeDrawingPadding().imePadding().verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) {
            Column(
                Modifier.widthIn(max = 440.dp).fillMaxWidth().padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                content = content,
            )
        }
    }
}

@Composable
internal fun TuttiSignIn(app: AppModel) {
    val scope = rememberCoroutineScope()
    val api = requireNotNull(app.account.workspace)
    val context = LocalContext.current
    var attempt by remember { mutableStateOf<TuttiWorkspace.SignInAttempt?>(null) }
    var receipt by remember { mutableStateOf("") }
    suspend fun browser(provider: String) {
        val next = api.beginSignIn(provider, false)
        CustomTabsIntent.Builder().build().launchUrl(context, next.url.toUri())
        receipt = ""
        attempt = next
    }
    var mode by remember { mutableStateOf(Mode.Login) }
    val login = mode == Mode.Login
    val reset = mode == Mode.Reset
    var email by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember(mode) { mutableStateOf("") }
    var code by remember(mode, email) { mutableStateOf("") }
    var challenge by remember(mode, email) { mutableStateOf("") }
    var seconds by remember(mode) { mutableIntStateOf(0) }
    var pending by remember { mutableStateOf(false) }
    var feedback by remember { mutableStateOf("") }
    LaunchedEffect(seconds) {
        if (seconds > 0) { delay(1000); seconds-- }
    }
    fun submit(action: suspend () -> Unit) {
        if (pending) return
        pending = true
        feedback = ""
        scope.launch {
            try {
                action()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (e: Exception) {
                val failure = e as? TuttiWorkspace.Failure
                feedback = when {
                    failure?.reason == "link_required" -> tr("Sign in with your password and link in Tutti Web settings.", "请先用密码登录，在网页端账号设置中绑定。")
                    failure?.reason == "registration_required" -> tr("Register or link this identity on Tutti Web first.", "请在 Tutti 网页端先注册或绑定此账号。")
                    failure?.reason == "oauth_expired" -> tr("Invalid or expired code. Try again.", "授权码无效或已过期，请重新登录。")
                    failure?.reason == "oauth_failed" -> tr("Sign-in failed. Try the browser.", "授权失败，请尝试浏览器登录。")
                    failure?.reason == "device_storage" || e is java.security.GeneralSecurityException ->
                        tr("Cannot access the secure storage on this phone.", "无法访问手机安全存储，请解锁设备后重试。")
                    failure?.reason in listOf("missing_session", "invalid_session", "invalid_response") ->
                        tr("Invalid sign-in response. Check your network or proxy.", "登录响应不完整，请检查网络或代理。")
                    failure?.reason == "device_limit" ->
                        tr("Sign out on another device first.", "已达到登录设备上限，请先在其他设备退出。")
                    failure?.status == 429 -> tr("Try again later.", "请求频繁，请稍后再试。")
                    failure?.status == 409 -> tr("Name or email already used.", "用户名或邮箱已被使用。")
                    failure?.status == 403 -> tr("Network access denied. Try a different network.", "网络访问被拒绝，请尝试更换网络。")
                    failure?.status == 400 || failure?.status == 401 ->
                        if (login) tr("Check your username or email and password.", "请检查用户名、邮箱或密码。")
                        else tr("Check your details or request a new code.", "请检查填写的信息或重新获取验证码。")
                    failure != null -> tr("Service error (HTTP ${failure.status}).", "服务异常（HTTP ${failure.status}）。")
                    e is java.net.UnknownHostException -> tr("Cannot resolve tutti.sparkon.cn.", "无法解析 tutti.sparkon.cn，请检查 DNS。")
                    e is javax.net.ssl.SSLException -> tr("Secure connection failed. Check the phone clock.", "安全连接失败，请检查手机时间和网络。")
                    e is java.io.InterruptedIOException -> tr("Request timed out.", "连接超时，请检查网络后重试。")
                    e is java.io.IOException -> tr("Network or storage unavailable.", "网络或本机存储不可用，请重试。")
                    else -> tr("Could not read the account. Check for updates.", "读取账号失败，请检查应用更新。")
                }
            } finally {
                pending = false
            }
        }
    }
    val label = when (mode) {
        Mode.Login -> tr("Sign in", "登录")
        Mode.Register -> tr("Create account", "注册")
        Mode.Reset -> tr("Reset password", "重置密码")
    }
    WorkspaceForm {
        Image(painterResource(R.drawable.app_icon_preview_kettu), null, Modifier.size(60.dp))
        Text("Tutti", style = MaterialTheme.typography.headlineLarge)
        Text(if (login) tr("Use your Tutti web account", "使用与网页版相同的账号登录") else label)
        if (mode == Mode.Register) {
            OutlinedTextField(username, { username = it }, Modifier.fillMaxWidth(), singleLine = true,
                enabled = !pending, label = { Text(tr("Username (optional)", "用户名（可选）")) })
        }
        OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), singleLine = true, enabled = !pending,
            label = { Text(if (login) tr("Username or email", "用户名或邮箱") else tr("Email", "电子邮箱")) },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email))
        if (!login) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(code, { code = it.filter(Char::isDigit).take(6) }, Modifier.weight(1f),
                    singleLine = true, enabled = !pending, label = { Text(tr("Code", "验证码")) },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                TextButton(enabled = !pending && seconds == 0 && email.contains('@'), onClick = {
                    submit {
                        challenge = api.sendCode(email.trim(), reset, if (KettuStrings.isChinese()) "zh-CN" else "en")
                        code = ""
                        seconds = 60
                        feedback = tr("Check your inbox for a code.", "请查收邮箱验证码。")
                    }
                }) { Text(if (seconds > 0) "${seconds}s" else tr("Send code", "发送验证码")) }
            }
        }
        OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), singleLine = true, enabled = !pending,
            label = { Text(if (login) tr("Password", "密码") else tr("Password (8+ characters)", "密码（至少 8 位）")) },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            visualTransformation = PasswordVisualTransformation())
        if (feedback.isNotEmpty()) Text(feedback, style = MaterialTheme.typography.bodyMedium)
        Button(modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            enabled = !pending && email.isNotBlank() && password.length >= 8 && (login || (challenge.isNotEmpty() && code.length == 6)),
            onClick = {
                submit {
                    if (login) {
                        app.account.loginWorkspace(false, mapOf("identifier" to email.trim(), "password" to password))
                    } else {
                        val fields = mutableMapOf("email" to email.trim(), "password" to password, "code" to code, "challengeId" to challenge)
                        if (reset) {
                            api.reset(fields)
                            mode = Mode.Login
                            feedback = tr("Password changed. Sign in again.", "密码已重置，请重新登录。")
                        } else {
                            if (username.isNotBlank()) fields["username"] = username.trim()
                            app.account.loginWorkspace(true, fields)
                        }
                    }
                }
            }) {
            if (pending) CircularProgressIndicator(Modifier.size(20.dp), color = LocalContentColor.current) else Text(label)
        }
        if (login) {
            val current = attempt
            if (current == null) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(enabled = !pending, modifier = Modifier.weight(1f),
                        onClick = { submit { browser("github") } }) { Text("GitHub") }
                    OutlinedButton(enabled = !pending, modifier = Modifier.weight(1f), onClick = {
                        submit {
                            val next = api.beginSignIn("google", true)
                            val option = GetSignInWithGoogleOption.Builder(next.clientId)
                                .setNonce(next.nonce).build()
                            val credential = try {
                                CredentialManager.create(context).getCredential(context,
                                    GetCredentialRequest.Builder().addCredentialOption(option).build()).credential
                            } catch (_: GetCredentialCancellationException) {
                                return@submit
                            } catch (_: NoCredentialException) {
                                browser("google")
                                return@submit
                            } catch (_: GetCredentialException) {
                                feedback = tr("Google sign-in is unavailable. Try the browser.", "Google 登录暂不可用，请使用下方的浏览器登录。")
                                return@submit
                            }
                            if (credential.type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL &&
                                credential.type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_SIWG_CREDENTIAL) {
                                feedback = tr("Unexpected sign-in method. Try the browser.", "未返回 Google 凭据，请尝试浏览器登录。")
                                return@submit
                            }
                            val token = GoogleIdTokenCredential.createFrom(credential.data).idToken
                            app.account.completeSignIn(next, token)
                        }
                    }) { Text("Google") }
                }
                TextButton(enabled = !pending, onClick = { submit { browser("google") } }) {
                    Text(tr("Use Google in your browser", "通过浏览器使用 Google 登录"))
                }
            } else {
                OutlinedTextField(value = receipt, onValueChange = { receipt = it.trim().take(16) },
                    modifier = Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text(tr("Code from your browser", "粘贴浏览器中的授权码")) })
                Row {
                    TextButton(enabled = !pending, onClick = { attempt = null; receipt = "" }) {
                        Text(tr("Cancel", "取消"))
                    }
                    Button(enabled = !pending && receipt.length == 16,
                        onClick = { submit { app.account.completeSignIn(current, receipt) } }) {
                        Text(tr("Finish sign-in", "完成登录"))
                    }
                }
            }
            val update by app.updater.state.collectAsState()
            TextButton(
                enabled = update !is AppUpdateState.Checking,
                onClick = {
                    when (update) {
                        is AppUpdateState.Available, is AppUpdateState.Downloading,
                        is AppUpdateState.Verifying, is AppUpdateState.NeedsInstallPermission,
                        is AppUpdateState.ReadyToInstall -> app.updater.openDialog()
                        else -> app.updater.checkForUpdates(manual = true)
                    }
                },
            ) {
                val updateLabel = when (update) {
                    is AppUpdateState.Checking -> tr("Checking…", "检查中…")
                    is AppUpdateState.UpToDate -> tr("Up to date", "已是最新")
                    is AppUpdateState.Failed -> tr("Check failed, retry", "检查失败，重试")
                    is AppUpdateState.Idle -> tr("Check for updates", "检查更新")
                    else -> tr("View update", "查看更新")
                }
                Text("Tutti ${BuildConfig.VERSION_NAME} · $updateLabel")
            }
        }
        Row {
            if (login) {
                TextButton(enabled = !pending, onClick = { feedback = ""; mode = Mode.Register }) { Text(tr("Register", "注册")) }
                TextButton(enabled = !pending, onClick = { feedback = ""; mode = Mode.Reset }) { Text(tr("Forgot password?", "忘记密码？")) }
            } else {
                TextButton(enabled = !pending, onClick = { feedback = ""; mode = Mode.Login }) { Text(tr("Back to sign in", "返回登录")) }
            }
        }
    }
}

@Composable
internal fun TuttiAddComputer(app: AppModel, onBack: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var pending by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf("") }
    WorkspaceForm {
        Text(tr("Add a computer", "添加电脑"), style = MaterialTheme.typography.headlineMedium)
        Text(tr("Run the one-time command in a Linux terminal. Keep it private. Your computers sync automatically with Tutti on the web.",
            "在 Linux 终端运行一次性命令。请勿分享命令，连接后电脑会自动同步到网页版。"))
        Button(enabled = !pending, onClick = {
            pending = true
            scope.launch {
                try {
                    val token = app.account.enrollment()
                    require(token.matches(Regex("kwe_[A-Za-z0-9_-]{43}")))
                    val command = """tutti_install="$(curl -fsSL '${TuttiWorkspace.ORIGIN}/workspace/install.sh')" && printf '%s\n' '$token' | sh -c "${'$'}tutti_install""""
                    val clip = ClipData.newPlainText("Tutti", command)
                    if (android.os.Build.VERSION.SDK_INT >= 24) {
                        clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
                    }
                    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(clip)
                    notice = tr("Command copied", "命令已复制")
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    notice = tr("Could not copy the command. Try again.", "复制失败，请稍后重试。")
                } finally { pending = false }
            }
        }) { Text(tr("Copy command", "复制命令")) }
        if (notice.isNotEmpty()) Text(notice)
        TextButton(onClick = onBack) { Text(tr("Back", "返回")) }
    }
}
