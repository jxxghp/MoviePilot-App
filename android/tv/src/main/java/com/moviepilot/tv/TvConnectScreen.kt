package com.moviepilot.tv

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.rustbridge.LoginOutcome
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Android TV 客厅配对连接页（严格对标 Apple TV 01-connect）：
 * 左侧：竖向悬浮光学玻璃二维码卡片 + 居中 6 位配对码 + 莹白刷新按钮
 * 右侧：无外框沉浸留白区（官方 Logo + 「连接你的家庭影院」+ 局域网发现列表 + 莹白手动登录按钮）
 */
@Composable
fun TvConnectScreen(
    repository: MoviePilotRepository,
    onConnected: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var pairingInfo by remember { mutableStateOf<TvPairingSessionInfo?>(null) }
    var statusText by remember { mutableStateOf("打开手机扫一扫即可快速配对") }
    var showManualDialog by remember { mutableStateOf(false) }
    var manualServer by remember { mutableStateOf(repository.secretStore.activeServerUrl().orEmpty().ifBlank { "http://192.168.1.10:3000" }) }
    var manualUser by remember { mutableStateOf("") }
    var manualPass by remember { mutableStateOf("") }
    var rememberCredentials by remember { mutableStateOf(false) }
    var manualBusy by remember { mutableStateOf(false) }
    var manualError by remember { mutableStateOf<String?>(null) }

    fun applyRememberedLogin(serverUrl: String) {
        manualServer = serverUrl
        val normalized = runCatching { com.moviepilot.rustbridge.RustCoreBridge.normalizeAddress(serverUrl).getOrNull() }.getOrNull()
        val identity = normalized ?: serverUrl.trim()
        val savedUsername = repository.savedServers.value
            .firstOrNull { it.url == identity || it.url == serverUrl.trim() }
            ?.username.orEmpty()
        val remembered = runCatching { repository.secretStore.loadCredentials(identity) }.getOrNull()
        rememberCredentials = remembered != null || runCatching { repository.secretStore.remembersCredentials(identity) }.getOrDefault(false)
        manualUser = remembered?.first ?: savedUsername.ifBlank { "admin" }
        manualPass = remembered?.second.orEmpty()
    }

    LaunchedEffect(Unit) {
        applyRememberedLogin(manualServer)
    }

    val pairingServer = remember {
        TvPairingServer(
            onAuthorized = { serverUrl, accessToken ->
                statusText = "正在验证手机授权凭据…"
                when (val outcome = repository.loginWithPairedToken(serverUrl, accessToken)) {
                    is LoginOutcome.Success -> {
                        statusText = "配对成功，正在进入影院首页…"
                        onConnected()
                        Result.success(Unit)
                    }
                    is LoginOutcome.Failure -> {
                        statusText = outcome.message
                        Result.failure(IllegalStateException(outcome.message))
                    }
                    is LoginOutcome.OtpRequired -> {
                        statusText = "该账号需要两步验证，请使用手动登录"
                        Result.failure(IllegalStateException("需要两步验证"))
                    }
                }
            },
            onPasswordLogin = { serverUrl, username, password ->
                statusText = "正在通过手机网页登录…"
                repository.secretStore.keepLogin = true
                repository.secretStore.allowSelfSignedTls = true
                when (val outcome = repository.login(serverUrl, username, password)) {
                    is LoginOutcome.Success -> {
                        statusText = "登录成功，正在进入影院首页…"
                        onConnected()
                        Result.success(Unit)
                    }
                    is LoginOutcome.Failure -> {
                        statusText = outcome.message
                        Result.failure(IllegalStateException(outcome.message))
                    }
                    is LoginOutcome.OtpRequired -> {
                        statusText = "该账号开启了双因素认证，请使用手机 App 扫码免密授权"
                        Result.failure(IllegalStateException("该账号需要两步验证，请改用手机 App 扫码授权"))
                    }
                }
            },
        )
    }

    val lanDiscovery = remember(context) { TvLanDiscovery(context) }
    val discoveredServers by lanDiscovery.servers.collectAsState()
    val savedServers by repository.savedServers.collectAsState()
    var pairingRemainingSec by remember { mutableIntStateOf(TvPairingServer.PAIRING_TTL_SECONDS) }

    LaunchedEffect(pairingServer) {
        pairingInfo = withContext(Dispatchers.IO) { runCatching { pairingServer.start() }.getOrNull() }
        pairingRemainingSec = pairingInfo?.expiresInSeconds ?: TvPairingServer.PAIRING_TTL_SECONDS
    }

    // 300 秒配对倒计时，到期后自动轮换二维码与 6 位短码防止重放。
    LaunchedEffect(pairingInfo?.pairingUrl) {
        val current = pairingInfo ?: return@LaunchedEffect
        pairingRemainingSec = current.expiresInSeconds
        while (pairingRemainingSec > 0) {
            delay(1_000L)
            pairingRemainingSec--
        }
        val rotated = withContext(Dispatchers.IO) { runCatching { pairingServer.start() }.getOrNull() }
        if (rotated != null) {
            pairingInfo = rotated
            statusText = "配对码已过期并自动刷新"
        }
    }

    DisposableEffect(Unit) {
        lanDiscovery.start()
        onDispose {
            pairingServer.close()
            lanDiscovery.stop()
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        TvCinematicBackdrop(imageUrl = null, sharpHero = false)

        Row(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 88.dp, vertical = 48.dp),
            horizontalArrangement = Arrangement.spacedBy(72.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // 左侧：竖向光学玻璃二维码卡片（对标 Apple TV）
            TvGlassPanel(
                modifier = Modifier.width(268.dp),
                shape = RoundedCornerShape(28.dp),
                contentPadding = PaddingValues(horizontal = 22.dp, vertical = 20.dp),
            ) {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                    ) {
                        Icon(Icons.Rounded.QrCode2, contentDescription = null, tint = TvPalette.Accent, modifier = Modifier.size(18.dp))
                        Text(
                            text = "手机扫码快速配对",
                            color = TvPalette.TextPrimary,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }

                    Box(
                        modifier = Modifier
                            .size(164.dp)
                            .clip(RoundedCornerShape(16.dp))
                            .background(Color.White)
                            .padding(9.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        val bmp = pairingInfo?.qrBitmap
                        if (bmp != null) {
                            Image(
                                bitmap = bmp.asImageBitmap(),
                                contentDescription = "扫码配对二维码",
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            CircularProgressIndicator(color = TvPalette.Accent)
                        }
                    }

                    if (pairingInfo != null) {
                        val mm = pairingRemainingSec / 60
                        val ss = pairingRemainingSec % 60
                        Text(
                            text = pairingInfo!!.displayCode,
                            color = Color.White,
                            fontSize = 23.sp,
                            fontWeight = FontWeight.Bold,
                            fontFamily = FontFamily.Monospace,
                            letterSpacing = 2.sp,
                            maxLines = 1,
                            softWrap = false,
                        )
                        Text(
                            text = statusText,
                            color = TvPalette.TextSecondary,
                            fontSize = 13.sp,
                            maxLines = 2,
                        )
                        Text(
                            text = "${pairingInfo!!.endpoint} · %02d:%02d".format(mm, ss),
                            color = TvPalette.TextMuted,
                            fontSize = 12.5.sp,
                            fontFamily = FontFamily.Monospace,
                            maxLines = 1,
                            softWrap = false,
                        )
                    }

                    TvGlassPillButton(
                        text = moviePilotText("刷新二维码"),
                        icon = Icons.Rounded.Refresh,
                        primary = true,
                        onClick = {
                            scope.launch {
                                pairingInfo = withContext(Dispatchers.IO) { runCatching { pairingServer.start() }.getOrNull() }
                                pairingRemainingSec = pairingInfo?.expiresInSeconds ?: TvPairingServer.PAIRING_TTL_SECONDS
                                statusText = "二维码已刷新，请使用手机扫码"
                            }
                        },
                    )
                }
            }

            // 右侧：无外框通透排版（官方 Logo + 标题 + 局域网发现列表 + 手动输入）
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Image(
                        painter = painterResource(id = R.drawable.brandmark),
                        contentDescription = "MoviePilot",
                        modifier = Modifier
                            .size(30.dp)
                            .clip(RoundedCornerShape(8.dp)),
                    )
                    Text(
                        text = "MoviePilot",
                        color = TvPalette.TextPrimary,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                    )
                }

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = "连接你的家庭影院",
                        color = Color.White,
                        fontSize = 36.sp,
                        lineHeight = 44.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = "使用手机扫描左侧二维码快速配对，或选择局域网内自动发现的服务实例。",
                        color = TvPalette.TextSecondary,
                        fontSize = 14.sp,
                    )
                }

                Spacer(Modifier.height(4.dp))

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("局域网发现", color = TvPalette.TextSecondary, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                    TvGlassPillButton(
                        text = "重新扫描",
                        icon = Icons.Rounded.Refresh,
                        onClick = {
                            lanDiscovery.stop()
                            lanDiscovery.start()
                        },
                    )
                }

                val allCandidates = remember(discoveredServers, savedServers) {
                    val list = mutableListOf<TvDiscoveredServer>()
                    discoveredServers.forEach { list.add(it) }
                    savedServers.forEach { saved ->
                        if (list.none { it.url == saved.url }) {
                            list.add(
                                TvDiscoveredServer(
                                    name = saved.name.ifBlank { "已保存实例" },
                                    url = saved.url,
                                    detail = "最近连接",
                                ),
                            )
                        }
                    }
                    list
                }

                if (allCandidates.isEmpty()) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(16.dp))
                            .background(Color(0x14FFFFFF))
                            .border(0.8.dp, TvPalette.Hairline, RoundedCornerShape(16.dp))
                            .padding(horizontal = 20.dp, vertical = 18.dp),
                    ) {
                        Text(
                            text = "正在扫描局域网内的 MoviePilot 服务… 也可直接点击下方手动输入地址。",
                            color = TvPalette.TextMuted,
                            fontSize = 13.sp,
                        )
                    }
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        allCandidates.take(3).forEach { candidate ->
                            TvDiscoveredServerRow(
                                name = candidate.name,
                                url = candidate.url,
                                detail = candidate.detail,
                                onClick = {
                                    applyRememberedLogin(candidate.url)
                                    manualError = null
                                    showManualDialog = true
                                },
                            )
                        }
                    }
                }

                Spacer(Modifier.height(6.dp))

                TvGlassPillButton(
                    text = "手动输入地址与账号",
                    icon = Icons.Rounded.Keyboard,
                    primary = true,
                    onClick = {
                        manualError = null
                        applyRememberedLogin(manualServer)
                        showManualDialog = true
                    },
                )
            }
        }
    }

    if (showManualDialog) {
        Dialog(
            onDismissRequest = { if (!manualBusy) showManualDialog = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color(0xB804060C)),
                contentAlignment = Alignment.Center,
            ) {
                TvGlassPanel(
                    modifier = Modifier.width(480.dp),
                    contentPadding = PaddingValues(28.dp),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Text(
                            text = "连接 MoviePilot 服务",
                            color = Color.White,
                            fontSize = 21.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        val fieldColors = OutlinedTextFieldDefaults.colors(
                            focusedTextColor = Color.White,
                            unfocusedTextColor = TvPalette.TextPrimary,
                            focusedBorderColor = TvPalette.PrimaryFill,
                            unfocusedBorderColor = TvPalette.Hairline,
                            focusedLabelColor = TvPalette.TextPrimary,
                            unfocusedLabelColor = TvPalette.TextSecondary,
                        )
                        OutlinedTextField(
                            value = manualServer,
                            onValueChange = { manualServer = it },
                            label = { Text("服务地址（如 http://192.168.1.10:3000）") },
                            singleLine = true,
                            colors = fieldColors,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedTextField(
                            value = manualUser,
                            onValueChange = { manualUser = it },
                            label = { Text("用户名") },
                            singleLine = true,
                            colors = fieldColors,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedTextField(
                            value = manualPass,
                            onValueChange = { manualPass = it },
                            label = { Text("密码") },
                            singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                            colors = fieldColors,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        if (!manualError.isNullOrBlank()) {
                            Text(manualError!!, color = TvPalette.Danger, fontSize = 13.sp)
                        }
                        TvGlassPillButton(
                            text = if (rememberCredentials) "记住账号密码：已开启" else "记住账号密码：关闭",
                            icon = if (rememberCredentials) Icons.Rounded.Check else null,
                            selected = rememberCredentials,
                            enabled = !manualBusy,
                            onClick = {
                                val identity = runCatching { com.moviepilot.rustbridge.RustCoreBridge.normalizeAddress(manualServer.trim()).getOrNull() }.getOrNull()
                                    ?: manualServer.trim()
                                val next = !rememberCredentials
                                if (repository.secretStore.setRememberCredentials(identity, next)) {
                                    rememberCredentials = next
                                    if (!next) manualPass = ""
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            TvGlassPillButton(
                                text = moviePilotText("取消"),
                                enabled = !manualBusy,
                                onClick = { showManualDialog = false },
                                modifier = Modifier.weight(1f),
                            )
                            TvGlassPillButton(
                                text = if (manualBusy) moviePilotText("正在连接…") else moviePilotText("登录"),
                                primary = true,
                                enabled = !manualBusy && manualServer.isNotBlank() && manualUser.isNotBlank(),
                                onClick = {
                                    manualBusy = true
                                    manualError = null
                                    scope.launch {
                                        repository.secretStore.keepLogin = true
                                        repository.secretStore.allowSelfSignedTls = true
                                        val identity = runCatching { com.moviepilot.rustbridge.RustCoreBridge.normalizeAddress(manualServer.trim()).getOrNull() }.getOrNull()
                                            ?: manualServer.trim()
                                        repository.secretStore.setRememberCredentials(identity, rememberCredentials)
                                        when (
                                            val res = repository.login(
                                                serverUrl = manualServer.trim(),
                                                username = manualUser.trim(),
                                                password = manualPass,
                                            )
                                        ) {
                                            is LoginOutcome.Success -> {
                                                manualBusy = false
                                                showManualDialog = false
                                                onConnected()
                                            }
                                            is LoginOutcome.Failure -> {
                                                manualBusy = false
                                                if (!res.canceled) manualError = res.message
                                            }
                                            is LoginOutcome.OtpRequired -> {
                                                manualBusy = false
                                                manualError = "此账号开启了双因素认证，请优先使用手机扫码免密授权"
                                            }
                                        }
                                    }
                                },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TvDiscoveredServerRow(
    name: String,
    url: String,
    detail: String,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(if (focused) Color.White else Color(0x18FFFFFF))
            .border(0.8.dp, if (focused) Color.White else TvPalette.Hairline, RoundedCornerShape(16.dp))
            .onFocusChanged { focused = it.isFocused }
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(TvPalette.Success),
                )
                Text(
                    text = name,
                    color = if (focused) TvPalette.PrimaryInk else Color.White,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                )
                if (detail.isNotBlank()) {
                    Text(
                        text = detail,
                        color = if (focused) TvPalette.PrimaryInk.copy(alpha = 0.65f) else TvPalette.TextMuted,
                        fontSize = 12.sp,
                    )
                }
            }
            Text(
                text = url,
                color = if (focused) TvPalette.PrimaryInk.copy(alpha = 0.72f) else TvPalette.TextSecondary,
                fontSize = 12.5.sp,
                fontFamily = FontFamily.Monospace,
            )
        }
        Icon(
            Icons.Rounded.ChevronRight,
            contentDescription = null,
            tint = if (focused) TvPalette.PrimaryInk else TvPalette.TextMuted,
            modifier = Modifier.size(20.dp),
        )
    }
}
