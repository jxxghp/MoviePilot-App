package com.moviepilot.feature.auth

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeLanguageMenu
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.CinematicCircleButton
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeBrandDrawable
import com.moviepilot.rustbridge.LoginAttemptSnapshot
import com.moviepilot.rustbridge.LoginOutcome
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.NativePasskeyAuthenticator
import com.moviepilot.rustbridge.PasskeyAuthManager
import com.moviepilot.rustbridge.SavedServerEntry
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch

/** 在已有连接与登录顶栏按钮中打开语言菜单，并保留遥控器焦点反馈。 */
@Composable
private fun AuthLanguageButton(size: Dp = 44.dp) {
    NativeLanguageMenu { open ->
        CinematicCircleButton(
            icon = Icons.Outlined.Language,
            contentDescription = moviePilotText("语言"),
            onClick = open,
            modifier = Modifier,
            size = size,
        )
    }
}

/**
 * 连接服务页面（参考登录页做紧凑重设计，短宽横屏自动切换左品牌右表单双栏）：
 * 横排品牌页眉、单张服务地址卡片（含快捷前缀与自签名 TLS 开关）、主连接按钮、暖琥珀色 Cloudflare 入口与紧凑已保存服务列表。
 */
@Composable
fun ServerConnectionScreen(
    savedServers: List<SavedServerEntry>,
    onConnect: (String) -> Result<String>,
    onSelectSaved: (SavedServerEntry) -> Unit,
    onDeleteSaved: (String) -> Unit,
    allowSelfSignedTls: Boolean = false,
    onToggleSelfSignedTls: (Boolean) -> Unit = {},
    currentServerUrl: String? = null,
    onBack: (() -> Unit)? = null,
    repository: MoviePilotRepository? = null,
) {
    val colors = LocalMoviePilotColors.current
    val cfg = LocalConfiguration.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val isShortWideLandscape = cfg.screenWidthDp >= 640 && cfg.screenHeightDp < 520
    var address by remember { mutableStateOf("") }
    var errorMessage by remember { mutableStateOf(repository?.secretStore?.authenticationRecoveryNotice) }
    var cfAuthBusy by remember { mutableStateOf(false) }
    var cfStatusNotice by remember { mutableStateOf<String?>(null) }
    var cfRevision by remember { mutableStateOf(0) }

    @Composable
    fun ServerFormColumn() {
        val statusText = errorMessage ?: cfStatusNotice
        val isErrorStatus = errorMessage != null
        Column(
            modifier = Modifier.widthIn(max = 440.dp).fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (statusText != null) {
                val statusTint = if (isErrorStatus) colors.danger else colors.success
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(statusTint.copy(alpha = if (colors.isDark) 0.14f else 0.10f))
                        .border(0.7.dp, statusTint.copy(alpha = if (colors.isDark) 0.34f else 0.26f), RoundedCornerShape(14.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Info,
                        contentDescription = null,
                        tint = statusTint,
                        modifier = Modifier.size(16.dp),
                    )
                    Text(
                        text = statusText,
                        color = colors.textPrimary,
                        fontSize = 12.sp,
                        lineHeight = 17.sp,
                        modifier = Modifier.weight(1f),
                    )
                }
                Spacer(Modifier.height(16.dp))
            }

            CinematicPanel(padding = 0.dp, cornerRadius = 22.dp) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 56.dp)
                            .padding(horizontal = 18.dp, vertical = 6.dp),
                    ) {
                        Icon(Icons.Outlined.Link, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(20.dp))
                        Box(modifier = Modifier.weight(1f)) {
                            if (address.isEmpty()) {
                                Text(moviePilotText("MoviePilot 服务地址"), color = colors.textMuted, fontSize = 16.sp)
                            }
                            BasicTextField(
                                value = address,
                                onValueChange = { address = it; errorMessage = null; cfStatusNotice = null },
                                singleLine = true,
                                textStyle = TextStyle(color = colors.textPrimary, fontSize = 16.sp),
                                cursorBrush = SolidColor(colors.accent),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        if (address.isNotEmpty()) {
                            IconButton(
                                onClick = { address = ""; errorMessage = null; cfStatusNotice = null },
                                modifier = Modifier.size(36.dp),
                            ) {
                                Icon(
                                    Icons.Outlined.Close,
                                    contentDescription = moviePilotText("清除地址"),
                                    tint = colors.textMuted,
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                        }
                    }
                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 18.dp))
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp, vertical = 10.dp),
                    ) {
                        Text(moviePilotText("快捷前缀"), color = colors.textMuted, fontSize = 12.sp)
                        NativeAdaptivePill(
                            title = "https://",
                            selected = address.startsWith("https://"),
                            onClick = {
                                address = "https://" + address.removePrefix("https://").removePrefix("http://")
                            },
                        )
                        NativeAdaptivePill(
                            title = "http://",
                            selected = address.startsWith("http://"),
                            onClick = {
                                address = "http://" + address.removePrefix("https://").removePrefix("http://")
                            },
                        )
                    }
                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 18.dp))
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f).padding(end = 8.dp)) {
                            Text(moviePilotText("允许自签名 HTTPS 证书"), color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                            Text(moviePilotText("内网 NAS 或私有证书环境可开启"), color = colors.textMuted, fontSize = 12.sp)
                        }
                        Switch(
                            checked = allowSelfSignedTls,
                            onCheckedChange = onToggleSelfSignedTls,
                            colors = SwitchDefaults.colors(checkedTrackColor = colors.accent),
                            modifier = Modifier,
                        )
                    }
                }
            }

            Spacer(Modifier.height(if (isShortWideLandscape) 16.dp else 22.dp))
            val canConnect = address.trim().isNotEmpty()
            GlassPrimaryPillButton(
                title = moviePilotText("连接"),
                enabled = canConnect,
                height = if (isShortWideLandscape) 46.dp else 52.dp,
                onClick = {
                    onConnect(address).onFailure { errorMessage = it.message ?: "服务地址无效" }
                },
            )

            if (repository != null && canConnect) {
                val hasCf = remember(address, cfRevision) { repository.cloudflareOAuth.hasSession(address) }
                Spacer(Modifier.height(12.dp))
                SecondaryAuthPillButton(
                    title = "Cloudflare",
                    icon = Icons.Outlined.Cloud,
                    tint = colors.warning,
                    enabled = !cfAuthBusy,
                    loading = cfAuthBusy,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        scope.launch {
                            cfAuthBusy = true
                            cfStatusNotice = null
                            errorMessage = null
                            val res = repository.cloudflareOAuth.authenticate(address) { authUrl ->
                                val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(authUrl))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                context.startActivity(browserIntent)
                            }
                            cfAuthBusy = false
                            res.fold(
                                onSuccess = {
                                    cfRevision++
                                    cfStatusNotice = "Cloudflare Access 认证成功"
                                    onConnect(address).onFailure { errorMessage = it.message ?: "服务地址无效" }
                                },
                                onFailure = { err ->
                                    errorMessage = err.message ?: "Cloudflare Access 认证失败"
                                },
                            )
                        }
                    },
                )
                if (hasCf || cfAuthBusy) {
                    Spacer(Modifier.height(10.dp))
                    CompactCloudflareStatusStrip(
                        hasSession = hasCf,
                        busy = cfAuthBusy,
                        challengeDetected = false,
                        onClear = {
                            repository.cloudflareOAuth.clearSession(address)
                            cfRevision++
                            cfStatusNotice = "已清除当前服务的 Cloudflare Access 授权"
                        },
                    )
                }
            }

            Spacer(Modifier.height(14.dp))
            Text(
                text = moviePilotText("支持 HTTPS、局域网地址和部署子路径。"),
                color = colors.textMuted,
                fontSize = 12.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp),
            )

            if (savedServers.isNotEmpty()) {
                Spacer(Modifier.height(if (isShortWideLandscape) 18.dp else 26.dp))
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 4.dp, bottom = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = moviePilotText("已保存的服务"),
                        color = colors.textSecondary,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.chipFill)
                            .padding(horizontal = 7.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = savedServers.size.toString(),
                            color = colors.textSecondary,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    savedServers.forEach { entry ->
                        val isCurrent = !currentServerUrl.isNullOrBlank() &&
                            entry.url.trimEnd('/').equals(currentServerUrl.trimEnd('/'), ignoreCase = true)
                        CinematicPanel(
                            padding = 13.dp,
                            cornerRadius = 18.dp,
                            modifier = Modifier.clickable { onSelectSaved(entry) },
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(36.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background((if (isCurrent) colors.success else colors.accent).copy(alpha = if (colors.isDark) 0.18f else 0.12f)),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        Icons.Outlined.Dns,
                                        contentDescription = null,
                                        tint = if (isCurrent) colors.success else colors.accent,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                Spacer(Modifier.width(12.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        Text(
                                            text = entry.name,
                                            color = colors.textPrimary,
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        if (isCurrent) {
                                            Box(
                                                modifier = Modifier
                                                    .clip(CircleShape)
                                                    .background(colors.success.copy(alpha = 0.18f))
                                                    .padding(horizontal = 7.dp, vertical = 2.dp),
                                            ) {
                                                Text(moviePilotText("当前"), color = colors.success, fontSize = 10.sp, fontWeight = FontWeight.Bold)
                                            }
                                        }
                                    }
                                    Text(
                                        text = entry.url,
                                        color = colors.textMuted,
                                        fontSize = 12.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                IconButton(
                                    onClick = { onDeleteSaved(entry.url) },
                                    modifier = Modifier.size(34.dp),
                                ) {
                                    Icon(
                                        Icons.Outlined.DeleteOutline,
                                        contentDescription = moviePilotText("删除已保存服务"),
                                        tint = colors.textMuted,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = colors.textMuted)
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(if (isShortWideLandscape) 20.dp else 32.dp))
        }
    }

    val safeInsets = WindowInsets.systemBars.union(WindowInsets.displayCutout)
    if (isShortWideLandscape) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .windowInsetsPadding(safeInsets)
                .imePadding()
                .padding(horizontal = 24.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (onBack != null) {
                    CinematicCircleButton(
                        icon = Icons.AutoMirrored.Rounded.ArrowBack,
                        contentDescription = moviePilotText("返回"),
                        onClick = onBack,
                        modifier = Modifier,
                        size = 38.dp,
                    )
                } else {
                    Spacer(Modifier.size(38.dp))
                }
                Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Text(moviePilotText("连接服务"), color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                }
                AuthLanguageButton(size = 38.dp)
            }
            Row(
                modifier = Modifier.weight(1f).fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(24.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(
                    modifier = Modifier.weight(0.42f).fillMaxHeight(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    BrandHeaderBlock(compact = true)
                }
                Box(
                    modifier = Modifier
                        .weight(0.58f)
                        .fillMaxHeight()
                        .verticalScroll(rememberScrollState()),
                    contentAlignment = Alignment.TopCenter,
                ) {
                    ServerFormColumn()
                }
            }
        }
    } else {
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxSize()
                .windowInsetsPadding(safeInsets)
                .imePadding(),
        ) {
            val minScreenHeight = maxHeight
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = minScreenHeight)
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 22.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 8.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    if (onBack != null) {
                        CinematicCircleButton(
                            icon = Icons.AutoMirrored.Rounded.ArrowBack,
                            contentDescription = moviePilotText("返回"),
                            onClick = onBack,
                            modifier = Modifier,
                        )
                    } else {
                        Spacer(Modifier.size(44.dp))
                    }
                    AuthLanguageButton()
                }

                if (savedServers.isEmpty()) {
                    Spacer(Modifier.weight(0.35f).heightIn(min = 12.dp))
                } else {
                    Spacer(Modifier.height(10.dp))
                }

                Column(
                    modifier = Modifier.widthIn(max = 440.dp).fillMaxWidth().padding(bottom = 24.dp),
                    horizontalAlignment = Alignment.Start,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(13.dp),
                    ) {
                        NativeBrandDrawable(drawableName = "brandmark", size = 44.dp, cornerRadius = 12.dp)
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = moviePilotText("连接服务"),
                                color = colors.textPrimary,
                                fontSize = 26.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(
                                text = "MoviePilot",
                                color = colors.textMuted,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.Medium,
                            )
                        }
                    }
                    Text(
                        text = moviePilotText("你的媒体世界，随时连接。"),
                        color = colors.textSecondary,
                        fontSize = 14.sp,
                    )
                }

                ServerFormColumn()

                if (savedServers.isEmpty()) {
                    Spacer(Modifier.weight(1f).heightIn(min = 24.dp))
                }
            }
        }
    }
}

/**
 * 登录页面（单屏紧凑布局，短宽横屏自动切换左品牌右表单双栏）：
 * 支持账号密码、OTP 二次验证、保持登录、记住账号密码（Android Keystore）、Passkey 与 Cloudflare Access 入口。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun LoginScreen(
    serverUrl: String,
    initialNotice: String?,
    repository: MoviePilotRepository,
    onSwitchServer: () -> Unit,
    onLoginSuccess: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val cfg = LocalConfiguration.current
    val context = LocalContext.current
    val isShortWideLandscape = cfg.screenWidthDp >= 640 && cfg.screenHeightDp < 520
    val scope = rememberCoroutineScope()
    var username by remember(serverUrl) { mutableStateOf("") }
    var password by remember(serverUrl) { mutableStateOf("") }
    var otpCode by remember(serverUrl) { mutableStateOf("") }
    var showPassword by remember { mutableStateOf(false) }
    var showOtpField by remember(serverUrl) { mutableStateOf(false) }
    var keepLogin by remember { mutableStateOf(repository.secretStore.keepLogin) }
    var rememberCreds by remember(serverUrl) { mutableStateOf(repository.secretStore.remembersCredentials(serverUrl)) }
    var loading by remember(serverUrl) { mutableStateOf(false) }
    var passkeySupported by remember(serverUrl) { mutableStateOf(false) }
    var passkeyLoading by remember(serverUrl) { mutableStateOf(false) }
    var authJob by remember(serverUrl) { mutableStateOf<Job?>(null) }
    var authAttempt by remember(serverUrl) { mutableStateOf<LoginAttemptSnapshot?>(null) }
    var pageActive by remember(serverUrl) { mutableStateOf(true) }
    var notice by remember(serverUrl) { mutableStateOf(initialNotice) }
    var cfAuthBusy by remember(serverUrl) { mutableStateOf(false) }
    var cfRevision by remember { mutableStateOf(0) }
    var cfChallengeDetected by remember(serverUrl) { mutableStateOf(false) }

    /** 同步撤销归属再取消网络/系统面板，避免旧协程的 finally 清掉新尝试的状态。 */
    fun cancelAuthentication() {
        authAttempt?.let(repository::cancelLoginAttempt)
        authAttempt = null
        authJob?.cancel()
        authJob = null
        PasskeyAuthManager.cancelPending()
        loading = false
        passkeyLoading = false
        cfAuthBusy = false
    }
    val switchServer: () -> Unit = {
        cancelAuthentication()
        onSwitchServer()
    }
    DisposableEffect(serverUrl) {
        pageActive = true
        onDispose {
            pageActive = false
            cancelAuthentication()
        }
    }

    LaunchedEffect(serverUrl) {
        val credentials = repository.secretStore.loadCredentials(serverUrl)
        currentCoroutineContext().ensureActive()
        credentials?.let { (u, p) ->
            username = u
            password = p
        }
        repository.secretStore.authenticationRecoveryNotice?.let { notice = it }
    }

    LaunchedEffect(serverUrl, cfRevision) {
        val supported = repository.probeNativePasskeyEnabled(serverUrl)
        currentCoroutineContext().ensureActive()
        passkeySupported = supported
    }

    /** 当前提交实例的可见身份栏，清晰呈现主机、协议与完整地址，点击直接切换实例。 */
    @Composable
    fun ServerInstanceCard() {
        LoginServerInstanceCard(
            serverUrl = serverUrl,
            busy = loading || passkeyLoading || cfAuthBusy,
            challengeDetected = cfChallengeDetected,
            onClick = switchServer,
        )
    }

    /** 密码与二次验证码共享提交入口；单屏收紧头部与选项层级，确保常见竖屏无需滚动即可完成认证。 */
    @Composable
    fun LoginFormColumn() {
        val statusMessage = notice ?: if (showOtpField) {
            moviePilotText("请输入验证器当前显示的 6 位验证码，即将过期时请等待刷新。")
        } else {
            null
        }
        Column(
            modifier = Modifier.widthIn(max = 440.dp).fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (statusMessage != null) {
                val isAlert = notice != null
                val statusTint = if (isAlert) colors.warning else colors.accent
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(statusTint.copy(alpha = if (colors.isDark) 0.14f else 0.10f))
                        .border(0.7.dp, statusTint.copy(alpha = if (colors.isDark) 0.34f else 0.26f), RoundedCornerShape(14.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Info,
                        contentDescription = null,
                        tint = statusTint,
                        modifier = Modifier.size(16.dp),
                    )
                    Text(
                        text = statusMessage,
                        color = colors.textPrimary,
                        fontSize = 12.sp,
                        lineHeight = 17.sp,
                        modifier = Modifier.weight(1f),
                    )
                }
                Spacer(Modifier.height(16.dp))
            }

            CinematicPanel(padding = 0.dp, cornerRadius = 22.dp) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 56.dp)
                            .padding(horizontal = 18.dp, vertical = 6.dp),
                    ) {
                        Icon(Icons.Outlined.Person, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(20.dp))
                        Box(modifier = Modifier.weight(1f)) {
                            if (username.isEmpty()) Text(moviePilotText("用户名"), color = colors.textMuted, fontSize = 16.sp)
                            BasicTextField(
                                value = username,
                                onValueChange = { cancelAuthentication(); username = it; notice = null },
                                singleLine = true,
                                textStyle = TextStyle(color = colors.textPrimary, fontSize = 16.sp),
                                cursorBrush = SolidColor(colors.accent),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                    HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 18.dp))
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 56.dp)
                            .padding(horizontal = 18.dp, vertical = 6.dp),
                    ) {
                        Icon(Icons.Outlined.Lock, contentDescription = null, tint = colors.textSecondary, modifier = Modifier.size(20.dp))
                        Box(modifier = Modifier.weight(1f)) {
                            if (password.isEmpty()) Text(moviePilotText("密码"), color = colors.textMuted, fontSize = 16.sp)
                            BasicTextField(
                                value = password,
                                onValueChange = { cancelAuthentication(); password = it; notice = null },
                                singleLine = true,
                                visualTransformation = if (showPassword) VisualTransformation.None else PasswordVisualTransformation(),
                                textStyle = TextStyle(color = colors.textPrimary, fontSize = 16.sp),
                                cursorBrush = SolidColor(colors.accent),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        IconButton(onClick = { showPassword = !showPassword }, modifier = Modifier.size(40.dp)) {
                            Icon(
                                if (showPassword) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                                contentDescription = moviePilotText(if (showPassword) "隐藏密码" else "显示密码"),
                                tint = colors.textSecondary,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }

                    if (showOtpField) {
                        HorizontalDivider(color = colors.divider, modifier = Modifier.padding(horizontal = 18.dp))
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 56.dp)
                                .padding(horizontal = 18.dp, vertical = 6.dp),
                        ) {
                            Icon(Icons.Outlined.Shield, contentDescription = null, tint = colors.accent, modifier = Modifier.size(20.dp))
                            Box(modifier = Modifier.weight(1f)) {
                                if (otpCode.isEmpty()) Text(moviePilotText("6 位动态验证码 (OTP)"), color = colors.textMuted, fontSize = 16.sp)
                                BasicTextField(
                                    value = otpCode,
                                    onValueChange = { cancelAuthentication(); otpCode = it },
                                    singleLine = true,
                                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                                    textStyle = TextStyle(color = colors.textPrimary, fontSize = 16.sp),
                                    cursorBrush = SolidColor(colors.accent),
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }
                    }
                }
            }

            Spacer(Modifier.height(12.dp))

            FlowRow(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(22.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                CompactLoginCheckItem(
                    label = moviePilotText("保持登录"),
                    checked = keepLogin,
                    onCheckedChange = { enabled ->
                        cancelAuthentication()
                        keepLogin = enabled
                        repository.secretStore.keepLogin = enabled
                    },
                )
                CompactLoginCheckItem(
                    label = moviePilotText("记住账号密码"),
                    checked = rememberCreds,
                    onCheckedChange = { enabled ->
                        cancelAuthentication()
                        if (repository.secretStore.setRememberCredentials(serverUrl, enabled)) {
                            rememberCreds = enabled
                        } else {
                            notice = "保存密码记忆选项失败，请重试"
                        }
                    },
                )
            }

            Spacer(Modifier.height(if (isShortWideLandscape) 12.dp else 18.dp))

            /** 表单与实例先复制到单次提交，页面更新后不得重读可变输入关联结果。 */
            fun submitAuthentication(nativePasskey: Boolean) {
                cancelAuthentication()
                val submittedUrl = serverUrl
                val submittedUsername = username
                val submittedPassword = password
                val submittedOtp = otpCode
                val attempt = repository.beginLoginAttempt(submittedUrl)
                authAttempt = attempt
                loading = !nativePasskey
                passkeyLoading = nativePasskey
                notice = null
                authJob = scope.launch {
                    try {
                        val result = if (nativePasskey) {
                            repository.loginWithNativePasskey(submittedUrl, submittedUsername, attempt) { options ->
                                currentCoroutineContext().ensureActive()
                                NativePasskeyAuthenticator.authenticate(context, options)
                            }
                        } else repository.login(submittedUrl, submittedUsername, submittedPassword, submittedOtp, attempt)
                        currentCoroutineContext().ensureActive()
                        if (!pageActive || !repository.isLoginAttemptCurrent(attempt)) return@launch
                        when (result) {
                            is LoginOutcome.Success -> onLoginSuccess()
                            is LoginOutcome.OtpRequired -> {
                                showOtpField = true
                                notice = result.message
                            }
                            is LoginOutcome.Failure -> if (!result.canceled) {
                                if (result.message.contains("Cloudflare Access")) cfChallengeDetected = true
                                notice = result.message
                            }
                        }
                    } finally {
                        if (pageActive && authAttempt === attempt) {
                            loading = false
                            passkeyLoading = false
                        }
                    }
                }
            }
            val submitPasswordLogin: () -> Unit = { submitAuthentication(false) }
            val submitPasskeyLogin: () -> Unit = { submitAuthentication(true) }

            val startCfAuth: () -> Unit = {
                cancelAuthentication()
                val submittedUrl = serverUrl
                val attempt = repository.beginLoginAttempt(submittedUrl)
                authAttempt = attempt
                cfAuthBusy = true
                notice = null
                authJob = scope.launch {
                    val currentJob = currentCoroutineContext()[Job]!!
                    val res = repository.cloudflareOAuth.authenticate(submittedUrl) { authUrl ->
                        currentJob.ensureActive()
                        val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(authUrl))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        context.startActivity(browserIntent)
                    }
                    currentCoroutineContext().ensureActive()
                    if (!pageActive || !repository.isLoginAttemptCurrent(attempt)) return@launch
                    cfAuthBusy = false
                    res.fold(
                        onSuccess = {
                            cfChallengeDetected = false
                            cfRevision++
                            notice = "Cloudflare Access 认证成功，请继续登录"
                        },
                        onFailure = { err ->
                            notice = err.message ?: "Cloudflare Access 认证失败"
                        },
                    )
                }
            }

            val hasCf = remember(serverUrl, cfRevision) { repository.cloudflareOAuth.hasSession(serverUrl) }
            val anyBusy = loading || passkeyLoading || cfAuthBusy
            GlassPrimaryPillButton(
                title = if (loading) moviePilotText("正在登录...") else moviePilotText("登录"),
                enabled = !anyBusy && username.isNotBlank() && password.isNotBlank(),
                loading = loading,
                height = if (isShortWideLandscape) 46.dp else 52.dp,
                onClick = submitPasswordLogin,
            )

            if (passkeySupported || serverUrl.isNotBlank()) {
                Spacer(Modifier.height(14.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (passkeySupported) {
                        SecondaryAuthPillButton(
                            title = moviePilotText("通行密钥"),
                            icon = Icons.Outlined.Key,
                            tint = colors.accent,
                            enabled = !anyBusy,
                            loading = passkeyLoading,
                            modifier = Modifier.weight(1f),
                            onClick = submitPasskeyLogin,
                        )
                    }
                    if (serverUrl.isNotBlank()) {
                        SecondaryAuthPillButton(
                            title = "Cloudflare",
                            icon = Icons.Outlined.Cloud,
                            tint = colors.warning,
                            enabled = !anyBusy,
                            loading = cfAuthBusy,
                            modifier = Modifier.weight(1f),
                            onClick = startCfAuth,
                        )
                    }
                }
            }

            if (hasCf || cfChallengeDetected || cfAuthBusy) {
                Spacer(Modifier.height(14.dp))
                CompactCloudflareStatusStrip(
                    hasSession = hasCf,
                    busy = cfAuthBusy,
                    challengeDetected = cfChallengeDetected,
                    onClear = {
                        cancelAuthentication()
                        repository.cloudflareOAuth.clearSession(serverUrl)
                        cfRevision++
                        notice = "已清除当前服务的 Cloudflare Access 授权"
                    },
                )
            }

            Spacer(Modifier.height(16.dp))
            Text(
                text = moviePilotText("密码仅在本机安全保存，验证码不会保存。"),
                color = colors.textMuted,
                fontSize = 12.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp),
            )
            Spacer(Modifier.height(if (isShortWideLandscape) 16.dp else 20.dp))
        }
    }

    val safeInsets = WindowInsets.systemBars.union(WindowInsets.displayCutout)
    val isCompactHeight = cfg.screenHeightDp < 720
    if (isShortWideLandscape) {
        Box(modifier = Modifier.fillMaxSize()) {
            LoginHeroAmbientBackdrop(compact = true)
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .windowInsetsPadding(safeInsets)
                    .imePadding()
                    .padding(horizontal = 24.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CinematicCircleButton(
                        icon = Icons.Outlined.Dns,
                        contentDescription = moviePilotText("切换服务"),
                        onClick = switchServer,
                        modifier = Modifier,
                        size = 38.dp,
                    )
                    Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.Center) {
                        Text(moviePilotText("登录"), color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    }
                    AuthLanguageButton(size = 38.dp)
                }
                Row(
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(24.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(
                        modifier = Modifier.weight(0.44f).fillMaxHeight(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                    ) {
                        LoginHeroStage(compact = true)
                        Spacer(Modifier.height(12.dp))
                        ServerInstanceCard()
                    }
                    Box(
                        modifier = Modifier
                            .weight(0.56f)
                            .fillMaxHeight()
                            .verticalScroll(rememberScrollState()),
                        contentAlignment = Alignment.TopCenter,
                    ) {
                        LoginFormColumn()
                    }
                }
            }
        }
    } else {
        Box(modifier = Modifier.fillMaxSize()) {
            LoginHeroAmbientBackdrop(compact = isCompactHeight)
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxSize()
                    .windowInsetsPadding(safeInsets)
                    .imePadding(),
            ) {
                val minScreenHeight = maxHeight
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = minScreenHeight)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 22.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        CinematicCircleButton(
                            icon = Icons.Outlined.Dns,
                            contentDescription = moviePilotText("切换服务"),
                            onClick = switchServer,
                            modifier = Modifier,
                        )
                        AuthLanguageButton()
                    }

                    Spacer(Modifier.height(if (isCompactHeight) 4.dp else 10.dp))

                    Box(modifier = Modifier.widthIn(max = 440.dp).fillMaxWidth()) {
                        LoginHeroStage(compact = isCompactHeight)
                    }

                    Spacer(Modifier.height(if (isCompactHeight) 14.dp else 20.dp))

                    Box(modifier = Modifier.widthIn(max = 440.dp).fillMaxWidth()) {
                        ServerInstanceCard()
                    }

                    Spacer(Modifier.height(14.dp))

                    LoginFormColumn()

                    Spacer(Modifier.weight(1f).heightIn(min = 24.dp))
                }
            }
        }
    }
}

/** 登录页行内紧凑复选框，替代占用整张卡片的两行独立开关，并保留 44dp 触控高度与遥控器焦点反馈。 */
@Composable
private fun CompactLoginCheckItem(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier
            .heightIn(min = 44.dp)
            .clip(RoundedCornerShape(10.dp))
            .clickable(role = Role.Checkbox, onClick = { onCheckedChange(!checked) })
            .padding(horizontal = 4.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .size(20.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(if (checked) colors.accent else Color.Transparent)
                .border(
                    width = if (checked) 0.dp else 1.4.dp,
                    color = if (checked) colors.accent else colors.textMuted.copy(alpha = 0.6f),
                    shape = RoundedCornerShape(6.dp),
                ),
            contentAlignment = Alignment.Center,
        ) {
            if (checked) {
                Icon(
                    imageVector = Icons.Rounded.Check,
                    contentDescription = null,
                    tint = Color.White,
                    modifier = Modifier.size(14.dp),
                )
            }
        }
        Text(
            text = label,
            color = colors.textPrimary.copy(alpha = 0.88f),
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
        )
    }
}

/** 登录页单行 Cloudflare Access 状态条，仅在已授权、认证中或收到网关质询时展示。 */
@Composable
private fun CompactCloudflareStatusStrip(
    hasSession: Boolean,
    busy: Boolean,
    challengeDetected: Boolean,
    onClear: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val iconTint = if (hasSession) colors.success else colors.warning
    val statusText = when {
        busy -> moviePilotText("正在进行 Cloudflare Access 认证…")
        hasSession -> moviePilotText("Cloudflare Access 已授权")
        challengeDetected -> moviePilotText("当前服务要求 Cloudflare Access 授权")
        else -> moviePilotText("检测到 Cloudflare Access 验证要求")
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(colors.chipFill)
            .border(0.7.dp, colors.chipBorder, RoundedCornerShape(14.dp))
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (busy) {
            CircularProgressIndicator(
                color = colors.warning,
                strokeWidth = 2.dp,
                modifier = Modifier.size(15.dp),
            )
        } else {
            Icon(
                imageVector = Icons.Outlined.Shield,
                contentDescription = null,
                tint = iconTint,
                modifier = Modifier.size(16.dp),
            )
        }
        Text(
            text = statusText,
            color = if (hasSession) colors.success else colors.textSecondary,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (hasSession && !busy) {
            Text(
                text = moviePilotText("清除"),
                color = colors.danger,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(onClick = onClear)
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            )
        }
    }
}

/** 登录页顶部全出血影院微光穹顶：延伸至状态栏与顶栏后方并平滑融底，消除上半区空旷感。 */
@Composable
private fun LoginHeroAmbientBackdrop(compact: Boolean) {
    val colors = LocalMoviePilotColors.current
    val height = if (compact) 230.dp else 296.dp
    Canvas(
        modifier = Modifier
            .fillMaxWidth()
            .height(height),
    ) {
        val center = Offset(size.width * 0.5f, size.height * 0.24f)
        val radius = maxOf(size.width * 0.72f, size.height * 0.95f)
        drawRect(
            brush = Brush.radialGradient(
                colorStops = arrayOf(
                    0.0f to colors.accent.copy(alpha = if (colors.isDark) 0.24f else 0.16f),
                    0.48f to colors.accent.copy(alpha = if (colors.isDark) 0.09f else 0.06f),
                    1.0f to Color.Transparent,
                ),
                center = center,
                radius = radius,
            ),
        )
        drawRect(
            brush = Brush.verticalGradient(
                colors = listOf(
                    (if (colors.isDark) colors.accent else Color.White).copy(alpha = if (colors.isDark) 0.06f else 0.24f),
                    Color.Transparent,
                ),
                startY = 0f,
                endY = size.height * 0.65f,
            ),
        )
    }
}

/** 登录页上半区影院光圈品牌舞台：纯矢量取景器四角括号、同心光圈细环与居中品牌徽章。 */
@Composable
private fun LoginHeroStage(compact: Boolean) {
    val colors = LocalMoviePilotColors.current
    val crestOuterSize = if (compact) 68.dp else 80.dp
    val crestImageSize = if (compact) 60.dp else 72.dp
    val crestCorner = if (compact) 18.dp else 22.dp
    val stageHeight = if (compact) 164.dp else 204.dp

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = stageHeight),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(stageHeight),
        ) {
            val center = Offset(size.width * 0.5f, size.height * (if (compact) 0.42f else 0.41f))
            val innerRadius = (if (compact) 48.dp else 58.dp).toPx()
            val outerRadius = (if (compact) 66.dp else 80.dp).toPx()
            val lineTint = if (colors.isDark) Color.White else Color.Black

            // 渐隐光学地平线
            drawLine(
                brush = Brush.horizontalGradient(
                    colorStops = arrayOf(
                        0.0f to Color.Transparent,
                        0.25f to lineTint.copy(alpha = if (colors.isDark) 0.09f else 0.07f),
                        0.5f to colors.accent.copy(alpha = if (colors.isDark) 0.22f else 0.16f),
                        0.75f to lineTint.copy(alpha = if (colors.isDark) 0.09f else 0.07f),
                        1.0f to Color.Transparent,
                    ),
                    startX = size.width * 0.08f,
                    endX = size.width * 0.92f,
                ),
                start = Offset(size.width * 0.08f, center.y),
                end = Offset(size.width * 0.92f, center.y),
                strokeWidth = 0.75.dp.toPx(),
            )

            // 同心光学细环
            drawCircle(
                color = colors.accent.copy(alpha = if (colors.isDark) 0.22f else 0.16f),
                radius = innerRadius,
                center = center,
                style = Stroke(width = 0.75.dp.toPx()),
            )
            drawCircle(
                color = lineTint.copy(alpha = if (colors.isDark) 0.075f else 0.06f),
                radius = outerRadius,
                center = center,
                style = Stroke(width = 0.65.dp.toPx()),
            )

            // 2.39:1 影院取景器四角括号
            val inset = 6.dp.toPx()
            val arm = (if (compact) 12.dp else 14.dp).toPx()
            val left = inset
            val top = inset
            val right = size.width - inset
            val bottom = size.height - inset
            val brackets = Path().apply {
                moveTo(left, top + arm); lineTo(left, top); lineTo(left + arm, top)
                moveTo(right - arm, top); lineTo(right, top); lineTo(right, top + arm)
                moveTo(left, bottom - arm); lineTo(left, bottom); lineTo(left + arm, bottom)
                moveTo(right - arm, bottom); lineTo(right, bottom); lineTo(right, bottom - arm)
            }
            drawPath(
                path = brackets,
                color = lineTint.copy(alpha = if (colors.isDark) 0.15f else 0.11f),
                style = Stroke(width = 1.15.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
            )
        }

        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.padding(horizontal = 18.dp, vertical = if (compact) 10.dp else 14.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(crestOuterSize)
                    .shadow(
                        elevation = if (compact) 12.dp else 18.dp,
                        shape = RoundedCornerShape(crestCorner),
                        ambientColor = colors.accent,
                        spotColor = colors.accent,
                    )
                    .clip(RoundedCornerShape(crestCorner))
                    .background(
                        Brush.linearGradient(
                            if (colors.isDark) {
                                listOf(colors.accent.copy(alpha = 0.20f), Color.White.copy(alpha = 0.06f))
                            } else {
                                listOf(Color.White.copy(alpha = 0.94f), Color.White.copy(alpha = 0.78f))
                            },
                        ),
                    )
                    .border(
                        width = 0.9.dp,
                        brush = Brush.linearGradient(
                            if (colors.isDark) {
                                listOf(Color.White.copy(alpha = 0.28f), colors.accent.copy(alpha = 0.24f))
                            } else {
                                listOf(Color.White.copy(alpha = 0.95f), colors.accent.copy(alpha = 0.24f))
                            },
                        ),
                        shape = RoundedCornerShape(crestCorner),
                    ),
                contentAlignment = Alignment.Center,
            ) {
                NativeBrandDrawable(
                    drawableName = "brandmark",
                    size = crestImageSize,
                    cornerRadius = if (compact) 14.dp else 18.dp,
                )
            }
            Spacer(Modifier.height(if (compact) 10.dp else 13.dp))
            Text(
                text = "MoviePilot",
                color = colors.textPrimary,
                fontSize = if (compact) 22.sp else 26.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = (-0.4).sp,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = moviePilotText("你的媒体世界，随时连接。"),
                color = colors.textSecondary,
                fontSize = 13.sp,
                textAlign = TextAlign.Center,
            )
        }
    }
}

/** 全宽实例身份切换卡片：呈现主机名、协议徽标、完整地址与切换操作，保持 56dp 舒适触控高度。 */
@Composable
private fun LoginServerInstanceCard(
    serverUrl: String,
    busy: Boolean,
    challengeDetected: Boolean,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val parsed = remember(serverUrl) { runCatching { Uri.parse(serverUrl) }.getOrNull() }
    val hostDisplay = remember(serverUrl, parsed) {
        val host = parsed?.host?.takeIf { it.isNotBlank() }
        val port = parsed?.port ?: -1
        when {
            host != null && port > 0 -> "$host:$port"
            host != null -> host
            else -> serverUrl
        }
    }
    val isHttps = parsed?.scheme?.equals("https", ignoreCase = true) == true
    val schemeBadge = parsed?.scheme?.uppercase()?.takeIf { it.isNotBlank() } ?: "HTTP"
    val statusTint = when {
        challengeDetected -> colors.warning
        busy -> colors.accent
        else -> colors.success
    }

    CinematicPanel(
        padding = 0.dp,
        cornerRadius = 18.dp,
        modifier = Modifier.clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(modifier = Modifier.size(36.dp), contentAlignment = Alignment.Center) {
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(statusTint.copy(alpha = if (colors.isDark) 0.18f else 0.12f)),
                    contentAlignment = Alignment.Center,
                ) {
                    if (busy) {
                        CircularProgressIndicator(
                            color = statusTint,
                            strokeWidth = 2.dp,
                            modifier = Modifier.size(16.dp),
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Outlined.Dns,
                            contentDescription = null,
                            tint = statusTint,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .size(9.dp)
                        .clip(CircleShape)
                        .background(if (colors.isDark) Color.Black.copy(alpha = 0.72f) else Color.White)
                        .padding(1.5.dp)
                        .clip(CircleShape)
                        .background(statusTint),
                )
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = hostDisplay,
                        color = colors.textPrimary,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(
                                if (isHttps) {
                                    colors.success.copy(alpha = if (colors.isDark) 0.18f else 0.12f)
                                } else {
                                    colors.chipFill
                                },
                            )
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = schemeBadge,
                            color = if (isHttps) colors.success else colors.textSecondary,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                        )
                    }
                }
                Text(
                    text = serverUrl,
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                    fontFamily = FontFamily.Monospace,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.chipFill)
                    .border(0.6.dp, colors.chipBorder, CircleShape)
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Icon(
                    imageVector = Icons.Outlined.Refresh,
                    contentDescription = null,
                    tint = colors.textSecondary,
                    modifier = Modifier.size(13.dp),
                )
                Text(
                    text = moviePilotText("切换"),
                    color = colors.textSecondary,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun BrandHeaderBlock(compact: Boolean = false) {
    val colors = LocalMoviePilotColors.current
    val outerSz = if (compact) 74.dp else 92.dp
    val innerSz = if (compact) 68.dp else 84.dp
    Box(
        modifier = Modifier
            .size(outerSz)
            .shadow(if (compact) 18.dp else 24.dp, RoundedCornerShape(if (compact) 20.dp else 24.dp), ambientColor = colors.accent, spotColor = colors.accent),
        contentAlignment = Alignment.Center,
    ) {
        NativeBrandDrawable(drawableName = "brandmark", size = innerSz, cornerRadius = if (compact) 18.dp else 22.dp)
    }
    Spacer(Modifier.height(if (compact) 10.dp else 16.dp))
    Text(
        text = "MoviePilot",
        color = colors.textPrimary,
        fontSize = if (compact) 22.sp else 26.sp,
        fontWeight = FontWeight.Bold,
    )
    Spacer(Modifier.height(4.dp))
    Text(
        text = moviePilotText("你的媒体世界，随时连接。"),
        color = colors.textSecondary,
        fontSize = if (compact) 13.sp else 14.sp,
    )
}

@Composable
private fun GlassPrimaryPillButton(
    title: String,
    enabled: Boolean,
    loading: Boolean = false,
    height: Dp = 54.dp,
    modifier: Modifier = Modifier.fillMaxWidth(),
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val bgBrush = if (enabled) {
        Brush.horizontalGradient(
            listOf(
                colors.accent.copy(alpha = 0.85f),
                Color(0xFF7B5CE0).copy(alpha = 0.90f),
            ),
        )
    } else {
        Brush.horizontalGradient(
            listOf(
                Color.White.copy(alpha = if (colors.isDark) 0.10f else 0.55f),
                Color.White.copy(alpha = if (colors.isDark) 0.08f else 0.45f),
            ),
        )
    }
    Box(
        modifier = modifier
            .height(height)
            .clip(CircleShape)
            .background(bgBrush)
            .border(0.8.dp, Color.White.copy(alpha = if (enabled) 0.35f else 0.16f), CircleShape)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(horizontal = 14.dp),
        ) {
            if (loading) {
                CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(18.dp),
                )
            }
            Text(
                text = title,
                color = if (enabled) Color.White else colors.textMuted,
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
            )
            if (!loading) {
                Icon(
                    Icons.AutoMirrored.Rounded.ArrowForward,
                    contentDescription = null,
                    tint = if (enabled) Color.White else colors.textMuted,
                    modifier = Modifier.size(18.dp),
                )
            }
        }
    }
}

/** 登录页次级认证按钮；在同一行中等宽排列，支持独立语义色着色并保持 48dp 触控区。 */
@Composable
private fun SecondaryAuthPillButton(
    title: String,
    icon: ImageVector,
    tint: Color = LocalMoviePilotColors.current.accent,
    enabled: Boolean,
    loading: Boolean = false,
    modifier: Modifier = Modifier.fillMaxWidth(),
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val fillAlpha = if (enabled) {
        if (colors.isDark) 0.18f else 0.13f
    } else {
        if (colors.isDark) 0.07f else 0.05f
    }
    val borderAlpha = if (enabled) {
        if (colors.isDark) 0.46f else 0.36f
    } else {
        if (colors.isDark) 0.20f else 0.16f
    }
    Box(
        modifier = modifier
            .height(48.dp)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(vertical = 2.dp)
            .clip(CircleShape)
            .background(tint.copy(alpha = fillAlpha))
            .border(0.85.dp, tint.copy(alpha = borderAlpha), CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier.padding(horizontal = 14.dp),
        ) {
            if (loading) {
                CircularProgressIndicator(
                    color = tint,
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(16.dp),
                )
            } else {
                Icon(
                    icon,
                    contentDescription = null,
                    tint = if (enabled) tint else colors.textMuted,
                    modifier = Modifier.size(16.dp),
                )
            }
            Text(
                text = title,
                color = if (enabled) colors.textPrimary else colors.textMuted,
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
