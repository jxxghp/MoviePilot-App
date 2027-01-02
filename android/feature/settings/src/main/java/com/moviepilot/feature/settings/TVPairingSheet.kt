package com.moviepilot.feature.settings

import android.content.Context
import android.content.ContextWrapper
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeSettingsDivider
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.pluginhost.runtime.AndroidPluginScanOptions
import com.moviepilot.pluginhost.runtime.AndroidPluginScanOutcome
import com.moviepilot.pluginhost.runtime.AndroidPluginScannerLauncher
import com.moviepilot.pluginhost.runtime.AndroidPluginScannerSheet
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.TVPairingTarget
import kotlinx.coroutines.launch

private sealed interface AndroidTVPairingStage {
    data object Ready : AndroidTVPairingStage
    data class Confirm(val target: TVPairingTarget, val submitting: Boolean = false) : AndroidTVPairingStage
    data class Succeeded(val target: TVPairingTarget) : AndroidTVPairingStage
}

/** Android 端「扫一扫配对电视端」免密授权半模态，复用原生 CameraX + ZXing 扫码器。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TVPairingSheet(
    repository: MoviePilotRepository,
    serverUrl: String,
    userName: String,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val scanOwner = remember { Any() }
    val scannerLauncher = remember(context) {
        AndroidPluginScannerLauncher(context = context, activity = { context.findComponentActivity() })
    }

    var stage by remember { mutableStateOf<AndroidTVPairingStage>(AndroidTVPairingStage.Ready) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var showManualInput by remember { mutableStateOf(false) }
    var manualUrl by remember { mutableStateOf("") }

    DisposableEffect(scannerLauncher) {
        onDispose { scannerLauncher.dispose() }
    }

    fun parseAndConfirm(raw: String) {
        val parsed = TVPairingTarget.parse(raw)
        if (parsed == null) {
            errorMessage = strings.text("未识别为有效的局域网电视端配对二维码，请对准电视端二维码重试。")
            return
        }
        errorMessage = null
        stage = AndroidTVPairingStage.Confirm(parsed, submitting = false)
    }

    fun startCameraScan() {
        errorMessage = null
        scannerLauncher.start(
            owner = scanOwner,
            options = AndroidPluginScanOptions(prompt = strings.text("对准电视端屏幕上的配对二维码")),
        ) { outcome ->
            when (outcome) {
                is AndroidPluginScanOutcome.Decoded -> parseAndConfirm(outcome.value)
                is AndroidPluginScanOutcome.Cancelled -> Unit
                is AndroidPluginScanOutcome.Failed -> {
                    errorMessage = outcome.message
                }
            }
        }
    }

    val activePresentation = scannerLauncher.presentation
    if (activePresentation != null) {
        AndroidPluginScannerSheet(session = activePresentation, launcher = scannerLauncher)
    }

    NativeGlassSheet(
        onDismissRequest = onDismiss,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "连接电视端",
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                )
                IconButton(onClick = onDismiss) {
                    Icon(
                        imageVector = Icons.Rounded.Close,
                        contentDescription = "关闭",
                        tint = colors.textSecondary,
                    )
                }
            }
            when (val current = stage) {
                AndroidTVPairingStage.Ready -> {
                    Box(
                        modifier = Modifier
                            .size(72.dp)
                            .clip(CircleShape)
                            .background(colors.accent.copy(alpha = 0.16f)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Tv,
                            contentDescription = null,
                            tint = colors.accent,
                            modifier = Modifier.size(34.dp),
                        )
                    }

                    Text(
                        text = "扫描电视端配对二维码",
                        color = colors.textPrimary,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = moviePilotText("打开电视端连接页，扫描屏幕二维码并确认后，即可将当前账号免密同步至电视端。"),
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                        textAlign = TextAlign.Center,
                    )

                    if (!errorMessage.isNullOrBlank()) {
                        ErrorBanner(errorMessage!!, colors.danger)
                    }

                    Button(
                        onClick = { startCameraScan() },
                        modifier = Modifier.fillMaxWidth().height(50.dp),
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent),
                    ) {
                        Icon(Icons.Outlined.QrCodeScanner, contentDescription = null, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("打开扫一扫", fontWeight = FontWeight.SemiBold)
                    }

                    TextButton(onClick = { showManualInput = !showManualInput }) {
                        Text(
                            text = if (showManualInput) "收起手动粘贴链接" else "无法扫码？手动粘贴配对链接",
                            color = colors.accent,
                            fontSize = 13.sp,
                        )
                    }

                    if (showManualInput) {
                        OutlinedTextField(
                            value = manualUrl,
                            onValueChange = { manualUrl = it },
                            singleLine = true,
                            placeholder = { Text("http://192.168.1.x:端口/pair?t=...") },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        OutlinedButton(
                            onClick = { parseAndConfirm(manualUrl) },
                            enabled = manualUrl.isNotBlank(),
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(14.dp),
                        ) {
                            Text("识别配对链接")
                        }
                    }
                }

                is AndroidTVPairingStage.Confirm -> {
                    val target = current.target
                    Box(
                        modifier = Modifier
                            .size(68.dp)
                            .clip(CircleShape)
                            .background(colors.accent.copy(alpha = 0.16f)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Icons.Rounded.Tv, contentDescription = null, tint = colors.accent, modifier = Modifier.size(32.dp))
                    }

                    Text(
                        text = moviePilotText("确认授权登录电视端"),
                        color = colors.textPrimary,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = moviePilotText("请核对以下信息与电视屏幕一致，确认后将使用当前登录凭据为电视端免密登录。"),
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                        textAlign = TextAlign.Center,
                    )

                    CinematicPanel(padding = 0.dp, cornerRadius = 18.dp, showsShadow = false) {
                        Column(Modifier.fillMaxWidth()) {
                            PairingInfoRow(moviePilotText("电视端地址"), target.displayEndpoint, monospaced = true)
                            target.displayCode?.let { code ->
                                NativeSettingsDivider()
                                PairingInfoRow("屏幕配对码", code, monospaced = true, accent = true)
                            }
                            NativeSettingsDivider()
                            PairingInfoRow("授权服务", serverUrl.removePrefix("https://").removePrefix("http://"))
                            NativeSettingsDivider()
                            PairingInfoRow("登录账号", userName.ifBlank { "当前账号" })
                        }
                    }

                    if (!errorMessage.isNullOrBlank()) {
                        ErrorBanner(errorMessage!!, colors.danger)
                    }

                    Button(
                        onClick = {
                            errorMessage = null
                            stage = current.copy(submitting = true)
                            scope.launch {
                                val result = repository.authorizeTVPairing(target)
                                result.onSuccess {
                                    stage = AndroidTVPairingStage.Succeeded(target)
                                }.onFailure { err ->
                                    errorMessage = err.message ?: "授权失败，请重试"
                                    stage = AndroidTVPairingStage.Confirm(target, submitting = false)
                                }
                            }
                        },
                        enabled = !current.submitting,
                        modifier = Modifier.fillMaxWidth().height(50.dp),
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent),
                    ) {
                        if (current.submitting) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(18.dp),
                                strokeWidth = 2.dp,
                                color = Color.White,
                            )
                            Spacer(Modifier.width(8.dp))
                            Text(moviePilotText("正在授权电视端…"), fontWeight = FontWeight.SemiBold)
                        } else {
                            Text("确认免密授权", fontWeight = FontWeight.SemiBold)
                        }
                    }

                    TextButton(
                        onClick = {
                            errorMessage = null
                            stage = AndroidTVPairingStage.Ready
                            startCameraScan()
                        },
                        enabled = !current.submitting,
                    ) {
                        Text("重新扫描", color = colors.textSecondary)
                    }
                }

                is AndroidTVPairingStage.Succeeded -> {
                    Box(
                        modifier = Modifier
                            .size(78.dp)
                            .clip(CircleShape)
                            .background(colors.success.copy(alpha = 0.16f)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.CheckCircle,
                            contentDescription = null,
                            tint = colors.success,
                            modifier = Modifier.size(44.dp),
                        )
                    }
                    Text(
                        text = moviePilotText("已授权电视端登录"),
                        color = colors.textPrimary,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    Text(
                        text = moviePilotText("电视端（%@）将在数秒内自动进入影院首页。", current.target.displayEndpoint),
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                        textAlign = TextAlign.Center,
                    )
                    Button(
                        onClick = onDismiss,
                        modifier = Modifier.fillMaxWidth().height(50.dp),
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accent),
                    ) {
                        Text("完成", fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
private fun PairingInfoRow(
    title: String,
    value: String,
    monospaced: Boolean = false,
    accent: Boolean = false,
) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 13.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, color = colors.textSecondary, fontSize = 14.sp)
        Spacer(Modifier.width(12.dp))
        Text(
            text = value,
            color = if (accent) colors.accent else colors.textPrimary,
            fontSize = if (accent) 16.sp else 14.sp,
            fontWeight = FontWeight.SemiBold,
            fontFamily = if (monospaced) FontFamily.Monospace else FontFamily.Default,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ErrorBanner(message: String, dangerColor: Color) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(dangerColor.copy(alpha = 0.14f))
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(Icons.Rounded.ErrorOutline, contentDescription = null, tint = dangerColor, modifier = Modifier.size(18.dp))
        Text(message, color = dangerColor, fontSize = 13.sp)
    }
}

private tailrec fun Context.findComponentActivity(): ComponentActivity? = when (this) {
    is ComponentActivity -> this
    is ContextWrapper -> baseContext.findComponentActivity()
    else -> null
}
