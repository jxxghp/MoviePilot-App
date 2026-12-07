package com.moviepilot.feature.library

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.DriveFileMove
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.rounded.AudioFile
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CreateNewFolder
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.Inbox
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Preview
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalBottomOverlayInset
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.LocalSnackbarHostState
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.designsystem.contrastingForeground
import com.moviepilot.media.LocalMediaMetadataExtractor
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.rustbridge.DirectoryConfigDto
import com.moviepilot.rustbridge.ManualTransferPreviewItemDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.RustCoreBridge
import com.moviepilot.rustbridge.SessionState
import com.moviepilot.rustbridge.StorageConfigDto
import com.moviepilot.rustbridge.StorageFileDto
import com.moviepilot.rustbridge.StorageRecognizeResultDto
import com.moviepilot.rustbridge.StorageIdentity
import com.moviepilot.rustbridge.StorageDirectorySession
import com.moviepilot.rustbridge.TransferHistoryDto
import com.moviepilot.rustbridge.TransferQueueItemDto
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.File
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import java.util.UUID

private enum class FileSortMode(val label: String, val shortLabel: String) {
    NAME_ASC("名称（A → Z）", "名称 ↑"),
    NAME_DESC("名称（Z → A）", "名称 ↓"),
    TYPE_ASC("类型（按扩展名）", "类型"),
    SIZE_DESC("大小（从大到小）", "大小 ↓"),
    SIZE_ASC("大小（从小到大）", "大小 ↑"),
    TIME_DESC("修改时间（最新优先）", "时间 ↓"),
    TIME_ASC("修改时间（最早优先）", "时间 ↑"),
}

private enum class FileFilterMode(val label: String) {
    ALL("全部项目"),
    DIRS("仅文件夹"),
    FILES("仅文件"),
}

/** 多选模式使用存储实例 + fileid/path 生成稳定键，避免同名文件互相串选。 */
private fun StorageFileDto.selectionKey(): String =
    "$storage|${fileId?.takeIf { it.isNotBlank() } ?: path}"

/** 文件管理行操作的类型门控分组，与服务端识别、刮削和整理支持的媒体范围保持一致。 */
private enum class StorageItemCategory { DIR, VIDEO, AUDIO, SUBTITLE, LYRICS, OTHER }

private val STORAGE_SUBTITLE_EXTENSIONS = setOf("srt", "ass", "ssa", "sub", "sup", "vtt", "smi", "idx")
private val STORAGE_LYRICS_EXTENSIONS = setOf("lrc")
private val STORAGE_RECOGNIZE_CATEGORIES = setOf(StorageItemCategory.VIDEO, StorageItemCategory.AUDIO)
private val STORAGE_SCRAPE_CATEGORIES =
    setOf(StorageItemCategory.DIR, StorageItemCategory.VIDEO, StorageItemCategory.AUDIO)
private val STORAGE_TRANSFER_CATEGORIES = setOf(
    StorageItemCategory.DIR,
    StorageItemCategory.VIDEO,
    StorageItemCategory.AUDIO,
    StorageItemCategory.SUBTITLE,
    StorageItemCategory.LYRICS,
)

private fun StorageFileDto.storageItemCategory(): StorageItemCategory {
    if (type == "dir") return StorageItemCategory.DIR
    val ext = (extension?.takeIf { it.isNotBlank() } ?: name.substringAfterLast('.', "")).lowercase()
    val lowerName = name.lowercase()
    return when {
        lowerName.endsWith(".lyricsfile.yaml") || ext in STORAGE_LYRICS_EXTENSIONS -> StorageItemCategory.LYRICS
        ext in STORAGE_SUBTITLE_EXTENSIONS -> StorageItemCategory.SUBTITLE
        RustCoreBridge.detectMediaKind(ext.ifBlank { name }, false) == "video" -> StorageItemCategory.VIDEO
        RustCoreBridge.detectMediaKind(ext.ifBlank { name }, false) == "audio" -> StorageItemCategory.AUDIO
        else -> StorageItemCategory.OTHER
    }
}

/** 批量操作前过滤不支持的项目，并返回被忽略的数量供调用方提示。 */
private fun splitSupportedStorageTargets(
    targets: List<StorageFileDto>,
    allowed: Set<StorageItemCategory>,
): Pair<List<StorageFileDto>, Int> {
    val supported = targets.filter { it.storageItemCategory() in allowed }
    return supported to (targets.size - supported.size)
}

/** 识别弹窗只服务于单文件；文件夹不再提供识别入口。 */
private sealed interface StorageRecognizeState {
    data class Loading(val file: StorageFileDto) : StorageRecognizeState
    data class Success(val file: StorageFileDto, val result: StorageRecognizeResultDto) : StorageRecognizeState
    data class Failure(val file: StorageFileDto, val message: String) : StorageRecognizeState
}



/**
 * Android Material 3 多存储文件管理页面：
 * - 顶栏仅保留「添加文件夹」与「多选」，第二行固定为存储下拉 + 面包屑 + 排序 + 项目计数；
 * - 行点击播放/进入目录，长按进入多选；行菜单按文件类型提供识别、刮削、重命名、整理、删除；
 * - 多选批量刮削/整理提交给服务器，删除仍保留确认弹窗，结果统一用 Snackbar 提示。
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
fun FileManagerScreen(
    repository: MoviePilotRepository,
    initialStorage: String = "local",
    initialPath: String = "/",
    onBack: () -> Unit,
    onPlayMedia: (MediaPlaybackRequest) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val listState = rememberLazyListState()

    var storages by remember { mutableStateOf<List<StorageConfigDto>>(listOf(StorageConfigDto("本地", "local"))) }
    var storageOptionsReady by remember { mutableStateOf(false) }
    val browseSession = remember { StorageDirectorySession() }
    var activeStorage by rememberSaveable { mutableStateOf(initialStorage) }
    var currentPath by rememberSaveable { mutableStateOf(initialPath) }
    var rawFiles by remember { mutableStateOf<List<StorageFileDto>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var isRefreshing by remember { mutableStateOf(false) }
    var downloadingFileName by remember { mutableStateOf<String?>(null) }
    var showStorageMenu by remember { mutableStateOf(false) }
    var showBarSortMenu by remember { mutableStateOf(false) }
    var sortModeName by rememberSaveable { mutableStateOf(FileSortMode.NAME_ASC.name) }
    var filterModeName by rememberSaveable { mutableStateOf(FileFilterMode.ALL.name) }
    var actionTarget by remember { mutableStateOf<StorageFileDto?>(null) }
    var renameTarget by remember { mutableStateOf<StorageFileDto?>(null) }
    var deleteTarget by remember { mutableStateOf<StorageFileDto?>(null) }
    var showNewFolderDialog by remember { mutableStateOf(false) }
    var selectMode by remember { mutableStateOf(false) }
    var selectedKeys by remember { mutableStateOf<Set<String>>(emptySet()) }
    var batchDeleteTargets by remember { mutableStateOf<List<StorageFileDto>?>(null) }
    var batchTransferTargets by remember { mutableStateOf<List<StorageFileDto>?>(null) }
    var batchRenameTargets by remember { mutableStateOf<List<StorageFileDto>?>(null) }
    var submitNotice by remember { mutableStateOf<String?>(null) }
    var recognizeState by remember { mutableStateOf<StorageRecognizeState?>(null) }
    val session by repository.session.collectAsState()
    val canManage = (session as? SessionState.Authenticated)?.permissions?.manage == true

    val sortMode = remember(sortModeName) {
        runCatching { FileSortMode.valueOf(sortModeName) }.getOrDefault(FileSortMode.NAME_ASC)
    }
    val filterMode = remember(filterModeName) {
        runCatching { FileFilterMode.valueOf(filterModeName) }.getOrDefault(FileFilterMode.ALL)
    }
    val files = remember(rawFiles, sortMode, filterMode) {
        sortAndFilterStorageFiles(rawFiles, sortMode, filterMode)
    }
    val selectedItems = remember(files, selectedKeys) {
        files.filter { it.selectionKey() in selectedKeys }
    }

    fun toggleFileSelection(file: StorageFileDto) {
        val key = file.selectionKey()
        selectedKeys = if (key in selectedKeys) selectedKeys - key else selectedKeys + key
    }

    val allDisplayedSelected = files.isNotEmpty() && files.all { it.selectionKey() in selectedKeys }

    fun exitSelectionMode() {
        selectMode = false
        selectedKeys = emptySet()
    }

    fun reportIgnoredTargets(count: Int) {
        if (count > 0) {
            Toast.makeText(context, "已忽略 $count 个不支持的项目", Toast.LENGTH_SHORT).show()
        }
    }

    fun beginRecognize(file: StorageFileDto) {
        if (file.type == "dir") return
        recognizeState = StorageRecognizeState.Loading(file)
        scope.launch {
            val result = repository.recognizeStorageItem(file.path)
            recognizeState = if (result != null) {
                StorageRecognizeState.Success(file, result)
            } else {
                StorageRecognizeState.Failure(file, "未识别到媒体信息，请检查文件命名或稍后重试")
            }
        }
    }

    /** 刮削提交给服务器后立即返回；文件夹由后端递归处理，不再做子目录识别分组。 */
    fun beginScrape(targets: List<StorageFileDto>) {
        val (supported, ignored) = splitSupportedStorageTargets(targets, STORAGE_SCRAPE_CATEGORIES)
        reportIgnoredTargets(ignored)
        if (supported.isEmpty()) return
        scope.launch {
            var failed = 0
            var firstError: String? = null
            supported.forEach { item ->
                val (ok, message) = repository.scrapeStorageItem(item)
                if (!ok) {
                    failed++
                    if (firstError == null) firstError = message
                }
            }
            submitNotice = if (failed == 0) {
                "已提交服务器"
            } else {
                "已提交 ${supported.size - failed} 项，失败 $failed 项${firstError?.let { "：$it" } ?: ""}"
            }
            exitSelectionMode()
        }
    }

    fun beginTransfer(targets: List<StorageFileDto>) {
        val (supported, ignored) = splitSupportedStorageTargets(targets, STORAGE_TRANSFER_CATEGORIES)
        reportIgnoredTargets(ignored)
        if (supported.isEmpty()) return
        if (supported.size == 1) {
            actionTarget = supported.first()
        } else {
            batchTransferTargets = supported
        }
    }

    fun beginDelete(targets: List<StorageFileDto>) {
        if (targets.isEmpty()) return
        if (targets.size == 1) deleteTarget = targets.first() else batchDeleteTargets = targets
    }

    // 多选优先退出选择，其次在子目录逐级返回父目录，根目录再退出文件管理页
    BackHandler(enabled = selectMode || currentPath != "/") {
        if (selectMode) {
            exitSelectionMode()
        } else {
            currentPath = currentPath.trimEnd('/').substringBeforeLast('/', "").ifBlank { "/" }
        }
    }

    // Android Storage Access Framework 本机音视频文件选择器（提取真实曲名、艺人、专辑与内嵌封面）
    val openLocalMediaLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri: Uri? ->
        if (uri != null) {
            runCatching {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            }
            scope.launch {
                val request = withContext(Dispatchers.IO) {
                    runCatching {
                        LocalMediaMetadataExtractor.buildLocalPlaybackRequest(context, uri)
                    }.getOrNull()
                }
                if (request != null) {
                    onPlayMedia(request)
                } else {
                    snackbar?.showSnackbar("无法读取所选媒体文件，请检查文件权限或格式")
                }
            }
        }
    }

    /** 首次浏览等待脱敏选项并固定旧类型身份；只允许当前账号、路径和代次回写。 */
    suspend fun loadFiles() {
        val request = browseSession.begin(activeStorage, currentPath)
        try {
            if (!storageOptionsReady) {
                val fetched = repository.fetchStorages()
                currentCoroutineContext().ensureActive()
                if (!browseSession.accepts(request, activeStorage, currentPath)) return
                if (fetched.isEmpty()) {
                    isLoading = false
                    isRefreshing = false
                    snackbar?.showSnackbar("无法加载存储选项，请下拉刷新重试")
                    return
                }
                storages = fetched
                storageOptionsReady = true
                val resolved = StorageIdentity.resolve(fetched, request.storage)
                if (resolved != request.storage) {
                    activeStorage = resolved
                    return
                }
            }
            val result = repository.fetchFiles(request.storage, request.path, browseSession.directory(request.storage, request.path))
            currentCoroutineContext().ensureActive()
            if (!browseSession.accepts(request, activeStorage, currentPath)) return
            rawFiles = result.map { it.copy(storage = request.storage) }
        } finally {
            if (browseSession.accepts(request, activeStorage, currentPath)) {
                isLoading = false
                isRefreshing = false
            }
        }
    }

    /** 播放入口固定文件所属账号，并为一次性 STRM 指针使用独立临时文件。 */
    fun playStorageFile(file: StorageFileDto, playableKind: String) {
        val requestStorage = StorageIdentity.resolve(storages, file.storage)
        scope.launch {
            downloadingFileName = file.name
            try {
                val cacheDir = File(context.cacheDir, "mp_storage_playback").apply { mkdirs() }
                val safeName = file.name.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fa5]"), "_")
                val destFile = File(cacheDir, "${UUID.randomUUID()}_$safeName")
                val resolved = repository.resolveStoragePlayback(
                    storage = requestStorage,
                    path = file.path,
                    destFile = destFile,
                    fallbackKind = playableKind,
                )
                if (resolved != null) {
                    val lrc = resolved.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                    onPlayMedia(
                        MediaPlaybackRequest(
                            url = resolved.url,
                            title = if (resolved.isStrmDirect) file.name.substringBeforeLast('.').ifBlank { file.name } else file.name,
                            subtitle = "${file.storage} · ${file.path}",
                            isAudio = resolved.isAudio,
                            lyricsLrc = lrc,
                            headers = resolved.headers,
                            sameOriginHeaders = resolved.sameOriginHeaders,
                            streamHeaders = resolved.streamHeaders,
                            originUrl = resolved.originUrl,
                            proxyFallbackUrl = resolved.proxyFallbackUrl,
                            activeRouteKind = resolved.activeRouteKind,
                            fallbackRoutes = resolved.fallbackRoutes,
                            itemId = resolved.itemId,
                            isSessionBound = !resolved.isStrmDirect,
                            tempFilePath = resolved.tempFilePath,
                        ),
                    )
                } else {
                    snackbar?.showSnackbar("当前存储或后端版本不支持在线流式播放「${file.name}」，请升级后端或检查存储配置")
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (err: Throwable) {
                snackbar?.showSnackbar("播放失败：${err.localizedMessage ?: file.name}")
            } finally {
                downloadingFileName = null
            }
        }
    }

    DisposableEffect(browseSession) { onDispose { browseSession.invalidate() } }

    LaunchedEffect(activeStorage, currentPath) {
        rawFiles = emptyList()
        actionTarget = null
        renameTarget = null
        deleteTarget = null
        showNewFolderDialog = false
        selectMode = false
        selectedKeys = emptySet()
        batchDeleteTargets = null
        batchTransferTargets = null
        batchRenameTargets = null
        submitNotice = null
        recognizeState = null
        isLoading = true
        loadFiles()
    }

    val activeStorageLabel = StorageIdentity.find(storages, activeStorage)?.name
        ?: storageLabel(activeStorage)
    val currentDirectoryItem = browseSession.directory(activeStorage, currentPath)
        ?: StorageFileDto(
            storage = activeStorage,
            type = "dir",
            path = currentPath,
            name = currentPath.trimEnd('/').substringAfterLast('/').ifBlank { "/" },
        )

    Box(modifier = Modifier.fillMaxSize()) {
        ExpressiveTintedScaffold(
            title = if (selectMode) "已选 ${selectedItems.size} 项" else "文件管理",
            subtitle = if (selectMode) "点击项目或长按可切换选中" else activeStorageLabel,
            onBack = { if (selectMode) exitSelectionMode() else onBack() },
            actions = {
                if (selectMode) {
                    TextButton(
                        onClick = {
                            selectedKeys = if (allDisplayedSelected) {
                                emptySet()
                            } else {
                                files.map { it.selectionKey() }.toSet()
                            }
                        },
                        colors = ButtonDefaults.textButtonColors(contentColor = colors.accent),
                    ) {
                        Text(
                            text = if (allDisplayedSelected) "取消全选" else "全选",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Close,
                        contentDescription = "退出多选",
                        onClick = { exitSelectionMode() },
                        containerColor = colors.accent,
                        contentColor = colors.accent.contrastingForeground(),
                    )
                } else if (canManage) {
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.CreateNewFolder,
                        contentDescription = "添加文件夹",
                        onClick = { showNewFolderDialog = true },
                    )
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Checklist,
                        contentDescription = "多选",
                        onClick = { selectMode = true },
                    )
                }
            },
        ) {
            ProvideSkeletonShimmer {
                Column(modifier = Modifier.fillMaxSize()) {
                    Spacer(Modifier.height(14.dp))

                    // 顶部玻璃存储选择（带 SMB / 115 / 阿里云盘 / Rclone / 本地 品牌图标）、路径面包屑与可视化排序下拉选择器
                    CinematicPanel(padding = 10.dp, cornerRadius = 20.dp, showsShadow = false, modifier = Modifier.padding(horizontal = margin)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.weight(1f)) {
                                Box {
                                    Row(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(12.dp))
                                            .background(colors.accent.copy(alpha = 0.18f))
                                            .border(0.7.dp, colors.accent.copy(alpha = 0.42f), RoundedCornerShape(12.dp))
                                            .clickable { showStorageMenu = true }
                                            .padding(horizontal = 10.dp, vertical = 6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        NativeEntityLogo(
                                            kind = "storage",
                                            value = StorageIdentity.find(storages, activeStorage)?.type ?: activeStorage,
                                            size = 18.dp,
                                            cornerRadius = 5.dp,
                                        )
                                        Text(activeStorageLabel, color = colors.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                        Icon(Icons.Rounded.UnfoldMore, contentDescription = null, tint = colors.accent, modifier = Modifier.size(15.dp))
                                    }
                                    DropdownMenu(expanded = showStorageMenu, onDismissRequest = { showStorageMenu = false }) {
                                        val localStorage = StorageIdentity.find(storages, "local")
                                        if (localStorage != null) {
                                            StorageDropdownOption(
                                                storage = localStorage,
                                                selected = activeStorage == localStorage.reference,
                                                onClick = {
                                                    if (browseSession.invalidateForNavigation(activeStorage, currentPath, localStorage.reference, "/")) {
                                                        rawFiles = emptyList()
                                                        actionTarget = null
                                                        activeStorage = localStorage.reference
                                                        currentPath = "/"
                                                    }
                                                    showStorageMenu = false
                                                },
                                            )
                                        }
                                        HorizontalDivider(
                                            color = colors.fieldBorder,
                                            modifier = Modifier.padding(vertical = 4.dp),
                                        )
                                        DropdownMenuItem(
                                            leadingIcon = {
                                                Icon(
                                                    Icons.Rounded.Smartphone,
                                                    contentDescription = null,
                                                    tint = colors.accent,
                                                    modifier = Modifier.size(20.dp),
                                                )
                                            },
                                            text = { Text("本机媒体") },
                                            onClick = {
                                                showStorageMenu = false
                                                openLocalMediaLauncher.launch(arrayOf("video/*", "audio/*"))
                                            },
                                        )
                                        val otherStorages = storages.filter { it.reference != localStorage?.reference }
                                        if (otherStorages.isNotEmpty()) {
                                            HorizontalDivider(
                                                color = colors.fieldBorder,
                                                modifier = Modifier.padding(vertical = 4.dp),
                                            )
                                            otherStorages.forEach { st ->
                                                StorageDropdownOption(
                                                    storage = st,
                                                    selected = activeStorage == st.reference,
                                                    onClick = {
                                                        if (browseSession.invalidateForNavigation(activeStorage, currentPath, st.reference, "/")) {
                                                            rawFiles = emptyList()
                                                            actionTarget = null
                                                            activeStorage = st.reference
                                                            currentPath = "/"
                                                        }
                                                        showStorageMenu = false
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }

                                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(16.dp))

                                Box(
                                    modifier = Modifier
                                        .weight(1f, fill = false)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(colors.chipFill)
                                        .clickable {
                                            if (currentPath != "/") {
                                                currentPath = currentPath.trimEnd('/').substringBeforeLast('/', "").ifBlank { "/" }
                                            }
                                        }
                                        .padding(horizontal = 10.dp, vertical = 6.dp),
                                ) {
                                    Text(
                                        text = if (currentPath == "/") "根目录" else currentPath.trimEnd('/').substringAfterLast('/'),
                                        color = colors.textPrimary,
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }

                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Box {
                                    val pillActive = sortMode != FileSortMode.NAME_ASC || filterMode != FileFilterMode.ALL
                                    val pillText = if (filterMode == FileFilterMode.ALL) {
                                        sortMode.shortLabel
                                    } else {
                                        "${sortMode.shortLabel} · ${filterMode.label}"
                                    }
                                    Row(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(if (pillActive) colors.accent.copy(alpha = 0.16f) else colors.chipFill)
                                            .border(
                                                width = 0.6.dp,
                                                color = if (pillActive) colors.accent.copy(alpha = 0.40f) else colors.chipBorder,
                                                shape = RoundedCornerShape(10.dp),
                                            )
                                            .clickable { showBarSortMenu = true }
                                            .padding(horizontal = 8.dp, vertical = 5.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                                    ) {
                                        Text(
                                            text = pillText,
                                            color = if (pillActive) colors.accent else colors.textSecondary,
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.Medium,
                                            maxLines = 1,
                                        )
                                        Icon(
                                            Icons.Rounded.UnfoldMore,
                                            contentDescription = "选择排序方式",
                                            tint = if (pillActive) colors.accent else colors.textMuted,
                                            modifier = Modifier.size(14.dp),
                                        )
                                    }
                                    FileSortFilterDropdownMenu(
                                        expanded = showBarSortMenu,
                                        sortMode = sortMode,
                                        filterMode = filterMode,
                                        onSelectSort = { mode ->
                                            sortModeName = mode.name
                                            showBarSortMenu = false
                                        },
                                        onSelectFilter = { filter ->
                                            filterModeName = filter.name
                                            showBarSortMenu = false
                                        },
                                        onDismiss = { showBarSortMenu = false },
                                    )
                                }

                                if (isLoading && !isRefreshing) {
                                    NativeSkeletonBlock(
                                        cornerRadius = 4.dp,
                                        role = SkeletonSurfaceRole.Bar,
                                        modifier = Modifier.size(width = 36.dp, height = 13.dp),
                                    )
                                } else {
                                    Text("${files.size} 项", color = colors.textMuted, fontSize = 12.sp, maxLines = 1)
                                }
                            }
                        }
                    }

                    downloadingFileName?.let { name ->
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = margin, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(14.dp))
                            Text("正在缓冲存储文件：$name …", color = colors.accent, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }

                    Spacer(Modifier.height(10.dp))

                    if (isLoading && !isRefreshing) {
                        NativeCardListSkeleton(
                            style = SkeletonCardStyle.IconRow,
                            count = 7,
                            contentPadding = PaddingValues(start = margin, end = margin, bottom = 96.dp + bottomOverlayInset),
                            modifier = Modifier.weight(1f),
                        )
                    } else {
                        PullToRefreshBox(
                            isRefreshing = isRefreshing,
                            onRefresh = {
                                isRefreshing = true
                                scope.launch { loadFiles() }
                            },
                            modifier = Modifier.weight(1f).fillMaxWidth(),
                        ) {
                            LazyColumn(
                                state = listState,
                                contentPadding = PaddingValues(start = margin, end = margin, bottom = 96.dp + bottomOverlayInset),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                                modifier = Modifier.fillMaxSize(),
                            ) {
                                if (files.isEmpty()) {
                                    item {
                                        CinematicPanel(padding = 28.dp, showsShadow = false) {
                                            Column(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalAlignment = Alignment.CenterHorizontally,
                                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                Icon(Icons.Rounded.FolderOpen, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(36.dp))
                                                Text(
                                                    text = if (rawFiles.isEmpty()) "当前目录为空" else "无符合筛选条件的项目",
                                                    color = colors.textPrimary,
                                                    fontSize = 15.sp,
                                                    fontWeight = FontWeight.Bold,
                                                )
                                                Text(
                                                    text = if (rawFiles.isEmpty()) "可下拉刷新或切换其他存储目录浏览。" else "可点击路径栏右侧的排序下拉切换筛选条件。",
                                                    color = colors.textSecondary,
                                                    fontSize = 12.5.sp,
                                                    textAlign = TextAlign.Center,
                                                )
                                            }
                                        }
                                    }
                                }
                                items(files, key = { JsonObject(mapOf("storage" to JsonPrimitive(it.storage), "path" to JsonPrimitive(it.path), "fileid" to JsonPrimitive(it.fileId), "name" to JsonPrimitive(it.name))).toString() }) { file ->
                                    val playableKind = remember(file.name, file.extension) {
                                        if (file.type == "dir") null
                                        else RustCoreBridge.detectMediaKind(file.extension ?: file.name, false)
                                    }
                                    val subtitleText = remember(file.type, file.extension, file.name, file.size, file.modifyTime) {
                                        formatStorageItemMeta(file)
                                    }
                                    var rowMenuExpanded by remember { mutableStateOf(false) }
                                    val rowSelected = file.selectionKey() in selectedKeys

                                    CinematicPanel(
                                        padding = 14.dp,
                                        cornerRadius = 20.dp,
                                        showsShadow = false,
                                        borderColor = if (selectMode && rowSelected) colors.accent.copy(alpha = 0.65f) else null,
                                        modifier = Modifier.combinedClickable(
                                            onClick = {
                                                if (selectMode) {
                                                    toggleFileSelection(file)
                                                } else if (file.type == "dir") {
                                                    browseSession.remember(activeStorage, file)
                                                    currentPath = file.path
                                                } else if (playableKind != null) {
                                                    playStorageFile(file, playableKind)
                                                } else {
                                                    rowMenuExpanded = true
                                                }
                                            },
                                            onLongClick = {
                                                if (!selectMode) selectMode = true
                                                toggleFileSelection(file)
                                            },
                                        ),
                                    ) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                                        ) {
                                            if (selectMode) {
                                                Icon(
                                                    imageVector = if (rowSelected) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked,
                                                    contentDescription = if (rowSelected) "已选中" else "未选中",
                                                    tint = if (rowSelected) colors.accent else colors.textMuted,
                                                    modifier = Modifier.size(24.dp),
                                                )
                                            }
                                            val icon = when {
                                                file.type == "dir" -> Icons.Rounded.Folder
                                                playableKind == "video" -> Icons.Rounded.Movie
                                                playableKind == "audio" -> Icons.Rounded.AudioFile
                                                else -> Icons.AutoMirrored.Rounded.InsertDriveFile
                                            }
                                            Icon(
                                                icon,
                                                contentDescription = null,
                                                tint = if (file.type == "dir") Color(0xFFC8B0FF) else colors.accent,
                                                modifier = Modifier.size(28.dp),
                                            )
                                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                Text(file.name, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                                Text(
                                                    text = subtitleText,
                                                    color = colors.textMuted,
                                                    fontSize = 12.sp,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                            if (playableKind != null && !selectMode) {
                                                NativeAdaptiveBadge(if (playableKind == "audio") "音频" else "播放", tint = colors.success)
                                            }
                                            Box {
                                                // 行被选中或菜单展开时，三点按钮同步高亮，给出明确反馈。
                                                val menuHighlighted = rowMenuExpanded || (selectMode && rowSelected)
                                                IconButton(
                                                    onClick = {
                                                        if (selectMode && selectedItems.isEmpty()) toggleFileSelection(file)
                                                        rowMenuExpanded = true
                                                    },
                                                    modifier = Modifier
                                                        .size(32.dp)
                                                        .clip(CircleShape)
                                                        .background(
                                                            if (menuHighlighted) {
                                                                colors.accent.copy(alpha = 0.22f)
                                                            } else {
                                                                Color.Transparent
                                                            },
                                                        ),
                                                ) {
                                                    Icon(
                                                        Icons.Rounded.MoreVert,
                                                        contentDescription = "更多操作",
                                                        tint = if (menuHighlighted) colors.accent else colors.textMuted,
                                                        modifier = Modifier.size(18.dp),
                                                    )
                                                }
                                                DropdownMenu(expanded = rowMenuExpanded, onDismissRequest = { rowMenuExpanded = false }) {
                                                    val selectionTargets = if (selectMode && selectedItems.isNotEmpty()) selectedItems else listOf(file)
                                                    val batchMode = selectMode && selectionTargets.size >= 2
                                                    if (!batchMode) {
                                                        val target = selectionTargets.first()
                                                        val targetCategory = target.storageItemCategory()
                                                        if (targetCategory in STORAGE_RECOGNIZE_CATEGORIES) {
                                                            DropdownMenuItem(
                                                                text = { Text("识别") },
                                                                leadingIcon = { Icon(Icons.Rounded.AutoAwesome, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginRecognize(target)
                                                                },
                                                            )
                                                        }
                                                        if (canManage && targetCategory in STORAGE_SCRAPE_CATEGORIES) {
                                                            DropdownMenuItem(
                                                                text = { Text("刮削") },
                                                                leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginScrape(listOf(target))
                                                                },
                                                            )
                                                        }
                                                        if (canManage) {
                                                            DropdownMenuItem(
                                                                text = { Text("重命名") },
                                                                leadingIcon = { Icon(Icons.Rounded.Edit, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    renameTarget = target
                                                                },
                                                            )
                                                        }
                                                        if (targetCategory in STORAGE_TRANSFER_CATEGORIES) {
                                                            DropdownMenuItem(
                                                                text = { Text("整理") },
                                                                leadingIcon = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginTransfer(listOf(target))
                                                                },
                                                            )
                                                        }
                                                        if (canManage) {
                                                            HorizontalDivider(
                                                                color = colors.fieldBorder,
                                                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 2.dp),
                                                            )
                                                            DropdownMenuItem(
                                                                text = { Text("删除", color = Color(0xFFE84855)) },
                                                                leadingIcon = {
                                                                    Icon(Icons.Rounded.Delete, contentDescription = null, tint = Color(0xFFE84855))
                                                                },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginDelete(listOf(target))
                                                                },
                                                            )
                                                        }
                                                    } else {
                                                        if (canManage) {
                                                            DropdownMenuItem(
                                                                text = { Text("刮削 (${selectionTargets.size})") },
                                                                leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginScrape(selectionTargets)
                                                                },
                                                            )
                                                        }
                                                        DropdownMenuItem(
                                                            text = { Text("整理 (${selectionTargets.size})") },
                                                            leadingIcon = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuExpanded = false
                                                                beginTransfer(selectionTargets)
                                                            },
                                                        )
                                                        if (
                                                            canManage &&
                                                            selectionTargets.none { it.type == "dir" } &&
                                                            selectionTargets.all { it.storageItemCategory() in STORAGE_RECOGNIZE_CATEGORIES }
                                                        ) {
                                                            DropdownMenuItem(
                                                                text = { Text("智能重命名 (${selectionTargets.size})") },
                                                                leadingIcon = { Icon(Icons.Rounded.AutoAwesome, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    batchRenameTargets = selectionTargets
                                                                },
                                                            )
                                                        }
                                                        if (canManage) {
                                                            HorizontalDivider(
                                                                color = colors.fieldBorder,
                                                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 2.dp),
                                                            )
                                                            DropdownMenuItem(
                                                                text = { Text("删除 (${selectionTargets.size})", color = Color(0xFFE84855)) },
                                                                leadingIcon = {
                                                                    Icon(Icons.Rounded.Delete, contentDescription = null, tint = Color(0xFFE84855))
                                                                },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginDelete(selectionTargets)
                                                                },
                                                            )
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    actionTarget?.let { target ->
        ManualTransferSheet(
            repository = repository,
            fileItem = target,
            historyLogId = null,
            sourceStorageHint = activeStorage,
            sourceTitleHint = target.name,
            sourcePathHint = target.path,
            initialStorages = storages,
            onDismiss = { actionTarget = null },
            onCompleted = { msg ->
                actionTarget = null
                exitSelectionMode()
                submitNotice = msg
                scope.launch { loadFiles() }
            },
        )
    }

    renameTarget?.let { target ->
        FileRenameSheet(
            repository = repository,
            target = target,
            onDismiss = { renameTarget = null },
            onCompleted = { message ->
                renameTarget = null
                exitSelectionMode()
                scope.launch { loadFiles() }
                scope.launch { snackbar?.showSnackbar(message) }
            },
        )
    }

    batchRenameTargets?.let { targets ->
        BatchRenameSheet(
            repository = repository,
            targets = targets,
            onDismiss = { batchRenameTargets = null },
            onCompleted = { message ->
                batchRenameTargets = null
                selectMode = false
                selectedKeys = emptySet()
                scope.launch { loadFiles() }
                scope.launch { snackbar?.showSnackbar(message) }
            },
        )
    }

    if (showNewFolderDialog) {
        NewFolderDialog(
            repository = repository,
            directory = currentDirectoryItem,
            onDismiss = { showNewFolderDialog = false },
            onCompleted = { message ->
                showNewFolderDialog = false
                scope.launch { loadFiles() }
                scope.launch { snackbar?.showSnackbar(message) }
            },
        )
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text(if (target.type == "dir") "删除文件夹" else "删除文件") },
            text = { Text("确认删除「${target.name}」吗？此操作无法撤销。") },
            confirmButton = {
                TextButton(
                    onClick = {
                        deleteTarget = null
                        scope.launch {
                            val (ok, message) = repository.deleteStorageItem(target)
                            if (ok) {
                                exitSelectionMode()
                                loadFiles()
                            }
                            snackbar?.showSnackbar(message)
                        }
                    },
                ) {
                    Text("删除", color = Color(0xFFE84855))
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) { Text("取消") }
            },
        )
    }

    batchTransferTargets?.let { targets ->
        ManualTransferSheet(
            repository = repository,
            fileItem = null,
            fileItems = targets,
            historyLogId = null,
            sourceStorageHint = targets.firstOrNull()?.storage?.ifBlank { activeStorage } ?: activeStorage,
            sourceTitleHint = "已选 ${targets.size} 项",
            sourcePathHint = "批量手动整理（${targets.size} 项）",
            initialStorages = storages,
            onDismiss = { batchTransferTargets = null },
            onCompleted = { msg ->
                batchTransferTargets = null
                selectMode = false
                selectedKeys = emptySet()
                submitNotice = msg
                scope.launch { loadFiles() }
            },
        )
    }

    batchDeleteTargets?.let { targets ->
        AlertDialog(
            onDismissRequest = { batchDeleteTargets = null },
            title = { Text("删除选中项目") },
            text = { Text("确认删除选中的 ${targets.size} 个项目吗？此操作无法撤销。") },
            confirmButton = {
                TextButton(
                    onClick = {
                        batchDeleteTargets = null
                        selectMode = false
                        selectedKeys = emptySet()
                        scope.launch {
                            var failed = 0
                            var firstError: String? = null
                            targets.forEach { item ->
                                val (ok, message) = repository.deleteStorageItem(item)
                                if (!ok) {
                                    failed++
                                    if (firstError == null) firstError = message
                                }
                            }
                            loadFiles()
                            val summary = if (failed == 0) {
                                "已删除 ${targets.size} 项"
                            } else {
                                "已删除 ${targets.size - failed} 项，失败 $failed 项${firstError?.let { "：$it" } ?: ""}"
                            }
                            snackbar?.showSnackbar(summary)
                        }
                    },
                ) {
                    Text("删除", color = Color(0xFFE84855))
                }
            },
            dismissButton = {
                TextButton(onClick = { batchDeleteTargets = null }) { Text("取消") }
            },
        )
    }

    recognizeState?.let { state ->
        StorageRecognizeDialog(
            repository = repository,
            state = state,
            onRetry = { (state as? StorageRecognizeState.Failure)?.file?.let { beginRecognize(it) } },
            onDismiss = { recognizeState = null },
        )
    }

    submitNotice?.let { message ->
        AlertDialog(
            onDismissRequest = { submitNotice = null },
            title = { Text(if (message == "已提交服务器") "已提交服务器" else "提交结果") },
            text = {
                Text(
                    if (message == "已提交服务器") {
                        "任务已提交到服务器，完成后由 MoviePilot 通知。"
                    } else {
                        message
                    },
                )
            },
            confirmButton = {
                TextButton(onClick = { submitNotice = null }) { Text("知道了") }
            },
        )
    }
}

/** 文件路径识别结果弹窗：展示海报、规范标题、总集数与本集季集，失败时可重试。 */
@Composable
private fun StorageRecognizeDialog(
    repository: MoviePilotRepository,
    state: StorageRecognizeState,
    onRetry: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val busy = state is StorageRecognizeState.Loading
    var overviewExpanded by remember(state) { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("识别媒体信息") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                when (state) {
                    is StorageRecognizeState.Loading -> {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                            Text("正在识别「${state.file.name}」…", fontSize = 13.sp)
                        }
                    }

                    is StorageRecognizeState.Failure -> {
                        Text(state.file.name, color = colors.textMuted, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(state.message, color = colors.danger, fontSize = 13.sp)
                    }

                    is StorageRecognizeState.Success -> {
                        val result = state.result
                        val typeLabel = storageMediaTypeLabel(result.type.ifBlank { result.category })
                        val categoryLabel = result.category.takeIf { it.isNotBlank() } ?: typeLabel
                        Text(
                            text = state.file.name,
                            color = colors.textMuted,
                            fontSize = 11.5.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val posterUrl = remember(result.posterPath) {
                            result.posterPath.takeIf { it.isNotBlank() }
                                ?.let { repository.resolveImageUrl(it, 240) }
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.Top,
                        ) {
                            if (posterUrl != null) {
                                AsyncImage(
                                    model = posterUrl,
                                    contentDescription = "海报",
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier
                                        .size(width = 74.dp, height = 106.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(colors.chipFill),
                                )
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Text(
                                    text = result.title,
                                    color = colors.textPrimary,
                                    fontSize = 16.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (result.originalTitle.isNotBlank() && result.originalTitle != result.title) {
                                    Text(
                                        text = result.originalTitle,
                                        color = colors.textSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    if (typeLabel.isNotBlank()) {
                                        StorageRecognizeChip(typeLabel, highlight = true)
                                    }
                                    if (categoryLabel.isNotBlank() && categoryLabel != typeLabel) {
                                        StorageRecognizeChip(categoryLabel)
                                    }
                                    if (result.year.isNotBlank()) {
                                        StorageRecognizeChip(result.year)
                                    }
                                }
                            }
                        }
                        StorageRecognizeInfoRow("类别", categoryLabel)
                        if (result.itemEpisode.isNotBlank()) {
                            StorageRecognizeInfoRow("季集", result.itemEpisode)
                        }
                        if (result.resolution.isNotBlank()) {
                            StorageRecognizeInfoRow("分辨率", result.resolution)
                        }
                        if (result.resourceTeam.isNotBlank()) {
                            StorageRecognizeInfoRow("制作组", result.resourceTeam)
                        }
                        val encode = listOf(result.videoEncode, result.audioEncode)
                            .filter { it.isNotBlank() }
                            .joinToString(" / ")
                        if (encode.isNotBlank()) {
                            StorageRecognizeInfoRow("编码", encode)
                        }
                        val source = listOf(result.mediaSource, result.webSource)
                            .filter { it.isNotBlank() }
                            .joinToString(" · ")
                        if (source.isNotBlank()) {
                            StorageRecognizeInfoRow("数据源", source)
                        }
                        if (result.overview.isNotBlank()) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text("简介", color = colors.textMuted, fontSize = 12.sp)
                                TextButton(
                                    onClick = { overviewExpanded = !overviewExpanded },
                                    contentPadding = PaddingValues(horizontal = 4.dp),
                                    modifier = Modifier.height(26.dp),
                                ) {
                                    Text(
                                        text = if (overviewExpanded) "收起" else "展开",
                                        color = colors.accent,
                                        fontSize = 11.sp,
                                    )
                                }
                            }
                            if (overviewExpanded) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(max = 160.dp)
                                        .background(colors.chipFill, RoundedCornerShape(8.dp))
                                        .verticalScroll(rememberScrollState())
                                        .padding(8.dp),
                                ) {
                                    Text(
                                        text = result.overview,
                                        color = colors.textSecondary,
                                        fontSize = 12.sp,
                                    )
                                }
                            } else {
                                Text(
                                    text = result.overview,
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                    maxLines = 4,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            if (state is StorageRecognizeState.Failure) {
                TextButton(onClick = onRetry) { Text("重试") }
            } else if (!busy) {
                TextButton(onClick = onDismiss) { Text("关闭") }
            }
        },
        dismissButton = if (state is StorageRecognizeState.Failure) {
            { TextButton(onClick = onDismiss) { Text("关闭") } }
        } else null,
    )
}

@Composable
private fun StorageRecognizeInfoRow(label: String, value: String) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(label, color = colors.textMuted, fontSize = 12.sp, modifier = Modifier.width(58.dp))
        Text(value, color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun StorageRecognizeChip(text: String, highlight: Boolean = false) {
    val colors = LocalMoviePilotColors.current
    Text(
        text = text,
        color = if (highlight) colors.accent else colors.textSecondary,
        fontSize = 11.sp,
        fontWeight = FontWeight.Medium,
        modifier = Modifier
            .background(
                if (highlight) colors.accent.copy(alpha = 0.16f) else colors.chipFill,
                RoundedCornerShape(50),
            )
            .padding(horizontal = 8.dp, vertical = 3.dp),
    )
}

/** 把服务端返回的媒体类型归一成中文标签，兼容 movie / tv 等英文枚举。 */
private fun storageMediaTypeLabel(raw: String): String {
    val value = raw.trim()
    if (value.isEmpty()) return ""
    return when (value.lowercase()) {
        "movie", "film", "电影" -> "电影"
        "tv", "series", "电视剧", "剧集" -> "电视剧"
        "anime", "animation", "动漫", "动画" -> "动漫"
        "music", "音乐" -> "音乐"
        "variety", "综艺" -> "综艺"
        "documentary", "纪录片" -> "纪录片"
        else -> value
    }
}

/** 新建文件夹弹窗：提交目录文件项与名称，成功后由文件管理页刷新当前目录。 */
@Composable
private fun NewFolderDialog(
    repository: MoviePilotRepository,
    directory: StorageFileDto,
    onDismiss: () -> Unit,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedTextColor = colors.textPrimary,
        unfocusedTextColor = colors.textPrimary,
        focusedBorderColor = colors.accent,
        unfocusedBorderColor = colors.fieldBorder,
    )

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("新建文件夹") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = name,
                    onValueChange = {
                        name = it
                        error = null
                    },
                    label = { Text("文件夹名称") },
                    singleLine = true,
                    colors = fieldColors,
                    modifier = Modifier.fillMaxWidth(),
                )
                error?.let { Text(it, color = Color(0xFFE84855), fontSize = 12.sp) }
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy && name.trim().isNotEmpty(),
                onClick = {
                    val clean = name.trim()
                    scope.launch {
                        busy = true
                        val (ok, message) = repository.createStorageFolder(directory, clean)
                        busy = false
                        if (ok) onCompleted(message) else error = message
                    }
                },
            ) {
                Text(if (busy) "创建中…" else "创建")
            }
        },
        dismissButton = {
            TextButton(enabled = !busy, onClick = onDismiss) { Text("取消") }
        },
    )
}

/** 重命名底部弹窗：支持智能识别推荐名称与目录递归重命名，行为对齐 iOS/网页版。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FileRenameSheet(
    repository: MoviePilotRepository,
    target: StorageFileDto,
    onDismiss: () -> Unit,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var name by remember(target) { mutableStateOf(target.name) }
    var recursive by remember(target) { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var recommending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var statusIsError by remember { mutableStateOf(false) }
    var renameProgressPercent by remember { mutableStateOf<Float?>(null) }
    var renameProgressText by remember { mutableStateOf<String?>(null) }
    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedTextColor = colors.textPrimary,
        unfocusedTextColor = colors.textPrimary,
        focusedBorderColor = colors.accent,
        unfocusedBorderColor = colors.fieldBorder,
    )
    val isDirectory = target.type == "dir"

    NativeGlassSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        contentWindowInsets = WindowInsets.ime,
        applyImePadding = false,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text("重命名", color = colors.textPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                TextButton(enabled = !busy, onClick = onDismiss) { Text("关闭") }
            }

            Text(
                text = target.path,
                color = colors.textMuted,
                fontSize = 11.5.sp,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )

            OutlinedTextField(
                value = name,
                onValueChange = {
                    name = it
                    error = null
                    statusMessage = null
                },
                label = { Text(if (isDirectory) "新目录名称" else "新文件名") },
                singleLine = true,
                colors = fieldColors,
                modifier = Modifier.fillMaxWidth(),
            )

            if (isDirectory) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text("递归智能重命名目录内媒体", color = colors.textPrimary, fontSize = 14.sp)
                        Text(
                            "按当前命名规则同步识别并重命名目录内音视频与字幕文件",
                            color = colors.textMuted,
                            fontSize = 11.5.sp,
                        )
                    }
                    Switch(
                        checked = recursive,
                        onCheckedChange = { recursive = it },
                        enabled = !busy,
                        colors = SwitchDefaults.colors(checkedTrackColor = colors.accent),
                    )
                }
            }

            OutlinedButton(
                enabled = !busy && !recommending,
                onClick = {
                    scope.launch {
                        recommending = true
                        error = null
                        statusMessage = null
                        try {
                            val (recommended, message) = repository.recommendStorageName(target.path, isDirectory)
                            val resultMessage = if (recommended != null) {
                                name = recommended
                                statusIsError = false
                                "已填充推荐名称：$recommended"
                            } else {
                                statusIsError = true
                                message
                            }
                            statusMessage = resultMessage
                            Toast.makeText(context, resultMessage, Toast.LENGTH_LONG).show()
                        } catch (t: Throwable) {
                            statusIsError = true
                            val failure = "智能识别失败：${t.localizedMessage ?: "未知错误"}"
                            statusMessage = failure
                            Toast.makeText(context, failure, Toast.LENGTH_LONG).show()
                        } finally {
                            recommending = false
                        }
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            ) {
                if (recommending) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = colors.accent)
                } else {
                    Icon(Icons.Rounded.AutoAwesome, contentDescription = null, modifier = Modifier.size(18.dp))
                }
                Spacer(Modifier.width(8.dp))
                Text(if (recommending) "正在智能识别命名…" else "智能识别推荐名称")
            }

            if (busy && recursive && isDirectory) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    LinearProgressIndicator(
                        progress = { ((renameProgressPercent ?: 0f) / 100f).coerceIn(0f, 1f) },
                        color = colors.accent,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(
                        text = renameProgressText ?: "正在准备批量重命名…",
                        color = colors.textSecondary,
                        fontSize = 12.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            statusMessage?.let {
                Text(
                    it,
                    color = if (statusIsError) colors.danger else colors.success,
                    fontSize = 12.sp,
                )
            }
            error?.let {
                Text(it, color = Color(0xFFE84855), fontSize = 12.sp)
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OutlinedButton(
                    enabled = !busy,
                    onClick = onDismiss,
                    modifier = Modifier.weight(1f),
                ) {
                    Text("取消")
                }
                Button(
                    enabled = !busy && name.trim().isNotEmpty(),
                    onClick = {
                        val clean = name.trim()
                        if (clean.isEmpty()) {
                            error = "新名称不能为空"
                            return@Button
                        }
                        if (clean.contains('/') || clean.contains('\\')) {
                            error = "名称不能包含路径分隔符"
                            return@Button
                        }
                        scope.launch {
                            busy = true
                            error = null
                            renameProgressPercent = null
                            renameProgressText = null
                            var progressJob: Job? = null
                            if (recursive && isDirectory) {
                                renameProgressText = "正在准备批量重命名…"
                                repository.streamSystemProgress("batchrename")?.let { flow ->
                                    progressJob = launch {
                                        try {
                                            flow.collect { event ->
                                                val obj = runCatching {
                                                    Json.parseToJsonElement(event.data) as? JsonObject
                                                }.getOrNull() ?: return@collect
                                                val percent = (obj["value"] as? JsonPrimitive)?.content?.toFloatOrNull()
                                                val text = (obj["text"] as? JsonPrimitive)?.content
                                                if (percent != null) renameProgressPercent = percent.coerceIn(0f, 100f)
                                                if (!text.isNullOrBlank() && text != "null") renameProgressText = text
                                            }
                                        } catch (ce: CancellationException) {
                                            throw ce
                                        } catch (_: Throwable) {
                                            // 进度流异常不阻断重命名请求本身
                                        }
                                    }
                                }
                            }
                            val (ok, message) = repository.renameStorageItem(target, clean, recursive && isDirectory)
                            progressJob?.cancel()
                            busy = false
                            renameProgressPercent = null
                            renameProgressText = null
                            if (ok) onCompleted(message) else error = message
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent),
                    modifier = Modifier.weight(1f),
                ) {
                    if (busy) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = Color.White)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (busy) "提交中…" else "确认")
                }
            }
            Spacer(Modifier.height(6.dp))
        }
    }
}

private enum class BatchRenameItemState { IDLE, RECOGNIZING, SUCCESS, FAILURE }

private data class BatchRenameItem(
    val file: StorageFileDto,
    val originalName: String,
    val newName: String,
    val state: BatchRenameItemState,
)

/**
 * 多选批量重命名：逐项识别，成功显示绿勾、失败显示红叉；
 * 「重新智能识别」只处理失败项，已成功的文件保持不动。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BatchRenameSheet(
    repository: MoviePilotRepository,
    targets: List<StorageFileDto>,
    onDismiss: () -> Unit,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()
    var rows by remember(targets) {
        mutableStateOf(
            targets.map { file ->
                BatchRenameItem(
                    file = file,
                    originalName = file.name,
                    newName = file.name,
                    state = BatchRenameItemState.IDLE,
                )
            },
        )
    }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    fun updateRow(index: Int, transform: (BatchRenameItem) -> BatchRenameItem) {
        rows = rows.toMutableList().also { it[index] = transform(it[index]) }
    }

    fun recognizeRows(indices: List<Int>) {
        if (indices.isEmpty() || busy) return
        scope.launch {
            busy = true
            error = null
            statusMessage = null
            indices.forEach { index ->
                updateRow(index) { it.copy(state = BatchRenameItemState.RECOGNIZING) }
                val (recommended, message) = repository.recommendStorageName(rows[index].file.path, false)
                if (recommended != null) {
                    updateRow(index) {
                        it.copy(newName = recommended, state = BatchRenameItemState.SUCCESS)
                    }
                } else {
                    updateRow(index) { it.copy(state = BatchRenameItemState.FAILURE) }
                    if (statusMessage == null) statusMessage = message
                }
            }
            busy = false
        }
    }

    val failedIndices = rows.indices.filter { rows[it].state == BatchRenameItemState.FAILURE }
    val submittable = rows.filter {
        it.state != BatchRenameItemState.RECOGNIZING &&
            it.state != BatchRenameItemState.FAILURE &&
            it.newName.trim().isNotEmpty()
    }

    NativeGlassSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        contentWindowInsets = WindowInsets.ime,
        applyImePadding = false,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text("批量智能重命名", color = colors.textPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                TextButton(enabled = !busy, onClick = onDismiss) { Text("关闭") }
            }
            Text("已选 ${targets.size} 个文件", color = colors.textMuted, fontSize = 12.sp)

            rows.forEachIndexed { index, row ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Box(modifier = Modifier.size(30.dp), contentAlignment = Alignment.Center) {
                        when (row.state) {
                            BatchRenameItemState.RECOGNIZING -> CircularProgressIndicator(
                                strokeWidth = 2.dp,
                                color = colors.accent,
                                modifier = Modifier.size(22.dp),
                            )
                            BatchRenameItemState.SUCCESS -> Icon(
                                Icons.Rounded.CheckCircle,
                                contentDescription = "识别成功",
                                tint = colors.success,
                                modifier = Modifier.size(24.dp),
                            )
                            BatchRenameItemState.FAILURE -> IconButton(
                                enabled = !busy,
                                onClick = { recognizeRows(listOf(index)) },
                                modifier = Modifier.size(28.dp),
                            ) {
                                Icon(
                                    Icons.Rounded.Cancel,
                                    contentDescription = "重新识别",
                                    tint = colors.danger,
                                    modifier = Modifier.size(24.dp),
                                )
                            }
                            BatchRenameItemState.IDLE -> Icon(
                                Icons.Rounded.RadioButtonUnchecked,
                                contentDescription = null,
                                tint = colors.textMuted,
                                modifier = Modifier.size(22.dp),
                            )
                        }
                    }
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(
                            text = row.originalName,
                            color = colors.textMuted,
                            fontSize = 11.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        OutlinedTextField(
                            value = row.newName,
                            onValueChange = { value ->
                                updateRow(index) { it.copy(newName = value) }
                                error = null
                            },
                            enabled = !busy && row.state != BatchRenameItemState.RECOGNIZING,
                            singleLine = true,
                            label = { Text("新文件名") },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        if (row.state == BatchRenameItemState.FAILURE) {
                            Text(
                                text = "未识别到媒体信息 · 点击左侧叉重新识别",
                                color = colors.danger,
                                fontSize = 11.sp,
                            )
                        }
                    }
                }
            }

            OutlinedButton(
                enabled = !busy && rows.isNotEmpty(),
                onClick = {
                    recognizeRows(
                        failedIndices.ifEmpty {
                            rows.indices.filter { rows[it].state == BatchRenameItemState.IDLE }
                        },
                    )
                },
                modifier = Modifier.fillMaxWidth(),
            ) {
                if (busy) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = colors.accent)
                } else {
                    Icon(Icons.Rounded.AutoAwesome, contentDescription = null, modifier = Modifier.size(18.dp))
                }
                Spacer(Modifier.width(8.dp))
                Text(
                    when {
                        busy -> "正在智能识别…"
                        failedIndices.isNotEmpty() -> "重新智能识别（仅失败 ${failedIndices.size} 项）"
                        else -> "智能识别推荐命名"
                    },
                )
            }
            Text(
                text = "成功项不会重复识别；失败项可单独点左侧叉重试。",
                color = colors.textMuted,
                fontSize = 11.sp,
            )

            statusMessage?.let {
                Text(it, color = colors.textMuted, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            error?.let {
                Text(it, color = colors.danger, fontSize = 12.sp)
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OutlinedButton(
                    enabled = !busy,
                    onClick = onDismiss,
                    modifier = Modifier.weight(1f),
                ) {
                    Text("取消")
                }
                Button(
                    enabled = !busy && submittable.isNotEmpty(),
                    onClick = {
                        val pending = submittable
                        scope.launch {
                            busy = true
                            error = null
                            var failed = 0
                            var firstError: String? = null
                            pending.forEach { item ->
                                val (ok, message) = repository.renameStorageItem(
                                    file = item.file,
                                    newName = item.newName.trim(),
                                    recursive = false,
                                )
                                if (!ok) {
                                    failed++
                                    if (firstError == null) firstError = message
                                }
                            }
                            busy = false
                            val success = pending.size - failed
                            if (success > 0) {
                                val summary = if (failed == 0) {
                                    "已重命名 $success 项"
                                } else {
                                    "已重命名 $success 项，失败 $failed 项${firstError?.let { "：$it" } ?: ""}"
                                }
                                onCompleted(summary)
                            } else {
                                error = firstError ?: "重命名失败"
                            }
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent),
                    modifier = Modifier.weight(1f),
                ) {
                    if (busy) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = Color.White)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(if (busy) "提交中…" else "确认重命名 (${submittable.size})")
                }
            }
            Spacer(Modifier.height(6.dp))
        }
    }
}

/** 存储下拉项：保持 `/storage/options` 原始名称，仅以勾选标识当前存储。 */
@Composable
private fun StorageDropdownOption(
    storage: StorageConfigDto,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    DropdownMenuItem(
        leadingIcon = {
            NativeEntityLogo(
                kind = "storage",
                value = storage.type.ifBlank { storage.name },
                size = 20.dp,
                cornerRadius = 5.dp,
            )
        },
        text = {
            Text(
                text = storage.name.ifBlank { storage.type },
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (selected) colors.accent else colors.textPrimary,
            )
        },
        trailingIcon = if (selected) {
            {
                Icon(
                    Icons.Rounded.Check,
                    contentDescription = "当前存储",
                    tint = colors.accent,
                    modifier = Modifier.size(18.dp),
                )
            }
        } else {
            null
        },
        onClick = onClick,
    )
}

@Composable
private fun FileSortFilterDropdownMenu(
    expanded: Boolean,
    sortMode: FileSortMode,
    filterMode: FileFilterMode,
    onSelectSort: (FileSortMode) -> Unit,
    onSelectFilter: (FileFilterMode) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        Text(
            text = "排列顺序",
            color = colors.textMuted,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp),
        )
        FileSortMode.entries.forEach { mode ->
            val selected = mode == sortMode
            DropdownMenuItem(
                text = {
                    Text(
                        text = mode.label,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (selected) colors.accent else colors.textPrimary,
                    )
                },
                trailingIcon = if (selected) {
                    { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp)) }
                } else {
                    null
                },
                onClick = { onSelectSort(mode) },
            )
        }
        HorizontalDivider(modifier = Modifier.padding(vertical = 4.dp))
        Text(
            text = "项目筛选",
            color = colors.textMuted,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp),
        )
        FileFilterMode.entries.forEach { filter ->
            val selected = filter == filterMode
            DropdownMenuItem(
                text = {
                    Text(
                        text = filter.label,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (selected) colors.accent else colors.textPrimary,
                    )
                },
                trailingIcon = if (selected) {
                    { Icon(Icons.Rounded.Check, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp)) }
                } else {
                    null
                },
                onClick = { onSelectFilter(filter) },
            )
        }
    }
}

private fun normalizedFileExtension(file: StorageFileDto): String {
    if (file.type == "dir") return ""
    val fromField = file.extension?.trim()?.trimStart('.')?.takeIf { it.isNotEmpty() }
    val fromName = file.name.substringAfterLast('.', "").takeIf { it != file.name && it.isNotBlank() }
    return (fromField ?: fromName).orEmpty().lowercase()
}

private fun parseModifyEpochSeconds(raw: String): Double? {
    val trimmed = raw.trim()
    if (trimmed.isEmpty()) return null
    trimmed.toDoubleOrNull()?.let { num ->
        return if (num > 10_000_000_000.0) num / 1000.0 else num
    }
    return runCatching { Instant.parse(trimmed).epochSecond.toDouble() }.getOrNull()
}

private fun formatFileModifyTime(raw: String): String? {
    val epochSec = parseModifyEpochSeconds(raw)
    if (epochSec != null && epochSec > 0.0) {
        return SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault())
            .format(Date((epochSec * 1000.0).toLong()))
    }
    val trimmed = raw.trim()
    return if (trimmed.isNotEmpty()) trimmed.take(16) else null
}

private fun formatStorageItemMeta(file: StorageFileDto): String {
    val modified = formatFileModifyTime(file.modifyTime)
    if (file.type == "dir") {
        return listOfNotNull("文件夹", modified).joinToString(" · ")
    }
    val ext = normalizedFileExtension(file).uppercase().takeIf { it.isNotEmpty() }
    return listOfNotNull(ext, formatFileSize(file.size), modified).joinToString(" · ")
}

private fun naturalCompareIgnoreCase(a: String, b: String): Int {
    var ia = 0
    var ib = 0
    while (ia < a.length && ib < b.length) {
        val ca = a[ia]
        val cb = b[ib]
        if (ca.isDigit() && cb.isDigit()) {
            var za = ia
            while (za < a.length && a[za] == '0') za++
            var ea = za
            while (ea < a.length && a[ea].isDigit()) ea++

            var zb = ib
            while (zb < b.length && b[zb] == '0') zb++
            var eb = zb
            while (eb < b.length && b[eb].isDigit()) eb++

            val lenDiff = (ea - za) - (eb - zb)
            if (lenDiff != 0) return lenDiff
            var k = 0
            val significantLen = ea - za
            while (k < significantLen) {
                val digitDiff = a[za + k] - b[zb + k]
                if (digitDiff != 0) return digitDiff
                k++
            }
            val rawRunDiff = (ea - ia) - (eb - ib)
            if (rawRunDiff != 0) return rawRunDiff
            ia = ea
            ib = eb
        } else {
            val lowerDiff = ca.lowercaseChar() - cb.lowercaseChar()
            if (lowerDiff != 0) return lowerDiff
            ia++
            ib++
        }
    }
    return a.length - b.length
}

private fun sortAndFilterStorageFiles(
    files: List<StorageFileDto>,
    sortMode: FileSortMode,
    filterMode: FileFilterMode,
): List<StorageFileDto> {
    val filtered = when (filterMode) {
        FileFilterMode.ALL -> files
        FileFilterMode.DIRS -> files.filter { it.type == "dir" }
        FileFilterMode.FILES -> files.filter { it.type != "dir" }
    }
    return filtered.sortedWith { a, b ->
        val dirDiff = (if (a.type == "dir") 0 else 1) - (if (b.type == "dir") 0 else 1)
        if (dirDiff != 0) {
            dirDiff
        } else {
            when (sortMode) {
                FileSortMode.NAME_ASC -> naturalCompareIgnoreCase(a.name, b.name)
                FileSortMode.NAME_DESC -> naturalCompareIgnoreCase(b.name, a.name)
                FileSortMode.TYPE_ASC -> {
                    val extDiff = naturalCompareIgnoreCase(normalizedFileExtension(a), normalizedFileExtension(b))
                    if (extDiff != 0) extDiff else naturalCompareIgnoreCase(a.name, b.name)
                }
                FileSortMode.SIZE_DESC -> {
                    val szDiff = b.size.compareTo(a.size)
                    if (szDiff != 0) szDiff else naturalCompareIgnoreCase(a.name, b.name)
                }
                FileSortMode.SIZE_ASC -> {
                    val szDiff = a.size.compareTo(b.size)
                    if (szDiff != 0) szDiff else naturalCompareIgnoreCase(a.name, b.name)
                }
                FileSortMode.TIME_DESC -> {
                    val ta = parseModifyEpochSeconds(a.modifyTime)
                    val tb = parseModifyEpochSeconds(b.modifyTime)
                    val timeDiff = if (ta != null && tb != null) tb.compareTo(ta) else b.modifyTime.compareTo(a.modifyTime)
                    if (timeDiff != 0) timeDiff else naturalCompareIgnoreCase(a.name, b.name)
                }
                FileSortMode.TIME_ASC -> {
                    val ta = parseModifyEpochSeconds(a.modifyTime)
                    val tb = parseModifyEpochSeconds(b.modifyTime)
                    val timeDiff = if (ta != null && tb != null) ta.compareTo(tb) else a.modifyTime.compareTo(b.modifyTime)
                    if (timeDiff != 0) timeDiff else naturalCompareIgnoreCase(a.name, b.name)
                }
            }
        }
    }
}

/**
 * 1:1 对齐 iOS `NativeManualTransferSheet` 的全量手动识别整理弹窗：
 * - 自动匹配目标媒体库路径（`POST /api/v1/transfer/manual/target-path`）与历史记录（`POST /api/v1/transfer/manual/history`）
 * - 支持全量参数：目标存储/路径、7 种整理方式、4 种覆盖策略、媒体类型/数据源/媒体搜索指定 ID、
 *   剧集季/集/格式/偏移/分段/剧集组、音乐类型与匹配模式、三态刮削与分类目录、最小体积、重新整理、跳过已成功、后台执行
 * - 支持「预览整理」查看目标路径映射与「添加到整理队列」真实提交。
 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun ManualTransferSheet(
    repository: MoviePilotRepository,
    fileItem: StorageFileDto?,
    fileItems: List<StorageFileDto> = emptyList(),
    historyLogId: Int?,
    sourceStorageHint: String,
    sourceTitleHint: String,
    sourcePathHint: String,
    initialStorages: List<StorageConfigDto> = emptyList(),
    onDismiss: () -> Unit,
    onCompleted: (String) -> Unit,
) {
    val musicFeatureEnabled by repository.musicEnabled.collectAsState()
    val colors = LocalMoviePilotColors.current
    val scope = rememberCoroutineScope()

    var storages by remember { mutableStateOf(initialStorages) }
    var storageOptionsReady by remember { mutableStateOf(false) }
    var sourceStorage by remember {
        mutableStateOf(
            fileItems.firstOrNull()?.storage?.ifBlank { sourceStorageHint }
                ?: fileItem?.storage?.ifBlank { sourceStorageHint }
                ?: sourceStorageHint,
        )
    }
    var libraryDirs by remember { mutableStateOf<List<DirectoryConfigDto>>(emptyList()) }
    var targetStorage by remember { mutableStateOf(sourceStorageHint.ifBlank { "local" }) }
    var targetPath by remember { mutableStateOf("") }
    var matchedTargetHint by remember { mutableStateOf<String?>(null) }
    var matchedHistoryCount by remember { mutableStateOf(0) }
    var skipSuccess by remember { mutableStateOf(false) }
    var reorganize by remember { mutableStateOf(false) }

    var transferType by remember { mutableStateOf("") }
    var overwriteMode by remember { mutableStateOf("never") }
    var mediaType by remember { mutableStateOf("") }
    var mediaSource by remember { mutableStateOf("") }
    var mediaId by remember { mutableStateOf("") }
    var selectedMediaTitle by remember { mutableStateOf<String?>(null) }
    var seasonText by remember { mutableStateOf("") }
    var episodeDetail by remember { mutableStateOf("") }
    var episodeFormat by remember { mutableStateOf("") }
    var episodeOffset by remember { mutableStateOf("") }
    var episodePart by remember { mutableStateOf("") }
    var episodeGroup by remember { mutableStateOf("") }
    var musicType by remember { mutableStateOf("") }
    var musicTrackMatch by remember { mutableStateOf("strict") }
    var minFilesizeText by remember { mutableStateOf("0") }

    // 三态选择：null = 自动（跟随目录配置），true = 开启，false = 关闭
    var scrapeChoice by remember { mutableStateOf<Boolean?>(null) }
    var typeFolderChoice by remember { mutableStateOf<Boolean?>(null) }
    var categoryFolderChoice by remember { mutableStateOf<Boolean?>(null) }
    var fromHistory by remember { mutableStateOf(historyLogId != null) }
    var runInBackground by remember { mutableStateOf(true) }

    var showAdvanced by remember { mutableStateOf(false) }
    var showMediaSearch by remember { mutableStateOf(false) }
    var mediaSearchQuery by remember { mutableStateOf(sourceTitleHint.substringBeforeLast('.').take(24)) }
    var mediaSearchResults by remember { mutableStateOf<List<MediaCardItem>>(emptyList()) }
    var isSearchingMedia by remember { mutableStateOf(false) }

    var isPreviewing by remember { mutableStateOf(false) }
    var isSubmitting by remember { mutableStateOf(false) }
    var previewItems by remember { mutableStateOf<List<ManualTransferPreviewItemDto>>(emptyList()) }
    var feedbackText by remember { mutableStateOf<String?>(null) }
    var feedbackIsError by remember { mutableStateOf(false) }

    /** 使用入口固定的实例与原始文件项构造请求，跨账号时排除链接整理方式。 */
    fun buildPayloadJson(preview: Boolean, onlyForMatch: Boolean = false): String {
        val map = linkedMapOf<String, kotlinx.serialization.json.JsonElement>()
        if (fileItems.isNotEmpty()) {
            map["fileitems"] = JsonArray(fileItems.map { it.requestPayload(sourceStorage) })
        } else if (fileItem != null) {
            map["fileitem"] = fileItem.requestPayload(sourceStorage)
        }
        if (historyLogId != null) map["logid"] = JsonPrimitive(historyLogId)
        if (targetStorage.isNotBlank()) map["target_storage"] = JsonPrimitive(targetStorage)
        if (!onlyForMatch && targetPath.trim().isNotBlank()) map["target_path"] = JsonPrimitive(targetPath.trim())
        val identityAllowed = repository.allowsMediaType(mediaType) && repository.allowsMediaSource(mediaSource)
        if (mediaSource.isNotBlank() && identityAllowed) map["media_source"] = JsonPrimitive(mediaSource)
        if (identityAllowed && mediaId.trim().isNotBlank()) map["media_id"] = JsonPrimitive(mediaId.trim())
        if (musicFeatureEnabled && mediaType == "音乐" && musicType.isNotBlank()) map["music_type"] = JsonPrimitive(musicType)
        if (musicFeatureEnabled && mediaType == "音乐" && musicType == "album") map["music_track_match"] = JsonPrimitive(musicTrackMatch)
        if (identityAllowed && mediaType.isNotBlank()) map["type_name"] = JsonPrimitive(mediaType)
        seasonText.trim().toIntOrNull()?.let { map["season"] = JsonPrimitive(it) }
        if (transferType.isNotBlank() && (transferType !in setOf("link", "softlink", "reflink") || StorageIdentity.allowsLinks(storages, sourceStorage, targetStorage))) {
            map["transfer_type"] = JsonPrimitive(transferType)
        }
        if (overwriteMode.isNotBlank()) map["overwrite_mode"] = JsonPrimitive(overwriteMode)
        if (episodeFormat.trim().isNotBlank()) map["episode_format"] = JsonPrimitive(episodeFormat.trim())
        if (episodeDetail.trim().isNotBlank()) map["episode_detail"] = JsonPrimitive(episodeDetail.trim())
        if (episodePart.trim().isNotBlank()) map["episode_part"] = JsonPrimitive(episodePart.trim())
        if (episodeOffset.trim().isNotBlank()) map["episode_offset"] = JsonPrimitive(episodeOffset.trim())
        if (episodeGroup.trim().isNotBlank()) map["episode_group"] = JsonPrimitive(episodeGroup.trim())
        map["min_filesize"] = JsonPrimitive((minFilesizeText.trim().toIntOrNull() ?: 0).coerceAtLeast(0))
        scrapeChoice?.let { map["scrape"] = JsonPrimitive(it) }
        typeFolderChoice?.let { map["library_type_folder"] = JsonPrimitive(it) }
        categoryFolderChoice?.let { map["library_category_folder"] = JsonPrimitive(it) }
        map["from_history"] = JsonPrimitive(fromHistory)
        map["preview"] = JsonPrimitive(preview)
        map["reorganize"] = JsonPrimitive(if (skipSuccess) false else reorganize)
        map["skip_success"] = JsonPrimitive(skipSuccess)
        return JsonObject(map).toString()
    }

    LaunchedEffect(Unit) {
        if (storages.isEmpty()) storages = repository.fetchStorages()
        currentCoroutineContext().ensureActive()
        if (storages.isEmpty()) {
            feedbackIsError = true
            feedbackText = "无法加载存储选项，请关闭后重试"
            return@LaunchedEffect
        }
        sourceStorage = StorageIdentity.resolve(storages, sourceStorage.ifBlank { "local" })
        targetStorage = StorageIdentity.resolve(storages, targetStorage)
        libraryDirs = repository.fetchDirectories()
        currentCoroutineContext().ensureActive()
        val requestedTarget = targetStorage
        val requestedPath = targetPath
        val requestedMode = transferType
        val matchPayload = buildPayloadJson(preview = false, onlyForMatch = true)
        repository.matchManualTransferTargetPath(matchPayload)?.let { hint ->
            currentCoroutineContext().ensureActive()
            if (targetStorage == requestedTarget && targetPath == requestedPath) {
                if (hint.targetStorage.isNotBlank()) targetStorage = StorageIdentity.resolve(storages, hint.targetStorage)
                if (hint.targetPath.isNotBlank()) {
                    matchedTargetHint = hint.targetPath
                    if (targetPath.isBlank()) targetPath = hint.targetPath
                }
                if (hint.transferType.isNotBlank() && transferType == requestedMode && transferType.isBlank()
                    && (hint.transferType !in setOf("link", "softlink", "reflink") || StorageIdentity.allowsLinks(storages, sourceStorage, targetStorage))) transferType = hint.transferType
                if (hint.overwriteMode.isNotBlank()) overwriteMode = hint.overwriteMode
            }
        }
        currentCoroutineContext().ensureActive()
        repository.matchManualTransferHistory(matchPayload)?.let { h ->
            currentCoroutineContext().ensureActive()
            matchedHistoryCount = h.historyCount
            if (h.reorganize) reorganize = true
        }
        currentCoroutineContext().ensureActive()
        storageOptionsReady = true
    }

    LaunchedEffect(musicFeatureEnabled) {
        if (!repository.allowsMediaType(mediaType) || !repository.allowsMediaSource(mediaSource)) {
            mediaType = ""
            mediaSource = ""
            mediaId = ""
            mediaSearchResults = emptyList()
        }
    }

    LaunchedEffect(sourceStorage, targetStorage) {
        if (transferType in setOf("link", "softlink", "reflink") && !StorageIdentity.allowsLinks(storages, sourceStorage, targetStorage)) transferType = ""
    }

    val fieldColors = OutlinedTextFieldDefaults.colors(
        focusedTextColor = colors.textPrimary,
        unfocusedTextColor = colors.textPrimary,
        focusedBorderColor = colors.accent,
        unfocusedBorderColor = colors.fieldBorder,
    )
    val storageNames = remember(storages, targetStorage) { (storages.map { it.reference } + targetStorage).distinct() }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("手动识别整理", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            CinematicPanel(padding = 12.dp, showsShadow = false) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(sourceTitleHint, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        NativeEntityLogo("storage", StorageIdentity.find(storages, sourceStorage)?.type ?: sourceStorage, size = 16.dp, cornerRadius = 4.dp)
                        Text("${storageLabel(sourceStorage, storages)} · $sourcePathHint", color = colors.textMuted, fontSize = 11.5.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    if (matchedHistoryCount > 0) {
                        NativeAdaptiveBadge("已匹配历史整理 $matchedHistoryCount 条", tint = colors.warning)
                    }
                }
            }

            // 1. 目标存储与路径（带 SMB / 115 / 阿里云盘 / Rclone / 本地 品牌图标）
            Text("目标存储", color = colors.textSecondary, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                storageNames.forEach { st ->
                    NativeAdaptivePill(
                        title = storageLabel(st, storages),
                        leadingContent = {
                            NativeEntityLogo("storage", StorageIdentity.find(storages, st)?.type ?: st, size = 16.dp, cornerRadius = 4.dp)
                        },
                        selected = targetStorage == st,
                        onClick = { targetStorage = st },
                    )
                }
            }
            if (libraryDirs.isNotEmpty()) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    libraryDirs.filter { repository.allowsDirectory(it) && it.libraryPath.isNotBlank() && StorageIdentity.resolve(storages, it.libraryStorage) == targetStorage }.take(6).forEach { dir ->
                        NativeAdaptivePill(
                            title = "${dir.name} · ${storageLabel(dir.libraryStorage, storages)}",
                            leadingContent = {
                                NativeEntityLogo("storage", StorageIdentity.find(storages, dir.libraryStorage)?.type ?: dir.libraryStorage, size = 15.dp, cornerRadius = 4.dp)
                            },
                            selected = targetStorage == StorageIdentity.resolve(storages, dir.libraryStorage) && targetPath == dir.libraryPath,
                            onClick = {
                                targetStorage = StorageIdentity.resolve(storages, dir.libraryStorage.ifBlank { targetStorage })
                                targetPath = dir.libraryPath
                            },
                        )
                    }
                }
            }
            OutlinedTextField(
                value = targetPath,
                onValueChange = { targetPath = it },
                label = { Text(matchedTargetHint?.let { "目标路径（自动匹配：$it）" } ?: "目标媒体库路径（留空按目录规则自动匹配）") },
                singleLine = true,
                colors = fieldColors,
                modifier = Modifier.fillMaxWidth(),
            )

            // 2. 整理方式 & 覆盖模式
            Text("整理方式", color = colors.textSecondary, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(
                    "" to "自动",
                    "link" to "硬链接",
                    "softlink" to "软链接",
                    "copy" to "复制",
                    "move" to "移动",
                    "rclone_copy" to "Rclone 复制",
                    "rclone_move" to "Rclone 移动",
                ).filter { (mode, _) -> mode !in setOf("link", "softlink", "reflink") || StorageIdentity.allowsLinks(storages, sourceStorage, targetStorage) }.forEach { (k, lbl) ->
                    NativeAdaptivePill(lbl, selected = transferType == k, onClick = { transferType = k })
                }
            }
            Text("覆盖模式", color = colors.textSecondary, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(
                    "never" to "从不覆盖",
                    "size" to "按大小覆盖",
                    "always" to "总是覆盖",
                    "latest" to "仅保留最新",
                ).forEach { (k, lbl) ->
                    NativeAdaptivePill(lbl, selected = overwriteMode == k, onClick = { overwriteMode = k })
                }
            }

            // 3. 媒体识别与指定
            HorizontalDivider(color = colors.divider)
            Text("媒体识别", color = colors.textSecondary, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("" to "自动识别", "电影" to "电影", "电视剧" to "电视剧", "音乐" to "音乐").filter { repository.allowsMediaType(it.first) }.forEach { (k, lbl) ->
                    NativeAdaptivePill(lbl, selected = mediaType == k, onClick = { mediaType = k })
                }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(
                    "" to "自动源",
                    "themoviedb" to "TheMovieDB",
                    "douban" to "豆瓣",
                    "bangumi" to "Bangumi",
                    "musicbrainz" to "MusicBrainz",
                ).filter { repository.allowsMediaSource(it.first) }.forEach { (k, lbl) ->
                    NativeAdaptivePill(
                        title = lbl,
                        leadingContent = if (k.isNotBlank()) {
                            {
                                NativeEntityLogo("datasource", k, size = 16.dp, cornerRadius = 4.dp)
                            }
                        } else null,
                        selected = mediaSource == k,
                        onClick = { mediaSource = k },
                    )
                }
            }
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    value = mediaId,
                    onValueChange = { mediaId = it },
                    label = { Text(selectedMediaTitle?.let { "媒体 ID（已选：$it）" } ?: "指定 TMDB / 豆瓣 / Bangumi ID（可选）") },
                    singleLine = true,
                    colors = fieldColors,
                    modifier = Modifier.weight(1f),
                )
                NativeAdaptivePill(
                    title = "搜索指定",
                    selected = showMediaSearch,
                    icon = Icons.Rounded.Search,
                    onClick = { showMediaSearch = !showMediaSearch },
                )
            }
            if (showMediaSearch) {
                CinematicPanel(padding = 12.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            OutlinedTextField(
                                value = mediaSearchQuery,
                                onValueChange = { mediaSearchQuery = it },
                                label = { Text("搜索片名匹配 ID") },
                                singleLine = true,
                                colors = fieldColors,
                                modifier = Modifier.weight(1f),
                            )
                            Button(
                                onClick = {
                                    scope.launch {
                                        isSearchingMedia = true
                                        mediaSearchResults = repository.searchMedia(mediaSearchQuery, if (mediaType == "音乐") "music" else "media", 1).take(6)
                                        isSearchingMedia = false
                                    }
                                },
                                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                                shape = CircleShape,
                            ) { Text("搜索", fontWeight = FontWeight.Bold) }
                        }
                        if (isSearchingMedia) {
                            NativeCardListSkeleton(
                                style = SkeletonCardStyle.IconRow,
                                count = 3,
                                contentPadding = PaddingValues(0.dp),
                                scrollable = false,
                                compact = true,
                            )
                        } else {
                            mediaSearchResults.forEach { m ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(colors.chipFill)
                                        .clickable {
                                            mediaSource = m.source.ifBlank { "themoviedb" }
                                            mediaId = m.tmdbId?.toString() ?: m.doubanId ?: m.mediaId ?: m.resolvedId
                                            if (m.type.isNotBlank()) mediaType = m.type
                                            selectedMediaTitle = "${m.title} (${m.year})"
                                            showMediaSearch = false
                                        }
                                        .padding(horizontal = 10.dp, vertical = 8.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Text("${m.title} (${m.year})", color = colors.textPrimary, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                    NativeAdaptiveBadge(m.type.ifBlank { m.source }, tint = colors.accent)
                                }
                            }
                        }
                    }
                }
            }

            // 电视剧专属参数
            if (mediaType == "电视剧" || mediaType.isBlank()) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = seasonText, onValueChange = { seasonText = it.filter(Char::isDigit) }, label = { Text("季号 (如 1)") }, singleLine = true, colors = fieldColors, modifier = Modifier.weight(1f))
                    OutlinedTextField(value = episodeDetail, onValueChange = { episodeDetail = it }, label = { Text("指定集数 (如 1-12)") }, singleLine = true, colors = fieldColors, modifier = Modifier.weight(1.4f))
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = episodeOffset, onValueChange = { episodeOffset = it }, label = { Text("集数偏移 (如 EP-12)") }, singleLine = true, colors = fieldColors, modifier = Modifier.weight(1f))
                    OutlinedTextField(value = episodePart, onValueChange = { episodePart = it }, label = { Text("Part 分段 (如 part1)") }, singleLine = true, colors = fieldColors, modifier = Modifier.weight(1f))
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = episodeFormat, onValueChange = { episodeFormat = it }, label = { Text("自定义集数格式") }, singleLine = true, colors = fieldColors, modifier = Modifier.weight(1f))
                    OutlinedTextField(value = episodeGroup, onValueChange = { episodeGroup = it }, label = { Text("剧集组 ID") }, singleLine = true, colors = fieldColors, modifier = Modifier.weight(1f))
                }
            }

            // 音乐专属参数
            if (musicFeatureEnabled && mediaType == "音乐") {
                Text("音乐整理模式", color = colors.textSecondary, fontSize = 12.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("" to "自动", "album" to "按专辑", "track" to "按单曲").forEach { (k, lbl) ->
                        NativeAdaptivePill(lbl, selected = musicType == k, onClick = { musicType = k })
                    }
                }
                if (musicType == "album") {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf("strict" to "严格音轨匹配", "loose" to "宽松音轨匹配").forEach { (k, lbl) ->
                            NativeAdaptivePill(lbl, selected = musicTrackMatch == k, onClick = { musicTrackMatch = k })
                        }
                    }
                }
            }

            // 4. 更多高级参数（三态刮削/目录分类/最小体积/历史与后台选项）
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.chipFill)
                    .clickable { showAdvanced = !showAdvanced }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("更多高级参数（刮削 / 分类子目录 / 历史策略）", color = colors.textPrimary, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
                Icon(if (showAdvanced) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, contentDescription = null, tint = colors.textSecondary)
            }
            if (showAdvanced) {
                CinematicPanel(padding = 14.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        TriStateRow("刮削元数据", scrapeChoice) { scrapeChoice = it }
                        TriStateRow("按类型分类子目录", typeFolderChoice) { typeFolderChoice = it }
                        TriStateRow("按二级分类子目录", categoryFolderChoice) { categoryFolderChoice = it }
                        OutlinedTextField(
                            value = minFilesizeText,
                            onValueChange = { minFilesizeText = it.filter(Char::isDigit) },
                            label = { Text("最小文件大小 (MB，0 不限制)") },
                            singleLine = true,
                            colors = fieldColors,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Text("跳过已成功整理文件", color = colors.textPrimary, fontSize = 13.5.sp)
                            Switch(checked = skipSuccess, onCheckedChange = { skipSuccess = it }, colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg))
                        }
                        if (!skipSuccess) {
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                Text("覆盖历史记录重新整理", color = colors.textPrimary, fontSize = 13.5.sp)
                                Switch(checked = reorganize, onCheckedChange = { reorganize = it }, colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg))
                            }
                        }
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Text("提交至后台异步执行", color = colors.textPrimary, fontSize = 13.5.sp)
                            Switch(checked = runInBackground, onCheckedChange = { runInBackground = it }, colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.primaryButtonFg))
                        }
                    }
                }
            }

            // 预览结果列表
            if (previewItems.isNotEmpty()) {
                CinematicPanel(padding = 12.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("整理预览（共 ${previewItems.size} 项）", color = colors.accent, fontSize = 13.5.sp, fontWeight = FontWeight.Bold)
                        previewItems.take(8).forEach { pv ->
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(pv.title.ifBlank { pv.src.substringAfterLast('/') }, color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (pv.dest.isNotBlank()) {
                                    Text("→ ${pv.dest}", color = colors.success, fontSize = 11.5.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                } else if (pv.message.isNotBlank()) {
                                    Text(pv.message, color = colors.warning, fontSize = 11.5.sp)
                                }
                            }
                        }
                    }
                }
            }

            feedbackText?.let { fb ->
                Text(fb, color = if (feedbackIsError) colors.danger else colors.success, fontSize = 12.5.sp)
            }

            // 双动作：预览整理 + 添加到整理队列
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(
                    enabled = storageOptionsReady && !isPreviewing && !isSubmitting,
                    onClick = {
                        scope.launch {
                            isPreviewing = true
                            feedbackText = null
                            val (ok, msg, items) = repository.executeManualTransfer(buildPayloadJson(preview = true), preview = true, background = false)
                            previewItems = items
                            if (!ok || items.isEmpty()) {
                                feedbackIsError = !ok
                                feedbackText = msg
                            }
                            isPreviewing = false
                        }
                    },
                    shape = CircleShape,
                    modifier = Modifier.weight(1f).height(48.dp),
                ) {
                    Icon(Icons.Rounded.Preview, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(if (isPreviewing) "预览中..." else "预览整理", fontWeight = FontWeight.SemiBold)
                }
                Button(
                    enabled = storageOptionsReady && !isSubmitting && !isPreviewing,
                    onClick = {
                        scope.launch {
                            isSubmitting = true
                            feedbackText = null
                            val (ok, msg, _) = repository.executeManualTransfer(buildPayloadJson(preview = false), preview = false, background = runInBackground)
                            isSubmitting = false
                            if (ok) {
                                onCompleted(if (runInBackground) "已提交服务器" else msg.ifBlank { "整理完成" })
                            } else {
                                feedbackIsError = true
                                feedbackText = msg
                            }
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.weight(1.2f).height(48.dp),
                ) {
                    Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(if (isSubmitting) "提交中..." else "添加到整理队列", fontWeight = FontWeight.Bold)
                }
            }
            Spacer(Modifier.height(18.dp))
        }
    }
}

@Composable
private fun TriStateRow(label: String, value: Boolean?, onChange: (Boolean?) -> Unit) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = colors.textPrimary, fontSize = 13.5.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            NativeAdaptivePill("自动", selected = value == null, onClick = { onChange(null) })
            NativeAdaptivePill("开启", selected = value == true, onClick = { onChange(true) })
            NativeAdaptivePill("关闭", selected = value == false, onClick = { onChange(false) })
        }
    }
}

private fun resolveDisplayName(context: Context, uri: Uri): String {
    val cursor = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
    }.getOrNull()
    cursor?.use { c ->
        if (c.moveToFirst()) {
            val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0) {
                val name = c.getString(idx)
                if (!name.isNullOrBlank()) return name
            }
        }
    }
    return uri.lastPathSegment?.substringAfterLast('/')?.ifBlank { "本机媒体" } ?: "本机媒体"
}

/**
 * 整理历史页面（统一升级为 `ExpressiveTintedScaffold` + `ExpressivePillTabRow`）：
 * - 每张整理卡片显示源/目标存储品牌图标（SMB / 115 / 阿里云盘 / Rclone / 本地）与显式 `⋮` 溢出菜单；
 * - 全部 4 种删除选项真实调用 `DELETE /api/v1/history/transfer?deletesrc=...&deletedest=...`（携带服务端完整记录 JSON 请求体）。
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
fun TransferHistoryScreen(
    repository: MoviePilotRepository,
    initialSearch: String = "",
    onBack: () -> Unit,
    onPlayMedia: ((MediaPlaybackRequest) -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val context = LocalContext.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val listState = rememberLazyListState()
    var search by rememberSaveable { mutableStateOf(initialSearch) }
    var statusFilter by rememberSaveable { mutableStateOf("全部") }
    var totalCount by remember { mutableStateOf(0) }
    var records by remember { mutableStateOf<List<TransferHistoryDto>>(emptyList()) }
    var storages by remember { mutableStateOf<List<StorageConfigDto>>(emptyList()) }
    var queueItems by remember { mutableStateOf<List<TransferQueueItemDto>>(emptyList()) }
    var showQueueSheet by remember { mutableStateOf(false) }
    var isLoading by remember { mutableStateOf(true) }
    var isLoadingQueue by remember { mutableStateOf(false) }
    var isRefreshing by remember { mutableStateOf(false) }
    var isDeleting by remember { mutableStateOf(false) }
    var downloadingRecordId by remember { mutableStateOf<Int?>(null) }
    var deleteTarget by remember { mutableStateOf<TransferHistoryDto?>(null) }
    var retransferTarget by remember { mutableStateOf<TransferHistoryDto?>(null) }

    /** 在播放入口固定历史中的账号引用，一次性缓存文件不跨账号复用。 */
    fun playTransferredDestination(rec: TransferHistoryDto, playableKind: String) {
        val playCallback = onPlayMedia ?: return
        if (downloadingRecordId != null) return
        scope.launch {
            val catalog = storages.ifEmpty { repository.fetchStorages() }
            currentCoroutineContext().ensureActive()
            if (catalog.isEmpty()) {
                snackbar?.showSnackbar("无法加载存储选项，请稍后重试")
                return@launch
            }
            val targetStorage = StorageIdentity.resolve(catalog, rec.destStorage.ifBlank { "local" })
            downloadingRecordId = rec.id
            val fileName = rec.dest.substringAfterLast('/').ifBlank { rec.title }
            val safeName = fileName.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fa5]"), "_")
            val cacheDir = File(context.cacheDir, "mp_storage_playback").apply { mkdirs() }
            val destFile = File(cacheDir, "${UUID.randomUUID()}_$safeName")
            val resolved = repository.resolveStoragePlayback(
                storage = targetStorage,
                path = rec.dest,
                destFile = destFile,
                fallbackKind = playableKind,
            )
            downloadingRecordId = null
            if (resolved != null) {
                val lrc = resolved.lyricsUrl?.let { repository.downloadSameOriginText(it) }
                val displayTitle = listOfNotNull(
                    rec.title.ifBlank { fileName.substringBeforeLast('.').ifBlank { fileName } },
                    rec.seasons.ifBlank { null },
                    rec.episodes.ifBlank { null },
                ).joinToString(" ")
                playCallback(
                    MediaPlaybackRequest(
                        url = resolved.url,
                        title = displayTitle,
                        subtitle = "$targetStorage · ${rec.dest}",
                        artworkUrl = rec.image,
                        isAudio = resolved.isAudio,
                        lyricsLrc = lrc,
                        headers = resolved.headers,
                        sameOriginHeaders = resolved.sameOriginHeaders,
                        streamHeaders = resolved.streamHeaders,
                        originUrl = resolved.originUrl,
                        proxyFallbackUrl = resolved.proxyFallbackUrl,
                        activeRouteKind = resolved.activeRouteKind,
                        fallbackRoutes = resolved.fallbackRoutes,
                        itemId = resolved.itemId,
                        isSessionBound = !resolved.isStrmDirect,
                        tempFilePath = resolved.tempFilePath,
                    ),
                )
            } else {
                snackbar?.showSnackbar("无法从目标存储拉取「$fileName」，请检查文件是否存在")
            }
        }
    }

    /** 刷新历史展示，不重写旧记录中的类型引用与完整文件项。 */
    suspend fun reloadHistory() {
        val (total, fetched) = repository.fetchTransferHistory(search)
        totalCount = total
        records = fetched
        isLoading = false
        isRefreshing = false
    }

    LaunchedEffect(search) {
        if (records.isEmpty()) isLoading = true
        reloadHistory()
    }

    LaunchedEffect(Unit) { storages = repository.fetchStorages() }

    LaunchedEffect(showQueueSheet) {
        if (showQueueSheet) {
            isLoadingQueue = true
            queueItems = repository.fetchTransferQueue()
            isLoadingQueue = false
        }
    }

    val statusTabs = listOf("全部", "成功", "失败")
    val filtered = remember(records, statusFilter) {
        when (statusFilter) {
            "成功" -> records.filter { it.status }
            "失败" -> records.filter { !it.status }
            else -> records
        }
    }

    ExpressiveTintedScaffold(
        title = if (totalCount > 0) "整理历史 (%,d)".format(totalCount) else "整理历史",
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Inbox,
                contentDescription = "整理队列",
                onClick = {
                    isLoadingQueue = true
                    showQueueSheet = true
                },
            )
        },
        headerExtra = {
            ExpressivePillTabRow(
                tabs = statusTabs,
                selectedIndex = statusTabs.indexOf(statusFilter).coerceAtLeast(0),
                onSelect = { idx -> statusFilter = statusTabs[idx] },
                onTintedHeader = true,
            )
        },
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            Spacer(Modifier.height(14.dp))

            CinematicPanel(padding = 12.dp, cornerRadius = 20.dp, showsShadow = false, modifier = Modifier.padding(horizontal = margin)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Search, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
                    Box(modifier = Modifier.weight(1f)) {
                        if (search.isEmpty()) Text("搜索片名或路径", color = colors.textMuted, fontSize = 14.sp)
                        BasicTextField(
                            value = search,
                            onValueChange = { search = it },
                            singleLine = true,
                            textStyle = TextStyle(color = colors.textPrimary, fontSize = 14.sp),
                            cursorBrush = SolidColor(colors.accent),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }

            Spacer(Modifier.height(12.dp))

            PullToRefreshBox(
                isRefreshing = isRefreshing,
                onRefresh = {
                    isRefreshing = true
                    scope.launch { reloadHistory() }
                },
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                if (isLoading && records.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.PosterRow,
                        count = 5,
                        contentPadding = PaddingValues(start = margin, end = margin, bottom = 64.dp + bottomOverlayInset),
                    )
                } else {
                    LazyColumn(
                        state = listState,
                        contentPadding = PaddingValues(start = margin, end = margin, bottom = 64.dp + bottomOverlayInset),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        if (filtered.isEmpty()) {
                            item {
                                CinematicPanel(padding = 28.dp, showsShadow = false) {
                                    Column(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(36.dp))
                                        Text("暂无匹配的整理记录", color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                        Text("完成自动或手动识别刮削整理后，历史记录将汇总于此。", color = colors.textSecondary, fontSize = 12.5.sp, textAlign = TextAlign.Center)
                                    }
                                }
                            }
                        }
                        items(filtered, key = { it.id }) { rec ->
                        var rowMenuOpen by remember { mutableStateOf(false) }
                        val destPlayableKind = remember(rec.status, rec.dest) {
                            if (rec.status && rec.dest.isNotBlank()) RustCoreBridge.detectMediaKind(rec.dest, false) else null
                        }
                        val canPlayDest = destPlayableKind != null && onPlayMedia != null
                        val isDownloadingThis = downloadingRecordId == rec.id
                        CinematicPanel(
                            padding = 14.dp,
                            cornerRadius = 22.dp,
                            showsShadow = false,
                            modifier = Modifier.combinedClickable(
                                onClick = { retransferTarget = rec },
                                onLongClick = { rowMenuOpen = true },
                            ),
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                // 顶部：2:3 封面 + 片名季集 + 成功/失败状态胶囊 + 显式 `⋮` 更多菜单
                                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    Box(
                                        modifier = Modifier
                                            .width(54.dp)
                                            .aspectRatio(2f / 3f)
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(colors.chipFill),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(Icons.Rounded.Movie, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(22.dp))
                                        if (!rec.image.isNullOrBlank()) {
                                            AsyncImage(model = rec.image, contentDescription = rec.title, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                                        }
                                    }
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                            val fullTitle = listOfNotNull(
                                                rec.title,
                                                rec.seasons.ifBlank { null },
                                                rec.episodes.ifBlank { null },
                                            ).joinToString(" ")
                                            Text(fullTitle, color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                            Spacer(Modifier.width(6.dp))
                                            NativeAdaptiveBadge(if (rec.status) "成功" else "失败", tint = if (rec.status) colors.success else colors.danger)
                                            Box {
                                                IconButton(onClick = { rowMenuOpen = true }, modifier = Modifier.size(28.dp)) {
                                                    Icon(Icons.Rounded.MoreVert, contentDescription = "更多操作", tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                                }
                                                DropdownMenu(expanded = rowMenuOpen, onDismissRequest = { rowMenuOpen = false }) {
                                                    if (canPlayDest) {
                                                        DropdownMenuItem(
                                                            text = { Text("本地播放") },
                                                            leadingIcon = { Icon(Icons.Rounded.PlayArrow, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                playTransferredDestination(rec, destPlayableKind!!)
                                                            },
                                                        )
                                                    }
                                                    DropdownMenuItem(
                                                        text = { Text("重新整理") },
                                                        leadingIcon = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null) },
                                                        onClick = {
                                                            rowMenuOpen = false
                                                            retransferTarget = rec
                                                        },
                                                    )
                                                    DropdownMenuItem(
                                                        text = { Text("删除记录…", color = colors.danger) },
                                                        leadingIcon = { Icon(Icons.Rounded.Delete, contentDescription = null, tint = colors.danger) },
                                                        onClick = {
                                                            rowMenuOpen = false
                                                            deleteTarget = rec
                                                        },
                                                    )
                                                }
                                            }
                                        }
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            NativeAdaptiveBadge(formatTransferMode(rec.mode), tint = colors.accent)
                                            val meta = buildList {
                                                if (rec.sizeBytes > 0L) add(formatFileSize(rec.sizeBytes))
                                                if (rec.date.isNotBlank()) add(rec.date.take(16))
                                            }.joinToString(" · ")
                                            if (meta.isNotBlank()) {
                                                Text(meta, color = colors.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                                            }
                                            if (canPlayDest) {
                                                Spacer(Modifier.weight(1f))
                                                NativeAdaptivePill(
                                                    title = if (isDownloadingThis) "拉取中…" else "本地播放",
                                                    selected = true,
                                                    icon = Icons.Rounded.PlayArrow,
                                                    tint = colors.accent,
                                                    onClick = { playTransferredDestination(rec, destPlayableKind!!) },
                                                )
                                            }
                                        }
                                        if (!rec.status && !rec.errmsg.isNullOrBlank()) {
                                            Text(rec.errmsg!!, color = colors.danger, fontSize = 11.5.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                        }
                                    }
                                }

                                // 链式源 → 目标路径暗透子卡（带真实存储品牌 Logo）
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(Color.Black.copy(alpha = if (colors.isDark) 0.22f else 0.05f))
                                        .border(0.6.dp, colors.chipBorder, RoundedCornerShape(14.dp))
                                        .padding(horizontal = 12.dp, vertical = 10.dp),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Box(modifier = Modifier.size(7.dp).border(1.4.dp, colors.textMuted, CircleShape))
                                        Box(modifier = Modifier.width(1.2.dp).height(14.dp).background(colors.divider))
                                        Box(modifier = Modifier.size(7.dp).clip(CircleShape).background(colors.accent))
                                    }
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            StorageTag(rec.srcStorage, storages)
                                            Text(rec.src.substringAfterLast('/'), color = colors.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                        }
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            StorageTag(rec.destStorage, storages)
                                            Text(rec.dest.substringAfterLast('/'), color = colors.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        }
    }

    if (showQueueSheet) {
        NativeGlassSheet(onDismissRequest = { showQueueSheet = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = if (isLoadingQueue && queueItems.isEmpty()) "整理队列" else "整理队列 (${queueItems.size})",
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                )
                if (isLoadingQueue && queueItems.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.IconRow,
                        count = 3,
                        contentPadding = PaddingValues(0.dp),
                        scrollable = false,
                    )
                } else if (queueItems.isEmpty()) {
                    CinematicPanel(padding = 16.dp, showsShadow = false) {
                        Text("当前整理队列空闲，新下载完成将自动入队识别刮削。", color = colors.textSecondary, fontSize = 14.sp)
                    }
                } else {
                    queueItems.forEach { q ->
                        CinematicPanel(padding = 14.dp, showsShadow = false) {
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Text(q.title, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                                    NativeAdaptiveBadge(q.state, tint = colors.accent)
                                }
                                Text(q.src, color = colors.textMuted, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(20.dp))
            }
        }
    }

    retransferTarget?.let { rec ->
        ManualTransferSheet(
            repository = repository,
            fileItem = null,
            historyLogId = rec.id,
            sourceStorageHint = rec.srcStorage.ifBlank { "local" },
            sourceTitleHint = rec.title.ifBlank { rec.src.substringAfterLast('/') },
            sourcePathHint = rec.src,
            initialStorages = storages,
            onDismiss = { retransferTarget = null },
            onCompleted = { msg ->
                retransferTarget = null
                scope.launch {
                    reloadHistory()
                    snackbar?.showSnackbar(msg)
                }
            },
        )
    }

    // 4 种删除模式全部真实对接 `DELETE /api/v1/history/transfer?deletesrc=...&deletedest=...`
    deleteTarget?.let { rec ->
        val deleteModes = listOf(
            Triple("仅删除记录", false, false),
            Triple("删除记录与源文件", true, false),
            Triple("删除记录与媒体库目标文件", false, true),
            Triple("同时删除记录、源与目标文件", true, true),
        )
        NativeGlassSheet(onDismissRequest = { if (!isDeleting) deleteTarget = null }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text("删除整理记录：${rec.title}", color = colors.textPrimary, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                Text("操作将同步至 MoviePilot 服务端，请谨慎选择是否连带清理磁盘/网盘文件。", color = colors.textMuted, fontSize = 12.sp)
                deleteModes.forEach { (optionLabel, deleteSrc, deleteDest) ->
                    CinematicPanel(
                        padding = 14.dp,
                        showsShadow = false,
                        modifier = Modifier.clickable(enabled = !isDeleting) {
                            isDeleting = true
                            scope.launch {
                                val (ok, msg) = repository.deleteTransferHistory(
                                    record = rec,
                                    deleteSrc = deleteSrc,
                                    deleteDest = deleteDest,
                                )
                                isDeleting = false
                                if (ok) {
                                    records = records.filterNot { it.id == rec.id }
                                    totalCount = (totalCount - 1).coerceAtLeast(0)
                                    deleteTarget = null
                                }
                                snackbar?.showSnackbar(msg)
                            }
                        },
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = optionLabel,
                                color = if (deleteSrc && deleteDest) colors.danger else if (deleteSrc || deleteDest) colors.warning else colors.textPrimary,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.Medium,
                            )
                            if (isDeleting) {
                                CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                }
                Spacer(Modifier.height(20.dp))
            }
        }
    }
}

/** 使用实例名称展示历史来源，品牌图标仍按提供方类型选择。 */
@Composable
private fun StorageTag(rawStorage: String, storages: List<StorageConfigDto>) {
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(colors.chipFill)
            .padding(horizontal = 6.dp, vertical = 2.5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        NativeEntityLogo(
            kind = "storage",
            value = StorageIdentity.find(storages, rawStorage)?.type ?: rawStorage,
            size = 13.dp,
            cornerRadius = 3.dp,
        )
        Text(storageLabel(rawStorage, storages), color = colors.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.Medium)
    }
}

/** 优先实例名称；旧类型与未知引用保留兼容显示。 */
private fun storageLabel(raw: String, storages: List<StorageConfigDto> = emptyList()): String = StorageIdentity.find(storages, raw)?.name ?: when (raw.lowercase()) {
    "smb" -> "SMB网络共享"
    "local" -> "本地存储"
    "u115" -> "115网盘"
    "alipan" -> "阿里云盘"
    "rclone" -> "Rclone"
    else -> raw.ifBlank { "本地存储" }
}

private fun formatTransferMode(raw: String): String = when (raw.lowercase()) {
    "copy" -> "复制"
    "move" -> "移动"
    "link" -> "硬链接"
    "softlink" -> "软链接"
    else -> raw.ifBlank { "复制" }
}

private fun formatFileSize(bytes: Long): String {
    if (bytes <= 0L) return "0 B"
    val units = arrayOf("B", "KB", "MB", "GB", "TB")
    var v = bytes.toDouble()
    var idx = 0
    while (v >= 1024 && idx < units.lastIndex) {
        v /= 1024
        idx++
    }
    return String.format("%.2f %s", v, units[idx])
}
