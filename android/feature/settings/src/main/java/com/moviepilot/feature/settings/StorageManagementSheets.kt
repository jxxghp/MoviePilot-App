package com.moviepilot.feature.settings

import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.RestartAlt
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormMultilineRow
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeFormToggleRow
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeSegmentedControl
import com.moviepilot.rustbridge.AdminStorageConfigDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.StorageCatalogOptionDto
import com.moviepilot.rustbridge.StorageInstancePayload
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.util.Locale
import java.util.UUID

/** 格式化存储空间字节数（B / KB / MB / GB / TB）。 */
internal fun formatStorageBytes(bytes: Double): String {
    if (bytes <= 0.0) return "0 B"
    val units = listOf("B", "KB", "MB", "GB", "TB", "PB")
    var value = bytes
    var index = 0
    while (value >= 1024.0 && index < units.lastIndex) {
        value /= 1024.0
        index++
    }
    return if (index == 0) "${value.toLong()} B" else String.format(Locale.US, "%.1f %s", value, units[index])
}

/** 基于已有名称集合生成唯一存储显示名称（`<base>`、`<base> 2`…）。 */
internal fun generateUniqueStorageName(base: String, existingNames: Set<String>): String {
    val cleanBase = base.trim().ifBlank { "存储" }
    val normalized = existingNames.map { it.trim().lowercase() }.toSet()
    if (cleanBase.lowercase() !in normalized) return cleanBase
    var suffix = 2
    while ("$cleanBase $suffix".lowercase() in normalized) suffix++
    return "$cleanBase $suffix"
}

/** 为自定义存储生成首个未占用的类型标识（`custom1`、`custom2`…）。 */
internal fun generateNextCustomStorageType(existingTypes: Set<String>): String {
    val normalized = existingTypes.map { it.trim().lowercase() }.toSet()
    var index = 1
    while ("custom$index" in normalized) index++
    return "custom$index"
}

/** 读取配置映射中的字符串值，安全跳过 `null`。 */
private fun Map<String, JsonElement>.strValue(key: String): String =
    runCatching { this[key]?.jsonPrimitive?.takeUnless { it.content == "null" }?.content }.getOrNull().orEmpty()

/** 读取配置映射中的字符串数组值。 */
private fun Map<String, JsonElement>.strListValue(key: String): List<String>? =
    runCatching {
        this[key]?.jsonArray?.mapNotNull { it.jsonPrimitive.takeUnless { p -> p.content == "null" }?.content }
    }.getOrNull()

/** 校验 SMB 多共享目录名称列表，返回中文错误提示或 null。 */
internal fun validateSmbShares(shares: List<String>): String? {
    if (shares.isEmpty()) return "请至少填写一个共享目录名称（每行一个）"
    val invalid = shares.firstOrNull { name ->
        name == "." || name == ".." || name.any { it == '/' || it == '\\' || it == ':' || it == '\u0000' }
    }
    if (invalid != null) return "共享名称「$invalid」包含非法路径字符"
    if (shares.map { it.lowercase() }.distinct().size != shares.size) {
        return "共享目录名称存在重复，请去重后保存"
    }
    return null
}

/**
 * 通用二维码渲染组件：支持 `data:image/...;base64,...` 离线解码与普通远程图片 URL。
 */
@Composable
internal fun NativeQrImageBox(
    imageSource: String,
    contentDescription: String,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val base64Bitmap = remember(imageSource) {
        if (!imageSource.startsWith("data:image/", ignoreCase = true)) null
        else runCatching {
            val comma = imageSource.indexOf(',')
            if (comma < 0) null else {
                val bytes = Base64.decode(imageSource.substring(comma + 1), Base64.DEFAULT)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
            }
        }.getOrNull()
    }
    Box(
        modifier = modifier
            .size(216.dp)
            .clip(RoundedCornerShape(18.dp))
            .background(Color.White)
            .border(1.dp, colors.borderSubtle, RoundedCornerShape(18.dp))
            .padding(10.dp),
        contentAlignment = Alignment.Center,
    ) {
        if (base64Bitmap != null) {
            Image(
                bitmap = base64Bitmap,
                contentDescription = contentDescription,
                contentScale = ContentScale.Fit,
                modifier = Modifier.size(196.dp),
            )
        } else {
            AsyncImage(
                model = imageSource,
                contentDescription = contentDescription,
                contentScale = ContentScale.Fit,
                modifier = Modifier.size(196.dp),
            )
        }
    }
}

/**
 * 新增存储半屏弹窗：支持从后端存储目录一键新增（已有本地存储时自动隐藏 `local`）以及自定义存储类型创建。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun StorageAddSheet(
    catalog: List<StorageCatalogOptionDto>,
    existingStorages: List<AdminStorageConfigDto>,
    onDismiss: () -> Unit,
    onCreate: (payload: StorageInstancePayload, openConfigAfter: Boolean) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var modeIndex by remember { mutableIntStateOf(0) }
    val hasLocal = remember(existingStorages) { existingStorages.any { it.type == "local" } }
    val availableCatalog = remember(catalog, hasLocal) {
        catalog.filterNot { hasLocal && it.type == "local" }
    }
    val existingNames = remember(existingStorages) { existingStorages.map { it.name }.toSet() }
    val existingTypes = remember(existingStorages) { existingStorages.map { it.type }.toSet() }

    var customType by remember(existingTypes) { mutableStateOf(generateNextCustomStorageType(existingTypes)) }
    var customName by remember(existingNames) { mutableStateOf(generateUniqueStorageName("自定义存储", existingNames)) }
    val customError = remember(customType, customName, existingNames) {
        when {
            customType.trim().isEmpty() -> "请填写存储类型标识"
            customType.trim().length > 48 -> "类型标识不超过 48 个字符"
            customName.trim().isEmpty() -> "请填写显示名称"
            existingNames.any { it.equals(customName.trim(), ignoreCase = true) } -> "存储名称已存在"
            else -> null
        }
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("新增存储", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            NativeSegmentedControl(
                options = listOf("官方存储", "自定义存储"),
                selectedIndex = modeIndex,
                onSelect = { modeIndex = it },
            )
            if (modeIndex == 0) {
                Text(
                    "选择存储类型后将自动创建实例；远程网盘与挂载存储创建后可直接进入配置与授权。",
                    color = colors.textSecondary,
                    fontSize = 12.5.sp,
                )
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    availableCatalog.forEach { opt ->
                        CinematicPanel(
                            padding = 14.dp,
                            showsShadow = false,
                            modifier = Modifier.clickable {
                                val id = if (opt.type == "local") "local" else "storage-${UUID.randomUUID()}"
                                val uniqueName = generateUniqueStorageName(opt.displayName, existingNames)
                                onCreate(
                                    StorageInstancePayload(id = id, type = opt.type, name = uniqueName),
                                    opt.type != "local",
                                )
                            },
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                NativeEntityLogo(
                                    kind = "storage",
                                    value = opt.type,
                                    size = 38.dp,
                                    cornerRadius = 10.dp,
                                )
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(opt.displayName, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                    Text(opt.type, color = colors.textMuted, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                                }
                                NativeAdaptiveBadge(
                                    text = if (opt.remote) "远程存储" else "本地",
                                    tint = if (opt.remote) colors.brand else colors.success,
                                )
                            }
                        }
                    }
                }
            } else {
                Text(
                    "用于对接插件提供的自定义存储类型；类型标识仅在创建时可编辑，创建后将固定为不可变标识。",
                    color = colors.textSecondary,
                    fontSize = 12.5.sp,
                )
                NativeFormSection(title = "自定义存储信息") {
                    NativeFormInputRow(
                        label = "存储类型",
                        value = customType,
                        onValueChange = { customType = it },
                        placeholder = "custom1",
                        monospace = true,
                    )
                    NativeFormDivider()
                    NativeFormInputRow(
                        label = "显示名称",
                        value = customName,
                        onValueChange = { customName = it },
                        placeholder = "例如：我的网盘",
                    )
                }
                customError?.let {
                    Text(it, color = colors.danger, fontSize = 12.sp)
                }
                Button(
                    enabled = customError == null,
                    onClick = {
                        onCreate(
                            StorageInstancePayload(
                                id = "storage-${UUID.randomUUID()}",
                                type = customType.trim(),
                                name = customName.trim(),
                            ),
                            false,
                        )
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                ) {
                    Text("创建自定义存储", fontWeight = FontWeight.Bold)
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/**
 * 存储实例重命名半屏弹窗（通过 `POST /api/v1/storage/instances` 保存元数据）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun StorageRenameSheet(
    storage: AdminStorageConfigDto,
    existingNames: Set<String>,
    onDismiss: () -> Unit,
    onSaveName: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember(storage.reference) { mutableStateOf(storage.name) }
    val conflict = remember(name, existingNames, storage.name) {
        val trimmed = name.trim()
        trimmed.isNotEmpty() && !trimmed.equals(storage.name.trim(), ignoreCase = true) &&
            existingNames.any { it.equals(trimmed, ignoreCase = true) }
    }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("重命名存储", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            NativeFormSection(title = "存储实例") {
                NativeFormInputRow(
                    label = "存储类型",
                    value = storage.type,
                    onValueChange = {},
                    enabled = false,
                    monospace = true,
                    showClearButton = false,
                )
                NativeFormDivider()
                NativeFormInputRow(
                    label = "显示名称",
                    value = name,
                    onValueChange = { name = it },
                    placeholder = "输入存储显示名称",
                    errorText = if (conflict) "名称与其他存储重复" else null,
                )
            }
            Button(
                enabled = name.trim().isNotEmpty() && !conflict,
                onClick = { onSaveName(name.trim()) },
                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                shape = CircleShape,
                modifier = Modifier.fillMaxWidth().height(48.dp),
            ) {
                Text("保存名称", fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/**
 * 按存储类型分派的完整配置与授权半屏弹窗：
 * 覆盖 `local`、`alipan`（扫码轮询）、`u115`（OAuth 外链与轮询）、`rclone`、`alist`/`alistgo`（OpenList/AList）、`smb`（单/多共享）及自定义存储。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun StorageConfigSheet(
    repository: MoviePilotRepository,
    storage: AdminStorageConfigDto,
    existingNames: Set<String>,
    onDismiss: () -> Unit,
    onRename: (String) -> Unit,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val ref = storage.reference
    val normalizedType = storage.type.trim().lowercase()

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                NativeEntityLogo(kind = "storage", value = storage.type, size = 40.dp, cornerRadius = 11.dp)
                Column(modifier = Modifier.weight(1f)) {
                    Text(storage.name, color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    Text(
                        "${storageTypeDisplayName(storage.type)} · $ref",
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        fontFamily = FontFamily.Monospace,
                    )
                }
            }

            when (normalizedType) {
                "local" -> LocalStorageInfoContent(storage, existingNames, onRename, onDismiss)
                "alipan" -> AlipanStorageAuthContent(repository, ref, onCompleted, onDismiss)
                "u115" -> U115StorageAuthContent(repository, ref, onCompleted, onDismiss)
                "rclone" -> RcloneStorageConfigContent(repository, storage, onCompleted)
                "alist", "alistgo" -> AlistStorageConfigContent(repository, storage, onCompleted)
                "smb" -> SmbStorageConfigContent(repository, storage, onCompleted)
                else -> CustomStorageConfigContent(storage, existingNames, onRename)
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

/** 本地存储说明与重命名表单。 */
@Composable
private fun LocalStorageInfoContent(
    storage: AdminStorageConfigDto,
    existingNames: Set<String>,
    onRename: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember(storage.reference) { mutableStateOf(storage.name) }
    val conflict = name.trim().isNotEmpty() && !name.trim().equals(storage.name.trim(), ignoreCase = true) &&
        existingNames.any { it.equals(name.trim(), ignoreCase = true) }

    CinematicPanel(padding = 14.dp, showsShadow = false) {
        Text(
            "本地存储直接访问宿主文件系统，无需额外凭据配置。您可按需修改其展示名称。",
            color = colors.textSecondary,
            fontSize = 13.sp,
        )
    }
    NativeFormSection(title = "存储名称") {
        NativeFormInputRow(
            label = "显示名称",
            value = name,
            onValueChange = { name = it },
            placeholder = "本地",
            errorText = if (conflict) "名称与其他存储重复" else null,
        )
    }
    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        OutlinedButton(
            onClick = onDismiss,
            shape = CircleShape,
            modifier = Modifier.height(48.dp),
        ) { Text("关闭") }
        Button(
            enabled = name.trim().isNotEmpty() && !conflict && name.trim() != storage.name.trim(),
            onClick = { onRename(name.trim()) },
            colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
            shape = CircleShape,
            modifier = Modifier.weight(1f).height(48.dp),
        ) { Text("保存名称", fontWeight = FontWeight.Bold) }
    }
}

/** 阿里云盘扫码登录与状态轮询表单（3 秒轮询，弹窗关闭自动停止）。 */
@Composable
private fun AlipanStorageAuthContent(
    repository: MoviePilotRepository,
    target: String,
    onCompleted: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var qrUrl by remember(target) { mutableStateOf("") }
    var statusTip by remember(target) { mutableStateOf("正在获取阿里云盘登录二维码…") }
    var isError by remember(target) { mutableStateOf(false) }
    var isLoading by remember(target) { mutableStateOf(true) }
    var busy by remember(target) { mutableStateOf(false) }
    var reloadNonce by remember(target) { mutableIntStateOf(0) }

    LaunchedEffect(target, reloadNonce) {
        isLoading = true
        isError = false
        statusTip = "正在获取阿里云盘登录二维码…"
        qrUrl = ""
        val qrResp = repository.manageStorage(target, "generate_qrcode")
        val qrResult = qrResp.getOrNull()
        val dataObj = runCatching { qrResult?.data?.jsonObject }.getOrNull()
        val url = runCatching { dataObj?.get("codeUrl")?.jsonPrimitive?.content }.getOrNull().orEmpty()
        isLoading = false
        if (qrResp.isFailure || qrResult?.success != true || url.isBlank()) {
            isError = true
            statusTip = qrResult?.message?.takeIf { it.isNotBlank() }
                ?: qrResp.exceptionOrNull()?.message
                ?: "获取二维码失败，请重试"
            return@LaunchedEffect
        }
        qrUrl = url
        statusTip = "请使用阿里云盘 App 扫描下方二维码登录"
        while (isActive) {
            delay(3_000L)
            val check = repository.manageStorage(target, "check_login").getOrNull() ?: continue
            val checkObj = runCatching { check.data?.jsonObject }.getOrNull()
            val status = runCatching { checkObj?.get("status")?.jsonPrimitive?.content }.getOrNull().orEmpty()
            val tip = runCatching { checkObj?.get("tip")?.jsonPrimitive?.content }.getOrNull().orEmpty()
            when (status) {
                "LoginSuccess" -> {
                    onCompleted("阿里云盘授权成功")
                    return@LaunchedEffect
                }
                "WaitLogin" -> {
                    isError = false
                    statusTip = tip.ifBlank { "等待阿里云盘 App 扫码…" }
                }
                "ScanSuccess" -> {
                    isError = false
                    statusTip = tip.ifBlank { "已扫码，请在阿里云盘 App 确认登录…" }
                }
                else -> {
                    isError = true
                    statusTip = tip.ifBlank { check.message.ifBlank { "二维码已过期或授权失败，请刷新重试" } }
                    return@LaunchedEffect
                }
            }
        }
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (isLoading) {
            Box(modifier = Modifier.size(216.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = colors.accent)
            }
        } else if (qrUrl.isNotBlank()) {
            NativeQrImageBox(imageSource = qrUrl, contentDescription = "阿里云盘登录二维码")
        }
        CinematicPanel(padding = 12.dp, showsShadow = false) {
            Text(
                text = statusTip,
                color = if (isError) colors.danger else colors.textSecondary,
                fontSize = 13.sp,
            )
        }
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedButton(
                enabled = !busy,
                onClick = { reloadNonce++ },
                shape = CircleShape,
                modifier = Modifier.weight(1f).height(46.dp),
            ) {
                Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(4.dp))
                Text("刷新二维码")
            }
            OutlinedButton(
                enabled = !busy,
                onClick = {
                    busy = true
                    scope.launch {
                        val res = repository.manageStorage(target, "reset_config")
                        busy = false
                        if (res.isSuccess && res.getOrNull()?.success == true) {
                            onCompleted("已重置阿里云盘配置")
                        } else {
                            isError = true
                            statusTip = res.getOrNull()?.message?.ifBlank { null }
                                ?: res.exceptionOrNull()?.message ?: "重置失败"
                        }
                    }
                },
                shape = CircleShape,
                modifier = Modifier.height(46.dp),
            ) {
                Icon(Icons.Rounded.RestartAlt, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(4.dp))
                Text("重置")
            }
        }
        Button(
            onClick = onDismiss,
            colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
            shape = CircleShape,
            modifier = Modifier.fillMaxWidth().height(48.dp),
        ) { Text("完成", fontWeight = FontWeight.Bold) }
    }
}

/** 115 网盘 OAuth 外链授权与状态轮询表单（2 秒轮询，弹窗关闭自动停止）。 */
@Composable
private fun U115StorageAuthContent(
    repository: MoviePilotRepository,
    target: String,
    onCompleted: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var authUrl by remember(target) { mutableStateOf("") }
    var statusTip by remember(target) { mutableStateOf("正在获取 115 网盘授权地址…") }
    var isError by remember(target) { mutableStateOf(false) }
    var pollingActive by remember(target) { mutableStateOf(false) }
    var busy by remember(target) { mutableStateOf(false) }
    var fetchNonce by remember(target) { mutableIntStateOf(0) }

    LaunchedEffect(target, fetchNonce) {
        isError = false
        pollingActive = false
        authUrl = ""
        statusTip = "正在获取 115 网盘授权地址…"
        val res = repository.manageStorage(target, "generate_auth_url")
        val payload = res.getOrNull()
        val dataObj = runCatching { payload?.data?.jsonObject }.getOrNull()
        val url = runCatching { dataObj?.get("authUrl")?.jsonPrimitive?.content }.getOrNull().orEmpty()
        if (res.isFailure || payload?.success != true || url.isBlank()) {
            isError = true
            statusTip = payload?.message?.takeIf { it.isNotBlank() }
                ?: res.exceptionOrNull()?.message
                ?: "获取 115 授权链接失败"
        } else {
            authUrl = url
            statusTip = "点击下方按钮打开 115 官方授权页面完成登录，返回后将自动检测授权状态。"
        }
    }

    LaunchedEffect(target, pollingActive) {
        if (!pollingActive) return@LaunchedEffect
        while (isActive) {
            delay(2_000L)
            val check = repository.manageStorage(target, "check_login").getOrNull() ?: continue
            val checkObj = runCatching { check.data?.jsonObject }.getOrNull()
            val statusInt = runCatching { checkObj?.get("status")?.jsonPrimitive?.intOrNull }.getOrNull()
            val tip = runCatching { checkObj?.get("tip")?.jsonPrimitive?.content }.getOrNull().orEmpty()
            when (statusInt) {
                2 -> {
                    pollingActive = false
                    onCompleted("115 网盘授权成功")
                    return@LaunchedEffect
                }
                -1 -> {
                    pollingActive = false
                    isError = true
                    statusTip = tip.ifBlank { check.message.ifBlank { "115 授权失败或已过期，请重试" } }
                    return@LaunchedEffect
                }
                0, 1 -> {
                    isError = false
                    statusTip = tip.ifBlank { "等待 115 授权确认中…" }
                }
                else -> {
                    if (!check.success) {
                        pollingActive = false
                        isError = true
                        statusTip = check.message.ifBlank { "检测授权状态失败" }
                        return@LaunchedEffect
                    }
                }
            }
        }
    }

    CinematicPanel(padding = 14.dp, showsShadow = false) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (pollingActive) {
                CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
            }
            Text(
                text = statusTip,
                color = if (isError) colors.danger else colors.textSecondary,
                fontSize = 13.sp,
            )
        }
    }

    Button(
        enabled = authUrl.isNotBlank() && !busy,
        onClick = {
            runCatching {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(authUrl)))
                isError = false
                statusTip = "已打开 115 授权页，正在检测授权结果…"
                pollingActive = true
            }.onFailure {
                isError = true
                statusTip = "无法打开系统浏览器：${it.message}"
            }
        },
        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
        shape = CircleShape,
        modifier = Modifier.fillMaxWidth().height(48.dp),
    ) {
        Icon(Icons.AutoMirrored.Rounded.OpenInNew, contentDescription = null, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(6.dp))
        Text("前往 115 授权页面", fontWeight = FontWeight.Bold)
    }

    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        OutlinedButton(
            enabled = !busy,
            onClick = { fetchNonce++ },
            shape = CircleShape,
            modifier = Modifier.weight(1f).height(46.dp),
        ) {
            Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(4.dp))
            Text("刷新链接")
        }
        OutlinedButton(
            enabled = !busy,
            onClick = {
                busy = true
                pollingActive = false
                scope.launch {
                    val res = repository.manageStorage(target, "reset_config")
                    busy = false
                    if (res.isSuccess && res.getOrNull()?.success == true) {
                        onCompleted("已重置 115 网盘配置")
                    } else {
                        isError = true
                        statusTip = res.getOrNull()?.message?.ifBlank { null }
                            ?: res.exceptionOrNull()?.message ?: "重置失败"
                    }
                }
            },
            shape = CircleShape,
            modifier = Modifier.height(46.dp),
        ) { Text("重置配置") }
        OutlinedButton(
            onClick = onDismiss,
            shape = CircleShape,
            modifier = Modifier.height(46.dp),
        ) { Text("完成") }
    }
}

/** RClone 配置文件路径与 INI 内容编辑器（保存时无损保留未知字段）。 */
@Composable
private fun RcloneStorageConfigContent(
    repository: MoviePilotRepository,
    storage: AdminStorageConfigDto,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val ref = storage.reference
    val defaultPath = remember(ref) {
        "/moviepilot/.config/rclone/${if (ref == "rclone") "rclone" else ref}.conf"
    }
    var filepath by remember(ref) {
        mutableStateOf(storage.config.strValue("filepath").ifBlank { defaultPath })
    }
    var content by remember(ref) { mutableStateOf(storage.config.strValue("content")) }
    var busy by remember(ref) { mutableStateOf(false) }
    var errorMsg by remember(ref) { mutableStateOf<String?>(null) }

    NativeFormSection(title = "RClone 配置") {
        NativeFormInputRow(
            label = "配置文件路径",
            value = filepath,
            onValueChange = { filepath = it },
            placeholder = defaultPath,
            monospace = true,
        )
        NativeFormDivider()
        NativeFormMultilineRow(
            label = "配置文件内容（INI）",
            value = content,
            onValueChange = { content = it },
            placeholder = "[MP]\ntype = ...\n",
            monospace = true,
            minLines = 6,
            maxLines = 14,
        )
    }
    errorMsg?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        OutlinedButton(
            enabled = !busy,
            onClick = {
                busy = true
                errorMsg = null
                scope.launch {
                    val res = repository.manageStorage(ref, "reset_config")
                    busy = false
                    if (res.isSuccess && res.getOrNull()?.success == true) {
                        onCompleted("已重置 RClone 配置")
                    } else {
                        errorMsg = res.getOrNull()?.message?.ifBlank { null }
                            ?: res.exceptionOrNull()?.message ?: "重置失败"
                    }
                }
            },
            shape = CircleShape,
            modifier = Modifier.height(48.dp),
        ) { Text("重置") }
        Button(
            enabled = !busy,
            onClick = {
                busy = true
                errorMsg = null
                scope.launch {
                    val merged = storage.config.toMutableMap()
                    merged["filepath"] = JsonPrimitive(filepath.trim().ifBlank { defaultPath })
                    merged["content"] = JsonPrimitive(content)
                    val res = repository.manageStorage(ref, "save_config", mapOf("conf" to JsonObject(merged)))
                    busy = false
                    if (res.isSuccess && res.getOrNull()?.success == true) {
                        onCompleted("已保存 RClone 配置")
                    } else {
                        errorMsg = res.getOrNull()?.message?.ifBlank { null }
                            ?: res.exceptionOrNull()?.message ?: "保存失败"
                    }
                }
            },
            colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
            shape = CircleShape,
            modifier = Modifier.weight(1f).height(48.dp),
        ) { Text(if (busy) "保存中…" else "保存配置", fontWeight = FontWeight.Bold) }
    }
}

/** OpenList (`alist`) / AList (`alistgo`) 连接配置表单，按登录方式自动清理互斥凭据并保留未知键。 */
@Composable
private fun AlistStorageConfigContent(
    repository: MoviePilotRepository,
    storage: AdminStorageConfigDto,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val ref = storage.reference
    val title = if (storage.type.equals("alistgo", ignoreCase = true)) "AList" else "OpenList"
    val initialMode = remember(ref) {
        when {
            storage.config.strValue("token").isNotBlank() -> 1
            storage.config.strValue("username").isNotBlank() -> 0
            else -> 2
        }
    }
    var url by remember(ref) { mutableStateOf(storage.config.strValue("url")) }
    var loginModeIndex by remember(ref) { mutableIntStateOf(initialMode) }
    var username by remember(ref) { mutableStateOf(storage.config.strValue("username")) }
    var password by remember(ref) { mutableStateOf(storage.config.strValue("password")) }
    var token by remember(ref) { mutableStateOf(storage.config.strValue("token")) }
    var busy by remember(ref) { mutableStateOf(false) }
    var errorMsg by remember(ref) { mutableStateOf<String?>(null) }

    NativeFormSection(title = "$title 服务地址") {
        NativeFormInputRow(
            label = "服务器 URL",
            value = url,
            onValueChange = { url = it },
            placeholder = "http://127.0.0.1:5244",
            monospace = true,
        )
    }
    Text("登录方式", color = colors.textSecondary, fontSize = 12.5.sp)
    NativeSegmentedControl(
        options = listOf("账号密码", "令牌", "访客"),
        selectedIndex = loginModeIndex,
        onSelect = { loginModeIndex = it },
    )
    when (loginModeIndex) {
        0 -> {
            NativeFormSection(title = "账号凭据") {
                NativeFormInputRow(label = "用户名", value = username, onValueChange = { username = it }, placeholder = "admin")
                NativeFormDivider()
                NativeFormInputRow(label = "密码", value = password, onValueChange = { password = it }, placeholder = "输入密码", isPassword = true)
            }
        }
        1 -> {
            NativeFormSection(title = "令牌凭据") {
                NativeFormInputRow(label = "Token", value = token, onValueChange = { token = it }, placeholder = "输入 $title API Token", isPassword = true, monospace = true)
            }
        }
        else -> {
            CinematicPanel(padding = 12.dp, showsShadow = false) {
                Text("访客模式不携带账号或令牌，将仅访问 $title 公开目录。", color = colors.textSecondary, fontSize = 12.5.sp)
            }
        }
    }
    errorMsg?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        OutlinedButton(
            enabled = !busy,
            onClick = {
                busy = true
                errorMsg = null
                scope.launch {
                    val res = repository.manageStorage(ref, "reset_config")
                    busy = false
                    if (res.isSuccess && res.getOrNull()?.success == true) {
                        onCompleted("已重置 $title 配置")
                    } else {
                        errorMsg = res.getOrNull()?.message?.ifBlank { null }
                            ?: res.exceptionOrNull()?.message ?: "重置失败"
                    }
                }
            },
            shape = CircleShape,
            modifier = Modifier.height(48.dp),
        ) { Text("重置") }
        Button(
            enabled = !busy,
            onClick = {
                busy = true
                errorMsg = null
                scope.launch {
                    val merged = storage.config.toMutableMap()
                    merged["url"] = JsonPrimitive(url.trim())
                    when (loginModeIndex) {
                        0 -> {
                            merged["username"] = JsonPrimitive(username.trim())
                            merged["password"] = JsonPrimitive(password)
                            merged.remove("token")
                        }
                        1 -> {
                            merged["token"] = JsonPrimitive(token.trim())
                            merged.remove("username")
                            merged.remove("password")
                        }
                        else -> {
                            merged.remove("token")
                            merged.remove("username")
                            merged.remove("password")
                        }
                    }
                    val res = repository.manageStorage(ref, "save_config", mapOf("conf" to JsonObject(merged)))
                    busy = false
                    if (res.isSuccess && res.getOrNull()?.success == true) {
                        onCompleted("已保存 $title 配置")
                    } else {
                        errorMsg = res.getOrNull()?.message?.ifBlank { null }
                            ?: res.exceptionOrNull()?.message ?: "保存失败"
                    }
                }
            },
            colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
            shape = CircleShape,
            modifier = Modifier.weight(1f).height(48.dp),
        ) { Text(if (busy) "保存中…" else "保存配置", fontWeight = FontWeight.Bold) }
    }
}

/** SMB 网络共享配置表单（支持单共享 / 多共享模式切换与共享名校验，无损保留扩展字段）。 */
@Composable
private fun SmbStorageConfigContent(
    repository: MoviePilotRepository,
    storage: AdminStorageConfigDto,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    val ref = storage.reference
    val initialShares = remember(ref) { storage.config.strListValue("shares") }
    var host by remember(ref) { mutableStateOf(storage.config.strValue("host")) }
    var port by remember(ref) { mutableStateOf(storage.config.strValue("port")) }
    var multiShare by remember(ref) { mutableStateOf(initialShares != null) }
    var share by remember(ref) {
        mutableStateOf(storage.config.strValue("share").ifBlank { initialShares?.firstOrNull().orEmpty() })
    }
    var sharesText by remember(ref) {
        mutableStateOf((initialShares ?: listOf(storage.config.strValue("share")).filter { it.isNotBlank() }).joinToString("\n"))
    }
    var username by remember(ref) { mutableStateOf(storage.config.strValue("username")) }
    var password by remember(ref) { mutableStateOf(storage.config.strValue("password")) }
    var domain by remember(ref) { mutableStateOf(storage.config.strValue("domain")) }
    var busy by remember(ref) { mutableStateOf(false) }
    var errorMsg by remember(ref) { mutableStateOf<String?>(null) }

    val parsedShares = remember(sharesText) {
        sharesText.split(Regex("\\r?\\n")).map { it.trim() }.filter { it.isNotEmpty() }
    }
    val sharesError = remember(multiShare, parsedShares) {
        if (multiShare) validateSmbShares(parsedShares) else null
    }

    NativeFormSection(title = "服务器与共享") {
        NativeFormInputRow(label = "主机地址", value = host, onValueChange = { host = it }, placeholder = "192.168.1.100", monospace = true)
        NativeFormDivider()
        NativeFormInputRow(label = "端口（可选）", value = port, onValueChange = { port = it.filter(Char::isDigit) }, placeholder = "445", monospace = true)
        NativeFormDivider()
        NativeFormToggleRow(
            label = "多共享目录模式",
            subtitle = "在同一台 SMB 服务器下同时挂载多个共享根目录",
            checked = multiShare,
            onCheckedChange = { multiShare = it },
        )
        NativeFormDivider()
        if (!multiShare) {
            NativeFormInputRow(label = "共享名称", value = share, onValueChange = { share = it }, placeholder = "media", monospace = true)
        } else {
            NativeFormMultilineRow(
                label = "共享目录列表（每行一个）",
                value = sharesText,
                onValueChange = { sharesText = it },
                placeholder = "movies\ntv\ndownloads",
                monospace = true,
                minLines = 3,
                maxLines = 8,
            )
        }
    }
    sharesError?.let { Text(it, color = colors.danger, fontSize = 12.sp) }

    NativeFormSection(title = "认证凭据（可选）") {
        NativeFormInputRow(label = "用户名", value = username, onValueChange = { username = it }, placeholder = "guest")
        NativeFormDivider()
        NativeFormInputRow(label = "密码", value = password, onValueChange = { password = it }, placeholder = "输入密码", isPassword = true)
        NativeFormDivider()
        NativeFormInputRow(label = "工作组 / 域", value = domain, onValueChange = { domain = it }, placeholder = "WORKGROUP")
    }
    errorMsg?.let { Text(it, color = colors.danger, fontSize = 12.5.sp) }

    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        OutlinedButton(
            enabled = !busy,
            onClick = {
                busy = true
                errorMsg = null
                scope.launch {
                    val res = repository.manageStorage(ref, "reset_config")
                    busy = false
                    if (res.isSuccess && res.getOrNull()?.success == true) {
                        onCompleted("已重置 SMB 配置")
                    } else {
                        errorMsg = res.getOrNull()?.message?.ifBlank { null }
                            ?: res.exceptionOrNull()?.message ?: "重置失败"
                    }
                }
            },
            shape = CircleShape,
            modifier = Modifier.height(48.dp),
        ) { Text("重置") }
        Button(
            enabled = !busy && sharesError == null,
            onClick = {
                busy = true
                errorMsg = null
                scope.launch {
                    val merged = storage.config.toMutableMap()
                    merged["host"] = JsonPrimitive(host.trim())
                    val portNum = port.trim().toIntOrNull()
                    if (portNum != null && portNum > 0) merged["port"] = JsonPrimitive(portNum) else merged.remove("port")
                    if (multiShare) {
                        merged["shares"] = JsonArray(parsedShares.map { JsonPrimitive(it) })
                        merged.remove("share")
                    } else {
                        merged["share"] = JsonPrimitive(share.trim())
                        merged.remove("shares")
                    }
                    merged["username"] = JsonPrimitive(username.trim())
                    merged["password"] = JsonPrimitive(password)
                    merged["domain"] = JsonPrimitive(domain.trim())
                    val res = repository.manageStorage(ref, "save_config", mapOf("conf" to JsonObject(merged)))
                    busy = false
                    if (res.isSuccess && res.getOrNull()?.success == true) {
                        onCompleted("已保存 SMB 配置")
                    } else {
                        errorMsg = res.getOrNull()?.message?.ifBlank { null }
                            ?: res.exceptionOrNull()?.message ?: "保存失败"
                    }
                }
            },
            colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
            shape = CircleShape,
            modifier = Modifier.weight(1f).height(48.dp),
        ) { Text(if (busy) "保存中…" else "保存配置", fontWeight = FontWeight.Bold) }
    }
}

/** 自定义 / 第三方插件存储表单：只读类型 + 可编辑显示名称。 */
@Composable
private fun CustomStorageConfigContent(
    storage: AdminStorageConfigDto,
    existingNames: Set<String>,
    onRename: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    var name by remember(storage.reference) { mutableStateOf(storage.name) }
    val conflict = name.trim().isNotEmpty() && !name.trim().equals(storage.name.trim(), ignoreCase = true) &&
        existingNames.any { it.equals(name.trim(), ignoreCase = true) }

    CinematicPanel(padding = 12.dp, showsShadow = false) {
        Text(
            "自定义存储的连接参数由对应插件维护，此处可修改存储显示名称。",
            color = colors.textSecondary,
            fontSize = 12.5.sp,
        )
    }
    NativeFormSection(title = "存储信息") {
        NativeFormInputRow(
            label = "存储类型",
            value = storage.type,
            onValueChange = {},
            enabled = false,
            monospace = true,
            showClearButton = false,
        )
        NativeFormDivider()
        NativeFormInputRow(
            label = "显示名称",
            value = name,
            onValueChange = { name = it },
            placeholder = "输入显示名称",
            errorText = if (conflict) "名称与其他存储重复" else null,
        )
    }
    Button(
        enabled = name.trim().isNotEmpty() && !conflict,
        onClick = { onRename(name.trim()) },
        colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
        shape = CircleShape,
        modifier = Modifier.fillMaxWidth().height(48.dp),
    ) { Text("保存名称", fontWeight = FontWeight.Bold) }
}

/** 根据存储类型标识返回中文/官方标准展示名称。 */
internal fun storageTypeDisplayName(type: String): String = when (type.trim().lowercase()) {
    "local" -> "本地存储"
    "smb" -> "SMB 网络共享"
    "u115", "115" -> "115网盘"
    "alipan", "aliyun" -> "阿里云盘"
    "rclone" -> "RClone"
    "alist" -> "OpenList"
    "alistgo" -> "AList"
    else -> type
}
