package com.moviepilot.pluginhost.runtime

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalAppearanceStore
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalNativeAppLanguage
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.nativeSystemLanguage
import com.moviepilot.pluginhost.VuePluginChromeController
import com.moviepilot.pluginhost.VuePluginConfirmation
import com.moviepilot.pluginhost.VuePluginSessionPayload
import com.moviepilot.pluginhost.VuePluginSurface
import com.moviepilot.rustbridge.DirectHttp
import com.moviepilot.rustbridge.RustCoreBridge
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.Request
import java.util.concurrent.TimeUnit

private data class RemotePluginEntryMeta(
    val id: String,
    val url: String,
    val name: String?,
    val sourcePluginId: String?,
    val version: String?,
    val bundleHash: String?,
) {
    val preferredCacheVersion: String
        get() {
            val hash = bundleHash?.trim().orEmpty()
            val ver = version?.trim().orEmpty()
            return when {
                hash.isNotEmpty() && ver.isNotEmpty() -> "$ver-$hash"
                hash.isNotEmpty() -> hash
                else -> ver
            }
        }
}

/**
 * Android 端本地预热极简联邦运行时宿主（Route A）：
 * - 透明 `WebView` 直接叠加在 Compose 原生背景上，自动响应深浅主题、Material You 与 AMOLED 纯黑；
 * - 零前端 3000 端口依赖，零 WebView Bearer Token 暴露；
 * - 独立页失败时提供重新加载和兼容网页入口，内嵌仪表板由宿主移除。
 */
@Composable
fun LocalPluginShellWebView(
    pluginId: String,
    session: VuePluginSessionPayload,
    surface: VuePluginSurface = VuePluginSurface.DataPage,
    mountProps: JsonObject = JsonObject(emptyMap()),
    dashboardActive: Boolean = true,
    chromeController: VuePluginChromeController? = null,
    pluginHasPage: Boolean = false,
    onFallbackToLegacy: () -> Unit,
    onDashboardUnavailable: (() -> Unit)? = null,
    onRequestExit: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val colors = LocalMoviePilotColors.current
    val appearance = LocalAppearanceStore.current
    val fontScale = LocalDensity.current.fontScale
    val layoutDir = LocalLayoutDirection.current
    val safePadding = WindowInsets.systemBars.union(WindowInsets.displayCutout).asPaddingValues()
    val activeLocale = session.locale?.takeIf { it.isNotBlank() }
        ?: (LocalNativeAppLanguage.current ?: nativeSystemLanguage()).tag
    val safeTopDp = safePadding.calculateTopPadding().value
    val safeBottomDp = safePadding.calculateBottomPadding().value
    val safeLeftDp = safePadding.calculateLeftPadding(layoutDir).value
    val safeRightDp = safePadding.calculateRightPadding(layoutDir).value
    val backHandler = remember { android.os.Handler(android.os.Looper.getMainLooper()) }
    val pendingBackFallback = remember { mutableStateOf<Runnable?>(null) }

    var reloadNonce by remember { mutableIntStateOf(0) }
    var activeSlot by remember { mutableStateOf<PooledAndroidPluginWebView?>(null) }
    var isMounted by remember(pluginId, surface, reloadNonce) { mutableStateOf(false) }
    val isEmbeddedDashboard = surface == VuePluginSurface.Dashboard
    var measuredDashboardHeightDp by remember(pluginId, surface, reloadNonce) { mutableStateOf<Float?>(null) }
    var errorMessage by remember(pluginId, surface, reloadNonce) { mutableStateOf<String?>(null) }
    var activeToast by remember { mutableStateOf<AndroidPluginToast?>(null) }
    var standaloneConfirm by remember { mutableStateOf<VuePluginConfirmation?>(null) }

    // Activity 作用域原生能力回调（权限申请、相册/相机/文件选取、设备认证、屏幕常亮、DeepLink 路由与播放）
    val pendingPermissionCb = remember { mutableStateOf<((Boolean) -> Unit)?>(null) }
    val pendingAuthCb = remember { mutableStateOf<((Boolean, String) -> Unit)?>(null) }

    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val cb = pendingPermissionCb.value
        pendingPermissionCb.value = null
        cb?.invoke(granted)
    }
    val authLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val cb = pendingAuthCb.value
        pendingAuthCb.value = null
        cb?.invoke(result.resultCode == Activity.RESULT_OK, "deviceCredential")
    }

    val pickerLauncher = remember(context) { AndroidPluginPickerLauncher(context, { context.findHostActivity() as? ComponentActivity }) }
    val scannerLauncher = remember(context) { AndroidPluginScannerLauncher(context, { context.findHostActivity() as? ComponentActivity }) }
    val activityHost = remember(context) {
        object : AndroidPluginActivityHost {
            /** 不覆盖尚未返回的系统权限回调；失败由调用方按未获授权处理。 */
            override fun requestPermission(permission: String, onResult: (Boolean) -> Unit) {
                if (pendingPermissionCb.value != null) throw IllegalStateException("已有系统权限请求正在使用")
                pendingPermissionCb.value = onResult
                try { permissionLauncher.launch(permission) } catch (error: Exception) {
                    pendingPermissionCb.value = null
                    onResult(false)
                }
            }

            /** 媒体与文件都交由请求级 registry 驱动，避免共享回调槽被复用覆盖。 */
            override fun pickMedia(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) = pickerLauncher.pick(owner, options, onResult)

            /** 过滤语义已规范化，HTML 与 SDK 使用同一套忙碌与回调隔离。 */
            override fun pickFile(owner: Any, options: AndroidPluginPickerOptions, onResult: (AndroidPluginPickerOutcome) -> Unit) = pickerLauncher.pick(owner, options, onResult)

            /** 系统交互归属撤销后，旧 registry 回调不再可投递。 */
            override fun cancelPicker(owner: Any) = pickerLauncher.cancel(owner)

            /** 应用内相机和随包 decoder 由独立 owner 协调，不复用选择器 callback。 */
            override fun scanCode(owner: Any, options: AndroidPluginScanOptions, onResult: (AndroidPluginScanOutcome) -> Unit) = scannerLauncher.start(owner, options, onResult)

            /** 先撤销请求，再由实际相机 CLOSED 与界面移除共同释放租约。 */
            override fun cancelScan(owner: Any) = scannerLauncher.cancel(owner)

            /** 仅改变当前前台 Activity 窗口的常亮标志。 */
            override fun setKeepAwake(enabled: Boolean) {
                val act = context.findHostActivity() ?: return
                if (enabled) {
                    act.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            }

            /** 深链限定本应用处理，不从扫码结果隐式调用。 */
            override fun openDeepLink(deepLink: String) {
                runCatching {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(deepLink)).apply {
                        setPackage(context.packageName)
                        addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    }
                    context.startActivity(intent)
                }
            }

            @Suppress("DEPRECATION")
            /** 系统设备凭据交互独立于扫码和媒体选择器。 */
            override fun authenticate(reason: String, onResult: (Boolean, String) -> Unit) {
                val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                val intent = km?.createConfirmDeviceCredentialIntent("身份验证", reason)
                if (intent == null) {
                    onResult(false, "none")
                    return
                }
                pendingAuthCb.value = onResult
                authLauncher.launch(intent)
            }
        }
    }

    val visualTokens = remember(colors, appearance.pureBlackDark, fontScale) {
        AndroidPluginVisualTokens.from(colors, appearance, fontScale)
    }

    val webAlpha by animateFloatAsState(
        targetValue = if (isMounted && errorMessage == null) 1f else 0f,
        animationSpec = tween(durationMillis = 160),
        label = "pluginShellFadeIn",
    )

    val dismissHostPage: () -> Unit = {
        pendingBackFallback.value?.let { backHandler.removeCallbacks(it) }
        pendingBackFallback.value = null
        if (chromeController != null) {
            chromeController.shouldDismiss = true
        } else {
            onRequestExit?.invoke()
        }
    }

    val dispatchNavBackOrDismiss: () -> Boolean = {
        val slot = activeSlot
        if (!isMounted || slot == null) {
            false
        } else {
            pendingBackFallback.value?.let { backHandler.removeCallbacks(it) }
            val fallback = Runnable {
                pendingBackFallback.value = null
                dismissHostPage()
            }
            pendingBackFallback.value = fallback
            backHandler.postDelayed(fallback, 500L)
            slot.bridge.sendNavBack()
            true
        }
    }

    // 返回键透传给壳内 `nav.back`：若插件内有弹窗/遮罩则仅关闭内层（`handled == true`），否则退出插件页
    BackHandler(enabled = isMounted && standaloneConfirm == null && chromeController?.confirmation == null) {
        if (!dispatchNavBackOrDismiss()) {
            dismissHostPage()
        }
    }

    // 实时同步主题与外观变更到运行中插件，无需重载 WebView
    LaunchedEffect(visualTokens, activeSlot) {
        activeSlot?.bridge?.sendVisualTokens(visualTokens)
    }

    // 自动消失 Toast
    LaunchedEffect(activeToast?.id) {
        if (activeToast != null) {
            delay(2600L)
            activeToast = null
        }
    }

    // 挂载远程插件
    LaunchedEffect(pluginId, surface, session.serverUrl, session.authToken, mountProps, reloadNonce) {
        isMounted = false
        errorMessage = null
        chromeController?.isReady = false

        activeSlot?.let { old ->
            activeSlot = null
            if (isEmbeddedDashboard) {
                clearDashboardEmbedStyle(old.webView)
            }
            if (!AndroidPluginCapsuleManager.isSlotParked(old)) {
                AndroidPluginWebViewPool.release(old, context)
            }
        }

        fun bindLiveSlotCallbacks(slot: PooledAndroidPluginWebView, resolvedPluginName: String) {
            slot.bridge.nativeCapabilities.activityHost = activityHost
            slot.bridge.nativeCapabilities.activePluginId = pluginId
            slot.bridge.onOpenRoute = { deepLink ->
                activityHost.openDeepLink(deepLink)
            }
            slot.bridge.onPluginMounted = { _, _ ->
                isMounted = true
                errorMessage = null
                chromeController?.isReady = true
            }
            slot.bridge.onPluginError = { _, msg, _ ->
                isMounted = false
                errorMessage = msg
                chromeController?.isReady = false
            }
            slot.bridge.onPluginClose = {
                dismissHostPage()
            }
            slot.bridge.onPluginMinimize = { reqId, payload ->
                val keepOutside = (payload["keepOutsideApp"] as? JsonPrimitive)?.let { it.content == "true" } ?: false
                val reqOverlay = (payload["requestOverlayPermission"] as? JsonPrimitive)?.let { it.content == "true" } ?: false
                val overlayGranted = AndroidPluginCapsuleManager.canDrawSystemOverlays(context)
                if (keepOutside && reqOverlay && !overlayGranted) {
                    AndroidPluginCapsuleManager.openOverlayPermissionSettings(context)
                }
                val snap = PluginCapsuleSnapshot.fromMinimizePayload(
                    pluginId = pluginId,
                    fallbackName = chromeController?.title?.takeIf { it.isNotBlank() } ?: resolvedPluginName,
                    payload = payload,
                )
                if (reqId.isNotBlank()) {
                    slot.bridge.sendSimpleSuccess(
                        reqId,
                        "minimized" to true,
                        "overlaySupported" to true,
                        "overlayGranted" to overlayGranted,
                    )
                }
                AndroidPluginCapsuleManager.parkSession(
                    context = context,
                    session = MinimizedAndroidPluginSession(
                        pluginId = pluginId,
                        pluginName = snap.pluginName,
                        surface = surface,
                        pluginHasPage = pluginHasPage,
                        mountProps = mountProps,
                        serverUrl = session.serverUrl,
                        slot = slot,
                        snapshot = snap,
                    ),
                )
                activeSlot = null
                dismissHostPage()
            }
            slot.bridge.onCapsuleUpdate = { patch ->
                AndroidPluginCapsuleManager.updateActiveSnapshot(patch)
            }
            slot.bridge.onPluginRestore = { reqId ->
                if (reqId.isNotBlank()) {
                    slot.bridge.sendSimpleSuccess(reqId, "restored" to true)
                }
            }
            slot.bridge.onNavBackResult = { handled ->
                pendingBackFallback.value?.let { backHandler.removeCallbacks(it) }
                pendingBackFallback.value = null
                if (!handled) {
                    dismissHostPage()
                }
            }
            slot.bridge.onHeaderUpdate = { title, actions ->
                if (chromeController != null) {
                    if (title.isNotBlank()) chromeController.title = title
                    chromeController.actions = actions
                }
            }
            slot.bridge.onToast = { toast ->
                activeToast = toast
            }
            slot.bridge.onConfirm = { conf ->
                if (chromeController != null) {
                    chromeController.confirmation = conf
                } else {
                    standaloneConfirm = conf
                }
            }
            slot.onRenderProcessGone = {
                isMounted = false
                errorMessage = "插件渲染进程异常中断，请重新加载。"
                chromeController?.isReady = false
            }

            if (chromeController != null) {
                chromeController.invokeActionHandler = { aid -> slot.bridge.sendHostAction(aid) }
                chromeController.requestCloseHandler = {
                    dispatchNavBackOrDismiss()
                }
                chromeController.respondConfirmationHandler = { cid, confirmed ->
                    slot.bridge.sendConfirmResult(cid, confirmed)
                }
            }
        }

        // 若该插件正处于最小化胶囊保活状态，零重载直接恢复原 WebView 实例
        val resumed = AndroidPluginCapsuleManager.consumeMatchingSession(
            pluginId = pluginId,
            serverUrl = session.serverUrl,
            surface = surface,
            pluginHasPage = pluginHasPage,
            mountProps = mountProps,
        )
        if (resumed != null) {
            val slot = resumed.slot
            slot.interceptor.updateSession(session)
            slot.bridge.updateSession(session)
            activeSlot = slot
            bindLiveSlotCallbacks(slot, resumed.pluginName)
            slot.bridge.sendVisualTokens(visualTokens)
            isMounted = true
            errorMessage = null
            chromeController?.isReady = true
            return@LaunchedEffect
        }

        val remoteResult = withContext(Dispatchers.IO) {
            fetchRemoteDescriptor(session, pluginId, locale = activeLocale)
        }
        val descriptor = remoteResult.getOrElse { err ->
            errorMessage = err.message ?: "无法从后端获取联邦插件入口。"
            return@LaunchedEffect
        }
        val plan = RustCoreBridge.normalizePluginRemoteEntry(
            pluginId = descriptor.sourcePluginId ?: descriptor.id,
            versionOrHash = descriptor.preferredCacheVersion,
            rawRemoteUrl = descriptor.url,
        )
        if (plan == null) {
            errorMessage = "联邦插件入口路径不符合安全规范。"
            return@LaunchedEffect
        }

        val slot = AndroidPluginWebViewPool.acquire(context, session)
        activeSlot = slot
        bindLiveSlotCallbacks(slot, descriptor.name ?: pluginId)

        val mountPayload = buildMountPayload(
            pluginId = pluginId,
            descriptor = descriptor,
            virtualEntryUrl = "${PluginShellRequestInterceptor.VIRTUAL_ORIGIN}${plan.virtualEntryPath}",
            surface = surface,
            pluginHasPage = pluginHasPage,
            session = session,
            visualTokens = visualTokens,
            mountProps = mountProps,
            locale = activeLocale,
            safeTopDp = safeTopDp,
            safeBottomDp = safeBottomDp,
            safeLeftDp = safeLeftDp,
            safeRightDp = safeRightDp,
        )
        slot.whenShellReady {
            slot.bridge.sendToWeb("plugin.mount", payload = mountPayload)
        }
    }

    // 内嵌仪表板按真实 DOM 内容高度收缩，避免 `100vh` / `fillMaxSize` 造成底部大面积强制留白。
    LaunchedEffect(isEmbeddedDashboard, isMounted, dashboardActive, activeSlot) {
        val slot = activeSlot
        if (!isEmbeddedDashboard || !isMounted || !dashboardActive || slot == null) return@LaunchedEffect
        val measureOnce = {
            slot.webView.evaluateJavascript(DASHBOARD_MEASURE_JS) { raw ->
                val measured = raw?.trim()?.trim('"')?.toFloatOrNull() ?: return@evaluateJavascript
                if (!measured.isFinite() || measured <= 0f) return@evaluateJavascript
                val clamped = measured.coerceIn(DASHBOARD_MIN_HEIGHT_DP, DASHBOARD_MAX_HEIGHT_DP)
                val previous = measuredDashboardHeightDp
                if (previous == null || abs(clamped - previous) >= 2f) {
                    measuredDashboardHeightDp = clamped
                }
            }
        }
        measureOnce()
        for (waitMs in longArrayOf(120L, 300L, 650L, 1200L)) {
            delay(waitMs)
            measureOnce()
        }
        while (true) {
            delay(1500L)
            measureOnce()
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            pickerLauncher.dispose()
            scannerLauncher.dispose()
            pendingBackFallback.value?.let { backHandler.removeCallbacks(it) }
            pendingBackFallback.value = null
            chromeController?.invokeActionHandler = null
            chromeController?.requestCloseHandler = null
            chromeController?.respondConfirmationHandler = null
            activeSlot?.let { slot ->
                activeSlot = null
                if (isEmbeddedDashboard) {
                    clearDashboardEmbedStyle(slot.webView)
                }
                if (!AndroidPluginCapsuleManager.isSlotParked(slot)) {
                    AndroidPluginWebViewPool.release(slot, context)
                }
            }
        }
    }

    // 联邦入口缺失、组件加载或渲染失败均不在仪表板内展示网页错误页。
    if (isEmbeddedDashboard && onDashboardUnavailable != null && errorMessage != null) {
        LaunchedEffect(pluginId, mountProps) { onDashboardUnavailable() }
        return
    }

    val containerModifier = if (isEmbeddedDashboard) {
        modifier
            .fillMaxWidth()
            .height((measuredDashboardHeightDp ?: DASHBOARD_INITIAL_HEIGHT_DP).dp)
    } else {
        modifier.fillMaxSize()
    }

    Box(modifier = containerModifier) {
        val currentSlot = activeSlot
        if (currentSlot != null) {
            AndroidView(
                factory = { ctx ->
                    FrameLayout(ctx).apply {
                        setBackgroundColor(android.graphics.Color.TRANSPARENT)
                        attachPooledWebView(this, currentSlot.webView)
                    }
                },
                update = { container ->
                    attachPooledWebView(container, currentSlot.webView)
                },
                modifier = Modifier
                    .fillMaxSize()
                    .alpha(webAlpha),
            )
        }

        val err = errorMessage
        if (err != null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 20.dp),
                contentAlignment = Alignment.Center,
            ) {
                CinematicPanel(padding = 20.dp) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.WarningAmber,
                            contentDescription = null,
                            tint = colors.warning,
                            modifier = Modifier.size(30.dp),
                        )
                        Text(
                            text = "本地运行时加载插件失败",
                            color = colors.textPrimary,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Bold,
                        )
                        Text(
                            text = err,
                            color = colors.textSecondary,
                            fontSize = 13.sp,
                            textAlign = TextAlign.Center,
                        )
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                            modifier = Modifier.padding(top = 4.dp),
                        ) {
                            Button(
                                onClick = { reloadNonce += 1 },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = colors.accent,
                                    contentColor = colors.primaryButtonFg,
                                ),
                            ) {
                                Text("重新加载")
                            }
                            OutlinedButton(onClick = onFallbackToLegacy) {
                                Text("用兼容网页容器打开", color = colors.textPrimary)
                            }
                        }
                        if (chromeController != null || onRequestExit != null) {
                            TextButton(onClick = dismissHostPage) {
                                Text("返回上一页", color = colors.textSecondary)
                            }
                        }
                    }
                }
            }
        } else if (!isMounted) {
            NativeCardListSkeleton(
                style = SkeletonCardStyle.FormPanel,
                count = if (isEmbeddedDashboard) 1 else 3,
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 16.dp),
                modifier = Modifier.fillMaxSize(),
            )
        }

        AnimatedVisibility(
            visible = activeToast != null,
            enter = fadeIn(tween(150)),
            exit = fadeOut(tween(180)),
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(horizontal = 16.dp, vertical = 20.dp),
        ) {
            activeToast?.let { toast ->
                val (icon, tint) = when (toast.level.lowercase()) {
                    "success" -> Icons.Outlined.CheckCircle to colors.success
                    "warning" -> Icons.Outlined.WarningAmber to colors.warning
                    "error" -> Icons.Outlined.ErrorOutline to colors.danger
                    else -> Icons.Outlined.Info to colors.accent
                }
                Surface(
                    shape = RoundedCornerShape(14.dp),
                    color = colors.surfaceContainerHigh,
                    border = BorderStroke(1.dp, colors.divider),
                    shadowElevation = 6.dp,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                    ) {
                        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
                        Text(toast.message, color = colors.textPrimary, fontSize = 14.sp)
                    }
                }
            }
        }
    }

    scannerLauncher.presentation?.let { AndroidPluginScannerSheet(it, scannerLauncher) }

    standaloneConfirm?.let { conf ->
        AlertDialog(
            onDismissRequest = {
                standaloneConfirm = null
                activeSlot?.bridge?.sendConfirmResult(conf.id, false)
            },
            title = { Text(conf.title) },
            text = { Text(conf.message) },
            confirmButton = {
                TextButton(
                    onClick = {
                        standaloneConfirm = null
                        activeSlot?.bridge?.sendConfirmResult(conf.id, true)
                    },
                ) {
                    Text(conf.confirmText, color = if (conf.destructive) colors.danger else colors.accent)
                }
            },
            dismissButton = {
                TextButton(
                    onClick = {
                        standaloneConfirm = null
                        activeSlot?.bridge?.sendConfirmResult(conf.id, false)
                    },
                ) {
                    Text(conf.cancelText)
                }
            },
        )
    }
}

/** 内嵌仪表板最小/初始/最大高度（dp），避免矮卡片被强制拉高或极端高度撑爆页面。 */
private const val DASHBOARD_MIN_HEIGHT_DP = 48f
private const val DASHBOARD_INITIAL_HEIGHT_DP = 140f
private const val DASHBOARD_MAX_HEIGHT_DP = 640f

/**
 * 注入到内嵌仪表板 WebView 的自适应高度脚本：
 * - 解除 `plugin-shell` 面向独立页面的 `100vh` 最小高度与多余上下留白；
 * - 返回 `.mp-shell-mount-stage` 真实渲染高度（CSS px ≈ dp），供外层 Compose 容器收缩贴合内容。
 */
private const val DASHBOARD_MEASURE_JS = """
(function() {
  try {
    var id = 'mp-dashboard-embed-style';
    if (!document.getElementById(id)) {
      var style = document.createElement('style');
      style.id = id;
      style.textContent = [
        'html,body,#app,.v-application,.v-application__wrap,.v-main,.mp-shell-root{min-height:0!important;min-block-size:0!important;height:auto!important;}',
        '.mp-shell-root{padding-block:0 4px!important;}',
        '.mp-shell-mount-stage{display:flow-root!important;}'
      ].join('');
      (document.head || document.documentElement).appendChild(style);
    }
    var target = document.querySelector('.mp-shell-mount-stage') || document.querySelector('.mp-shell-root') || document.body;
    if (!target) return 0;
    var h = 0;
    if (target.classList && target.classList.contains('mp-shell-mount-stage')) {
      var root = target.closest('.mp-shell-root');
      var padTop = 0, padBottom = 0;
      if (root && window.getComputedStyle) {
        var cs = window.getComputedStyle(root);
        padTop = parseFloat(cs.paddingTop) || 0;
        padBottom = parseFloat(cs.paddingBottom) || 0;
      }
      h = target.getBoundingClientRect().height + padTop + padBottom;
      var firstChild = target.firstElementChild;
      if (firstChild) {
        h = Math.max(h, firstChild.getBoundingClientRect().height + padTop + padBottom);
      }
    } else {
      h = Math.max(target.getBoundingClientRect().height, target.scrollHeight || 0);
    }
    if (!isFinite(h) || h <= 0) return 0;
    return Math.ceil(h);
  } catch (e) {
    return 0;
  }
})();
"""

/** 回收共享 WebView 槽位前清理仪表板内嵌样式，防止影响后续复用的全屏插件页。 */
private fun clearDashboardEmbedStyle(webView: android.webkit.WebView) {
    runCatching {
        webView.evaluateJavascript(
            "(function(){try{var s=document.getElementById('mp-dashboard-embed-style');if(s&&s.parentNode)s.parentNode.removeChild(s);}catch(e){}})();",
            null,
        )
    }
}

/** 从 Compose 上下文包装链中解析当前 Activity，不保留过期窗口。 */
private tailrec fun Context.findHostActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findHostActivity()
    else -> null
}

private fun attachPooledWebView(container: FrameLayout, webView: android.webkit.WebView) {
    if (webView.parent === container) return
    (webView.parent as? ViewGroup)?.removeView(webView)
    container.removeAllViews()
    container.addView(
        webView,
        FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        ),
    )
    val layoutTagKey = 0x504C5756 // "PLWV"
    if (container.getTag(layoutTagKey) == null) {
        val listener = android.view.View.OnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            val w = right - left
            val h = bottom - top
            if (w > 0 && h > 0 && (w != oldRight - oldLeft || h != oldBottom - oldTop)) {
                webView.post {
                    runCatching { webView.evaluateJavascript("window.dispatchEvent(new Event('resize'));", null) }
                }
            }
        }
        container.addOnLayoutChangeListener(listener)
        container.setTag(layoutTagKey, listener)
    }
    webView.post {
        runCatching { webView.evaluateJavascript("window.dispatchEvent(new Event('resize'));", null) }
    }
}

private fun fetchRemoteDescriptor(
    session: VuePluginSessionPayload,
    pluginId: String,
    locale: String = "zh-CN",
): Result<RemotePluginEntryMeta> = runCatching {
    val client = DirectHttp.newBuilder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
    val url = "${session.serverUrl.trimEnd('/')}/api/v1/plugin/remotes?token=moviepilot"
    val req = Request.Builder()
        .url(url)
        .header("Authorization", "Bearer ${session.authToken}")
        .header("X-MoviePilot-Locale", locale.ifBlank { "zh-CN" })
        .build()
    client.newCall(req).execute().use { resp ->
        if (!resp.isSuccessful) {
            error("获取联邦插件入口失败（HTTP ${resp.code}）")
        }
        val body = resp.body?.string().orEmpty()
        val json = Json { ignoreUnknownKeys = true; isLenient = true }
        val root = json.parseToJsonElement(body)
        val arr = when (root) {
            is JsonArray -> root
            is JsonObject -> (root["data"] as? JsonArray) ?: JsonArray(emptyList())
            else -> JsonArray(emptyList())
        }
        val metas = arr.mapNotNull { el ->
            val obj = el as? JsonObject ?: return@mapNotNull null
            val id = (obj["id"] as? JsonPrimitive)?.content ?: return@mapNotNull null
            val entryUrl = (obj["url"] as? JsonPrimitive)?.content ?: return@mapNotNull null
            RemotePluginEntryMeta(
                id = id,
                url = entryUrl,
                name = (obj["name"] as? JsonPrimitive)?.content,
                sourcePluginId = (obj["source_plugin_id"] as? JsonPrimitive)?.content?.takeIf { it != "null" },
                version = (obj["version"] as? JsonPrimitive)?.content?.takeIf { it != "null" },
                bundleHash = (obj["bundle_hash"] as? JsonPrimitive)?.content?.takeIf { it != "null" },
            )
        }
        metas.firstOrNull { it.id.equals(pluginId, ignoreCase = true) }
            ?: error("未在运行态联邦插件列表中找到 $pluginId")
    }
}

private fun buildMountPayload(
    pluginId: String,
    descriptor: RemotePluginEntryMeta,
    virtualEntryUrl: String,
    surface: VuePluginSurface,
    pluginHasPage: Boolean,
    session: VuePluginSessionPayload,
    visualTokens: AndroidPluginVisualTokens,
    mountProps: JsonObject,
    locale: String = "zh-CN",
    safeTopDp: Float = 0f,
    safeBottomDp: Float = 0f,
    safeLeftDp: Float = 0f,
    safeRightDp: Float = 0f,
): JsonObject {
    val surfaceName = when (surface) {
        VuePluginSurface.DataPage -> "dataPage"
        VuePluginSurface.Dashboard -> "dashboard"
        VuePluginSurface.Config -> "config"
        is VuePluginSurface.AppPage -> "appPage"
    }
    val resolvedLevel = session.userLevel ?: if (session.isSuperuser) 2 else 1
    val perms = session.permissions
    val canDiscovery = session.isSuperuser || (perms?.get("discovery") ?: false)
    val canSearch = session.isSuperuser || (perms?.get("search") ?: false)
    val canSubscribe = session.isSuperuser || (perms?.get("subscribe") ?: false)
    val canManage = session.isSuperuser || (perms?.get("manage") ?: false)
    val canAdmin = session.isSuperuser || (perms?.get("admin") ?: false)
    return buildJsonObject {
        put("mountId", java.util.UUID.randomUUID().toString())
        put("pluginId", pluginId)
        if (!descriptor.sourcePluginId.isNullOrBlank()) put("sourcePluginId", descriptor.sourcePluginId)
        if (!descriptor.name.isNullOrBlank()) put("pluginName", descriptor.name)
        if (!descriptor.version.isNullOrBlank()) put("pluginVersion", descriptor.version)
        put("remoteEntryUrl", virtualEntryUrl)
        put("surface", surfaceName)
        if (mountProps.isNotEmpty()) put("props", mountProps)
        if (surface is VuePluginSurface.AppPage) put("navKey", surface.navKey)
        put("showSwitch", pluginHasPage)
        put("locale", locale.ifBlank { "zh-CN" })
        put("visualTokens", visualTokens.toJsonObject())
        put(
            "safeArea",
            buildJsonObject {
                put("top", if (surface == VuePluginSurface.Dashboard) 0.0 else safeTopDp.toDouble())
                put("bottom", if (surface == VuePluginSurface.Dashboard) 0.0 else safeBottomDp.toDouble())
                put("left", if (surface == VuePluginSurface.Dashboard) 0.0 else safeLeftDp.toDouble())
                put("right", if (surface == VuePluginSurface.Dashboard) 0.0 else safeRightDp.toDouble())
            },
        )
        put(
            "user",
            buildJsonObject {
                put("id", session.userId)
                put("superUser", session.isSuperuser)
                put("userName", session.userName)
                put("avatar", session.avatar)
                put("level", resolvedLevel)
                put(
                    "permissions",
                    buildJsonObject {
                        put("discovery", canDiscovery)
                        put("search", canSearch)
                        put("subscribe", canSubscribe)
                        put("manage", canManage)
                        put("admin", canAdmin)
                    },
                )
            },
        )
    }
}
