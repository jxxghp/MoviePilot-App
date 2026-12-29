package com.moviepilot.feature.settings

import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.FolderSpecial
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.rustbridge.LibraryFolder
import com.moviepilot.rustbridge.LibrarySnapshot
import com.moviepilot.rustbridge.MoviePilotRepository
import coil.compose.AsyncImage
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** 使用当前登录会话管理服务器上的本地媒体库目录，草稿在账号切换时自动释放。 */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun LocalLibrarySheet(repository: MoviePilotRepository, owner: Any, close: () -> Unit) {
    val colors = LocalMoviePilotColors.current
    var snapshot by remember(owner) { mutableStateOf<LibrarySnapshot?>(null) }
    var draft by remember(owner) { mutableStateOf<LibraryFolder?>(null) }
    var ratings by remember(owner) { mutableStateOf<Map<String, String>>(emptyMap()) }
    var confirming by remember(owner) { mutableStateOf(false) }
    var busy by remember(owner) { mutableStateOf(false) }
    var error by remember(owner) { mutableStateOf("") }
    var notice by remember(owner) { mutableStateOf("") }
    val scope = rememberCoroutineScope()

    /** 首次打开只读；保存仅提交仍有权限的成员及对应分级，失败时保留草稿便于修正。 */
    fun request(action: String = "", preserveDraft: Boolean = false, enabled: Boolean? = null) {
        if (busy) return
        val row = draft ?: LibraryFolder()
        val users = row.users.filter { snapshot?.members?.containsKey(it.toString()) == true }
        val command = if (enabled != null) {
            snapshot?.switchCommand(enabled) ?: return
        } else if (action.isEmpty()) null else row.copy(
            name = row.name.trim(),
            root = row.root.trim(),
            group = row.group.trim(),
            action = action,
            revision = snapshot?.revision ?: return,
            users = users,
            ratings = ratings.filterKeys { it.toIntOrNull() in users }.mapValues { (_, value) ->
                value.split(',', '，').map(String::trim).filter(String::isNotEmpty)
            },
        )
        busy = true
        error = ""
        notice = ""
        scope.launch {
            val result = repository.localLibraries(owner, command)
            if (!repository.isGlobalSearchSessionCurrent(owner)) return@launch
            busy = false
            result.onSuccess {
                snapshot = it
                if (!preserveDraft) draft = null
                notice = when (action) {
                    "refresh" -> "已提交索引刷新请求。"
                    "save" -> "媒体库配置已保存。"
                    "remove" -> "已移除媒体库配置。"
                    else -> ""
                }
            }.onFailure { err ->
                error = err.message?.takeIf { it.isNotBlank() } ?: "操作失败，请检查后端版本、目录和授权。"
            }
        }
    }

    LaunchedEffect(owner) { request() }

    val activeDraft = draft
    val storageNames = remember(snapshot) { mapOf("local" to "本地") + snapshot?.storages.orEmpty() }
    val remote = activeDraft != null && activeDraft.storageKey != "local"
    val available = activeDraft == null || activeDraft.storageKey in storageNames
    val sortedMembers = remember(snapshot?.members) {
        snapshot?.members?.entries
            ?.mapNotNull { (key, name) -> key.toIntOrNull()?.let { id -> Triple(key, id, name) } }
            ?.sortedBy { it.second }
            .orEmpty()
    }

    NativeGlassSheet(onDismissRequest = { if (!busy && draft == null) close() }) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .imePadding()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // 顶部标题栏
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = when {
                        activeDraft == null -> "本地媒体库"
                        activeDraft.id.isEmpty() -> "添加媒体库"
                        else -> "编辑媒体库"
                    },
                    color = colors.textPrimary,
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                )
                if (activeDraft == null) {
                    Text(
                        text = "无需另装媒体服务器，直接浏览和播放已授权的服务器影视目录。",
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                    )
                }
            }

            if (busy) LinearProgressIndicator(modifier = Modifier.fillMaxWidth())

            if (error.isNotEmpty()) {
                CinematicPanel(padding = 12.dp) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = error,
                            color = colors.danger,
                            fontSize = 13.sp,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(enabled = !busy, onClick = { request(preserveDraft = draft != null) }) {
                            Text("重新读取")
                        }
                    }
                }
            } else if (notice.isNotEmpty() && activeDraft == null) {
                CinematicPanel(padding = 12.dp) {
                    Text(notice, color = colors.success, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                }
            }

            if (activeDraft == null && snapshot != null) {
                val folders = snapshot?.folders.orEmpty()
                snapshot?.enabled?.let { value ->
                    CinematicPanel(padding = 14.dp) {
                        LibrarySwitchRow(
                            title = "启用本地媒体库",
                            subtitle = "开启并添加目录后，授权成员可见媒体库菜单。关闭后保留目录和观看记录。",
                            checked = value,
                            enabled = !busy,
                            onCheckedChange = { request(enabled = it) },
                        )
                    }
                }
                if (folders.isEmpty()) {
                    CinematicPanel(padding = 18.dp) {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text("尚未配置本地媒体库", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                            Text(
                                "添加本机或已接入存储中的影视目录。",
                                color = colors.textSecondary,
                                fontSize = 13.sp,
                            )
                        }
                    }
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        folders.forEach { folder ->
                            CinematicPanel(
                                padding = 14.dp,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = !busy) {
                                        draft = folder
                                        ratings = folder.ratings.mapValues { it.value.joinToString(", ") }
                                        error = ""
                                        notice = ""
                                    },
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Icon(
                                        imageVector = Icons.Rounded.FolderSpecial,
                                        contentDescription = null,
                                        tint = colors.accent,
                                        modifier = Modifier.size(28.dp),
                                    )
                                    Column(
                                        modifier = Modifier.weight(1f),
                                        verticalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        Text(
                                            text = folder.name,
                                            color = colors.textPrimary,
                                            fontSize = 15.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = if (folder.storageKey == "local") folder.root else
                                                (storageNames[folder.storageKey] ?: "存储不可用") + " · " + folder.root,
                                            color = colors.textSecondary,
                                            fontSize = 12.sp,
                                            fontFamily = FontFamily.Monospace,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        FlowRow(
                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            verticalArrangement = Arrangement.spacedBy(4.dp),
                                        ) {
                                            NativeAdaptiveBadge(
                                                text = if (folder.users.isEmpty()) "仅管理员" else "${folder.users.size} 位成员",
                                            )
                                            if (folder.convert) {
                                                NativeAdaptiveBadge(text = "允许转码", tint = colors.success)
                                            }
                                            if (folder.group.isNotBlank()) {
                                                NativeAdaptiveBadge(text = "组 ${folder.group}")
                                            }
                                        }
                                    }
                                    Icon(
                                        imageVector = Icons.Rounded.ChevronRight,
                                        contentDescription = null,
                                        tint = colors.textMuted,
                                    )
                                }
                            }
                        }
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (snapshot?.active == true) {
                        OutlinedButton(
                            enabled = !busy,
                            onClick = { request("refresh") },
                            modifier = Modifier.weight(1f),
                        ) {
                            Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("刷新索引")
                        }
                    }
                    Button(
                        enabled = !busy,
                        onClick = {
                            ratings = emptyMap()
                            draft = LibraryFolder()
                            error = ""
                            notice = ""
                        },
                        modifier = Modifier.weight(1f),
                    ) {
                        Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("添加媒体库")
                    }
                }
            } else if (activeDraft != null) {
                CinematicPanel(padding = 14.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text("基本信息", color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        OutlinedTextField(
                            value = activeDraft.name,
                            onValueChange = { draft = activeDraft.copy(name = it) },
                            label = { Text("库名称") },
                            singleLine = true,
                            enabled = !busy,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        LibraryCoverEditor(
                            repository, activeDraft, snapshot?.enabled != false, busy,
                            onBusy = { busy = it },
                            onError = { error = it },
                            onCover = { draft = draft?.copy(coverData = it) },
                        )
                        if (storageNames.size > 1 || remote) {
                            Text("媒体库存储", color = colors.textSecondary, fontSize = 12.sp)
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                storageNames.forEach { (key, label) ->
                                    NativeAdaptivePill(
                                        title = label,
                                        selected = activeDraft.storageKey == key,
                                        leadingContent = {
                                            NativeEntityLogo(
                                                kind = "storage", value = snapshot?.storageTypes?.get(key) ?: key,
                                                size = 18.dp, cornerRadius = 5.dp,
                                            )
                                        },
                                        onClick = { if (!busy) draft = activeDraft.withStorage(key) },
                                    )
                                }
                            }
                        }
                        OutlinedTextField(
                            value = activeDraft.root,
                            onValueChange = { draft = activeDraft.copy(root = it) },
                            label = { Text(if (remote) "存储目录" else "服务器绝对路径") },
                            placeholder = { Text(if (remote) "/Movies" else "/media/movies") },
                            supportingText = {
                                Text(when {
                                    !available -> "存储不可用，请重新选择。"
                                    remote -> "填写存储内的子目录，播放时通过 MP 读取原文件。"
                                    else -> "填写服务器可读的绝对路径，建议只读挂载。"
                                })
                            },
                            isError = !available,
                            singleLine = true,
                            enabled = !busy && available,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }

                CinematicPanel(padding = 14.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(if (remote) "版本合并" else "版本合并与转码", color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        OutlinedTextField(
                            value = activeDraft.group,
                            onValueChange = { draft = activeDraft.copy(group = it) },
                            label = { Text("合并组（可选）") },
                            supportingText = { Text("同组目录按 TMDB 编号合并版本，支持字母、数字、_ 和 -。") },
                            singleLine = true,
                            enabled = !busy,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        if (!remote) LibrarySwitchRow(
                            title = "允许按需转码",
                            subtitle = "设备不支持原画格式时提供 720p / 自适应兼容流",
                            checked = activeDraft.convert,
                            enabled = !busy,
                            onCheckedChange = { draft = activeDraft.copy(convert = it) },
                        )
                    }
                }

                CinematicPanel(padding = 14.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text("授权成员", color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        Text(
                            text = if (sortedMembers.isEmpty()) "当前暂无其他本地成员，此库仅管理员可见。" else "未选择成员时仅管理员可访问。",
                            color = colors.textMuted,
                            fontSize = 12.sp,
                        )
                        sortedMembers.forEach { (key, id, name) ->
                            val selected = id in activeDraft.users
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(colors.surfaceContainer.copy(alpha = 0.55f))
                                    .padding(horizontal = 12.dp, vertical = 8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                LibrarySwitchRow(
                                    title = name,
                                    subtitle = null,
                                    checked = selected,
                                    enabled = !busy,
                                    onCheckedChange = { on ->
                                        draft = activeDraft.copy(
                                            users = if (on) (activeDraft.users + id).distinct() else activeDraft.users - id,
                                        )
                                    },
                                )
                                if (selected) {
                                    LibrarySwitchRow(
                                        title = "限制观看分级",
                                        subtitle = "启用后空名单将隐藏全部影片",
                                        checked = key in ratings,
                                        enabled = !busy,
                                        modifier = Modifier.padding(start = 12.dp),
                                        onCheckedChange = { on ->
                                            ratings = if (on) ratings + (key to "") else ratings - key
                                        },
                                    )
                                    if (key in ratings) {
                                        OutlinedTextField(
                                            value = ratings[key].orEmpty(),
                                            onValueChange = { ratings = ratings + (key to it) },
                                            label = { Text("允许的分级，例如 G, PG, PG-13") },
                                            singleLine = true,
                                            enabled = !busy,
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(start = 12.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (activeDraft.id.isNotEmpty()) {
                        TextButton(
                            enabled = !busy,
                            colors = ButtonDefaults.textButtonColors(contentColor = colors.danger),
                            onClick = { confirming = true },
                        ) {
                            Icon(Icons.Rounded.DeleteOutline, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("移除")
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    TextButton(enabled = !busy, onClick = { draft = null; error = "" }) { Text("取消") }
                    Button(
                        enabled = !busy && available && activeDraft.name.isNotBlank() && activeDraft.root.isNotBlank(),
                        onClick = { request("save") },
                    ) {
                        Text("保存")
                    }
                }
            }
        }
    }

    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text("移除媒体库？") },
            text = { Text("只移除配置，保留磁盘视频文件和观看记录。") },
            confirmButton = {
                TextButton(
                    colors = ButtonDefaults.textButtonColors(contentColor = colors.danger),
                    onClick = { confirming = false; request("remove") },
                ) {
                    Text("移除")
                }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text("取消") } },
        )
    }
}

/** 带整行点击与清晰副标题说明的材质开关行。 */
@Composable
private fun LibrarySwitchRow(
    title: String,
    subtitle: String?,
    checked: Boolean,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clickable(enabled = enabled) { onCheckedChange(!checked) }
            .padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
            if (!subtitle.isNullOrBlank()) {
                Text(subtitle, color = colors.textMuted, fontSize = 12.sp)
            }
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange, enabled = enabled)
    }
}


/** 使用系统照片选择器，在后台按方向和尺寸解码，保存前仅修改当前草稿。 */
@Composable
private fun LibraryCoverEditor(
    repository: MoviePilotRepository,
    row: LibraryFolder,
    enabled: Boolean,
    busy: Boolean,
    onBusy: (Boolean) -> Unit,
    onError: (String) -> Unit,
    onCover: (String) -> Unit,
) {
    val resolver = LocalContext.current.contentResolver
    val scope = rememberCoroutineScope()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            onBusy(true)
            try {
                val encoded = withContext(Dispatchers.IO) {
                    val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
                        val scale = maxOf(info.size.width, info.size.height) / 1600.0
                        if (scale > 1) decoder.setTargetSize(
                            (info.size.width / scale).toInt().coerceAtLeast(1),
                            (info.size.height / scale).toInt().coerceAtLeast(1),
                        )
                        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    }
                    val output = ByteArrayOutputStream()
                    check(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, output) && output.size() <= 5 * 1024 * 1024)
                    Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP)
                }
                onCover(encoded)
                onError("")
            } catch (failure: Exception) {
                if (failure is kotlinx.coroutines.CancellationException) throw failure
                onError("无法读取封面，请选择其他图片。")
            } finally {
                onBusy(false)
            }
        }
    }
    val hasCover = row.coverData?.isNotEmpty() ?: !row.coverUrl.isNullOrBlank()
    val preview = remember(row.coverData, row.coverUrl, enabled) {
        when {
            !row.coverData.isNullOrEmpty() -> Base64.decode(row.coverData, Base64.DEFAULT)
            row.coverData == null && enabled -> repository.resolveImageUrl(row.coverUrl)
            else -> null
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (preview != null) {
            AsyncImage(
                model = preview, contentDescription = "封面", contentScale = ContentScale.Crop,
                modifier = Modifier.size(84.dp, 56.dp).clip(RoundedCornerShape(8.dp)),
            )
        }
        OutlinedButton(enabled = !busy, onClick = {
            picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        }) { Text(if (hasCover) "更换封面" else "上传封面") }
        if (hasCover) {
            androidx.compose.material3.IconButton(enabled = !busy, onClick = { onCover("") }) {
                Icon(Icons.Rounded.DeleteOutline, contentDescription = "移除封面")
            }
        }
    }
}
