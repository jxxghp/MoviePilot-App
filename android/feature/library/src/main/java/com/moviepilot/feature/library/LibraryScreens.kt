package com.moviepilot.feature.library

import android.content.ClipData
import android.content.ClipboardManager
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
import androidx.compose.foundation.layout.navigationBarsPadding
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
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.AudioFile
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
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
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SelectAll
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
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import com.moviepilot.designsystem.NativeFormDivider
import com.moviepilot.designsystem.NativeFormInputRow
import com.moviepilot.designsystem.NativeFormSearchBar
import com.moviepilot.designsystem.NativeFormSection
import com.moviepilot.designsystem.NativeFormToggleRow
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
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
import com.moviepilot.designsystem.MoviePilotStrings
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.NativeSkeletonBlock
import com.moviepilot.designsystem.ProvideSkeletonShimmer
import com.moviepilot.designsystem.PlaybackPreferencesStore
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.designsystem.SkeletonSurfaceRole
import com.moviepilot.designsystem.contrastingForeground
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.media.LocalMediaMetadataExtractor
import com.moviepilot.media.MediaPlaybackRequest
import com.moviepilot.media.SubtitleTrackItem
import com.moviepilot.media.bluray.BlurayMainPlayback
import com.moviepilot.media.bluray.BlurayVfs
import com.moviepilot.media.bluray.hasBdjFiles
import com.moviepilot.media.bluray.BlurayMenuScreen
import com.moviepilot.media.bluray.BlurayNative
import com.moviepilot.media.bluray.BlurayPlaylistParser
import com.moviepilot.media.bluray.IsoBlurayVfs
import com.moviepilot.media.bluray.StorageHttpVfs
import com.moviepilot.media.bluray.UdfNative
import com.moviepilot.rustbridge.DirectoryConfigDto
import com.moviepilot.rustbridge.ManualTransferPreviewItemDto
import com.moviepilot.rustbridge.MediaCardItem
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.RecognizeResultDto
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
import kotlinx.coroutines.delay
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

/** 按目录和文件分组后应用的展示顺序。 */
private enum class FileSortMode(val label: String, val shortLabel: String) {
    NAME_ASC("名称（A → Z）", "名称 ↑"),
    NAME_DESC("名称（Z → A）", "名称 ↓"),
    TYPE_ASC("类型（按扩展名）", "类型"),
    SIZE_DESC("大小（从大到小）", "大小 ↓"),
    SIZE_ASC("大小（从小到大）", "大小 ↑"),
    TIME_DESC("修改时间（最新优先）", "时间 ↓"),
    TIME_ASC("修改时间（最早优先）", "时间 ↑"),
}

/** 可与文件名筛选叠加的条目类型。 */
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

/** 蓝光播放列表通常只有几百字节，超过 2 MB 视为异常文件。 */
private const val MAX_BLURAY_MPLS_BYTES = 2L * 1024 * 1024
private val BLURAY_STREAM_EXTENSIONS = setOf("m2ts", "mts")

/** 本机 SMB 源引用统一带 `smb-local:` 前缀，与服务端存储实例完全隔离。 */
private fun isLocalSmbReference(reference: String): Boolean =
    reference.startsWith("smb-local:")

/** 外挂字幕语言推断：供服务端蓝光字幕做中文优先排序，无法识别时返回 und。 */
private fun guessSubtitleLanguageByName(fileName: String): String {
    val stem = fileName.lowercase().substringBeforeLast('.')
    fun hasAny(vararg tokens: String) = tokens.any { stem.contains(it) }
    return when {
        hasAny("简", "chs", "zh-cn", "zh_cn", "gb") -> "zh"
        hasAny("繁", "cht", "zh-tw", "zh_tw", "big5") -> "zh"
        hasAny("中文", "中字", "zho", "chi") -> "zh"
        hasAny("日", "jpn") -> "ja"
        hasAny("英", "eng") -> "en"
        hasAny("粤", "yue") -> "yue"
        else -> "und"
    }
}

/** 服务端存储与本机 NAS 合并为同一份下拉数据，NAS 永远排在其后。 */
private fun mergeLocalSmbStorages(
    base: List<StorageConfigDto>,
    localSources: List<LocalSmbSource>,
): List<StorageConfigDto> {
    val serverStorages = base.filterNot { it.type == LOCAL_SMB_STORAGE_TYPE }
    val localEntries = localSources.map { source ->
        StorageConfigDto(
            name = source.name.ifBlank { source.displayHost },
            type = LOCAL_SMB_STORAGE_TYPE,
            id = source.reference,
        )
    }
    return serverStorages + localEntries
}

/** 将后端文件类型归类为文件管理支持的操作类型。 */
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

/** 识别 ISO 文件，并兼容旧存储只返回文件名的目录清单。 */
internal fun StorageFileDto.isBlurayIso(): Boolean =
    type != "dir" && (extension?.takeIf { it.isNotBlank() } ?: name.substringAfterLast('.', ""))
        .equals("iso", ignoreCase = true)

/** 批量操作前过滤不支持的项目，并返回被忽略的数量供调用方提示。 */
private fun splitSupportedStorageTargets(
    targets: List<StorageFileDto>,
    allowed: Set<StorageItemCategory>,
): Pair<List<StorageFileDto>, Int> {
    val supported = targets.filter { it.storageItemCategory() in allowed }
    return supported to (targets.size - supported.size)
}

/** 保留服务端返回的错误详情，分隔符沿用当前实例语言。 */
private fun withFileDetail(strings: MoviePilotStrings, summary: String, detail: String?): String =
    detail?.takeIf { it.isNotBlank() }?.let { strings.text("%@：%@", summary, it) } ?: summary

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
    val strings = rememberMoviePilotStrings()
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val listState = rememberLazyListState()
    val playbackPrefs = remember(context) { PlaybackPreferencesStore(context) }
    // 蓝光原盘总开关：关闭后不识别、不弹蓝光弹窗，一切按普通文件处理。
    val blurayEnabled = playbackPrefs.blurayDiscEnabled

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
    var blurayBusyFolder by remember { mutableStateOf<String?>(null) }
    var blurayDialogFolder by remember { mutableStateOf<StorageFileDto?>(null) }
    var blurayMenuTarget by remember { mutableStateOf<StorageFileDto?>(null) }
    var localRenameTarget by remember { mutableStateOf<StorageFileDto?>(null) }
    var showSmbManager by remember { mutableStateOf(false) }
    var showSmbEditor by remember { mutableStateOf(false) }
    var smbEditTarget by remember { mutableStateOf<LocalSmbSource?>(null) }
    var recognizeState by remember { mutableStateOf<StorageRecognizeState?>(null) }
    // 目录加载失败原因与 NAS 在线状态：离线时下拉置灰，点击弹重试而不是进入空目录。
    var loadError by remember { mutableStateOf<String?>(null) }
    val smbOnlineStates = remember { mutableStateMapOf<String, Boolean>() }
    var offlineRetryTarget by remember { mutableStateOf<LocalSmbSource?>(null) }
    val session by repository.session.collectAsState()
    val canBrowseLibrary = (session as? SessionState.Authenticated)?.permissions?.library == true
    val canManage = (session as? SessionState.Authenticated)?.permissions?.manage == true

    // 本机 NAS 配置只存在设备上，首次进入文件管理时从 Keystore 加载一次。
    remember { LocalSmbRuntime.initialize(context); true }
    val localSmbSources by LocalSmbRuntime.sources.collectAsState()
    val isLocalSmbStorage = isLocalSmbReference(activeStorage)

    val sortMode = remember(sortModeName) {
        runCatching { FileSortMode.valueOf(sortModeName) }.getOrDefault(FileSortMode.NAME_ASC)
    }
    val filterMode = remember(filterModeName) {
        runCatching { FileFilterMode.valueOf(filterModeName) }.getOrDefault(FileFilterMode.ALL)
    }
    var fileQuery by rememberSaveable(activeStorage, currentPath) { mutableStateOf("") }
    val files = remember(rawFiles, sortMode, filterMode, fileQuery) {
        sortAndFilterStorageFiles(rawFiles, sortMode, filterMode, fileQuery)
    }
    // 方案 B：当前目录本身含 BDMV 时，才认定这是蓝光原盘，不额外探测任何子文件夹。
    val blurayDiscPresent = remember(rawFiles, blurayEnabled) {
        blurayEnabled && rawFiles.any { it.type == "dir" && it.name.equals("BDMV", ignoreCase = true) }
    }
    val selectedItems = remember(files, selectedKeys) {
        files.filter { it.selectionKey() in selectedKeys }
    }

    /** 使用存储和文件标识切换当前选择。 */
    fun toggleFileSelection(file: StorageFileDto) {
        val key = file.selectionKey()
        selectedKeys = if (key in selectedKeys) selectedKeys - key else selectedKeys + key
    }

    val allDisplayedSelected = files.isNotEmpty() && files.all { it.selectionKey() in selectedKeys }

    /** 清除当前列表的批量选择。 */
    fun exitSelectionMode() {
        selectMode = false
        selectedKeys = emptySet()
    }

    /** 切换存储时回到其根目录，放弃上一目录的操作目标。 */
    fun switchStorage(reference: String) {
        if (browseSession.invalidateForNavigation(activeStorage, currentPath, reference, "/")) {
            rawFiles = emptyList()
            actionTarget = null
            activeStorage = reference
            currentPath = "/"
        }
    }

    /** 反馈当前动作无法处理的文件数。 */
    fun reportIgnoredTargets(count: Int) {
        if (count > 0) {
            Toast.makeText(context, strings.text("已忽略 %d 个不支持的项目。", count), Toast.LENGTH_SHORT).show()
        }
    }

    /** 为单个文件打开识别窗口，并接收本次识别结果。 */
    fun beginRecognize(file: StorageFileDto) {
        if (file.type == "dir") return
        recognizeState = StorageRecognizeState.Loading(file)
        scope.launch {
            val result = repository.recognizeStorageItem(file.path)
            recognizeState = if (result != null) {
                StorageRecognizeState.Success(file, result)
            } else {
                StorageRecognizeState.Failure(file, strings.text("未识别到媒体信息，请检查文件命名或稍后重试"))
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
                withFileDetail(strings, strings.text("已提交 %d 项，失败 %d 项", supported.size - failed, failed), firstError)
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
                    snackbar?.showSnackbar(strings.text("无法读取所选媒体文件，请检查文件权限或格式"))
                }
            }
        }
    }

    /** 首次浏览等待脱敏选项并固定旧类型身份；只允许当前账号、路径和代次回写。 */
    suspend fun loadFiles() {
        val request = browseSession.begin(activeStorage, currentPath)
        loadError = null
        try {
            if (!storageOptionsReady) {
                val fetched = repository.fetchStorages()
                currentCoroutineContext().ensureActive()
                if (!browseSession.accepts(request, activeStorage, currentPath)) return
                if (fetched.isEmpty()) {
                    isLoading = false
                    isRefreshing = false
                    loadError = strings.text("无法加载存储选项")
                    snackbar?.showSnackbar(strings.text("无法加载存储选项，请下拉刷新重试"))
                    return
                }
                storages = mergeLocalSmbStorages(fetched, localSmbSources)
                storageOptionsReady = true
                val resolved = StorageIdentity.resolve(storages, request.storage)
                if (resolved != request.storage) {
                    activeStorage = resolved
                    return
                }
            }
            if (isLocalSmbReference(request.storage)) {
                val source = LocalSmbRuntime.sourceByReference(request.storage)
                    ?: throw LocalSmbException(strings.text("NAS 配置已删除"))
                val result = LocalSmbRuntime.list(source, request.path)
                currentCoroutineContext().ensureActive()
                if (!browseSession.accepts(request, activeStorage, currentPath)) return
                smbOnlineStates[request.storage] = true
                rawFiles = result
                return
            }
            val result = repository.fetchFiles(request.storage, request.path, browseSession.directory(request.storage, request.path))
            currentCoroutineContext().ensureActive()
            if (!browseSession.accepts(request, activeStorage, currentPath)) return
            rawFiles = result.map { it.copy(storage = request.storage) }
        } catch (ce: CancellationException) {
            throw ce
        } catch (error: Throwable) {
            if (!browseSession.accepts(request, activeStorage, currentPath)) return
            rawFiles = emptyList()
            val message = error.localizedMessage ?: strings.text("无法打开该目录")
            loadError = message
            if (isLocalSmbReference(request.storage)) {
                smbOnlineStates[request.storage] = false
            }
            scope.launch { snackbar?.showSnackbar(message) }
        } finally {
            if (browseSession.accepts(request, activeStorage, currentPath)) {
                isLoading = false
            }
            // 刷新指示器必须无条件复位，避免目录切换后残留转圈。
            isRefreshing = false
        }
    }

    /** 播放入口固定文件所属账号，并为一次性 STRM 指针使用独立临时文件。 */
    fun playStorageFile(
        file: StorageFileDto,
        playableKind: String,
        externalSubtitles: List<SubtitleTrackItem> = emptyList(),
        preferredSubtitleId: String? = null,
        preferredSubtitleLang: String? = null,
        audioTrackLabels: List<String> = emptyList(),
        subtitleTrackLabels: List<String> = emptyList(),
        isBlurayDisc: Boolean = false,
    ) {
        val requestStorage = StorageIdentity.resolve(storages, file.storage)
        // 本机 NAS 直接走 127.0.0.1 的 SMB Range 桥，不经过服务端票据。
        if (isLocalSmbReference(requestStorage)) {
            val source = LocalSmbRuntime.sourceByReference(requestStorage)
            if (source == null) {
                scope.launch { snackbar?.showSnackbar(strings.text("NAS 配置已删除，请重新添加")) }
                return
            }
            fun playNow(
                subtitles: List<SubtitleTrackItem>,
                preferredId: String?,
                preferredLang: String?,
            ) {
                onPlayMedia(
                    MediaPlaybackRequest(
                        url = LocalSmbHttpServer.urlFor(source, file.path, file.name),
                        title = file.name,
                        subtitle = "${source.name.ifBlank { source.displayHost }} · ${file.path}",
                        isAudio = playableKind == "audio",
                        isSessionBound = false,
                        subtitles = subtitles,
                        preferredSubtitleId = preferredId,
                        preferredSubtitleLang = preferredLang,
                        audioTrackLabels = audioTrackLabels,
                        subtitleTrackLabels = subtitleTrackLabels,
                        isBlurayDisc = isBlurayDisc,
                    ),
                )
            }
            // 普通视频直接播放时自动匹配同目录/蓝光盘根外挂字幕，避免用户手动再挂一次。
            if (externalSubtitles.isEmpty() && playableKind == "video") {
                scope.launch {
                    val discovered = runCatching {
                        LocalSmbRuntime.findSubtitles(source, file.path, null)
                    }.getOrDefault(emptyList()).map { sub ->
                        SubtitleTrackItem(
                            id = "smb:${sub.path}",
                            title = sub.title,
                            language = sub.language,
                            url = sub.url,
                        )
                    }
                    val chinese = discovered.firstOrNull { it.language == "zh" }
                    playNow(
                        subtitles = discovered,
                        preferredId = chinese?.id ?: preferredSubtitleId,
                        preferredLang = if (chinese != null) "zh" else preferredSubtitleLang,
                    )
                }
            } else {
                playNow(externalSubtitles, preferredSubtitleId, preferredSubtitleLang)
            }
            return
        }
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
                            fileName = resolved.fileName,
                            isoHint = com.moviepilot.media.bluray.isIsoTarget(resolved.strmUrl),
                            probeDisc = resolved.strmUrl != null,
                            tempFilePath = resolved.tempFilePath,
                            subtitles = externalSubtitles,
                            preferredSubtitleId = preferredSubtitleId,
                            preferredSubtitleLang = preferredSubtitleLang,
                            audioTrackLabels = audioTrackLabels,
                            subtitleTrackLabels = subtitleTrackLabels,
                            isBlurayDisc = isBlurayDisc,
                        ),
                    )
                } else {
                    snackbar?.showSnackbar(strings.text("当前存储或后端版本不支持在线流式播放「%@」，请升级后端或检查存储配置", file.name))
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (err: Throwable) {
                snackbar?.showSnackbar(strings.text("播放失败：%@", err.localizedMessage ?: file.name))
            } finally {
                downloadingFileName = null
            }
        }
    }

    /**
     * 服务端存储的蓝光外挂字幕：扫描盘根与常见字幕目录，下载到本地缓存后交给播放器。
     * 单条下载失败直接跳过，不影响正片起播。
     */
    suspend fun resolveServerBluraySubtitles(
        storageRef: String,
        discRoot: String,
        matchBase: String? = null,
    ): List<SubtitleTrackItem> = withContext(Dispatchers.IO) {
        val subtitleExtensions = setOf("srt", "ass", "ssa", "sup", "vtt", "smi", "idx", "sub")
        val root = discRoot.trimEnd('/').ifBlank { "/" }
        val searchDirs = LinkedHashSet<String>()
        searchDirs += root
        runCatching {
            repository.fetchFiles(storageRef, root).forEach { child ->
                if (child.type == "dir" && child.name.lowercase() in
                    setOf("subs", "sub", "subtitle", "subtitles", "字幕", "字幕文件")
                ) {
                    searchDirs += child.path
                }
            }
        }
        val cacheDir = File(context.cacheDir, "mp_bluray_subs").apply { mkdirs() }
        val results = LinkedHashMap<String, SubtitleTrackItem>()
        for (dir in searchDirs) {
            val files = runCatching { repository.fetchFiles(storageRef, dir) }.getOrNull().orEmpty()
            for (sub in files) {
                if (sub.type == "dir") continue
                val extension = (sub.extension ?: sub.name.substringAfterLast('.', "")).lowercase()
                if (extension !in subtitleExtensions) continue
                // ISO 同目录可能有其他影片的字幕，按镜像文件名过滤，避免挂错。
                if (dir == root && matchBase != null) {
                    val base = sub.name.substringBeforeLast('.').lowercase()
                    if (base != matchBase && !base.contains(matchBase)) continue
                }
                val safeName = sub.name.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fa5]"), "_")
                val temp = File(cacheDir, "${sub.path.hashCode()}_$safeName")
                val downloaded = runCatching {
                    repository.downloadStorageFileToCache(storageRef, sub.path, temp)
                }.getOrNull() ?: continue
                results[sub.path] = SubtitleTrackItem(
                    id = "server:${sub.path}",
                    title = sub.name.substringBeforeLast('.').ifBlank { strings.text("外挂字幕") },
                    language = guessSubtitleLanguageByName(sub.name),
                    url = downloaded.absolutePath,
                )
            }
        }
        results.values.toList()
    }

    /** ISO 同目录外挂字幕：NAS 走 SMB 扫描，MP 本地走存储接口，按镜像文件名匹配。 */
    suspend fun resolveIsoSubtitles(
        storageRef: String,
        isoPath: String,
        isoName: String,
    ): List<SubtitleTrackItem> = withContext(Dispatchers.IO) {
        val parent = isoPath.trimEnd('/').substringBeforeLast('/')
        val localSource = LocalSmbRuntime.sourceByReference(storageRef)
        if (localSource != null) {
            LocalSmbRuntime.findSubtitles(localSource, isoPath, parent.ifBlank { null }).map { file ->
                SubtitleTrackItem(
                    id = "smb:${file.path}",
                    title = file.title,
                    language = file.language,
                    url = file.url,
                )
            }
        } else {
            resolveServerBluraySubtitles(
                storageRef,
                parent,
                isoName.substringBeforeLast('.').lowercase(),
            )
        }
    }

    /** 从本机 NAS 或后端 Range 打开 ISO，返回值由调用方关闭。 */
    fun openBlurayIso(file: StorageFileDto, storageRef: String): IsoBlurayVfs? {
        if (!UdfNative.available) return null
        val reader = if (isLocalSmbReference(storageRef)) {
            val localSource = LocalSmbRuntime.sourceByReference(storageRef) ?: return null
            SmbIsoReader(localSource, file.path)
        } else {
            val parent = file.path.trimEnd('/').substringBeforeLast('/')
            StorageHttpVfs(repository, storageRef, parent).asIsoImageReader(file.path.substringAfterLast('/'))
        }
        return reader?.let { IsoBlurayVfs.open(it) }
    }

    /** 用同一个盘内 VFS 找正片及按列表顺序读取所有片段。 */
    fun openNativeBluRayVfs(file: StorageFileDto, storageRef: String): BlurayVfs? {
        if (file.isBlurayIso()) return openBlurayIso(file, storageRef)
        val source = LocalSmbRuntime.sourceByReference(storageRef)
        if (source != null) return LocalSmbRuntime.createBlurayVfs(source, file.path)
        if (isLocalSmbReference(storageRef)) return null
        return StorageHttpVfs(repository, storageRef, file.path)
    }

    /** 适用的存储整盘起播，沿用原有的外挂字幕查找并把流所有权交给播放器。 */
    fun beginNativeBluRayMainFeature(file: StorageFileDto, storageRef: String) {
        val isIso = file.isBlurayIso()
        val isLocalSmb = isLocalSmbReference(storageRef)
        val owner = repository.session.value
        val localSource = LocalSmbRuntime.sourceByReference(storageRef)
        scope.launch {
            blurayBusyFolder = file.name
            var playback: BlurayMainPlayback? = null
            var adopted = false
            try {
                val externalSubtitles = when {
                    isIso -> resolveIsoSubtitles(storageRef, file.path, file.name)
                    localSource != null -> LocalSmbRuntime.findSubtitles(localSource, file.path, file.path).map { sub ->
                        SubtitleTrackItem(id = "smb:${sub.path}", title = sub.title, language = sub.language, url = sub.url)
                    }
                    else -> resolveServerBluraySubtitles(storageRef, file.path)
                }
                if (!isLocalSmb && repository.session.value !== owner) return@launch
                withContext(Dispatchers.IO) {
                    playback = openNativeBluRayVfs(file, storageRef)?.let { BlurayMainPlayback.open(it) }
                }
                val disc = playback
                if (disc == null) {
                    snackbar?.showSnackbar(strings.text("无法读取蓝光光盘，请检查文件或文件夹。"))
                    return@launch
                }
                if (!isLocalSmb && repository.session.value !== owner) return@launch
                onPlayMedia(
                    MediaPlaybackRequest(
                        url = disc.url,
                        title = if (isIso) file.name.substringBeforeLast('.') else file.name,
                        subtitle = strings.text("蓝光原盘"),
                        chapters = disc.chapters,
                        subtitles = externalSubtitles,
                        preferredSubtitleId = externalSubtitles.firstOrNull { it.language == "zh" }?.id,
                        preferredSubtitleLang = "zh",
                        isBlurayDisc = true,
                        blurayMainFeature = true,
                        blurayMainPlayback = disc,
                        preferDiscSubtitle = true,
                        isSessionBound = !isLocalSmb,
                        itemId = "file:$storageRef:${file.path}",
                    ),
                )
                adopted = true
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                snackbar?.showSnackbar(strings.text("无法读取蓝光光盘，请检查文件或文件夹。"))
            } finally {
                if (!adopted) playback?.close()
                blurayBusyFolder = null
            }
        }
    }

    /** 有原盘内核与 Range 存储时按完整列表播放，其它目录沿用现有的播放入口。 */
    fun beginBlurayMainFeature(folder: StorageFileDto) {
        if (blurayBusyFolder != null) return
        val storageRef = StorageIdentity.resolve(storages, folder.storage)
        val isIso = folder.isBlurayIso()
        val isLocalStorage = storageRef == "local" || StorageIdentity.find(storages, storageRef)?.type == "local"
        if (BlurayNative.available && (isLocalStorage || isLocalSmbReference(storageRef)) &&
            (!isIso || UdfNative.available)
        ) {
            beginNativeBluRayMainFeature(folder, storageRef)
            return
        }
        if (isIso) return
        scope.launch {
            blurayBusyFolder = folder.name
            scope.launch { snackbar?.showSnackbar(strings.text("正在查找蓝光主文件…")) }
            try {
                // 本机 NAS 直接用 SMB 读取播放列表，不依赖服务端存储配置。
                val localSource = LocalSmbRuntime.sourceByReference(storageRef)
                if (localSource != null) {
                    when (val result = LocalSmbRuntime.findBlurayMainFeature(localSource, folder.path)) {
                        is LocalSmbBlurayResult.Success -> {
                            val subtitleFiles = LocalSmbRuntime.findSubtitles(
                                localSource,
                                result.target.path,
                                result.discRoot,
                            )
                            val externalSubtitles = subtitleFiles.map { file ->
                                SubtitleTrackItem(
                                    id = "smb:${file.path}",
                                    title = file.title,
                                    language = file.language,
                                    url = file.url,
                                )
                            }
                            val chinese = externalSubtitles.firstOrNull { it.language == "zh" }
                            playStorageFile(
                                file = result.target.copy(storage = storageRef),
                                playableKind = "video",
                                externalSubtitles = externalSubtitles,
                                preferredSubtitleId = chinese?.id,
                                preferredSubtitleLang = "zh",
                                audioTrackLabels = result.clip.audioTracks.map { it.displayLabel },
                                subtitleTrackLabels = result.clip.subtitleTracks.map { it.displayLabel },
                                isBlurayDisc = true,
                            )
                        }
                        is LocalSmbBlurayResult.Failure -> snackbar?.showSnackbar(result.message)
                    }
                    return@launch
                }
                val root = folder.copy(
                    storage = storageRef,
                    path = folder.path.trimEnd('/').ifBlank { "/" },
                )
                val rootChildren = repository.fetchFiles(storageRef, root.path, root)
                val bdmv = rootChildren.firstOrNull {
                    it.type == "dir" && it.name.equals("BDMV", ignoreCase = true)
                }
                if (bdmv == null) {
                    snackbar?.showSnackbar(strings.text("「%@」不是蓝光原盘", folder.name))
                    return@launch
                }
                val bdmvChildren = repository.fetchFiles(
                    storageRef,
                    bdmv.path,
                    bdmv.copy(storage = storageRef),
                )
                val playlistDir = bdmvChildren.firstOrNull {
                    it.type == "dir" && it.name.equals("PLAYLIST", ignoreCase = true)
                }
                val streamDir = bdmvChildren.firstOrNull {
                    it.type == "dir" && it.name.equals("STREAM", ignoreCase = true)
                }
                if (playlistDir == null || streamDir == null) {
                    snackbar?.showSnackbar(strings.text("蓝光结构不完整：缺少 PLAYLIST 或 STREAM"))
                    return@launch
                }
                val playlistFiles = repository.fetchFiles(
                    storageRef,
                    playlistDir.path,
                    playlistDir.copy(storage = storageRef),
                ).filter {
                    it.type != "dir" && it.name.endsWith(".mpls", ignoreCase = true)
                }
                if (playlistFiles.isEmpty()) {
                    snackbar?.showSnackbar(strings.text("蓝光播放列表为空"))
                    return@launch
                }
                val cacheDir = File(context.cacheDir, "mp_bluray_mpls").apply { mkdirs() }
                val playlists = playlistFiles.mapNotNull { file ->
                    val temp = File(cacheDir, "${UUID.randomUUID()}_${file.name}")
                    try {
                        val downloaded = repository.downloadStorageFileToCache(
                            storageRef,
                            file.path,
                            temp,
                        ) ?: return@mapNotNull null
                        if (downloaded.length() !in 1..MAX_BLURAY_MPLS_BYTES) return@mapNotNull null
                        BlurayPlaylistParser.parse(file.name, downloaded.readBytes())
                    } catch (ce: CancellationException) {
                        throw ce
                    } catch (_: Throwable) {
                        null
                    } finally {
                        runCatching { temp.delete() }
                    }
                }
                val streamFiles = repository.fetchFiles(
                    storageRef,
                    streamDir.path,
                    streamDir.copy(storage = storageRef),
                )
                // 用 STREAM 实际文件大小辅助选主电影，避免菜单拼接列表时长更长。
                val clipSizes = streamFiles
                    .filter { file ->
                        file.type != "dir" &&
                            (file.extension ?: file.name.substringAfterLast('.', "")).lowercase() in
                            BLURAY_STREAM_EXTENSIONS
                    }
                    .associate { file -> file.name.substringBeforeLast('.').lowercase() to file.size }
                val main = BlurayPlaylistParser.pickMainPlaylist(playlists, clipSizes)
                if (main == null) {
                    snackbar?.showSnackbar(strings.text("无法解析蓝光播放列表"))
                    return@launch
                }
                val clip = main.longestPlayitem
                if (clip == null) {
                    snackbar?.showSnackbar(strings.text("蓝光播放列表里没有可播放片段"))
                    return@launch
                }
                android.util.Log.i(
                    "BlurayMain",
                    "playlists=${playlists.size} main=${main.fileName} " +
                        "total=${main.totalDurationSeconds.toInt()}s clip=${clip.clipName} " +
                        "clipSec=${clip.durationSeconds.toInt()} size=${clipSizes[clip.clipName.lowercase()]} " +
                        playlists.sortedByDescending { it.longestPlayitem?.durationSeconds ?: 0.0 }
                            .take(8)
                            .joinToString { "${it.fileName}:${it.longestPlayitem?.durationSeconds?.toInt()}s" },
                )
                val target = streamFiles.firstOrNull { file ->
                    if (file.type == "dir") return@firstOrNull false
                    val ext = (file.extension ?: file.name.substringAfterLast('.', "")).lowercase()
                    ext in BLURAY_STREAM_EXTENSIONS &&
                        file.name.substringBeforeLast('.').equals(clip.clipName, ignoreCase = true)
                }
                if (target == null) {
                    snackbar?.showSnackbar(strings.text("找不到蓝光正片片段 %@.m2ts", clip.clipName))
                    return@launch
                }
                val externalSubtitles = resolveServerBluraySubtitles(storageRef, folder.path)
                val chinese = externalSubtitles.firstOrNull { it.language == "zh" }
                playStorageFile(
                    file = target.copy(storage = storageRef),
                    playableKind = "video",
                    externalSubtitles = externalSubtitles,
                    preferredSubtitleId = chinese?.id,
                    preferredSubtitleLang = "zh",
                    audioTrackLabels = clip.audioTracks.map { it.displayLabel },
                    subtitleTrackLabels = clip.subtitleTracks.map { it.displayLabel },
                    isBlurayDisc = true,
                )
            } catch (ce: CancellationException) {
                throw ce
            } catch (error: Throwable) {
                snackbar?.showSnackbar(strings.text("播放蓝光正片失败：%@", error.localizedMessage ?: strings.text("未知错误")))
            } finally {
                blurayBusyFolder = null
            }
        }
    }

    // 本机 NAS 列表变化时同步下拉数据；当前 NAS 被删除时回退到服务器本地。
    LaunchedEffect(localSmbSources) {
        val activeExists = LocalSmbRuntime.sourceByReference(activeStorage) != null
        if (isLocalSmbReference(activeStorage) && !activeExists) {
            rawFiles = emptyList()
            activeStorage = StorageIdentity.resolve(storages, "local")
            currentPath = "/"
        }
        storages = mergeLocalSmbStorages(storages, localSmbSources)
    }

    // 打开存储下拉时并发短超时探测本机 NAS，离线项置灰并可点击重试。
    LaunchedEffect(showStorageMenu, localSmbSources) {
        if (!showStorageMenu) return@LaunchedEffect
        localSmbSources.forEach { source ->
            launch {
                smbOnlineStates[source.reference] = LocalSmbRuntime.probe(source)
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

    val activeStorageLabel = if (activeStorage == "local" && !storageOptionsReady) {
        strings.text("本地存储")
    } else {
        StorageIdentity.find(storages, activeStorage)?.name ?: storageLabel(activeStorage)
    }
    val currentDirectoryItem = browseSession.directory(activeStorage, currentPath)
        ?: StorageFileDto(
            storage = activeStorage,
            type = "dir",
            path = currentPath,
            name = currentPath.trimEnd('/').substringAfterLast('/').ifBlank { "/" },
        )

    // 蓝光菜单：本机 NAS 直读；MP 本地通过服务端原始文件 Range 读取；解析与菜单始终在 App。
    blurayMenuTarget?.let { folder ->
        val storageRef = StorageIdentity.resolve(storages, folder.storage)
        val localSource = LocalSmbRuntime.sourceByReference(storageRef)
        val isIsoFile = folder.isBlurayIso()
        if (isLocalSmbReference(storageRef) || storageRef == "local") {
            val isoParent = folder.path.trimEnd('/').substringBeforeLast('/')
            val root = if (isIsoFile) isoParent else folder.path.trimEnd('/')
            BackHandler { blurayMenuTarget = null }
            BlurayMenuScreen(
                sourceKey = folder,
                openVfs = {
                    when {
                        isLocalSmbReference(storageRef) && localSource == null -> null
                        isIsoFile -> openBlurayIso(folder, storageRef)
                        localSource != null -> LocalSmbRuntime.createBlurayVfs(localSource, folder.path)
                        else -> StorageHttpVfs(repository, storageRef, folder.path)
                    }
                },
                title = if (isIsoFile) folder.name.removeSuffix(".iso") else folder.name,
                artworkUrl = null,
                onBack = { blurayMenuTarget = null },
                resolveMainFeatureClip = { blurayVfs ->
                    if (isIsoFile) {
                        val iso = blurayVfs as? IsoBlurayVfs ?: return@BlurayMenuScreen null
                        withContext(Dispatchers.IO) {
                            BlurayPlaylistParser.pickMainPlaylist(iso.playlists(), iso.clipSizes())
                                ?.longestPlayitem
                                ?.clipName
                        }
                    } else if (localSource != null) {
                        LocalSmbRuntime.blurayMainClip(localSource, folder.path)
                    } else {
                        withContext(Dispatchers.IO) {
                            val playlists = runCatching { blurayVfs.rawTitleList() }
                                .getOrNull()
                                .orEmpty()
                            BlurayPlaylistParser.pickMainPlaylist(playlists)
                                ?.longestPlayitem
                                ?.clipName
                        }
                    }
                },
                buildMovieRequest = { blurayVfs, clipName, isMenuClip ->
                    if (isIsoFile) {
                        val iso = blurayVfs as? IsoBlurayVfs ?: return@BlurayMenuScreen null
                        val extent = withContext(Dispatchers.IO) {
                            iso.fileExtent("BDMV/STREAM/$clipName.m2ts")
                        } ?: return@BlurayMenuScreen null
                        val playlists = if (isMenuClip) {
                            emptyList()
                        } else {
                            withContext(Dispatchers.IO) { iso.playlists() }
                        }
                        val playitem = playlists.asSequence()
                            .flatMap { it.playitems.asSequence() }
                            .firstOrNull { it.clipName.equals(clipName, ignoreCase = true) }
                        val labels = LocalBlurayResolver.StreamLabels(
                            audio = playitem?.audioTracks.orEmpty().map { it.displayLabel },
                            subtitle = playitem?.subtitleTracks.orEmpty().map { it.displayLabel },
                        )
                        val mainFeature = !isMenuClip && playlists.isNotEmpty() &&
                            BlurayPlaylistParser.pickMainPlaylist(playlists, iso.clipSizes())
                                ?.longestPlayitem
                                ?.clipName
                                ?.equals(clipName, ignoreCase = true) == true
                        val url = if (localSource != null) {
                            LocalSmbHttpServer.isoUrlFor(
                                localSource,
                                folder.path,
                                extent.first,
                                extent.second,
                                "$clipName.m2ts",
                            )
                        } else {
                            LocalStorageHttpServer.urlFor(
                                repository,
                                storageRef,
                                folder.path,
                                extent.first,
                                extent.second,
                                "$clipName.m2ts",
                            )
                        } ?: return@BlurayMenuScreen null
                        // ISO 只在主正片挂同目录外挂字幕；特典保持纯内嵌。
                        val externalSubtitles = if (mainFeature) {
                            runCatching { resolveIsoSubtitles(storageRef, folder.path, folder.name) }
                                .getOrDefault(emptyList())
                        } else {
                            emptyList()
                        }
                        val chineseSubtitle = externalSubtitles.firstOrNull { it.language == "zh" }
                        return@BlurayMenuScreen MediaPlaybackRequest(
                            url = url,
                            title = folder.name.removeSuffix(".iso"),
                            subtitle = strings.text("蓝光 ISO"),
                            subtitles = externalSubtitles,
                            preferredSubtitleId = chineseSubtitle?.id,
                            preferredSubtitleLang = "zh",
                            audioTrackLabels = labels.audio,
                            subtitleTrackLabels = labels.subtitle,
                            blurayMainFeature = mainFeature,
                            preferDiscSubtitle = true,
                            isSessionBound = false,
                            isBlurayDisc = true,
                        )
                    }
                    val clipPath = "$root/BDMV/STREAM/$clipName.m2ts"
                    val localTarget = localSource?.let { source ->
                        LocalBlurayResolver.Target(source.reference, root, "")
                    }
                    // 服务端本地存储直接用预取的 MPLS；同一份列表同时用于轨道标签与主片判定。
                    val serverPlaylists = if (!isMenuClip && localTarget == null) {
                        withContext(Dispatchers.IO) {
                            runCatching { blurayVfs.rawTitleList() }.getOrNull().orEmpty()
                        }
                    } else {
                        emptyList()
                    }
                    // 播放列表标签只在正片请求里解析；菜单背景片段跳过，避免拖慢菜单起播。
                    val labels = when {
                        isMenuClip -> LocalBlurayResolver.StreamLabels()
                        localTarget != null -> LocalBlurayResolver.streamLabels(localTarget, clipName)
                        else -> {
                            val playitem = serverPlaylists.asSequence()
                                .flatMap { it.playitems.asSequence() }
                                .firstOrNull { it.clipName.equals(clipName, ignoreCase = true) }
                            LocalBlurayResolver.StreamLabels(
                                audio = playitem?.audioTracks.orEmpty().map { it.displayLabel },
                                subtitle = playitem?.subtitleTracks.orEmpty().map { it.displayLabel },
                            )
                        }
                    }
                    // 只有主正片才挂外挂字幕并参与续播；特典按内嵌字幕纯本地播放。
                    val mainFeature = !isMenuClip && if (localTarget != null) {
                        LocalBlurayResolver.isMainFeature(localTarget, clipName)
                    } else {
                        BlurayPlaylistParser.pickMainPlaylist(serverPlaylists)
                            ?.longestPlayitem
                            ?.clipName
                            ?.equals(clipName, ignoreCase = true) == true
                    }
                    if (localSource != null) {
                        val externalSubs = LocalSmbRuntime.findSubtitles(localSource, clipPath, root)
                            .map { file ->
                                SubtitleTrackItem(
                                    id = "smb:${file.path}",
                                    title = file.title,
                                    language = file.language,
                                    url = file.url,
                                )
                            }
                        MediaPlaybackRequest(
                            url = LocalSmbHttpServer.urlFor(localSource, clipPath, "$clipName.m2ts"),
                            title = folder.name,
                            subtitle = strings.text("%@ · 蓝光原盘", localSource.name.ifBlank { localSource.displayHost }),
                            subtitles = if (mainFeature) externalSubs else emptyList(),
                            audioTrackLabels = labels.audio,
                            subtitleTrackLabels = labels.subtitle,
                            blurayMainFeature = mainFeature,
                            preferDiscSubtitle = true,
                            isSessionBound = false,
                            isBlurayDisc = true,
                        )
                    } else {
                        // 复用文件管理现有的流票据接口拿到可 GET/Range 的播放地址，不依赖服务端新增蓝光端点。
                        val menuCacheDir = File(context.cacheDir, "mp_bluray_menu").apply { mkdirs() }
                        val resolved = repository.resolveStoragePlayback(
                            storage = storageRef,
                            path = clipPath,
                            destFile = File(menuCacheDir, "$clipName.m2ts"),
                            fallbackKind = "video",
                        ) ?: return@BlurayMenuScreen null
                        MediaPlaybackRequest(
                            url = resolved.url,
                            title = folder.name,
                            subtitle = strings.text("%@ · 蓝光原盘", storageLabel(storageRef, storages)),
                            headers = resolved.headers,
                            sameOriginHeaders = resolved.sameOriginHeaders,
                            streamHeaders = resolved.streamHeaders,
                            originUrl = resolved.originUrl,
                            proxyFallbackUrl = resolved.proxyFallbackUrl,
                            activeRouteKind = resolved.activeRouteKind,
                            fallbackRoutes = resolved.fallbackRoutes,
                            itemId = if (mainFeature) resolved.itemId else "",
                            subtitles = if (mainFeature) {
                                resolveServerBluraySubtitles(storageRef, root)
                            } else {
                                emptyList()
                            },
                            audioTrackLabels = labels.audio,
                            subtitleTrackLabels = labels.subtitle,
                            blurayMainFeature = mainFeature,
                            preferDiscSubtitle = true,
                            isSessionBound = false,
                            tempFilePath = resolved.tempFilePath,
                            isBlurayDisc = true,
                        )
                    }
                },
                onPlayRequest = { request ->
                    blurayMenuTarget = null
                    onPlayMedia(request)
                },
                modifier = Modifier.fillMaxSize(),
            )
            return
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        ExpressiveTintedScaffold(
            title = if (selectMode) strings.text("已选 %d 项", selectedItems.size) else strings.text("文件管理"),
            subtitle = if (selectMode) strings.text("点击项目或长按可切换选中") else activeStorageLabel,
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
                            text = if (allDisplayedSelected) strings.text("取消全选") else strings.text("全选"),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Close,
                        contentDescription = strings.text("退出多选"),
                        onClick = { exitSelectionMode() },
                        containerColor = colors.accent,
                        contentColor = colors.accent.contrastingForeground(),
                    )
                } else if (canManage && !isLocalSmbStorage) {
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.CreateNewFolder,
                        contentDescription = strings.text("添加文件夹"),
                        onClick = { showNewFolderDialog = true },
                    )
                    ExpressiveHeaderActionButton(
                        icon = Icons.Rounded.Checklist,
                        contentDescription = strings.text("多选"),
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
                                                displayName = if (storageOptionsReady) localStorage.name else strings.text("本地存储"),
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
                                            text = { Text(strings.text("本机媒体")) },
                                            onClick = {
                                                showStorageMenu = false
                                                openLocalMediaLauncher.launch(arrayOf("video/*", "audio/*"))
                                            },
                                        )
                                        val localSmbStorages = storages.filter { it.type == LOCAL_SMB_STORAGE_TYPE }
                                        localSmbStorages.forEach { st ->
                                            val offline = smbOnlineStates[st.reference] == false
                                            StorageDropdownOption(
                                                storage = st,
                                                selected = activeStorage == st.reference,
                                                offline = offline,
                                                onClick = {
                                                    if (offline) {
                                                        val source = LocalSmbRuntime.sourceByReference(st.reference)
                                                        if (source == null) {
                                                            scope.launch { snackbar?.showSnackbar(strings.text("NAS 配置已删除，请重新添加")) }
                                                        } else {
                                                            offlineRetryTarget = source
                                                        }
                                                    } else {
                                                        switchStorage(st.reference)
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
                                                    Icons.Rounded.Storage,
                                                    contentDescription = null,
                                                    tint = colors.accent,
                                                    modifier = Modifier.size(20.dp),
                                                )
                                            },
                                            text = { Text(strings.text("管理 SMB")) },
                                            onClick = {
                                                showStorageMenu = false
                                                showSmbManager = true
                                            },
                                        )
                                        DropdownMenuItem(
                                            leadingIcon = {
                                                Icon(
                                                    Icons.Rounded.Add,
                                                    contentDescription = null,
                                                    tint = colors.accent,
                                                    modifier = Modifier.size(20.dp),
                                                )
                                            },
                                            text = { Text(strings.text("添加 SMB")) },
                                            onClick = {
                                                showStorageMenu = false
                                                smbEditTarget = null
                                                showSmbEditor = true
                                            },
                                        )
                                        val otherStorages = storages.filter {
                                            it.reference != localStorage?.reference &&
                                                it.type != LOCAL_SMB_STORAGE_TYPE
                                        }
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
                                        text = if (currentPath == "/") strings.text("根目录") else currentPath.trimEnd('/').substringAfterLast('/'),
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
                                    val sortLabel = strings.text(sortMode.shortLabel)
                                    val pillText = if (filterMode == FileFilterMode.ALL) {
                                        sortLabel
                                    } else {
                                        "$sortLabel · ${strings.text(filterMode.label)}"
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
                                            contentDescription = strings.text("选择排序方式"),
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
                                    Text(strings.text("%d 项", files.size), color = colors.textMuted, fontSize = 12.sp, maxLines = 1)
                                }
                            }
                        }
                    }

                    NativeFormSearchBar(
                        value = fileQuery,
                        onValueChange = { fileQuery = it },
                        placeholder = strings.text("筛选当前目录（支持 * ?）"),
                        modifier = Modifier.padding(horizontal = margin, vertical = 6.dp),
                    )

                    if (blurayDiscPresent && !isLoading) {
                        BlurayDiscBanner(
                            folderName = currentDirectoryItem.name.ifBlank { strings.text("蓝光原盘") },
                            busy = blurayBusyFolder != null,
                            onClick = {
                                if (blurayBusyFolder == null) blurayDialogFolder = currentDirectoryItem
                            },
                            modifier = Modifier.padding(horizontal = margin, vertical = 8.dp),
                        )
                    }

                    downloadingFileName?.let { name ->
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = margin, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(14.dp))
                            Text(strings.text("正在缓冲存储文件：%@…", name), color = colors.accent, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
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
                                    val error = loadError
                                    item {
                                        CinematicPanel(padding = 28.dp, showsShadow = false) {
                                            Column(
                                                modifier = Modifier.fillMaxWidth(),
                                                horizontalAlignment = Alignment.CenterHorizontally,
                                                verticalArrangement = Arrangement.spacedBy(8.dp),
                                            ) {
                                                Icon(
                                                    if (error != null) Icons.Rounded.Refresh else Icons.Rounded.FolderOpen,
                                                    contentDescription = null,
                                                    tint = if (error != null) colors.danger else colors.textMuted,
                                                    modifier = Modifier.size(36.dp),
                                                )
                                                Text(
                                                    text = when {
                                                        error != null -> strings.text("连接失败")
                                                        rawFiles.isEmpty() -> strings.text("当前目录为空")
                                                        else -> strings.text("无符合筛选条件的项目")
                                                    },
                                                    color = colors.textPrimary,
                                                    fontSize = 15.sp,
                                                    fontWeight = FontWeight.Bold,
                                                )
                                                Text(
                                                    text = error ?: if (rawFiles.isEmpty()) {
                                                        strings.text("可下拉刷新或切换其他存储目录浏览。")
                                                    } else if (fileQuery.isNotEmpty()) {
                                                        strings.text("可修改或清空搜索内容。")
                                                    } else {
                                                        strings.text("可点击路径栏右侧的排序下拉切换筛选条件。")
                                                    },
                                                    color = colors.textSecondary,
                                                    fontSize = 12.sp,
                                                    textAlign = TextAlign.Center,
                                                )
                                                if (error != null) {
                                                    TextButton(
                                                        onClick = {
                                                            isLoading = true
                                                            loadError = null
                                                            scope.launch { loadFiles() }
                                                        },
                                                    ) { Text(strings.text("重试")) }
                                                }
                                            }
                                        }
                                    }
                                }
                                items(files, key = { JsonObject(mapOf("storage" to JsonPrimitive(it.storage), "path" to JsonPrimitive(it.path), "fileid" to JsonPrimitive(it.fileId), "name" to JsonPrimitive(it.name))).toString() }) { file ->
                                    val playableKind = remember(file.name, file.extension, canBrowseLibrary) {
                                        if (file.type == "dir" || !canBrowseLibrary) null
                                        else RustCoreBridge.detectMediaKind(file.extension ?: file.name, false)
                                    }
                                    val folderLabel = strings.text("文件夹")
                                    val subtitleText = remember(file.type, file.extension, file.name, file.size, file.modifyTime, folderLabel) {
                                        formatStorageItemMeta(file, folderLabel)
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
                                                } else if (blurayEnabled && file.isBlurayIso()) {
                                                    blurayDialogFolder = file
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
                                                    contentDescription = if (rowSelected) strings.text("已选中") else strings.text("未选中"),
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
                                                NativeAdaptiveBadge(
                                                    strings.text(if (playableKind == "audio") "音频" else "播放文件"),
                                                    tint = colors.success,
                                                )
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
                                                        contentDescription = strings.text("更多操作"),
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
                                                        // 本机 NAS 是只读播放源，服务端识别、刮削、整理与写操作全部隐藏。
                                                        val targetIsLocalSmb = isLocalSmbReference(target.storage)
                                                        if (!targetIsLocalSmb && targetCategory in STORAGE_RECOGNIZE_CATEGORIES) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("识别")) },
                                                                leadingIcon = { Icon(Icons.Rounded.AutoAwesome, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginRecognize(target)
                                                                },
                                                            )
                                                        }
                                                        if (canManage && !targetIsLocalSmb && targetCategory in STORAGE_SCRAPE_CATEGORIES) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("刮削")) },
                                                                leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginScrape(listOf(target))
                                                                },
                                                            )
                                                        }
                                                        if (canManage || targetIsLocalSmb) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("重命名")) },
                                                                leadingIcon = { Icon(Icons.Rounded.Edit, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    if (targetIsLocalSmb) {
                                                                        localRenameTarget = target
                                                                    } else {
                                                                        renameTarget = target
                                                                    }
                                                                },
                                                            )
                                                        }
                                                        if (!targetIsLocalSmb && targetCategory in STORAGE_TRANSFER_CATEGORIES) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("整理")) },
                                                                leadingIcon = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginTransfer(listOf(target))
                                                                },
                                                            )
                                                        }
                                                        if (canManage || targetIsLocalSmb) {
                                                            HorizontalDivider(
                                                                color = colors.fieldBorder,
                                                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 2.dp),
                                                            )
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("删除"), color = Color(0xFFE84855)) },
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
                                                        val batchHasLocalSmb = selectionTargets.any { isLocalSmbReference(it.storage) }
                                                        if (selectionTargets.all { isLocalSmbReference(it.storage) }) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("NAS 为只读来源")) },
                                                                enabled = false,
                                                                onClick = {},
                                                            )
                                                        }
                                                        if (canManage && !batchHasLocalSmb) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("刮削 (%d)", selectionTargets.size)) },
                                                                leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginScrape(selectionTargets)
                                                                },
                                                            )
                                                        }
                                                        if (!batchHasLocalSmb) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("整理 (%d)", selectionTargets.size)) },
                                                                leadingIcon = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    beginTransfer(selectionTargets)
                                                                },
                                                            )
                                                        }
                                                        if (
                                                            canManage &&
                                                            !batchHasLocalSmb &&
                                                            selectionTargets.none { it.type == "dir" } &&
                                                            selectionTargets.all { it.storageItemCategory() in STORAGE_RECOGNIZE_CATEGORIES }
                                                        ) {
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("智能重命名 (%d)", selectionTargets.size)) },
                                                                leadingIcon = { Icon(Icons.Rounded.AutoAwesome, contentDescription = null) },
                                                                onClick = {
                                                                    rowMenuExpanded = false
                                                                    batchRenameTargets = selectionTargets
                                                                },
                                                            )
                                                        }
                                                        if (canManage && !batchHasLocalSmb) {
                                                            HorizontalDivider(
                                                                color = colors.fieldBorder,
                                                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 2.dp),
                                                            )
                                                            DropdownMenuItem(
                                                                text = { Text(strings.text("删除 (%d)", selectionTargets.size), color = Color(0xFFE84855)) },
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

        if (selectMode) {
            val batchHasLocalSmb = selectedItems.any { isLocalSmbReference(it.storage) }
            val canBatchTransfer = selectedItems.isNotEmpty() && !batchHasLocalSmb
            val canBatchDelete = selectedItems.isNotEmpty() && (canManage || selectedItems.all { isLocalSmbReference(it.storage) })
            CinematicPanel(
                padding = 12.dp,
                cornerRadius = 22.dp,
                elevatedBlur = true,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(start = margin, end = margin, bottom = 14.dp + bottomOverlayInset)
                    .fillMaxWidth(),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    NativeAdaptivePill(
                        title = if (allDisplayedSelected) strings.text("取消全选") else strings.text("全选"),
                        selected = allDisplayedSelected,
                        icon = Icons.Rounded.SelectAll,
                        onClick = {
                            selectedKeys = if (allDisplayedSelected) {
                                emptySet()
                            } else {
                                files.map { it.selectionKey() }.toSet()
                            }
                        },
                    )
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        NativeAdaptivePill(
                            title = if (selectedItems.isEmpty()) strings.text("整理") else strings.text("整理 (%d)", selectedItems.size),
                            selected = canBatchTransfer,
                            enabled = canBatchTransfer,
                            icon = Icons.AutoMirrored.Rounded.DriveFileMove,
                            onClick = { beginTransfer(selectedItems) },
                        )
                        NativeAdaptivePill(
                            title = if (selectedItems.isEmpty()) strings.text("删除") else strings.text("删除 (%d)", selectedItems.size),
                            selected = false,
                            enabled = canBatchDelete,
                            icon = Icons.Rounded.Delete,
                            tint = colors.danger,
                            onClick = { beginDelete(selectedItems) },
                        )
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
            initialStorages = storages.filterNot { it.type == LOCAL_SMB_STORAGE_TYPE },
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
            title = { Text(if (target.type == "dir") strings.text("删除文件夹") else strings.text("删除文件")) },
            text = { Text(strings.text("确认删除「%@」吗？此操作无法撤销。", target.name)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        deleteTarget = null
                        scope.launch {
                            if (isLocalSmbReference(target.storage)) {
                                val source = LocalSmbRuntime.sourceByReference(target.storage)
                                if (source == null) {
                                    snackbar?.showSnackbar(strings.text("NAS 配置已删除"))
                                    return@launch
                                }
                                runCatching {
                                    LocalSmbRuntime.delete(source, target.path, target.type == "dir")
                                }.fold(
                                    onSuccess = {
                                        exitSelectionMode()
                                        loadFiles()
                                        snackbar?.showSnackbar(strings.text("已删除「%@」。", target.name))
                                    },
                                    onFailure = { snackbar?.showSnackbar(it.localizedMessage ?: strings.text("删除失败")) },
                                )
                                return@launch
                            }
                            val (ok, message) = repository.deleteStorageItem(target)
                            if (ok) {
                                exitSelectionMode()
                                loadFiles()
                            }
                            snackbar?.showSnackbar(if (ok) strings.text("已删除「%@」。", target.name) else message)
                        }
                    },
                ) {
                    Text(strings.text("删除"), color = Color(0xFFE84855))
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) { Text(strings.text("取消")) }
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
            sourceTitleHint = strings.text("已选 %d 项", targets.size),
            sourcePathHint = strings.text("批量手动整理（%d 项）", targets.size),
            initialStorages = storages.filterNot { it.type == LOCAL_SMB_STORAGE_TYPE },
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
            title = { Text(strings.text("删除选中项目")) },
            text = { Text(strings.text("确认删除选中的 %d 个项目吗？此操作无法撤销。", targets.size)) },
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
                                strings.text("已删除 %d 项。", targets.size)
                            } else {
                                withFileDetail(strings, strings.text("已删除 %d 项，失败 %d 项", targets.size - failed, failed), firstError)
                            }
                            snackbar?.showSnackbar(summary)
                        }
                    },
                ) {
                    Text(strings.text("删除"), color = Color(0xFFE84855))
                }
            },
            dismissButton = {
                TextButton(onClick = { batchDeleteTargets = null }) { Text(strings.text("取消")) }
            },
        )
    }

    offlineRetryTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { offlineRetryTarget = null },
            title = { Text(strings.text("NAS 离线")) },
            text = {
                Text(strings.text("无法连接「%@」，请检查 NAS 电源、局域网和账号密码后重试。", target.name.ifBlank { target.displayHost }))
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        offlineRetryTarget = null
                        scope.launch {
                            val online = LocalSmbRuntime.probe(target)
                            smbOnlineStates[target.reference] = online
                            if (online) {
                                switchStorage(target.reference)
                            } else {
                                snackbar?.showSnackbar(strings.text("仍无法连接 NAS，请检查网络后重试"))
                            }
                        }
                    },
                ) { Text(strings.text("重试")) }
            },
            dismissButton = {
                TextButton(onClick = { offlineRetryTarget = null }) { Text(strings.text("取消")) }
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
        val submitted = message == "已提交服务器"
        AlertDialog(
            onDismissRequest = { submitNotice = null },
            title = { Text(strings.text(if (submitted) "已提交服务器" else "提交结果")) },
            text = {
                Text(
                    if (submitted) {
                        strings.text("任务已提交到服务器，完成后由 MoviePilot 通知。")
                    } else {
                        message
                    },
                )
            },
            confirmButton = {
                TextButton(onClick = { submitNotice = null }) { Text(strings.text("知道了")) }
            },
        )
    }
    if (showSmbEditor || smbEditTarget != null) {
        LocalSmbSourceDialog(
            initial = smbEditTarget,
            onDismiss = {
                showSmbEditor = false
                smbEditTarget = null
            },
            onSaved = { saved ->
                showSmbEditor = false
                smbEditTarget = null
                storageOptionsReady = true
                switchStorage(saved.reference)
                scope.launch {
                    snackbar?.showSnackbar(strings.text("已添加 NAS「%@」", saved.name.ifBlank { saved.displayHost }))
                }
            },
        )
    }

    if (showSmbManager) {
        LocalSmbManagerDialog(
            sources = localSmbSources,
            activeReference = activeStorage,
            onDismiss = { showSmbManager = false },
            onAdd = {
                showSmbManager = false
                smbEditTarget = null
                showSmbEditor = true
            },
            onEdit = { source ->
                showSmbManager = false
                smbEditTarget = source
                showSmbEditor = true
            },
            onSwitch = { source ->
                showSmbManager = false
                switchStorage(source.reference)
            },
            onForgetPassword = { source ->
                LocalSmbRuntime.forgetPassword(source.id)
                scope.launch {
                    snackbar?.showSnackbar(strings.text("已清除「%@」的保存密码", source.name.ifBlank { source.displayHost }))
                }
            },
            onDisconnect = { source ->
                LocalSmbRuntime.disconnect(source.id)
                scope.launch {
                    snackbar?.showSnackbar(strings.text("已断开「%@」", source.name.ifBlank { source.displayHost }))
                }
            },
            onDelete = { source ->
                val wasActive = source.reference == activeStorage
                LocalSmbRuntime.removeSource(source.id)
                if (wasActive) switchStorage(StorageIdentity.resolve(storages, "local"))
                scope.launch {
                    snackbar?.showSnackbar(strings.text("已删除 NAS「%@」", source.name.ifBlank { source.displayHost }))
                }
            },
        )
    }

    if (blurayEnabled) blurayDialogFolder?.let { folder ->
        val dialogStorageRef = StorageIdentity.resolve(storages, folder.storage)
        val dialogIsIso = folder.isBlurayIso()
        val supportsRange = isLocalSmbReference(dialogStorageRef) || dialogStorageRef == "local" ||
            StorageIdentity.find(storages, dialogStorageRef)?.type == "local"
        val canUseNativeMenu = BlurayNative.supportsMenu(dialogIsIso)
        val canReadMainFeature = !dialogIsIso || (canUseNativeMenu && supportsRange)
        val canOpenMenu = canUseNativeMenu && supportsRange
        var blurayDialogBdj by remember(folder, dialogStorageRef) { mutableStateOf<Boolean?>(null) }
        LaunchedEffect(folder, dialogStorageRef, canOpenMenu) {
            if (!canOpenMenu) return@LaunchedEffect
            blurayDialogBdj = withContext(Dispatchers.IO) {
                runCatching {
                    val vfs = openNativeBluRayVfs(folder, dialogStorageRef) ?: return@runCatching false
                    try {
                        hasBdjFiles(vfs)
                    } finally {
                        vfs.close()
                    }
                }.getOrElse { error ->
                    if (error is CancellationException) throw error
                    false
                }
            }
        }
        BlurayDiscDialog(
            repository = repository,
            folder = folder,
            canOpenMenu = canOpenMenu,
            canReadMainFeature = canReadMainFeature,
            supportsRange = supportsRange,
            canUseNativeMenu = canUseNativeMenu,
            bdjDetected = blurayDialogBdj == true,
            bdjChecking = canOpenMenu && blurayDialogBdj == null,
            onDismiss = { blurayDialogFolder = null },
            onPlayMainFeature = {
                blurayDialogFolder = null
                beginBlurayMainFeature(folder)
            },
            onOpenMenu = {
                blurayDialogFolder = null
                blurayMenuTarget = folder
            },
        )
    }

    localRenameTarget?.let { target ->
        val source = LocalSmbRuntime.sourceByReference(target.storage)
        if (source != null) {
            LocalSmbRenameDialog(
                sourceName = source.name.ifBlank { source.displayHost },
                target = target,
                onDismiss = { localRenameTarget = null },
                onRename = { newName ->
                    scope.launch {
                        runCatching {
                            LocalSmbRuntime.rename(source, target.path, newName, target.type == "dir")
                        }.fold(
                            onSuccess = {
                                localRenameTarget = null
                                loadFiles()
                                snackbar?.showSnackbar(strings.text("已重命名为「%@」。", newName))
                            },
                            onFailure = { snackbar?.showSnackbar(it.localizedMessage ?: strings.text("重命名失败")) },
                        )
                    }
                },
            )
        }
    }
}
/** 方案 B：当前目录含 BDMV 时出现的蓝光光碟卡片。 */
@Composable
private fun BlurayDiscBanner(
    folderName: String,
    busy: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    CinematicPanel(
        padding = 12.dp,
        cornerRadius = 20.dp,
        showsShadow = false,
        borderColor = colors.accent.copy(alpha = 0.55f),
        modifier = modifier
            .fillMaxWidth()
            .clickable(enabled = !busy, onClick = onClick),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                Icons.Rounded.Album,
                contentDescription = strings.text("蓝光原盘"),
                tint = colors.accent,
                modifier = Modifier.size(30.dp),
            )
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = folderName,
                    color = colors.textPrimary,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = strings.text(if (busy) "正在查找蓝光主文件…" else "检测到蓝光"),
                    color = if (busy) colors.accent else colors.textMuted,
                    fontSize = 12.sp,
                )
            }
            Text(
                text = strings.text(if (busy) "请稍候" else "播放蓝光"),
                color = colors.accent,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
            )
        }
    }
}

/** 蓝光识别弹窗：按文件夹名交给 MoviePilot 识别，展示海报与简介后选择播放方式。 */
@Composable
private fun BlurayDiscDialog(
    repository: MoviePilotRepository,
    folder: StorageFileDto,
    canOpenMenu: Boolean,
    canReadMainFeature: Boolean,
    supportsRange: Boolean,
    canUseNativeMenu: Boolean,
    bdjDetected: Boolean,
    bdjChecking: Boolean,
    onDismiss: () -> Unit,
    onPlayMainFeature: () -> Unit,
    onOpenMenu: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    var recognition by remember(folder.path) { mutableStateOf<RecognizeResultDto?>(null) }
    var recognizing by remember(folder.path) { mutableStateOf(true) }

    LaunchedEffect(folder.path) {
        recognizing = true
        val cleanName = folder.name
            .replace(Regex("\\.(iso|m2ts|mkv|mp4)$", RegexOption.IGNORE_CASE), "")
            .replace('[', ' ')
            .replace(']', ' ')
            .replace('【', ' ')
            .replace('】', ' ')
            .replace(Regex("[._]"), " ")
            .trim()
        recognition = repository.recognizeMediaTitle(cleanName)
        recognizing = false
    }

    val title = recognition?.recognizedTitle?.takeIf { it.isNotBlank() }
        ?: recognition?.cnName?.takeIf { it.isNotBlank() }
        ?: folder.name
    val meta = listOfNotNull(
        recognition?.year?.takeIf { it.isNotBlank() },
        recognition?.type?.takeIf { it.isNotBlank() }?.let { type ->
            storageMediaTypeKey(type)?.let { strings.text(it) } ?: type
        },
        recognition?.voteAverage?.takeIf { it > 0.0 }?.let {
            strings.text("%@ 分", "%.1f".format(Locale.ROOT, it))
        },
    ).joinToString(" · ")

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(strings.text("蓝光原盘")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box(
                        modifier = Modifier
                            .size(width = 78.dp, height = 108.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.chipFill),
                        contentAlignment = Alignment.Center,
                    ) {
                        val poster = recognition?.posterPath
                        if (!poster.isNullOrBlank()) {
                            AsyncImage(
                                model = poster,
                                contentDescription = null,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Icon(
                                Icons.Rounded.Album,
                                contentDescription = null,
                                tint = colors.textMuted,
                                modifier = Modifier.size(32.dp),
                            )
                        }
                    }
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = title,
                            color = colors.textPrimary,
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (meta.isNotBlank()) {
                            Text(meta, color = colors.textMuted, fontSize = 12.sp)
                        }
                        Text(
                            text = strings.text(
                                if (folder.type != "dir") "蓝光 ISO 镜像" else "蓝光原盘 · 检测到 BDMV",
                            ),
                            color = colors.accent,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        val playbackHint = when {
                            !canReadMainFeature && !supportsRange -> strings.text("当前存储不支持 ISO 随机读取")
                            !canReadMainFeature -> strings.text("当前设备架构无法读取 ISO 镜像")
                            !canUseNativeMenu -> strings.text("当前设备架构不支持蓝光菜单，可直接播放正片")
                            bdjDetected -> strings.text("BD-J 交互式光盘 · 请直接播放正片")
                            else -> null
                        }
                        if (playbackHint != null) {
                            Text(
                                text = playbackHint,
                                color = colors.textMuted,
                                fontSize = 11.sp,
                            )
                        }
                    }
                }
                if (recognizing) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(14.dp))
                        Text(strings.text("正在识别影片信息…"), color = colors.textMuted, fontSize = 12.sp)
                    }
                } else {
                    val overview = recognition?.overview.orEmpty()
                    Text(
                        text = overview.ifBlank { strings.text("未识别到简介。") },
                        color = colors.textSecondary,
                        fontSize = 13.sp,
                        maxLines = 5,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        },
        confirmButton = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                // 普通盘提供蓝光导航；BD-J 盘没有可导航菜单，只保留直接播放正片。
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (canOpenMenu && !bdjDetected) {
                        OutlinedButton(
                            onClick = onOpenMenu,
                            enabled = !bdjChecking,
                            shape = CircleShape,
                            modifier = Modifier.weight(1f),
                        ) {
                            if (bdjChecking) {
                                CircularProgressIndicator(
                                    color = colors.accent,
                                    strokeWidth = 1.8.dp,
                                    modifier = Modifier.size(14.dp),
                                )
                            } else {
                                Text(strings.text("进入蓝光菜单"), fontSize = 12.sp, maxLines = 1)
                            }
                        }
                    }
                    if (canReadMainFeature) Button(
                        onClick = onPlayMainFeature,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = colors.accent,
                            contentColor = colors.primaryButtonFg,
                        ),
                        shape = CircleShape,
                        modifier = Modifier.weight(1f),
                    ) {
                        Text(
                            strings.text("直接播放正片"),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Bold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                TextButton(onClick = onDismiss, modifier = Modifier.fillMaxWidth()) {
                    Text(strings.text("取消"))
                }
            }
        },
    )
}

/** 本机 NAS 普通重命名弹窗：只改名，不调用智能重命名。 */
@Composable
private fun LocalSmbRenameDialog(
    sourceName: String,
    target: StorageFileDto,
    onDismiss: () -> Unit,
    onRename: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    var name by remember(target.path) { mutableStateOf(target.name) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (target.type == "dir") strings.text("重命名文件夹") else strings.text("重命名文件")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("$sourceName · ${target.path}", color = colors.textMuted, fontSize = 12.sp)
                NativeFormInputRow(
                    label = strings.text("新名称"),
                    value = name,
                    onValueChange = { name = it },
                    placeholder = strings.text("输入新名称"),
                )
            }
        },
        confirmButton = {
            TextButton(
                enabled = name.trim().isNotEmpty() && name.trim() != target.name,
                onClick = { onRename(name.trim()) },
            ) { Text(strings.text("重命名")) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(strings.text("取消")) }
        },
    )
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
    val strings = rememberMoviePilotStrings()
    val busy = state is StorageRecognizeState.Loading
    var overviewExpanded by remember(state) { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text(strings.text("识别媒体信息")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                when (state) {
                    is StorageRecognizeState.Loading -> {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                            Text(strings.text("正在识别「%@」…", state.file.name), fontSize = 13.sp)
                        }
                    }

                    is StorageRecognizeState.Failure -> {
                        Text(state.file.name, color = colors.textMuted, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(state.message, color = colors.danger, fontSize = 13.sp)
                    }

                    is StorageRecognizeState.Success -> {
                        val result = state.result
                        val rawType = result.type.ifBlank { result.category }
                        val typeLabel = storageMediaTypeKey(rawType)?.let { strings.text(it) } ?: rawType.trim()
                        val categoryLabel = result.category.takeIf { it.isNotBlank() }?.let { category ->
                            storageMediaTypeKey(category)?.let { strings.text(it) } ?: category
                        } ?: typeLabel
                        Text(
                            text = state.file.name,
                            color = colors.textMuted,
                            fontSize = 12.sp,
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
                                    contentDescription = strings.text("海报"),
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
                                Text(strings.text("简介"), color = colors.textMuted, fontSize = 12.sp)
                                TextButton(
                                    onClick = { overviewExpanded = !overviewExpanded },
                                    contentPadding = PaddingValues(horizontal = 4.dp),
                                    modifier = Modifier.height(26.dp),
                                ) {
                                    Text(
                                        text = if (overviewExpanded) strings.text("收起") else strings.text("展开"),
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
                TextButton(onClick = onRetry) { Text(strings.text("重试")) }
            } else if (!busy) {
                TextButton(onClick = onDismiss) { Text(strings.text("关闭")) }
            }
        },
        dismissButton = if (state is StorageRecognizeState.Failure) {
            { TextButton(onClick = onDismiss) { Text(strings.text("关闭")) } }
        } else null,
    )
}

/** 显示固定字段标签与服务端识别到的原始值。 */
@Composable
private fun StorageRecognizeInfoRow(label: String, value: String) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(strings.text(label), color = colors.textMuted, fontSize = 12.sp, modifier = Modifier.width(58.dp))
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

/** 将服务端中英文媒体类型归一为可查找译文的稳定键。 */
private fun storageMediaTypeKey(raw: String): String? {
    val value = raw.trim()
    return when (value.lowercase()) {
        "movie", "film", "电影" -> "电影"
        "tv", "series", "电视剧", "剧集" -> "电视剧"
        "anime", "animation", "动漫", "动画" -> "动漫"
        "music", "音乐" -> "音乐"
        "variety", "综艺" -> "综艺"
        "documentary", "纪录片" -> "纪录片"
        else -> null
    }
}

/** 新建文件夹弹窗：提交目录文件项与名称，成功后由文件管理页刷新当前目录。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NewFolderDialog(
    repository: MoviePilotRepository,
    directory: StorageFileDto,
    onDismiss: () -> Unit,
    onCompleted: (String) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    NativeGlassSheet(onDismissRequest = { if (!busy) onDismiss() }) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(strings.text("新建文件夹"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                TextButton(enabled = !busy, onClick = onDismiss) { Text(strings.text("取消"), color = colors.textSecondary) }
            }
            NativeFormSection {
                NativeFormInputRow(
                    label = strings.text("文件夹名称"),
                    value = name,
                    onValueChange = {
                        name = it
                        error = null
                    },
                    placeholder = strings.text("输入目录名"),
                    errorText = error,
                    enabled = !busy,
                )
            }
            Button(
                enabled = !busy && name.trim().isNotEmpty(),
                onClick = {
                    val clean = name.trim()
                    scope.launch {
                        busy = true
                        val (ok, message) = repository.createStorageFolder(directory, clean)
                        busy = false
                        if (ok) {
                            onCompleted(strings.text("已创建文件夹「%@」。", clean))
                        } else {
                            error = message.ifBlank { strings.text("创建文件夹失败，请检查权限或路径。") }
                        }
                    }
                },
                colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                modifier = Modifier.fillMaxWidth().height(46.dp),
            ) {
                Text(if (busy) strings.text("创建中…") else strings.text("创建"), fontWeight = FontWeight.SemiBold)
            }
        }
    }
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
    val strings = rememberMoviePilotStrings()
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
                Text(strings.text("重命名"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                TextButton(enabled = !busy, onClick = onDismiss) { Text(strings.text("关闭")) }
            }

            Text(
                text = target.path,
                color = colors.textMuted,
                fontSize = 12.sp,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )

            NativeFormSection {
                NativeFormInputRow(
                    label = if (isDirectory) strings.text("新目录名称") else strings.text("新文件名"),
                    value = name,
                    onValueChange = {
                        name = it
                        error = null
                        statusMessage = null
                    },
                    placeholder = strings.text("输入新名称"),
                    enabled = !busy,
                )
            }

            if (isDirectory) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(strings.text("递归智能重命名目录内媒体"), color = colors.textPrimary, fontSize = 14.sp)
                        Text(
                            strings.text("按当前命名规则同步识别并重命名目录内音视频与字幕文件"),
                            color = colors.textMuted,
                            fontSize = 12.sp,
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
                                strings.text("已填充推荐名称：%@", recommended)
                            } else {
                                statusIsError = true
                                message
                            }
                            statusMessage = resultMessage
                            Toast.makeText(context, resultMessage, Toast.LENGTH_LONG).show()
                        } catch (t: Throwable) {
                            statusIsError = true
                            val failure = strings.text("智能识别失败：%@", t.localizedMessage ?: strings.text("未知错误"))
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
                Text(if (recommending) strings.text("正在智能识别命名…") else strings.text("智能识别推荐名称"))
            }

            if (busy && recursive && isDirectory) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    LinearProgressIndicator(
                        progress = { ((renameProgressPercent ?: 0f) / 100f).coerceIn(0f, 1f) },
                        color = colors.accent,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(
                        text = renameProgressText ?: strings.text("正在准备批量重命名…"),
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
                    Text(strings.text("取消"))
                }
                Button(
                    enabled = !busy && name.trim().isNotEmpty(),
                    onClick = {
                        val clean = name.trim()
                        if (clean.isEmpty()) {
                            error = strings.text("新名称不能为空")
                            return@Button
                        }
                        if (clean.contains('/') || clean.contains('\\')) {
                            error = strings.text("名称不能包含路径分隔符")
                            return@Button
                        }
                        scope.launch {
                            busy = true
                            error = null
                            renameProgressPercent = null
                            renameProgressText = null
                            var progressJob: Job? = null
                            if (recursive && isDirectory) {
                                renameProgressText = strings.text("正在准备批量重命名…")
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
                            if (ok) {
                                onCompleted(strings.text("已重命名为「%@」。", clean))
                            } else {
                                error = message.ifBlank { strings.text("重命名失败。") }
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
                    Text(if (busy) strings.text("提交中…") else strings.text("确认"))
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
    val strings = rememberMoviePilotStrings()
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
                Text(strings.text("批量智能重命名"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                TextButton(enabled = !busy, onClick = onDismiss) { Text(strings.text("关闭")) }
            }
            Text(strings.text("已选 %d 个文件", targets.size), color = colors.textMuted, fontSize = 12.sp)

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
                                contentDescription = strings.text("识别成功"),
                                tint = colors.success,
                                modifier = Modifier.size(24.dp),
                            )
                            BatchRenameItemState.FAILURE -> IconButton(
                                enabled = !busy,
                                onClick = { recognizeRows(listOf(index)) },
                            ) {
                                Icon(
                                    Icons.Rounded.Cancel,
                                    contentDescription = strings.text("重新识别"),
                                    tint = colors.danger,
                                    modifier = Modifier.size(24.dp),
                                )
                            }
                            BatchRenameItemState.IDLE -> Icon(
                                Icons.Rounded.RadioButtonUnchecked,
                                contentDescription = strings.text("待识别"),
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
                        NativeFormSection {
                            NativeFormInputRow(
                                label = strings.text("新文件名"),
                                value = row.newName,
                                onValueChange = { value ->
                                    updateRow(index) { it.copy(newName = value) }
                                    error = null
                                },
                                placeholder = strings.text("输入新名称"),
                                enabled = !busy && row.state != BatchRenameItemState.RECOGNIZING,
                            )
                        }
                        if (row.state == BatchRenameItemState.FAILURE) {
                            Text(
                                text = strings.text("未识别到媒体信息 · 点击左侧叉重新识别"),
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
                        busy -> strings.text("正在智能识别…")
                        failedIndices.isNotEmpty() -> strings.text("重新智能识别（仅失败 %d 项）", failedIndices.size)
                        else -> strings.text("智能识别推荐命名")
                    },
                )
            }
            Text(
                text = strings.text("成功项不会重复识别；失败项可单独点左侧叉重试。"),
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
                    Text(strings.text("取消"))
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
                                    strings.text("已重命名 %d 项。", success)
                                } else {
                                    withFileDetail(strings, strings.text("已重命名 %d 项，失败 %d 项", success, failed), firstError)
                                }
                                onCompleted(summary)
                            } else {
                                error = firstError ?: strings.text("重命名失败")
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
                    Text(if (busy) strings.text("提交中…") else strings.text("确认重命名 (%d)", submittable.size))
                }
            }
            Spacer(Modifier.height(6.dp))
        }
    }
}

/** 存储下拉项：保持 `/storage/options` 原始名称，仅以勾选标识当前存储；离线项置灰提示。 */
@Composable
private fun StorageDropdownOption(
    storage: StorageConfigDto,
    selected: Boolean,
    onClick: () -> Unit,
    offline: Boolean = false,
    displayName: String = storage.name.ifBlank { storage.type },
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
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
                text = if (offline) strings.text("%@ · 离线", displayName) else displayName,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    offline -> colors.textMuted
                    selected -> colors.accent
                    else -> colors.textPrimary
                },
            )
        },
        trailingIcon = when {
            selected -> {
                {
                    Icon(
                        Icons.Rounded.Check,
                        contentDescription = strings.text("当前存储"),
                        tint = colors.accent,
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
            offline -> {
                {
                    Icon(
                        Icons.Rounded.Refresh,
                        contentDescription = strings.text("离线，点击重试"),
                        tint = colors.textMuted,
                        modifier = Modifier.size(16.dp),
                    )
                }
            }
            else -> null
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
    val strings = rememberMoviePilotStrings()
    DropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        Text(
            text = strings.text("排列顺序"),
            color = colors.textMuted,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp),
        )
        FileSortMode.entries.forEach { mode ->
            val selected = mode == sortMode
            DropdownMenuItem(
                text = {
                    Text(
                        text = strings.text(mode.label),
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
            text = strings.text("项目筛选"),
            color = colors.textMuted,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp),
        )
        FileFilterMode.entries.forEach { filter ->
            val selected = filter == filterMode
            DropdownMenuItem(
                text = {
                    Text(
                        text = strings.text(filter.label),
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

/** 拼接当前语言的目录标签以及文件系统返回的元信息。 */
private fun formatStorageItemMeta(file: StorageFileDto, folderLabel: String): String {
    val modified = formatFileModifyTime(file.modifyTime)
    if (file.type == "dir") {
        return listOfNotNull(folderLabel, modified).joinToString(" · ")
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

/** 普通输入匹配名称子串，通配符匹配整名，只回退到最近一个星号。 */
internal fun matchesDirectoryName(name: String, query: String): Boolean {
    if (query.isEmpty()) return true
    if ('*' !in query && '?' !in query) return name.contains(query, ignoreCase = true)
    var i = 0
    var j = 0
    var star = -1
    var restart = 0
    while (i < name.length) {
        when {
            query.getOrNull(j) == '*' -> {
                star = j++
                restart = i
            }
            j < query.length && (query[j] == '?' || query[j].equals(name[i], ignoreCase = true)) -> {
                i++
                j++
            }
            star >= 0 -> {
                i = ++restart
                j = star + 1
            }
            else -> return false
        }
    }
    return (j until query.length).all { query[it] == '*' }
}

/** 本机 SMB 和服务端均返回完整目录，先按类型及名称过滤再进行自然排序。 */
private fun sortAndFilterStorageFiles(
    files: List<StorageFileDto>,
    sortMode: FileSortMode,
    filterMode: FileFilterMode,
    query: String,
): List<StorageFileDto> {
    val filtered = files.filter { file ->
        val matchesType = when (filterMode) {
            FileFilterMode.ALL -> true
            FileFilterMode.DIRS -> file.type == "dir"
            FileFilterMode.FILES -> file.type != "dir"
        }
        matchesType && matchesDirectoryName(file.name, query)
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
    val isLite by repository.liteEdition.collectAsState()
    val strings = rememberMoviePilotStrings()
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
            feedbackText = strings.text("存储选项加载失败，请关闭后重试。")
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

    /** 显示实例名称，只翻译内置存储的回退名称。 */
    fun localizedStorageLabel(raw: String): String =
        StorageIdentity.find(storages, raw)?.name ?: storageFallbackKey(raw)?.let { strings.text(it) } ?: raw

    val storageNames = remember(storages, targetStorage) { (storages.map { it.reference } + targetStorage).distinct() }

    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(strings.text(if (historyLogId != null) "重新整理" else "手动整理"), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            CinematicPanel(padding = 12.dp, showsShadow = false) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(sourceTitleHint, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        NativeEntityLogo("storage", StorageIdentity.find(storages, sourceStorage)?.type ?: sourceStorage, size = 16.dp, cornerRadius = 4.dp)
                        Text("${localizedStorageLabel(sourceStorage)} · $sourcePathHint", color = colors.textMuted, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    if (matchedHistoryCount > 0) {
                        NativeAdaptiveBadge(strings.text("检测到 %d 条已成功的整理历史", matchedHistoryCount), tint = colors.warning)
                    }
                }
            }

            // 1. 目标存储与路径（带 SMB / 115 / 阿里云盘 / Rclone / 本地 品牌图标）
            Text(strings.text("目标存储"), color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                storageNames.forEach { st ->
                    NativeAdaptivePill(
                        title = localizedStorageLabel(st),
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
                            title = "${dir.name} · ${localizedStorageLabel(dir.libraryStorage)}",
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
            NativeFormSection(
                footer = matchedTargetHint?.let { strings.text("已自动匹配目录：%@", it) },
            ) {
                NativeFormInputRow(
                    label = strings.text("目标路径"),
                    value = targetPath,
                    onValueChange = { targetPath = it },
                    placeholder = strings.text("留空按目录规则自动匹配"),
                    monospace = true,
                )
            }

            // 2. 整理方式
            Text(strings.text("整理方式"), color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(
                    "" to "自动",
                    "link" to "硬链接",
                    "softlink" to "软链接",
                    "copy" to "复制",
                    "move" to "移动",
                    "rclone_copy" to "Rclone 复制",
                    "rclone_move" to "Rclone 移动",
                ).filterNot { isLite && it.first.startsWith("rclone_") }
                    .filter { (mode, _) -> mode !in setOf("link", "softlink", "reflink") || StorageIdentity.allowsLinks(storages, sourceStorage, targetStorage) }.forEach { (k, lbl) ->
                    NativeAdaptivePill(strings.text(lbl), selected = transferType == k, onClick = { transferType = k })
                }
            }

            // 3. 媒体识别与指定
            HorizontalDivider(color = colors.divider)
            Text(strings.text("媒体识别"), color = colors.textSecondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf("" to "自动识别", "电影" to "电影", "电视剧" to "电视剧", "音乐" to "音乐").filter { repository.allowsMediaType(it.first) }.forEach { (k, lbl) ->
                    NativeAdaptivePill(strings.text(lbl), selected = mediaType == k, onClick = { mediaType = k })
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
                        title = strings.text(lbl),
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
            NativeFormSection(
                footer = selectedMediaTitle?.let { strings.text("已指定媒体：%@", it) },
            ) {
                NativeFormInputRow(
                    label = strings.text("指定媒体 ID"),
                    value = mediaId,
                    onValueChange = { mediaId = it },
                    placeholder = strings.text("TMDB / 豆瓣 / Bangumi / MusicBrainz ID"),
                    monospace = true,
                    trailing = {
                        NativeAdaptivePill(
                            title = strings.text("搜片"),
                            selected = showMediaSearch,
                            icon = Icons.Rounded.Search,
                            onClick = { showMediaSearch = !showMediaSearch },
                        )
                    },
                )
            }
            if (showMediaSearch) {
                CinematicPanel(padding = 12.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            NativeFormSearchBar(
                                value = mediaSearchQuery,
                                onValueChange = { mediaSearchQuery = it },
                                placeholder = strings.text("搜索片名匹配 ID"),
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
                            ) { Text(strings.text("搜索"), fontWeight = FontWeight.Bold) }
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
                                    NativeAdaptiveBadge(
                                        storageMediaTypeKey(m.type)?.let { strings.text(it) } ?: m.type.ifBlank { m.source },
                                        tint = colors.accent,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 电视剧专属参数
            if (mediaType == "电视剧" || mediaType.isBlank()) {
                NativeFormSection(title = strings.text("剧集识别参数（可选）")) {
                    NativeFormInputRow(label = strings.text("指定季号"), value = seasonText, onValueChange = { seasonText = it.filter(Char::isDigit) }, placeholder = strings.text("如 1"), monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = strings.text("指定集数"), value = episodeDetail, onValueChange = { episodeDetail = it }, placeholder = strings.text("如 1-12"), monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = strings.text("集数偏移"), value = episodeOffset, onValueChange = { episodeOffset = it }, placeholder = strings.text("如 EP-12"), monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = strings.text("Part 分段"), value = episodePart, onValueChange = { episodePart = it }, placeholder = strings.text("如 part1"), monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = strings.text("自定义集数格式"), value = episodeFormat, onValueChange = { episodeFormat = it }, placeholder = strings.text("可选正则或模板"), monospace = true)
                    NativeFormDivider()
                    NativeFormInputRow(label = strings.text("剧集组 ID"), value = episodeGroup, onValueChange = { episodeGroup = it }, placeholder = strings.text("TMDB 剧集组 ID"), monospace = true)
                }
            }

            // 音乐专属参数
            if (musicFeatureEnabled && mediaType == "音乐") {
                Text(strings.text("音乐整理模式"), color = colors.textSecondary, fontSize = 12.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf("" to "自动", "album" to "专辑", "recording" to "单曲").forEach { (k, lbl) ->
                        NativeAdaptivePill(strings.text(lbl), selected = musicType == k, onClick = { musicType = k })
                    }
                }
                if (musicType == "album") {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf(
                            "strict" to "严格校验",
                            "ignore_duration" to "忽略时长",
                            "sequential" to "按路径顺序",
                        ).forEach { (k, lbl) ->
                            NativeAdaptivePill(strings.text(lbl), selected = musicTrackMatch == k, onClick = { musicTrackMatch = k })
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
                Text(strings.text("更多高级参数（刮削 / 分类子目录 / 历史策略）"), color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Icon(if (showAdvanced) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, contentDescription = null, tint = colors.textSecondary)
            }
            if (showAdvanced) {
                CinematicPanel(padding = 14.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        TriStateRow(strings.text("刮削元数据"), scrapeChoice) { scrapeChoice = it }
                        TriStateRow(strings.text("按类型分类子目录"), typeFolderChoice) { typeFolderChoice = it }
                        TriStateRow(strings.text("按二级分类子目录"), categoryFolderChoice) { categoryFolderChoice = it }
                        NativeFormDivider(startIndent = 0.dp, endIndent = 0.dp)
                        NativeFormInputRow(
                            label = strings.text("最低文件大小阈值 (MiB)"),
                            value = minFilesizeText,
                            onValueChange = { minFilesizeText = it.filter(Char::isDigit) },
                            placeholder = strings.text("0 不限制"),
                            monospace = true,
                        )
                        NativeFormDivider(startIndent = 0.dp, endIndent = 0.dp)
                        NativeFormToggleRow(label = strings.text("跳过已成功整理文件"), checked = skipSuccess, onCheckedChange = { skipSuccess = it })
                        if (!skipSuccess) {
                            NativeFormDivider(startIndent = 0.dp, endIndent = 0.dp)
                            NativeFormToggleRow(label = strings.text("覆盖历史记录重新整理"), checked = reorganize, onCheckedChange = { reorganize = it })
                        }
                        NativeFormDivider(startIndent = 0.dp, endIndent = 0.dp)
                        NativeFormToggleRow(label = strings.text("提交至后台异步执行"), checked = runInBackground, onCheckedChange = { runInBackground = it })
                        if (historyLogId != null) {
                            NativeFormDivider(startIndent = 0.dp, endIndent = 0.dp)
                            NativeFormToggleRow(
                                label = strings.text("复用历史识别信息"),
                                checked = fromHistory,
                                onCheckedChange = { fromHistory = it },
                            )
                        }
                    }
                }
            }

            // 预览结果列表
            if (previewItems.isNotEmpty()) {
                CinematicPanel(padding = 12.dp, showsShadow = false) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(strings.text("整理预览（%d 项）", previewItems.size), color = colors.accent, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                        previewItems.take(8).forEach { pv ->
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(pv.title.ifBlank { pv.src.substringAfterLast('/').ifBlank { strings.text("媒体项") } }, color = colors.textPrimary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (pv.dest.isNotBlank()) {
                                    Text("→ ${pv.dest}", color = colors.success, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                }
                                if (pv.success == false || pv.status in setOf("failed", "error") || pv.dest.isBlank()) {
                                    val details = pv.message.ifBlank { strings.text("预览失败") }
                                    Text(details, color = colors.warning, fontSize = 12.sp)
                                }
                            }
                        }
                    }
                }
            }

            feedbackText?.let { fb ->
                Text(fb, color = if (feedbackIsError) colors.danger else colors.success, fontSize = 12.sp)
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
                                feedbackText = msg.ifBlank {
                                    strings.text(if (ok) "未生成可预览的整理项。" else "预览失败")
                                }
                            }
                            isPreviewing = false
                        }
                    },
                    shape = CircleShape,
                    modifier = Modifier.weight(1f).height(48.dp),
                ) {
                    Icon(Icons.Rounded.Preview, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(strings.text(if (isPreviewing) "预览中…" else "预览整理"), fontWeight = FontWeight.SemiBold)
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
                                onCompleted(msg.ifBlank { strings.text("已提交服务器") })
                            } else {
                                feedbackIsError = true
                                feedbackText = msg.ifBlank { strings.text("整理请求失败，请重试") }
                            }
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.primaryButtonFg),
                    shape = CircleShape,
                    modifier = Modifier.weight(1.2f).height(48.dp),
                ) {
                    Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    val action = if (runInBackground) "添加到整理队列" else "开始整理"
                    Text(strings.text(if (isSubmitting) "提交中…" else action), fontWeight = FontWeight.Bold)
                }
            }
            Spacer(Modifier.height(18.dp))
        }
    }
}

/** 在左侧显示参数名，右侧提供继承和两种显式状态。 */
@Composable
private fun TriStateRow(label: String, value: Boolean?, onChange: (Boolean?) -> Unit) {
    val strings = rememberMoviePilotStrings()
    val colors = LocalMoviePilotColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = colors.textPrimary, fontSize = 14.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            NativeAdaptivePill(strings.text("自动"), selected = value == null, onClick = { onChange(null) })
            NativeAdaptivePill(strings.text("开启"), selected = value == true, onClick = { onChange(true) })
            NativeAdaptivePill(strings.text("关闭"), selected = value == false, onClick = { onChange(false) })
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
    onOpenMedia: ((MediaCardItem) -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val strings = rememberMoviePilotStrings()
    val context = LocalContext.current
    val bottomOverlayInset = LocalBottomOverlayInset.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val scope = rememberCoroutineScope()
    val snackbar = LocalSnackbarHostState.current
    val expandedPathIds = remember { mutableStateMapOf<Int, Boolean>() }
    val removingQueuePaths = remember { mutableStateMapOf<String, Boolean>() }

    fun copyPathToClipboard(label: String, text: String) {
        if (text.isBlank()) return
        runCatching {
            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            cm?.setPrimaryClip(ClipData.newPlainText("transfer_path", text))
        }
        scope.launch {
            snackbar?.showSnackbar("${strings.text("已复制")} $label")
        }
    }
    val listState = rememberLazyListState()
    var search by rememberSaveable { mutableStateOf(initialSearch) }
    var statusFilter by rememberSaveable { mutableStateOf("全部") }
    val auth = repository.session.collectAsState().value as? SessionState.Authenticated
    val query = search.trim() to statusFilter
    var displayedQuery by remember(auth) { mutableStateOf<Pair<String, String>?>(null) }
    var totalCount by remember(auth) { mutableStateOf(0) }
    var records by remember(auth) { mutableStateOf<List<TransferHistoryDto>>(emptyList()) }
    var nextPage by remember(auth) { mutableStateOf(1) }
    var hasMore by remember(auth) { mutableStateOf(false) }
    var historyGeneration by remember(auth) { mutableStateOf(0L) }
    var firstPageError by remember(auth) { mutableStateOf(false) }
    var laterPageError by remember(auth) { mutableStateOf(false) }
    var loadingPage by remember(auth) { mutableStateOf(false) }
    var storages by remember { mutableStateOf<List<StorageConfigDto>>(emptyList()) }
    var queueItems by remember(auth) { mutableStateOf<List<TransferQueueItemDto>>(emptyList()) }
    var queueReadFailed by remember(auth) { mutableStateOf(false) }
    var queueAttempt by remember(auth) { mutableStateOf(0) }
    var showQueueSheet by remember(auth) { mutableStateOf(false) }
    var isLoading by remember { mutableStateOf(true) }
    var isLoadingQueue by remember(auth) { mutableStateOf(false) }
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
                snackbar?.showSnackbar(strings.text("无法加载存储选项，请稍后重试"))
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
                        fileName = resolved.fileName,
                        isoHint = com.moviepilot.media.bluray.isIsoTarget(resolved.strmUrl),
                        probeDisc = resolved.strmUrl != null,
                        tempFilePath = resolved.tempFilePath,
                    ),
                )
            } else {
                snackbar?.showSnackbar(strings.text("无法从目标存储拉取「%@」，请检查文件是否存在", fileName))
            }
        }
    }

    /** 查询、刷新、删除和换账号均校验归属，迟到的旧页不能写回。 */
    suspend fun loadHistory(reset: Boolean) {
        val owner = auth ?: return
        if (!reset && (loadingPage || isLoading || !hasMore)) return
        val requested = search.trim() to statusFilter
        val page = if (reset) 1 else nextPage
        if (reset) historyGeneration++
        val generation = historyGeneration
        val status = when (requested.second) {
            "成功" -> true
            "失败" -> false
            else -> null
        }
        val current = {
            generation == historyGeneration && repository.session.value === owner &&
                requested == (search.trim() to statusFilter)
        }
        if (reset) {
            isLoading = true
            firstPageError = false
        }
        loadingPage = !reset
        laterPageError = false
        try {
            val (total, fetched) = repository.fetchTransferHistory(
                search = requested.first, page = page, count = 30, status = status, expectedSession = owner,
            )
            currentCoroutineContext().ensureActive()
            if (!current()) return
            records = if (reset) fetched.distinctBy { it.id } else (records + fetched).distinctBy { it.id }
            displayedQuery = requested
            totalCount = total
            nextPage = page + 1
            hasMore = fetched.isNotEmpty() && page * 30 < total
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            if (current() && reset) firstPageError = true
            if (current() && !reset) laterPageError = true
        } finally {
            if (current()) {
                loadingPage = false
                isLoading = false
                isRefreshing = false
            }
        }
    }

    /** 与整理完成和下拉刷新共用第一页读取。 */
    suspend fun reloadHistory() = loadHistory(reset = true)

    LaunchedEffect(auth, query) {
        if (auth == null) {
            isLoading = false
            return@LaunchedEffect
        }
        if (displayedQuery != query) {
            isLoading = true
            firstPageError = false
            laterPageError = false
        }
        if (query.first.isNotEmpty()) delay(250)
        reloadHistory()
    }

    LaunchedEffect(Unit) { storages = repository.fetchStorages() }

    LaunchedEffect(auth, showQueueSheet, queueAttempt) {
        val owner = auth ?: return@LaunchedEffect
        if (!showQueueSheet) return@LaunchedEffect
        isLoadingQueue = true
        queueReadFailed = false
        try {
            queueItems = repository.fetchTransferQueue(owner)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            queueReadFailed = true
        } finally {
            isLoadingQueue = false
        }
    }

    val statusKeys = listOf("全部", "成功", "失败")
    val visible = if (displayedQuery == query) records else emptyList()
    val canLoadMore = displayedQuery == query && hasMore && !firstPageError

    ExpressiveTintedScaffold(
        title = if (displayedQuery == query && totalCount > 0) {
            strings.text("整理历史 (%d)", totalCount)
        } else {
            strings.text("整理历史")
        },
        onBack = onBack,
        actions = {
            ExpressiveHeaderActionButton(
                icon = Icons.Rounded.Inbox,
                contentDescription = strings.text("整理队列"),
                onClick = {
                    isLoadingQueue = true
                    showQueueSheet = true
                },
            )
        },
        headerExtra = {
            ExpressivePillTabRow(
                tabs = statusKeys.map { strings.text(it) },
                selectedIndex = statusKeys.indexOf(statusFilter).coerceAtLeast(0),
                onSelect = { idx -> statusFilter = statusKeys[idx] },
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
                        if (search.isEmpty()) Text(strings.text("搜索片名或路径"), color = colors.textMuted, fontSize = 14.sp)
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
                if (isLoading && visible.isEmpty()) {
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
                        if (visible.isEmpty() && !firstPageError) {
                            item {
                                CinematicPanel(padding = 28.dp, showsShadow = false) {
                                    Column(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(36.dp))
                                        Text(strings.text("暂无匹配的整理记录"), color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                                        Text(strings.text("完成自动或手动识别刮削整理后，历史记录将汇总于此。"), color = colors.textSecondary, fontSize = 12.sp, textAlign = TextAlign.Center)
                                    }
                                }
                            }
                        }
                        items(visible, key = { it.id }) { rec ->
                        var rowMenuOpen by remember { mutableStateOf(false) }
                        val isPathExpanded = expandedPathIds[rec.id] == true
                        val destPlayableKind = remember(rec.status, rec.dest) {
                            if (rec.status && rec.dest.isNotBlank()) RustCoreBridge.detectMediaKind(rec.dest, false) else null
                        }
                        val canPlayDest = destPlayableKind != null && onPlayMedia != null &&
                            (repository.session.value as? SessionState.Authenticated)?.permissions?.library == true
                        val isDownloadingThis = downloadingRecordId == rec.id
                        CinematicPanel(
                            padding = 14.dp,
                            cornerRadius = 22.dp,
                            showsShadow = false,
                            modifier = Modifier.clickable { expandedPathIds[rec.id] = !isPathExpanded },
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
                                            NativeAdaptiveBadge(strings.text(if (rec.status) "成功" else "失败"), tint = if (rec.status) colors.success else colors.danger)
                                            Box {
                                                IconButton(onClick = { rowMenuOpen = true }) {
                                                    Icon(Icons.Rounded.MoreVert, contentDescription = strings.text("更多操作"), tint = colors.textMuted, modifier = Modifier.size(18.dp))
                                                }
                                                DropdownMenu(expanded = rowMenuOpen, onDismissRequest = { rowMenuOpen = false }) {
                                                    DropdownMenuItem(
                                                        text = { Text(strings.text("重新整理")) },
                                                        leadingIcon = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, contentDescription = null) },
                                                        onClick = {
                                                            rowMenuOpen = false
                                                            retransferTarget = rec
                                                        },
                                                    )
                                                    DropdownMenuItem(
                                                        text = { Text(strings.text("查看影视详情")) },
                                                        leadingIcon = { Icon(Icons.Rounded.Movie, contentDescription = null) },
                                                        onClick = {
                                                            rowMenuOpen = false
                                                            scope.launch {
                                                                val recognized = runCatching {
                                                                    repository.recognizeMediaTitle(rec.title.ifBlank { rec.src.substringAfterLast('/') })
                                                                }.getOrNull()
                                                                if (onOpenMedia != null) {
                                                                    onOpenMedia(
                                                                        recognized?.toMediaCardItem() ?: MediaCardItem(
                                                                            title = rec.title.ifBlank { rec.src.substringAfterLast('/') },
                                                                            year = rec.year,
                                                                            type = rec.type.ifBlank { "电影" },
                                                                            posterPath = rec.image,
                                                                        ),
                                                                    )
                                                                } else {
                                                                    val info = listOfNotNull(
                                                                        recognized?.recognizedTitle?.ifBlank { null } ?: rec.title,
                                                                        rec.year.takeIf { it.isNotBlank() },
                                                                        recognized?.tmdbId?.let { "TMDB #$it" },
                                                                    ).joinToString(" · ")
                                                                    snackbar?.showSnackbar(info.ifBlank { strings.text("暂无关联影视详情") })
                                                                }
                                                            }
                                                        },
                                                    )
                                                    if (rec.src.isNotBlank()) {
                                                        DropdownMenuItem(
                                                            text = { Text(strings.text("复制源路径")) },
                                                            leadingIcon = { Icon(Icons.Rounded.ContentCopy, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                copyPathToClipboard(strings.text("源路径"), rec.src)
                                                            },
                                                        )
                                                    }
                                                    if (rec.dest.isNotBlank()) {
                                                        DropdownMenuItem(
                                                            text = { Text(strings.text("复制目标路径")) },
                                                            leadingIcon = { Icon(Icons.Rounded.ContentCopy, contentDescription = null) },
                                                            onClick = {
                                                                rowMenuOpen = false
                                                                copyPathToClipboard(strings.text("目标路径"), rec.dest)
                                                            },
                                                        )
                                                    }
                                                    HorizontalDivider(color = colors.fieldBorder)
                                                    DropdownMenuItem(
                                                        text = { Text(strings.text("删除记录…"), color = colors.danger) },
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
                                            NativeAdaptiveBadge(
                                                transferModeKey(rec.mode)?.let { strings.text(it) } ?: rec.mode,
                                                tint = colors.accent,
                                            )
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
                                                    title = strings.text(if (isDownloadingThis) "拉取中…" else "本地播放"),
                                                    selected = true,
                                                    icon = Icons.Rounded.PlayArrow,
                                                    tint = colors.accent,
                                                    onClick = { playTransferredDestination(rec, destPlayableKind!!) },
                                                )
                                            }
                                        }
                                        if (!rec.status && !rec.errmsg.isNullOrBlank()) {
                                            Text(rec.errmsg!!, color = colors.danger, fontSize = 12.sp, maxLines = if (isPathExpanded) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
                                        }
                                    }
                                }

                                // 链式源 → 目标路径暗透子卡（点击卡片可展开完整源/目标路径并一键复制）
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(Color.Black.copy(alpha = if (colors.isDark) 0.22f else 0.05f))
                                        .border(0.6.dp, colors.chipBorder, RoundedCornerShape(14.dp))
                                        .padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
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
                                                Text(
                                                    text = if (isPathExpanded) rec.src else rec.src.substringAfterLast('/'),
                                                    color = colors.textSecondary,
                                                    fontSize = 12.sp,
                                                    maxLines = if (isPathExpanded) Int.MAX_VALUE else 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f),
                                                )
                                            }
                                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                                StorageTag(rec.destStorage, storages)
                                                Text(
                                                    text = if (isPathExpanded) rec.dest else rec.dest.substringAfterLast('/'),
                                                    color = colors.textPrimary,
                                                    fontSize = 12.sp,
                                                    fontWeight = FontWeight.Medium,
                                                    maxLines = if (isPathExpanded) Int.MAX_VALUE else 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                    modifier = Modifier.weight(1f),
                                                )
                                            }
                                        }
                                        Icon(
                                            imageVector = if (isPathExpanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                                            contentDescription = strings.text(if (isPathExpanded) "收起完整路径" else "展开完整路径"),
                                            tint = colors.textMuted,
                                            modifier = Modifier.size(18.dp),
                                        )
                                    }
                                    if (isPathExpanded) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.End,
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            if (rec.src.isNotBlank()) {
                                                TextButton(onClick = { copyPathToClipboard(strings.text("源路径"), rec.src) }) {
                                                    Icon(Icons.Rounded.ContentCopy, contentDescription = null, modifier = Modifier.size(14.dp))
                                                    Spacer(Modifier.width(4.dp))
                                                    Text(strings.text("复制源路径"), fontSize = 12.sp)
                                                }
                                            }
                                            if (rec.dest.isNotBlank()) {
                                                TextButton(onClick = { copyPathToClipboard(strings.text("目标路径"), rec.dest) }) {
                                                    Icon(Icons.Rounded.ContentCopy, contentDescription = null, modifier = Modifier.size(14.dp))
                                                    Spacer(Modifier.width(4.dp))
                                                    Text(strings.text("复制目标路径"), fontSize = 12.sp)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                        if (canLoadMore || firstPageError) {
                            item(key = "history-page-footer") {
                                if (canLoadMore && !laterPageError && !isLoading) {
                                    LaunchedEffect(nextPage) { loadHistory(reset = false) }
                                }
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
                                    if (loadingPage) {
                                        CircularProgressIndicator(
                                            modifier = Modifier.padding(12.dp).size(24.dp), strokeWidth = 2.dp,
                                            color = colors.accent,
                                        )
                                    } else if (!isLoading) {
                                        TextButton(onClick = {
                                            scope.launch { loadHistory(reset = firstPageError) }
                                        }) { Text(strings.text(if (firstPageError || laterPageError) "读取失败，重试" else "加载更多")) }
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
                    text = if ((isLoadingQueue || queueReadFailed) && queueItems.isEmpty()) {
                        strings.text("整理队列")
                    } else {
                        strings.text("整理队列 (%d)", queueItems.size)
                    },
                    color = colors.textPrimary,
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                )
                if (queueReadFailed) {
                    CinematicPanel(padding = 16.dp, showsShadow = false) {
                        Column {
                            Text(strings.text("暂时无法读取整理队列"), color = colors.textSecondary, fontSize = 14.sp)
                            TextButton(onClick = { queueAttempt++ }) { Text(strings.text("重试")) }
                        }
                    }
                }
                if (isLoadingQueue && queueItems.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.IconRow,
                        count = 3,
                        contentPadding = PaddingValues(0.dp),
                        scrollable = false,
                    )
                } else if (queueItems.isEmpty() && !queueReadFailed) {
                    CinematicPanel(padding = 16.dp, showsShadow = false) {
                        Text(strings.text("当前整理队列空闲，新下载完成将自动入队识别刮削。"), color = colors.textSecondary, fontSize = 14.sp)
                    }
                } else {
                    queueItems.forEach { q ->
                        val qKey = q.path.ifBlank { q.src }
                        val isRemoving = removingQueuePaths[qKey] == true
                        CinematicPanel(padding = 14.dp, showsShadow = false) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            q.title.ifBlank { strings.text("未知文件") },
                                            color = colors.textPrimary,
                                            fontSize = 14.sp,
                                            fontWeight = FontWeight.Bold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        NativeAdaptiveBadge(
                                            queueStateKey(q.state)?.let { strings.text(it) } ?: q.state,
                                            tint = colors.accent,
                                        )
                                    }
                                    Text(q.src, color = colors.textMuted, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                NativeAdaptivePill(
                                    title = strings.text(if (isRemoving) "取消中…" else "取消"),
                                    selected = false,
                                    enabled = !isRemoving && qKey.isNotBlank(),
                                    icon = Icons.Rounded.Close,
                                    tint = colors.danger,
                                    onClick = {
                                        if (isRemoving) return@NativeAdaptivePill
                                        removingQueuePaths[qKey] = true
                                        scope.launch {
                                            try {
                                                val (ok, msg) = repository.removeFromTransferQueue(q)
                                                if (ok) {
                                                    queueItems = queueItems.filterNot { (it.path.ifBlank { it.src }) == qKey }
                                                    queueAttempt++
                                                }
                                                snackbar?.showSnackbar(msg)
                                            } finally {
                                                removingQueuePaths.remove(qKey)
                                            }
                                        }
                                    },
                                )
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
            initialStorages = storages.filterNot { it.type == LOCAL_SMB_STORAGE_TYPE },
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
                Text(strings.text("删除整理记录：%@", rec.title), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Text(strings.text("操作将同步至 MoviePilot 服务端，请谨慎选择是否连带清理磁盘/网盘文件。"), color = colors.textMuted, fontSize = 12.sp)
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
                                    reloadHistory()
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
                                text = strings.text(optionLabel),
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
    val storage = StorageIdentity.find(storages, rawStorage)
    val fallbackKey = storageFallbackKey(rawStorage)
    val label = storage?.name ?: if (fallbackKey != null) moviePilotText(fallbackKey) else rawStorage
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
            value = storage?.type ?: rawStorage,
            size = 13.dp,
            cornerRadius = 3.dp,
        )
        Text(label, color = colors.textSecondary, fontSize = 11.sp, fontWeight = FontWeight.Medium)
    }
}

/** 优先实例名称；旧类型与未知引用保留兼容显示。 */
private fun storageLabel(raw: String, storages: List<StorageConfigDto> = emptyList()): String =
    StorageIdentity.find(storages, raw)?.name ?: storageFallbackKey(raw) ?: raw

/** 只翻译内置存储类型，未知引用仍使用原值。 */
private fun storageFallbackKey(raw: String): String? = when (raw.lowercase()) {
    "smb" -> "SMB网络共享"
    "local", "" -> "本地存储"
    "u115" -> "115网盘"
    "alipan" -> "阿里云盘"
    "rclone" -> "Rclone"
    else -> if (raw.isBlank()) "本地存储" else null
}

/** 将已知整理方式映射到界面词条，保留其他服务端值。 */
private fun transferModeKey(raw: String): String? = when (raw.lowercase()) {
    "copy" -> "复制"
    "move" -> "移动"
    "link" -> "硬链接"
    "softlink" -> "软链接"
    "rclone_copy" -> "Rclone 复制"
    "rclone_move" -> "Rclone 移动"
    else -> if (raw.isBlank()) "复制" else null
}

/** 队列标签识别服务端状态码及旧客户端等待文案。 */
private fun queueStateKey(raw: String): String? = when (raw.lowercase()) {
    "running" -> "整理中"
    "completed" -> "已完成"
    "failed" -> "失败"
    "cancelled" -> "已取消"
    "pending", "waiting", "等待整理" -> "等待中"
    else -> null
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
