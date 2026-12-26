package com.moviepilot.tv

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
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
import com.moviepilot.rustbridge.LoginOutcome
import com.moviepilot.rustbridge.MoviePilotRepository
import kotlinx.coroutines.launch

/**
 * Android TV 客厅配对连接页（对标 Apple TV TVConnectView）：
 * 左侧：手机扫一扫免密配对二维码 + 6 位屏幕配对码（兼容 iOS / Android / 鸿蒙三端 App 与系统相机网页兜底）
 * 右侧：局域网 NSD 自动发现的 MoviePilot 实例 + 手动输入登录入口
 */
@Composable
fun TvConnectScreen(
    repository: MoviePilotRepository,
    onConnected: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var pairingInfo by remember { mutableStateOf<TvPairingSessionInfo?>(null) }
    var statusText by remember { mutableStateOf("打开手机 MoviePilot App 扫一扫或系统相机扫码") }
    var showManualDialog by remember { mutableStateOf(false) }
    var manualServer by remember { mutableStateOf(repository.secretStore.activeServerUrl().orEmpty().ifBlank { "http://192.168.1.10:3000" }) }
    var manualUser by remember { mutableStateOf("admin") }
    var manualPass by remember { mutableStateOf("") }
    var manualBusy by remember { mutableStateOf(false) }
    var manualError by remember { mutableStateOf<String?>(null) }

    val pairingServer = remember {
        TvPairingServer { serverUrl, accessToken ->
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
        }
    }

    val lanDiscovery = remember(context) { TvLanDiscovery(context) }
    val discoveredServers by lanDiscovery.servers.collectAsState()
    val savedServers by repository.savedServers.collectAsState()

    DisposableEffect(Unit) {
        pairingInfo = runCatching { pairingServer.start() }.getOrNull()
        lanDiscovery.start()
        onDispose {
            pairingServer.close()
            lanDiscovery.stop()
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        TvCinematicBackdrop(imageUrl = null)

        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 56.dp, vertical = 38.dp),
        ) {
            // 顶部真实官方 BrandMark + 标题
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Image(
                    painter = painterResource(id = R.drawable.brandmark),
                    contentDescription = "MoviePilot",
                    modifier = Modifier
                        .size(44.dp)
                        .clip(RoundedCornerShape(11.dp)),
                )
                Column {
                    Text(
                        text = "MoviePilot TV",
                        color = TvPalette.TextPrimary,
                        fontSize = 26.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = "客厅影院 · Android TV",
                        color = TvPalette.TextSecondary,
                        fontSize = 13.5.sp,
                    )
                }
            }

            Spacer(Modifier.height(28.dp))

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                horizontalArrangement = Arrangement.spacedBy(32.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // 左侧：扫码免密配对卡片
                TvGlassPanel(
                    modifier = Modifier
                        .weight(1.18f)
                        .fillMaxWidth(),
                    contentPadding = PaddingValues(28.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(24.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(184.dp)
                                .clip(RoundedCornerShape(18.dp))
                                .background(Color.White)
                                .padding(10.dp),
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

                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(
                                text = "手机扫码免密登录",
                                color = TvPalette.TextPrimary,
                                fontSize = 22.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(
                                text = statusText,
                                color = TvPalette.TextSecondary,
                                fontSize = 13.5.sp,
                                lineHeight = 20.sp,
                            )
                            if (pairingInfo != null) {
                                Column(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(Color(0x22FFFFFF))
                                        .border(1.dp, TvPalette.SpecularRim, RoundedCornerShape(14.dp))
                                        .padding(horizontal = 16.dp, vertical = 10.dp),
                                ) {
                                    Text("屏幕配对码", color = TvPalette.TextMuted, fontSize = 11.sp)
                                    Text(
                                        text = pairingInfo!!.displayCode,
                                        color = Color.White,
                                        fontSize = 21.sp,
                                        fontWeight = FontWeight.Bold,
                                        fontFamily = FontFamily.Monospace,
                                        maxLines = 1,
                                        softWrap = false,
                                    )
                                    Text(
                                        text = pairingInfo!!.endpoint,
                                        color = TvPalette.TextMuted,
                                        fontSize = 11.sp,
                                        fontFamily = FontFamily.Monospace,
                                        maxLines = 1,
                                        softWrap = false,
                                    )
                                }
                            }
                            TvGlassPillButton(
                                text = "刷新二维码",
                                icon = Icons.Rounded.Refresh,
                                onClick = {
                                    pairingInfo = runCatching { pairingServer.start() }.getOrNull()
                                    statusText = "二维码已刷新，请使用手机扫码"
                                },
                            )
                        }
                    }
                }

                // 右侧：局域网自动发现 + 手动登录
                TvGlassPanel(
                    modifier = Modifier
                        .weight(0.88f)
                        .fillMaxWidth(),
                    contentPadding = PaddingValues(28.dp),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(Icons.Rounded.Wifi, contentDescription = null, tint = TvPalette.Accent)
                            Text(
                                text = "局域网服务与账号登录",
                                color = TvPalette.TextPrimary,
                                fontSize = 20.sp,
                                fontWeight = FontWeight.Bold,
                            )
                        }

                        val allCandidates = remember(discoveredServers, savedServers) {
                            val list = mutableListOf<TvDiscoveredServer>()
                            discoveredServers.forEach { list.add(it) }
                            savedServers.forEach { saved ->
                                if (list.none { it.url == saved.url }) {
                                    list.add(TvDiscoveredServer(name = saved.name.ifBlank { saved.url }, url = saved.url, detail = "最近连接"))
                                }
                            }
                            list
                        }

                        if (allCandidates.isEmpty()) {
                            Text(
                                text = "正在搜索同局域网内的 MoviePilot 服务…\n也可以直接点击下方手动输入地址与账号登录。",
                                color = TvPalette.TextSecondary,
                                fontSize = 13.5.sp,
                                lineHeight = 20.sp,
                            )
                        } else {
                            allCandidates.take(4).forEach { candidate ->
                                TvGlassPillButton(
                                    text = "${candidate.name}  ·  ${candidate.detail}",
                                    icon = Icons.Rounded.Dns,
                                    onClick = {
                                        manualServer = candidate.url
                                        manualError = null
                                        showManualDialog = true
                                    },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }

                        Spacer(Modifier.height(6.dp))

                        TvGlassPillButton(
                            text = "手动输入服务地址与密码登录",
                            icon = Icons.Rounded.Key,
                            primary = true,
                            onClick = {
                                manualError = null
                                showManualDialog = true
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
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
                    modifier = Modifier.width(500.dp),
                    contentPadding = PaddingValues(28.dp),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Text(
                            text = "连接 MoviePilot 服务",
                            color = TvPalette.TextPrimary,
                            fontSize = 21.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        val fieldColors = OutlinedTextFieldDefaults.colors(
                            focusedTextColor = Color.White,
                            unfocusedTextColor = TvPalette.TextPrimary,
                            focusedBorderColor = TvPalette.Accent,
                            unfocusedBorderColor = TvPalette.SpecularRim,
                            focusedLabelColor = TvPalette.Accent,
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
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            TvGlassPillButton(
                                text = "取消",
                                enabled = !manualBusy,
                                onClick = { showManualDialog = false },
                                modifier = Modifier.weight(1f),
                            )
                            TvGlassPillButton(
                                text = if (manualBusy) "正在连接…" else "登录",
                                primary = true,
                                enabled = !manualBusy && manualServer.isNotBlank() && manualUser.isNotBlank(),
                                onClick = {
                                    manualBusy = true
                                    manualError = null
                                    scope.launch {
                                        repository.secretStore.keepLogin = true
                                        repository.secretStore.allowSelfSignedTls = true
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
