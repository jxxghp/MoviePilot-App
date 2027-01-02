package com.moviepilot.feature.agent

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.compose.material3.AlertDialog
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.AttachFile
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.EditNote
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Image
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.core.content.ContextCompat
import com.moviepilot.designsystem.NativeAsyncImage as AsyncImage
import com.moviepilot.designsystem.AdaptiveDeviceLayout
import com.moviepilot.designsystem.moviePilotText
import com.moviepilot.designsystem.CinematicPanel
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptiveBadge
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeCardListSkeleton
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.designsystem.SkeletonCardStyle
import com.moviepilot.rustbridge.AgentAttachmentDto
import com.moviepilot.rustbridge.AgentConversationAttachment
import com.moviepilot.rustbridge.AgentConversationChoice
import com.moviepilot.rustbridge.AgentChoiceRecovery
import com.moviepilot.rustbridge.AgentConversationChoiceButton
import com.moviepilot.rustbridge.AgentConversationMessage
import com.moviepilot.rustbridge.AgentConversationTool
import com.moviepilot.rustbridge.AgentCommandDto
import com.moviepilot.rustbridge.AgentSessionSummaryDto
import com.moviepilot.rustbridge.MoviePilotRepository
import com.moviepilot.rustbridge.SessionState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.Job
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.io.ByteArrayOutputStream
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.withLink
import java.util.UUID

private const val AGENT_ATTACHMENT_READ_BUFFER_BYTES = 64 * 1024

/**
 * 读取智能助手附件并在内存中保留完整字节。
 *
 * 先使用内容提供方声明的大小拒绝明显超限文件；声明缺失或不可信时继续分块读取，
 * 只在读到完整文件且不超过统一上限后才返回成功，避免截断后误报上传成功。
 */
internal fun readAgentAttachmentBytes(context: Context, uri: Uri): Result<ByteArray> {
    val declaredSize = runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (index >= 0 && !cursor.isNull(index)) cursor.getLong(index).takeIf { it >= 0L } else null
            } else null
        }
    }.getOrNull()
    if (declaredSize != null && !MoviePilotRepository.isAgentAttachmentSizeAllowed(declaredSize)) {
        return Result.failure(IllegalArgumentException(agentAttachmentSizeError(declaredSize)))
    }
    return readAgentAttachmentStream(declaredSize) {
        context.contentResolver.openInputStream(uri)
    }
}

/** 读取录音临时文件，复用与文件选择相同的完整性和上限合同。 */
internal fun readAgentAttachmentBytes(file: File): Result<ByteArray> {
    val declaredSize = file.length()
    if (!MoviePilotRepository.isAgentAttachmentSizeAllowed(declaredSize)) {
        return Result.failure(IllegalArgumentException(agentAttachmentSizeError(declaredSize)))
    }
    return readAgentAttachmentStream(declaredSize) { file.inputStream() }
}

/** 将输入流完整读入附件缓冲区，检测短读、空文件和超过 32 MiB 的流式输入。 */
internal fun readAgentAttachmentStream(
    declaredSize: Long?,
    open: () -> java.io.InputStream?,
): Result<ByteArray> = runCatching {
    val output = ByteArrayOutputStream((declaredSize ?: 0L).coerceAtMost(MoviePilotRepository.AGENT_ATTACHMENT_MAX_BYTES).toInt())
    val buffer = ByteArray(AGENT_ATTACHMENT_READ_BUFFER_BYTES)
    open()?.use { input ->
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            if (count == 0) continue
            if (output.size().toLong() + count > MoviePilotRepository.AGENT_ATTACHMENT_MAX_BYTES) {
                throw IllegalArgumentException(agentAttachmentSizeError(output.size().toLong() + count))
            }
            output.write(buffer, 0, count)
        }
    } ?: throw IllegalStateException("无法读取所选文件")
    val bytes = output.toByteArray()
    if (!MoviePilotRepository.isAgentAttachmentSizeAllowed(bytes.size.toLong())) {
        throw IllegalArgumentException(agentAttachmentSizeError(bytes.size.toLong()))
    }
    bytes
}

/** 返回统一且可直接展示给用户的附件体积错误。 */
private fun agentAttachmentSizeError(size: Long): String =
    if (size <= 0L) "无法读取所选文件" else "附件超过 32 MiB，无法发送给智能助手"

/** 捕获一次页面异步动作的固定认证、会话及展示归属，不含任何凭据。 */
private data class AgentPageOperation(
    val controller: com.moviepilot.rustbridge.AgentConversationController,
    val snapshot: com.moviepilot.rustbridge.AgentConversationSessionSnapshot,
    val sessionId: String,
    val epoch: Long,
    val conversationEpoch: Long,
    val page: AgentPageActivityReturnGate,
) {
    /** 每个等待返回后重新核对，不能把旧文件、录音或提示写入新页面。 */
    fun isCurrent(repository: MoviePilotRepository): Boolean =
        isConversationCurrent(repository) && controller.isPresentationCurrent(epoch)

    /** 系统窗口允许短暂后台，仍绑定原认证、组合页面及会话代次。 */
    fun isConversationCurrent(repository: MoviePilotRepository): Boolean =
        isPageCurrent(repository) && controller.isConversationCurrent(conversationEpoch)

    /** 实例级目录不随会话切换失效，但不能写入已离页或已换认证的页面。 */
    fun isPageCurrent(repository: MoviePilotRepository): Boolean =
        page.isActive && repository.isAgentConversationSessionCurrent(snapshot) && controller.isCurrentScope()
}

/** 系统保存窗口返回前只在当前页面持有已验证的内容。 */
private data class AgentExportRequest(
    val operation: AgentPageOperation, val source: AgentReplySource, val bytes: ByteArray,
)

/** 原生 Agent 页只读取规范 Controller；页面草稿与上传附件不充当第二份会话状态。 */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun AgentChatScreen(
    repository: MoviePilotRepository,
    initialPrompt: String = "",
    onBack: () -> Unit,
    activePetName: String? = null,
    onOpenPetPicker: (() -> Unit)? = null,
) {
    val colors = LocalMoviePilotColors.current
    val margin = AdaptiveDeviceLayout.horizontalMargin()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()
    val snapshot = repository.agentConversationSession.collectAsState().value
    val sessionState by repository.session.collectAsState()
    val isSuperuser = (sessionState as? SessionState.Authenticated)?.identity?.isSuperuser == true
    val resourceSearchEnabled by repository.resourceSearchEnabled.collectAsState()
    val startup = remember(repository, snapshot) {
        AgentPageSessionStartup(snapshot?.let(repository::lastAgentSessionId)) {
            "android-${UUID.randomUUID().toString().take(12)}"
        }
    }
    val controller = remember(repository, snapshot) {
        snapshot?.let { repository.agentConversationController(it, startup.initialSessionId) }
    }
    if (snapshot == null || controller == null) {
        ExpressiveTintedScaffold(title = "智能助手", onBack = onBack) {
            Text("请重新连接服务后使用智能助手。", modifier = Modifier.padding(20.dp), color = colors.textSecondary)
        }
        return
    }
    val presentation by controller.state.collectAsState()
    val activeSessionId = presentation.sessionId
    val conversationEpoch = presentation.conversationEpoch
    // LazyColumn 按版本捕获行顺序，避免复用同一可变列表时仍沿用旧行数。正文仍由控制器持有。
    val revision = presentation.revision
    val messages = remember(controller, revision) { controller.messages.toList() }
    var sessions by remember(controller) { mutableStateOf<List<AgentSessionSummaryDto>>(emptyList()) }
    var commands by remember(controller) { mutableStateOf<List<AgentCommandDto>>(emptyList()) }
    var isInitialLoading by remember(controller) { mutableStateOf(true) }
    var isLoadingSessions by remember(controller) { mutableStateOf(false) }
    var hasOlderSessions by remember(controller) { mutableStateOf(false) }
    var nextSessionPage by remember(controller) { mutableIntStateOf(2) }
    var failedSessionPage by remember(controller) { mutableStateOf<Int?>(null) }
    val sessionPageSize = 30
    var sessionRead by remember(controller) { mutableStateOf(0L) }
    var commandRead by remember(controller) { mutableStateOf(0L) }
    var sessionsError by remember(controller) { mutableStateOf<String?>(null) }
    var commandsError by remember(controller) { mutableStateOf<String?>(null) }
    val activityReturnGate = remember(controller) { AgentPageActivityReturnGate(controller) }
    val operationCleanup = remember(controller) { AgentPageVisibleOperationCleanup() }
    val operationJobs = remember(controller) { java.util.concurrent.ConcurrentHashMap.newKeySet<Job>() }
    var input by remember(controller) { mutableStateOf(initialPrompt.ifBlank { controller.draft }) }
    var feedbackBanner by remember(controller, conversationEpoch) { mutableStateOf<Pair<Boolean, String>?>(null) }
    var dismissedNotice by remember(controller, conversationEpoch) { mutableStateOf<String?>(null) }
    var showHistorySheet by remember(controller) { mutableStateOf(false) }
    var showAttachSheet by remember(controller) { mutableStateOf(false) }
    val media = remember(controller) { AgentReplyMedia(context) }
    var preview by remember(controller, conversationEpoch) { mutableStateOf<Pair<AgentReplySource, ByteArray>?>(null) }
    var exportRequest by remember { mutableStateOf<AgentExportRequest?>(null) }
    var deleteTarget by remember(controller, conversationEpoch) { mutableStateOf<AgentSessionSummaryDto?>(null) }
    var deleting by remember(controller) { mutableStateOf(false) }
    val pendingUploads = remember(controller, conversationEpoch) { mutableStateListOf<AgentAttachmentDto>() }
    var uploadCount by remember(controller, conversationEpoch) { mutableIntStateOf(0) }
    val isUploading = uploadCount > 0
    var isRecording by remember(controller) { mutableStateOf(false) }
    var recordingSeconds by remember(controller) { mutableIntStateOf(0) }
    var activeRecorder by remember(controller) { mutableStateOf<MediaRecorder?>(null) }
    var recordingFile by remember(controller) { mutableStateOf<File?>(null) }
    var recordingOperation by remember(controller) { mutableStateOf<AgentPageOperation?>(null) }
    // 系统选择器和权限窗可能跨越换会话；保留发起资格而非回调时重新捕获。
    var pickerOperation by remember { mutableStateOf<AgentPageOperation?>(null) }
    var permissionOperation by remember { mutableStateOf<AgentPageOperation?>(null) }

    /** 结束旧可见周期独占的上传、录音与预览；系统返回票据由独立页面寿命管理。 */
    fun clearVisibleOperations() {
        operationJobs.toList().forEach { it.cancel() }
        operationJobs.clear()
        runCatching { activeRecorder?.stop() }
        runCatching { activeRecorder?.release() }
        activeRecorder = null
        recordingFile?.delete()
        recordingFile = null
        recordingOperation = null
        isRecording = false
        pendingUploads.clear()
        uploadCount = 0
        media.stop()
        preview = null
    }
    /** 先清理旧归属再开启新动作，避免异步重组的旧清理误取消新上传。 */
    fun synchronizeVisibleOperations() = operationCleanup.synchronize(controller.state.value, ::clearVisibleOperations)

    /** 当前动作开始时固定归属，普通等待使用严格可见周期，系统窗口另核对会话代次。 */
    fun captureOperation(): AgentPageOperation {
        synchronizeVisibleOperations()
        return controller.state.value.let { state ->
            AgentPageOperation(controller, snapshot, state.sessionId, state.presentationEpoch, state.conversationEpoch, activityReturnGate)
        }
    }

    /** 选择器和权限回调先等原页面重新可见，不能借回调重新捕获另一会话的身份。 */
    fun resumeActivityResult(operation: AgentPageOperation?, consume: (AgentPageOperation) -> Unit) {
        if (operation == null || !operation.isConversationCurrent(repository)) return
        scope.launch {
            val epoch = operation.page.awaitPresentation(operation.conversationEpoch) ?: return@launch
            synchronizeVisibleOperations()
            val resumed = operation.copy(sessionId = operation.controller.sessionId, epoch = epoch)
            if (resumed.isCurrent(repository)) consume(resumed)
        }
    }
    DisposableEffect(activityReturnGate) {
        onDispose {
            activityReturnGate.dispose()
            exportRequest = null
            clearVisibleOperations()
            pickerOperation = null
            permissionOperation = null
        }
    }

    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(controller, lifecycleOwner) {
        var ownerToken: Long? = null
        /** 可见周期才接收秘密；后台或离页清除保护与回调资格，普通网络流继续。 */
        fun syncVisibility() {
            val visible = lifecycleOwner.lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)
            if (visible && ownerToken == null) {
                ownerToken = controller.attachPresentation()
                synchronizeVisibleOperations()
            }
            if (!visible) {
                ownerToken?.let(controller::detachPresentation)
                ownerToken = null
                synchronizeVisibleOperations()
            }
        }
        val observer = androidx.lifecycle.LifecycleEventObserver { _, _ -> syncVisibility() }
        lifecycleOwner.lifecycle.addObserver(observer)
        syncVisibility()
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            ownerToken?.let(controller::detachPresentation)
            media.stop()
        }
    }
    LaunchedEffect(controller, activeSessionId, presentation.presentationEpoch, presentation.conversationEpoch) {
        synchronizeVisibleOperations()
    }
    LaunchedEffect(isRecording) {
        if (isRecording) {
            recordingSeconds = 0
            while (isRecording) { delay(1000); recordingSeconds += 1 }
        }
    }
    LaunchedEffect(controller, revision) {
        if (media.active?.matches(messages) == false) media.stop()
        if (preview?.first?.matches(messages) == false) preview = null
        if (messages.isNotEmpty()) runCatching { listState.animateScrollToItem(messages.lastIndex) }
    }

    /** 刷新或续读原认证会话的历史目录，保留失败页和已显示的行。 */
    suspend fun refreshSessions(older: Boolean = false) {
        if (older && (!hasOlderSessions || isLoadingSessions || failedSessionPage == 1)) return
        val operation = captureOperation()
        val page = if (older) nextSessionPage else 1
        val read = ++sessionRead
        isLoadingSessions = true
        sessionsError = null
        failedSessionPage = null
        try {
            val result = repository.fetchAgentSessions(page = page, count = sessionPageSize, snapshot = snapshot)
            if (operation.isPageCurrent(repository) && read == sessionRead) {
                val existing = if (older) sessions else emptyList()
                val known = existing.mapTo(mutableSetOf()) { it.sessionId }
                sessions = existing + result.filter { known.add(it.sessionId) }
                nextSessionPage = page + 1
                hasOlderSessions = result.size >= sessionPageSize
            }
        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) {
            if (operation.isPageCurrent(repository) && read == sessionRead) {
                failedSessionPage = page
                sessionsError = "会话目录读取失败，请重试。"
                if (!older) feedbackBanner = true to sessionsError!!
            }
        } finally {
            if (operation.isPageCurrent(repository) && read == sessionRead) isLoadingSessions = false
        }
    }
    /** 指令目录失败保留先前结果，不以预置命令冒充服务端读取成功；非管理员直接跳过避免 403 报错。 */
    suspend fun refreshCommands() {
        if (!isSuperuser) {
            commands = emptyList()
            commandsError = null
            return
        }
        val operation = captureOperation()
        val read = ++commandRead
        try {
            val result = repository.fetchAgentCommands(snapshot = snapshot)
            if (operation.isPageCurrent(repository) && read == commandRead) {
                commands = result
                commandsError = null
            }
        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) {
            if (operation.isPageCurrent(repository) && read == commandRead) {
                commandsError = "指令目录读取失败，请重试。"
                feedbackBanner = true to commandsError!!
            }
        }
    }
    /** 切换只委托 Controller，保留严格完整历史与本地运行代次合同。 */
    fun openSession(id: String) {
        if (!captureOperation().isCurrent(repository)) return
        pendingUploads.clear()
        input = ""
        controller.updateDraft("", controller.state.value.presentationEpoch)
        feedbackBanner = null
        controller.openSession(id)
    }
    /** 新建只改变当前 Controller 的会话，不从页面写入或重建展示快照。 */
    fun startNewSession() {
        if (!captureOperation().isCurrent(repository)) return
        val id = "android-${UUID.randomUUID().toString().take(12)}"
        controller.newSession(id)
        pendingUploads.clear()
        input = ""
        feedbackBanner = null
    }
    // 目录只提供标题和快捷命令，恢复正文无需等待它们返回。
    LaunchedEffect(controller, isSuperuser) { refreshCommands() }
    LaunchedEffect(controller) { refreshSessions() }
    LaunchedEffect(controller) {
        val operation = captureOperation()
        try {
            val epoch = operation.page.awaitPresentation(operation.conversationEpoch) ?: return@LaunchedEffect
            if (operation.isConversationCurrent(repository) && controller.isPresentationCurrent(epoch)) {
                startup.sessionToRestore(controller.state.value, controller.messages.isEmpty(), initialPrompt.isBlank())
                    ?.let(controller::openSession)
            }
        } finally {
            if (operation.isPageCurrent(repository)) isInitialLoading = false
        }
    }

    /** 系统文件返回后和每个读取 / 上传等待后均核对原会话；旧结果不能进入新草稿。 */
    fun uploadUri(uri: Uri, fallbackMime: String, operation: AgentPageOperation) {
        if (!operation.isCurrent(repository)) return
        scope.launch {
            uploadCount++
            feedbackBanner = null
            try {
                val (name, mime, bytesResult) = withContext(Dispatchers.IO) {
                    Triple(queryFileName(context, uri), context.contentResolver.getType(uri) ?: fallbackMime,
                        readAgentAttachmentBytes(context, uri))
                }
                if (!operation.isCurrent(repository)) return@launch
                val bytes = bytesResult.getOrNull()
                if (bytes == null) {
                    feedbackBanner = true to (bytesResult.exceptionOrNull()?.message ?: "无法读取所选文件")
                    return@launch
                }
                val uploaded = repository.uploadAgentAttachment(operation.sessionId, name, mime, bytes, snapshot = operation.snapshot)
                if (!operation.isCurrent(repository)) return@launch
                if (uploaded != null) pendingUploads.add(uploaded) else feedbackBanner = true to "上传附件「$name」失败"
            } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (_: Exception) {
                if (operation.isCurrent(repository)) feedbackBanner = true to "上传失败，请稍后重试。"
            } finally {
                if (operation.isCurrent(repository)) uploadCount = (uploadCount - 1).coerceAtLeast(0)
            }
        }.also { job -> operationJobs.add(job); job.invokeOnCompletion { operationJobs.remove(job) } }
    }
    val imagePickerLauncher = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        val operation = pickerOperation
        pickerOperation = null
        if (uri != null) resumeActivityResult(operation) { resumed -> uploadUri(uri, "image/jpeg", resumed) }
    }
    val filePickerLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val operation = pickerOperation
        pickerOperation = null
        if (uri != null) resumeActivityResult(operation) { resumed -> uploadUri(uri, "application/octet-stream", resumed) }
    }
    /** 录音与发起页面绑定，失败也释放 recorder 和本次独占临时文件。 */
    fun beginRecording(operation: AgentPageOperation) {
        if (!operation.isCurrent(repository) || isRecording) return
        media.stop()
        val file = File(context.cacheDir, "agent_voice_${UUID.randomUUID()}.m4a")
        var recorder: MediaRecorder? = null
        runCatching {
            recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
            val current = requireNotNull(recorder)
            current.setAudioSource(MediaRecorder.AudioSource.MIC)
            current.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            current.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            current.setAudioSamplingRate(24000)
            current.setAudioChannels(1)
            current.setOutputFile(file.absolutePath)
            current.prepare(); current.start()
            activeRecorder = current
            recordingFile = file
            recordingOperation = operation
            isRecording = true
            feedbackBanner = null
        }.onFailure {
            runCatching { recorder?.release() }
            file.delete()
            if (operation.isCurrent(repository)) feedbackBanner = true to "启动录音失败，请检查麦克风权限"
        }
    }
    /** 上传录音不跨页面续接，取消、异常及成功均清理独占临时文件。 */
    fun finishRecording(sendImmediately: Boolean) {
        val file = recordingFile
        val operation = recordingOperation
        runCatching { activeRecorder?.stop() }
        runCatching { activeRecorder?.release() }
        activeRecorder = null; recordingFile = null; recordingOperation = null; isRecording = false
        if (!sendImmediately || file == null || operation == null || !operation.isCurrent(repository)) {
            file?.delete()
            return
        }
        scope.launch {
            uploadCount++
            try {
                val result = withContext(Dispatchers.IO) { readAgentAttachmentBytes(file) }
                if (!operation.isCurrent(repository)) return@launch
                val bytes = result.getOrNull()
                if (bytes == null) {
                    feedbackBanner = true to (result.exceptionOrNull()?.message ?: "无法读取录音文件")
                    return@launch
                }
                val uploaded = repository.uploadAgentAttachment(operation.sessionId, file.name, "audio/mp4", bytes, snapshot = operation.snapshot)
                if (!operation.isCurrent(repository)) return@launch
                if (uploaded != null) {
                    pendingUploads.add(uploaded)
                    feedbackBanner = false to "语音已上传，可点发送提交给智能助手"
                } else feedbackBanner = true to "语音上传失败，请稍后重试"
            } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (_: Exception) {
                if (operation.isCurrent(repository)) feedbackBanner = true to "语音上传失败，请稍后重试。"
            } finally {
                file.delete()
                if (operation.isCurrent(repository)) uploadCount = (uploadCount - 1).coerceAtLeast(0)
            }
        }.also { job -> operationJobs.add(job); job.invokeOnCompletion { operationJobs.remove(job) } }
    }
    val recordAudioPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val operation = permissionOperation
        permissionOperation = null
        resumeActivityResult(operation) { resumed ->
            if (granted) beginRecording(resumed) else feedbackBanner = true to "请授予麦克风权限后再使用语音输入"
        }
    }
    /** 发送只提交负载和附件给 Controller，只有接受后才清空页面草稿。 */
    fun sendPrompt(rawText: String) {
        if (!captureOperation().isCurrent(repository)) return
        val clean = rawText.trim()
        val uploads = pendingUploads.toList()
        if (clean.isEmpty() && uploads.isEmpty()) return
        val payload = buildJsonObject {
            put("text", clean)
            put("display_text", if (clean.isEmpty()) "（已发送附件）" else clean)
            val images = uploads.filter { it.kind == "image" }.map { it.ref }.filter { it.isNotBlank() }
            if (images.isNotEmpty()) put("images", buildJsonArray { images.forEach { add(JsonPrimitive(it)) } })
            val audio = uploads.filter { it.kind == "audio" }.map { it.ref }.filter { it.isNotBlank() }
            if (audio.isNotEmpty()) put("audio_refs", buildJsonArray { audio.forEach { add(JsonPrimitive(it)) } })
            val files = uploads.filter { it.kind != "image" && it.kind != "audio" }
            if (files.isNotEmpty()) put("files", buildJsonArray {
                files.forEach { file -> add(buildJsonObject {
                    put("ref", file.ref); put("name", file.name); put("mime_type", file.mimeType)
                    put("size", file.size); put("status", "ready")
                    if (file.localPath.isNotBlank()) put("local_path", file.localPath)
                }) }
            })
        }
        if (controller.send(payload, uploads.map(::canonicalAgentAttachment))) {
            input = ""; pendingUploads.clear(); feedbackBanner = null
        }
    }
    /** 保存面板经过后台后只认原页面、原会话及原附件，不复用后续点击的字节。 */
    val saveDocument = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val pending = exportRequest
        exportRequest = null
        if (uri != null && pending != null) resumeActivityResult(pending.operation) { resumed ->
            if (pending.source.matches(controller.messages)) scope.launch {
                try {
                    withContext(Dispatchers.IO) {
                        requireNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { it.write(pending.bytes) }
                    }
                    if (resumed.isCurrent(repository)) feedbackBanner = false to "附件已保存"
                } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                catch (_: Exception) {
                    if (resumed.isCurrent(repository)) feedbackBanner = true to "附件保存失败，请重试。"
                }
            }
        }
    }

    /** 只对仍在同一行的普通回复发起朗读，录音与播音互斥。 */
    fun readReply(source: AgentReplySource) {
        val operation = captureOperation()
        val current = { operation.isCurrent(repository) && source.matches(controller.messages) && !isRecording }
        if (current()) media.speak(source, current) {
            if (current()) feedbackBanner = true to "朗读失败，请检查系统语音服务。"
        }
    }

    /** 所有附件先经过同一有界下载及摘要校验，完成后才可交付给系统或播放器。 */
    fun downloadAttachment(source: AgentReplySource) {
        val attachment = source.attachment ?: return
        val operation = captureOperation()
        val current = { operation.isCurrent(repository) && source.matches(controller.messages) }
        if (!current()) return
        val id = if (attachment.kind == "audio") {
            if (isRecording) return
            media.begin(source) ?: return
        } else null
        val failed = {
            if (current()) feedbackBanner = true to "附件读取或播放失败，请重试。"
        }
        scope.launch {
            try {
                val bytes = requireNotNull(repository.fetchAgentAttachmentBytes(
                    downloadAgentAttachment(attachment), operation.snapshot, attachment.size))
                if (!current()) {
                    if (id != null) media.finish(id)
                    return@launch
                }
                when {
                    id != null -> media.play(id, bytes, current, failed)
                    attachment.kind == "image" -> preview = source to bytes
                    exportRequest == null -> {
                        exportRequest = AgentExportRequest(operation, source, bytes)
                        try { saveDocument.launch(agentExportName(attachment.name)) }
                        catch (e: Exception) { exportRequest = null; throw e }
                    }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                if (id != null) media.finish(id)
                throw cancelled
            } catch (_: Exception) {
                if (id != null) media.finish(id, failed) else failed()
            }
        }.also { job -> operationJobs.add(job); job.invokeOnCompletion { operationJobs.remove(job) } }
    }
    val currentSessionTitle = sessions.firstOrNull { it.sessionId == activeSessionId }?.title?.takeIf { it.isNotBlank() }
    val notice = feedbackBanner ?: presentation.notice.takeIf { it.isNotEmpty() && it != dismissedNotice }
        ?.let { presentation.noticeIsError to it }
    ExpressiveTintedScaffold(
        title = activePetName?.takeIf { it.isNotBlank() } ?: "智能助手", subtitle = currentSessionTitle,
        onBack = onBack,
        actions = {
            if (onOpenPetPicker != null) ExpressiveHeaderActionButton(Icons.Rounded.AutoAwesome, "更换助手形象", onClick = onOpenPetPicker)
            ExpressiveHeaderActionButton(Icons.Rounded.EditNote, "新对话", onClick = { startNewSession() })
            ExpressiveHeaderActionButton(Icons.Rounded.History, "历史会话", onClick = { showHistorySheet = true; scope.launch { refreshSessions() } })
        },
    ) {
        Column(modifier = Modifier.fillMaxSize().imePadding()) {
            notice?.let { (isError, text) ->
                Row(modifier = Modifier.fillMaxWidth().padding(horizontal = margin, vertical = 6.dp)
                    .clip(RoundedCornerShape(12.dp)).background(if (isError) colors.danger.copy(alpha = 0.16f) else colors.success.copy(alpha = 0.16f))
                    .padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(text, color = if (isError) colors.danger else colors.success, fontSize = 12.sp, modifier = Modifier.weight(1f))
                    IconButton(onClick = { feedbackBanner = null; dismissedNotice = presentation.notice }) {
                        Icon(Icons.Rounded.Close, contentDescription = "关闭提示", tint = colors.textMuted, modifier = Modifier.size(15.dp))
                    }
                }
            }
            if (presentation.backgroundStatusPending && !presentation.pendingReceipts && presentation.unconfirmedStart == null) {
                Text("后台状态待确认", color = colors.textSecondary, fontSize = 12.sp,
                    modifier = Modifier.padding(horizontal = margin, vertical = 4.dp))
            }
            if (presentation.historyRetryAvailable && !presentation.loading && !presentation.busy) {
                TextButton(onClick = { controller.openSession(activeSessionId) }) { Text("重新读取") }
            }
            if ((isInitialLoading || presentation.loading || presentation.busy) && messages.isEmpty()) {
                NativeCardListSkeleton(style = SkeletonCardStyle.ChatBubbles, count = 4,
                    contentPadding = PaddingValues(horizontal = margin, vertical = 14.dp), modifier = Modifier.weight(1f))
            } else {
                LazyColumn(state = listState, modifier = Modifier.weight(1f),
                    contentPadding = PaddingValues(horizontal = margin, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    if (messages.isEmpty() && !presentation.readOnly) item(key = "welcome") {
                        AgentWelcomeContent(resourceSearchEnabled, onSend = ::sendPrompt)
                    }
                    items(messages, key = { it.uiId }) { message ->
                        AgentConversationMessageRow(message, revision,
                            if (presentation.readOnly) message.choices.mapTo(mutableSetOf()) { it.id } else presentation.pendingChoiceIds,
                            media.active,
                            loadThumbnail = { attachment ->
                                val operation = captureOperation()
                                if (!operation.isCurrent(repository)) null else repository.fetchAgentAttachmentBytes(
                                    downloadAgentAttachment(attachment), operation.snapshot, attachment.size
                                )?.takeIf { operation.isCurrent(repository) }
                            },
                            recovery = { if (presentation.readOnly) null else controller.choiceRecovery(it.id, message.uiId) },
                            onRecover = { controller.recoverChoice(it.id, message.uiId) },
                            onImageClick = { source, data ->
                                if (captureOperation().isCurrent(repository) && source.matches(controller.messages)) preview = source to data
                            },
                            onDownload = ::downloadAttachment,
                            onSpeak = ::readReply,
                            onChoose = { choice, button -> controller.choose(choice.id, message.uiId, button.callbackData) })
                    }
                    items(controller.protectedDeliveries, key = { "protected-${it.id}" }) { delivery ->
                        // 保护内容仅用原生纯文本，不经过 Markdown、TTS、复制或附件导出。
                        CinematicPanel(padding = 14.dp, showsShadow = false) {
                            Text(delivery.content, color = colors.textPrimary, fontSize = 14.sp)
                        }
                    }
                }
            }

            if (presentation.canContinueChannel) {
                TextButton(onClick = controller::continueChannel, enabled = !presentation.loading,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = margin, vertical = 6.dp)) {
                    Text(moviePilotText("在此继续"))
                }
            } else if (presentation.readOnly) {
                Text(moviePilotText("此会话仅供查看，请新建对话后发送消息。"), color = colors.textSecondary,
                    modifier = Modifier.padding(horizontal = margin, vertical = 14.dp))
            } else {
                // 待发送附件预览条（图片/文件/语音芯片 + 删除按钮）
                if (pendingUploads.isNotEmpty() || isUploading) {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = margin, vertical = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (isUploading) {
                            item {
                                Row(
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(colors.surfaceContainerHigh)
                                        .padding(horizontal = 12.dp, vertical = 7.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(14.dp))
                                    Text("上传中...", color = colors.textSecondary, fontSize = 12.sp)
                                }
                            }
                        }
                        items(pendingUploads, key = { it.ref.ifBlank { it.name } }) { att ->
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(colors.surfaceContainerHigh)
                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                if (att.kind == "image" && att.url.isNotBlank()) {
                                    AsyncImage(
                                        model = att.url,
                                        contentDescription = att.name,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier.size(28.dp).clip(RoundedCornerShape(6.dp)),
                                    )
                                } else {
                                    Icon(
                                        if (att.kind == "audio") Icons.Rounded.GraphicEq else Icons.AutoMirrored.Rounded.InsertDriveFile,
                                        contentDescription = null,
                                        tint = colors.accent,
                                        modifier = Modifier.size(18.dp),
                                    )
                                }
                                Text(att.name.ifBlank { att.kind }, color = colors.textPrimary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 120.dp))
                                Box(
                                    modifier = Modifier
                                        .size(36.dp)
                                        .clip(CircleShape)
                                        .clickable { pendingUploads.remove(att) },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(
                                        Icons.Rounded.Close,
                                        contentDescription = "移除附件",
                                        tint = colors.textMuted,
                                        modifier = Modifier.size(16.dp),
                                    )
                                }
                            }
                        }
                    }
                }

                // 行内 / 斜杠命令自动补全横条（输入以 / 开头时弹出，点击填充 "/cmd " 以便补充参数）
                val slashAutocompleteMatches = remember(input, commands, isRecording) {
                    if (isRecording || !input.startsWith("/") || commands.isEmpty()) {
                        emptyList()
                    } else {
                        val query = input.removePrefix("/").substringBefore(" ").trim()
                        if (input.contains(" ")) {
                            emptyList()
                        } else if (query.isEmpty()) {
                            commands
                        } else {
                            commands.filter { cmd ->
                                cmd.command.removePrefix("/").contains(query, ignoreCase = true) ||
                                    cmd.description.contains(query, ignoreCase = true)
                            }
                        }
                    }
                }
                AnimatedVisibility(visible = slashAutocompleteMatches.isNotEmpty()) {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = margin, vertical = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        items(slashAutocompleteMatches, key = { it.command }) { cmd ->
                            val normalizedCmd = cmd.command.trim().let { if (it.startsWith("/")) it else "/$it" }
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(colors.chipFill)
                                    .border(0.7.dp, colors.accent.copy(alpha = 0.45f), RoundedCornerShape(14.dp))
                                    .clickable {
                                        val filled = "$normalizedCmd "
                                        input = filled
                                        controller.updateDraft(filled, presentation.presentationEpoch)
                                    }
                                    .padding(horizontal = 12.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Icon(
                                    Icons.Rounded.Terminal,
                                    contentDescription = normalizedCmd,
                                    tint = colors.accent,
                                    modifier = Modifier.size(15.dp),
                                )
                                Column {
                                    Text(
                                        text = normalizedCmd,
                                        color = colors.textPrimary,
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Bold,
                                        fontFamily = FontFamily.Monospace,
                                        maxLines = 1,
                                    )
                                    if (cmd.description.isNotBlank()) {
                                        Text(
                                            text = cmd.description,
                                            color = colors.textSecondary,
                                            fontSize = 11.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.widthIn(max = 160.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // 语音录制状态条
                AnimatedVisibility(visible = isRecording) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = margin, vertical = 6.dp)
                            .clip(CircleShape)
                            .background(colors.danger.copy(alpha = 0.18f))
                            .border(0.8.dp, colors.danger.copy(alpha = 0.5f), CircleShape)
                            .padding(horizontal = 14.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(Icons.Rounded.GraphicEq, contentDescription = null, tint = colors.danger, modifier = Modifier.size(18.dp))
                            Text(
                                "正在录音 %02d:%02d".format(recordingSeconds / 60, recordingSeconds % 60),
                                color = colors.textPrimary,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            NativeAdaptivePill("取消", selected = false, onClick = { finishRecording(sendImmediately = false) })
                            NativeAdaptivePill("完成上传", selected = true, onClick = { finishRecording(sendImmediately = true) })
                        }
                    }
                }

                // 底部悬浮输入胶囊（+ 附件与命令 / 文本输入 / 麦克风录音 / 发送或停止）
                val inputShape = RoundedCornerShape(26.dp)
                Surface(
                    shape = inputShape,
                    color = MaterialTheme.colorScheme.surfaceContainer,
                    tonalElevation = 0.dp,
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(horizontal = margin, vertical = 10.dp)
                        .border(0.7.dp, colors.divider, inputShape),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(48.dp)
                                .clip(CircleShape)
                                .clickable { showAttachSheet = true },
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(colors.accent.copy(alpha = 0.22f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(Icons.Rounded.Add, contentDescription = "附件与命令", tint = colors.accent, modifier = Modifier.size(20.dp))
                            }
                        }
                        Box(modifier = Modifier.weight(1f)) {
                            if (input.isEmpty()) Text("输入消息或 / 命令…", color = colors.textMuted, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            BasicTextField(
                                value = input,
                                onValueChange = {
                                    input = it
                                    controller.updateDraft(it, presentation.presentationEpoch)
                                },
                                maxLines = 5,
                                textStyle = TextStyle(color = colors.textPrimary, fontSize = 15.sp),
                                cursorBrush = SolidColor(colors.accent),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        Box(
                            modifier = Modifier
                                .size(48.dp)
                                .clip(CircleShape)
                                .clickable {
                                    if (isRecording) {
                                        finishRecording(sendImmediately = true)
                                    } else {
                                        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
                                        if (granted) beginRecording(captureOperation()) else {
                                            permissionOperation = captureOperation()
                                            recordAudioPermissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
                                        }
                                    }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(if (isRecording) colors.danger else colors.surfaceContainerHigh),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    if (isRecording) Icons.Rounded.Stop else Icons.Rounded.Mic,
                                    contentDescription = if (isRecording) "停止录音" else "语音录音",
                                    tint = if (isRecording) Color.White else colors.textPrimary,
                                    modifier = Modifier.size(19.dp),
                                )
                            }
                        }
                        val canSend = input.isNotBlank() || pendingUploads.isNotEmpty()
                        IconButton(
                            onClick = {
                                if (presentation.busy && !canSend) {
                                    controller.stop()
                                } else if (canSend) {
                                    sendPrompt(input)
                                }
                            },
                            modifier = Modifier.size(48.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(
                                        when {
                                            presentation.busy && !canSend -> colors.danger
                                            canSend -> colors.accent
                                            else -> colors.surfaceContainerHigh
                                        },
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = if (presentation.busy && !canSend) Icons.Rounded.Stop else Icons.Rounded.ArrowUpward,
                                    contentDescription = if (presentation.busy && !canSend) "停止生成" else "发送",
                                    tint = when {
                                        presentation.busy && !canSend -> Color.White
                                        canSend -> colors.primaryButtonFg
                                        else -> colors.textMuted
                                    },
                                    modifier = Modifier.size(19.dp),
                                )
                            }
                        }
                    }
                }
            }
        }
    }

            // 历史会话管理弹层（真实读取 / 切换 / 新建 / 删除）
    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text("删除会话") },
            text = { Text("确认删除会话「${target.title}」吗？") },
            dismissButton = { TextButton(onClick = { deleteTarget = null }) { Text("取消") } },
            confirmButton = {
                TextButton(enabled = !deleting, onClick = {
                    deleteTarget = null
                    val operation = captureOperation()
                    if (!operation.isCurrent(repository) || deleting || target !in sessions) return@TextButton
                    deleting = true
                    scope.launch {
                        try {
                            check(repository.deleteAgentSession(target.sessionId, snapshot = operation.snapshot))
                            if (operation.isPageCurrent(repository)) {
                                val needsRefresh = hasOlderSessions || isLoadingSessions
                                sessionRead++
                                isLoadingSessions = false
                                sessions = sessions.filterNot { it.sessionId == target.sessionId }
                                sessionsError = null
                                failedSessionPage = null
                                controller.forgetDeletedSession(target.sessionId)
                                if (operation.isCurrent(repository) && controller.sessionId == target.sessionId) startNewSession()
                                if (needsRefresh) refreshSessions()
                            }
                        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                        catch (_: Exception) {
                            if (operation.isPageCurrent(repository)) {
                                sessionsError = "删除会话失败，请重试。"
                                feedbackBanner = true to "删除会话失败，请重试。"
                            }
                        } finally { deleting = false }
                    }
                }) { Text("确认删除", color = colors.danger) }
            },
        )
    }
    if (showHistorySheet) {
        NativeGlassSheet(onDismissRequest = { showHistorySheet = false }) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "历史会话",
                        color = colors.textPrimary,
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    NativeAdaptivePill(
                        title = "新对话",
                        selected = true,
                        icon = Icons.Rounded.EditNote,
                        onClick = {
                            showHistorySheet = false
                            startNewSession()
                        },
                    )
                }
                sessionsError?.takeIf { failedSessionPage == null || failedSessionPage == 1 }?.let { error ->
                    Text(error, color = colors.danger, fontSize = 13.sp)
                    if (failedSessionPage == 1) {
                        TextButton(onClick = { scope.launch { refreshSessions() } }) { Text("重试") }
                    }
                }
                val pendingOnly = presentation.pendingSessions.filterNot { id -> sessions.any { it.sessionId == id } }
                if (isLoadingSessions && sessions.isEmpty() && pendingOnly.isEmpty()) {
                    NativeCardListSkeleton(
                        style = SkeletonCardStyle.IconRow,
                        count = 4,
                        contentPadding = PaddingValues(0.dp),
                        scrollable = false,
                    )
                } else if (sessions.isEmpty() && sessionsError == null && pendingOnly.isEmpty()) {
                    CinematicPanel(padding = 20.dp, showsShadow = false) {
                        Text("暂无历史对话记录，发送首条消息后会自动保存会话。", color = colors.textSecondary, fontSize = 14.sp)
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        items(pendingOnly.size) { index ->
                            TextButton(onClick = { showHistorySheet = false; openSession(pendingOnly[index]) }) {
                                Text("对话 ${index + 1}")
                            }
                        }
                        items(sessions, key = { it.sessionId }) { sess ->
                            val isActive = sess.sessionId == activeSessionId
                            CinematicPanel(
                                padding = 14.dp,
                                showsShadow = false,
                                modifier = Modifier
                                    .then(if (isActive) Modifier.border(1.2.dp, colors.accent, RoundedCornerShape(colors.cardRadiusDp.dp)) else Modifier)
                                    .clickable {
                                        showHistorySheet = false
                                        scope.launch { openSession(sess.sessionId) }
                                    },
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            Text(sess.title, color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                                            if (isActive) NativeAdaptiveBadge("当前", tint = colors.accent)
                                            if (sess.isProcessing) NativeAdaptiveBadge("运行中", tint = colors.warning)
                                        }
                                        val meta = listOfNotNull(
                                            if (sess.messageCount > 0) "${sess.messageCount} 条消息" else null,
                                            sess.updatedAt.takeIf { it.isNotBlank() },
                                        ).joinToString(" · ")
                                        if (meta.isNotBlank()) {
                                            Text(meta, color = colors.textMuted, fontSize = 12.sp, maxLines = 1)
                                        }
                                    }
                                    IconButton(
                                        enabled = !deleting,
                                        onClick = { deleteTarget = sess },
                                    ) {
                                        Icon(Icons.Rounded.Delete, contentDescription = "删除会话", tint = colors.danger, modifier = Modifier.size(18.dp))
                                    }
                                }
                            }
                        }
                        if (hasOlderSessions && failedSessionPage != 1) {
                            item {
                                Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                    if (isLoadingSessions) {
                                        CircularProgressIndicator(Modifier.size(24.dp))
                                    } else {
                                        TextButton(onClick = { scope.launch { refreshSessions(older = true) } }) {
                                            Text(if (failedSessionPage != null) "目录读取失败，重试" else "查看更早会话")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }

    // 附件与斜杠命令面板（图片 / 文件 / 语音 / 命令列表）
    if (showAttachSheet) {
        NativeGlassSheet(onDismissRequest = { showAttachSheet = false }) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text("添加附件或快捷命令", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    AgentActionCard(
                        icon = Icons.Rounded.Image,
                        label = "发送图片",
                        tint = colors.accent,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            showAttachSheet = false
                            pickerOperation = captureOperation()
                            imagePickerLauncher.launch("image/*")
                        },
                    )
                    AgentActionCard(
                        icon = Icons.Rounded.AttachFile,
                        label = "发送文件",
                        tint = colors.info,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            showAttachSheet = false
                            pickerOperation = captureOperation()
                            filePickerLauncher.launch(arrayOf("*/*"))
                        },
                    )
                    AgentActionCard(
                        icon = Icons.Rounded.Mic,
                        label = "语音输入",
                        tint = colors.pink,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            showAttachSheet = false
                            val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
                            if (granted) beginRecording(captureOperation()) else {
                                        permissionOperation = captureOperation()
                                        recordAudioPermissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
                                    }
                        },
                    )
                }

                if (isSuperuser) {
                    commandsError?.let { error ->
                        Text(error, color = colors.danger, fontSize = 13.sp)
                        TextButton(onClick = { scope.launch { refreshCommands() } }) { Text("重试") }
                    }
                    val cmdList = commands
                    if (cmdList.isNotEmpty()) {
                        Text("快捷命令", color = colors.textSecondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            cmdList.take(8).forEach { cmd ->
                                val normalizedCmd = cmd.command.trim().let { if (it.startsWith("/")) it else "/$it" }
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(colors.chipFill)
                                        .clickable {
                                            showAttachSheet = false
                                            val filled = "$normalizedCmd "
                                            input = filled
                                            controller.updateDraft(filled, presentation.presentationEpoch)
                                        }
                                        .padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Icon(Icons.Rounded.Terminal, contentDescription = null, tint = colors.accent, modifier = Modifier.size(18.dp))
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(normalizedCmd, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                                        if (cmd.description.isNotBlank()) {
                                            Text(cmd.description, color = colors.textSecondary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Spacer(Modifier.height(16.dp))
            }
        }
    }

    // 图片放大预览弹窗（高度自适应当前视口 82%，防止短屏横屏溢出裁切）
    preview?.let { (_, bytes) ->
        val maxPreviewHeight = (LocalConfiguration.current.screenHeightDp * 0.82f).coerceIn(180f, 520f).dp
        Dialog(onDismissRequest = { preview = null }) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(20.dp))
                    .background(Color.Black)
                    .clickable { preview = null }
                    .padding(10.dp),
                contentAlignment = Alignment.Center,
            ) {
                AsyncImage(
                    model = bytes,
                    contentDescription = "图片预览",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 160.dp, max = maxPreviewHeight),
                )
            }
        }
    }
}

/** 欢迎与引导是页面空态，不写入规范会话或服务端历史。 */
@Composable
private fun AgentWelcomeContent(resourceSearchEnabled: Boolean, onSend: (String) -> Unit) {
    val colors = LocalMoviePilotColors.current
    CinematicPanel(padding = 14.dp, showsShadow = false) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("智能助手", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text("搜索影片、管理订阅、查询媒体库，或上传图片、文件和语音进行分析。", color = colors.textSecondary, fontSize = 13.sp)
            val options = listOf("/skills", "查看最近入库",
                if (resourceSearchEnabled) "检查站点健康状态" else "查看今日整理记录与媒体库状态", "推荐高分 4K 电影")
            options.forEach { option ->
                Box(modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                    .background(colors.accent.copy(alpha = 0.12f)).clickable { onSend(option) }.padding(12.dp)) {
                    Text(option, color = colors.accent, fontSize = 13.sp)
                }
            }
        }
    }
}

/** 行直接观察规范对象，revision 强制刷新同引用的可变正文与嵌套结构，外层 key 仍是 uiId。 */
@Composable
private fun AgentConversationMessageRow(
    message: AgentConversationMessage,
    revision: Long,
    pendingChoiceIds: Set<String>,
    active: AgentReplySource?,
    loadThumbnail: suspend (AgentConversationAttachment) -> ByteArray?,
    recovery: (AgentConversationChoice) -> AgentChoiceRecovery?,
    onRecover: (AgentConversationChoice) -> Unit,
    onImageClick: (AgentReplySource, ByteArray) -> Unit,
    onDownload: (AgentReplySource) -> Unit,
    onSpeak: (AgentReplySource) -> Unit,
    onChoose: (AgentConversationChoice, AgentConversationChoiceButton) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val content = remember(message, revision) { message.content }
    val attachments = message.attachments
    if (message.role == "user") {
        Column(modifier = Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End,
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (attachments.isNotEmpty()) AgentAttachmentsRow(attachments, message.uiId, active, loadThumbnail, onDownload, onImageClick)
            if (content.isNotEmpty()) {
                Box(modifier = Modifier.widthIn(max = if (AdaptiveDeviceLayout.isWideCanvas()) 520.dp else 310.dp)
                    .clip(RoundedCornerShape(20.dp)).background(colors.accent).padding(horizontal = 16.dp, vertical = 10.dp)) {
                    Text(content, color = colors.primaryButtonFg, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                }
            }
        }
        return
    }
    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
        Box(modifier = Modifier.size(32.dp).clip(CircleShape).background(colors.accent.copy(alpha = 0.20f)), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.AutoAwesome, contentDescription = null, tint = colors.accent, modifier = Modifier.size(17.dp))
        }
        CinematicPanel(padding = 14.dp, showsShadow = false, modifier = Modifier.weight(1f)) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (message.thinking == true) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(14.dp))
                        Text("正在思考...", color = colors.textSecondary, fontSize = 12.sp)
                    }
                }
                // 旧版缺失 segments 已在 codec 中重建；显式空 segments 不重新拼回正文或工具。
                message.segments.forEach { segment ->
                    when (segment.type) {
                        "text" -> segment.content?.takeIf { it.isNotEmpty() }?.let { ExpressiveMarkdownContent(it) }
                        "tool" -> segment.toolIndex?.let { index -> message.tools.getOrNull(index) }
                            ?.let { AgentToolGroupCard(listOf(it), revision) }
                    }
                }
                message.spokenReply()?.let { text ->
                    val source = AgentReplySource(message.uiId, text = text)
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        IconButton(onClick = { onSpeak(source) }) {
                            Icon(if (active == source) Icons.Rounded.Stop else Icons.AutoMirrored.Rounded.VolumeUp,
                                contentDescription = if (active == source) "停止朗读" else "朗读回复",
                                tint = colors.textMuted, modifier = Modifier.size(18.dp))
                        }
                    }
                }
                if (attachments.isNotEmpty()) AgentAttachmentsRow(attachments, message.uiId, active, loadThumbnail, onDownload, onImageClick)
                message.choices.forEach { card ->
                    AgentConversationChoiceCard(card, revision, card.id in pendingChoiceIds,
                        recovery(card), { onRecover(card) }) { onChoose(card, it) }
                }
                when (message.status) {
                    "cancelled" -> Text("已停止", color = colors.textMuted, fontSize = 12.sp)
                    "error" -> Text("本次回复未完成", color = colors.danger, fontSize = 12.sp)
                }
            }
        }
    }
}

/** 完整展示二维选择、描述与实际选择结果，不用 callback 编码冒充 selected_value。 */
@Composable
private fun AgentConversationChoiceCard(
    card: AgentConversationChoice,
    revision: Long,
    pending: Boolean,
    recovery: AgentChoiceRecovery?,
    onRecover: () -> Unit,
    onChoose: (AgentConversationChoiceButton) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    val rows = remember(card, revision) { agentChoiceRows(card) }
    val enabled = !pending && recovery == null && card.status != "selected"
    Column(modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(colors.chipFill).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        card.title?.takeIf { it.isNotEmpty() }?.let { Text(it, color = colors.textPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold) }
        if (card.prompt.isNotEmpty()) Text(card.prompt, color = colors.textSecondary, fontSize = 13.sp)
        rows.forEach { row ->
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { button ->
                    val selected = agentChoiceButtonSelected(card, button)
                    Column(modifier = Modifier.weight(1f).clip(RoundedCornerShape(10.dp))
                        .background(if (selected) colors.accent.copy(alpha = 0.18f) else colors.surfaceContainerHigh)
                        .clickable(enabled = enabled) { onChoose(button) }.padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(button.label, color = if (selected) colors.accent else colors.textPrimary, fontSize = 13.sp)
                        button.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = colors.textSecondary, fontSize = 12.sp) }
                    }
                }
            }
        }
        if (pending) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                CircularProgressIndicator(color = colors.accent, strokeWidth = 1.8.dp, modifier = Modifier.size(13.dp))
                Text("正在提交选择...", color = colors.textSecondary, fontSize = 12.sp)
            }
        } else if (recovery != null) {
            TextButton(onClick = onRecover) {
                Text(if (recovery == AgentChoiceRecovery.READ_ONLY) "查看最新记录" else "核对并继续")
            }
        }
        if (card.status == "selected") {
            card.selectedLabel?.let { Text("已选择：$it", color = colors.success, fontSize = 12.sp) }
            card.selectedValue?.takeIf { it.isNotEmpty() && it != card.selectedLabel }?.let { Text(it, color = colors.textSecondary, fontSize = 12.sp) }
            card.selectedDescription?.takeIf { it.isNotEmpty() }?.let { Text(it, color = colors.textSecondary, fontSize = 12.sp) }
        }
    }
}

/** 结构化工具在 segments 原位置显示，revision 同步刷新原生可变工具的进度。 */
@Composable
private fun AgentToolGroupCard(tools: List<AgentConversationTool>, revision: Long) {
    val colors = LocalMoviePilotColors.current
    val runningCount = remember(tools, revision) { tools.count { it.status == "running" } }
    val errorCount = tools.count { it.status == "error" }
    val cancelledCount = tools.count { it.status == "cancelled" }
    var expanded by remember(runningCount > 0) { mutableStateOf(runningCount > 0) }
    val headerText = when {
        runningCount > 0 -> "正在调用工具 (${tools.size}) · ${tools.lastOrNull { it.status == "running" }?.message.orEmpty()}"
        errorCount > 0 -> "工具调用完成（${tools.size} 项，${errorCount} 项异常）"
        cancelledCount > 0 -> "工具调用已停止（${cancelledCount} 项）"
        else -> "已完成 ${tools.size} 项工具调用"
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(colors.chipFill)
            .border(0.6.dp, colors.chipBorder, RoundedCornerShape(14.dp))
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth().clickable { expanded = !expanded },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (runningCount > 0) {
                CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(15.dp))
            } else {
                Icon(
                    if (errorCount > 0) Icons.Rounded.ErrorOutline else if (cancelledCount > 0) Icons.Rounded.Stop else Icons.Rounded.Build,
                    contentDescription = headerText,
                    tint = if (errorCount > 0) colors.warning else colors.success,
                    modifier = Modifier.size(16.dp),
                )
            }
            Text(
                headerText,
                color = colors.textPrimary,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Icon(
                if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                contentDescription = if (expanded) "收起工具调用详情" else "展开工具调用详情",
                tint = colors.textMuted,
                modifier = Modifier.size(18.dp),
            )
        }
        AnimatedVisibility(visible = expanded) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(top = 4.dp)) {
                tools.forEach { t ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        when (t.status) {
                            "running" -> CircularProgressIndicator(color = colors.accent, strokeWidth = 1.8.dp, modifier = Modifier.size(13.dp))
                            "error" -> Icon(Icons.Rounded.ErrorOutline, contentDescription = null, tint = colors.danger, modifier = Modifier.size(14.dp))
                            "cancelled" -> Icon(Icons.Rounded.Stop, contentDescription = "已停止", tint = colors.textMuted, modifier = Modifier.size(14.dp))
                            else -> Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = colors.success, modifier = Modifier.size(14.dp))
                        }
                        if (!t.toolName.isNullOrBlank()) {
                            NativeAdaptiveBadge(t.toolName.orEmpty(), tint = colors.accent)
                        }
                        Text(t.message, color = colors.textSecondary, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

/** 附件缩略图与文件芯片行。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AgentAttachmentsRow(
    attachments: List<AgentConversationAttachment>,
    messageID: String,
    active: AgentReplySource?,
    loadThumbnail: suspend (AgentConversationAttachment) -> ByteArray?,
    onDownload: (AgentReplySource) -> Unit,
    onImageClick: (AgentReplySource, ByteArray) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        attachments.forEach { original ->
            val item = original.copy()
            val source = AgentReplySource(messageID, item)
            val playing = active == source
            if (item.kind == "image") {
                var thumbnail by remember(source) { mutableStateOf<ByteArray?>(null) }
                var failed by remember(source) { mutableStateOf(false) }
                LaunchedEffect(source) {
                    try { thumbnail = loadThumbnail(item) }
                    catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                    catch (_: Exception) { thumbnail = null }
                    failed = thumbnail == null
                }
                Box(Modifier.size(104.dp).clip(RoundedCornerShape(14.dp))
                    .border(0.7.dp, colors.divider, RoundedCornerShape(14.dp))
                    .clickable { thumbnail?.let { onImageClick(source, it) } ?: onDownload(source) },
                    contentAlignment = Alignment.Center) {
                    if (thumbnail != null) AsyncImage(
                        model = thumbnail, contentDescription = item.name ?: "图片", contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(), onError = { thumbnail = null; failed = true })
                    else if (failed) Text("点击重试", color = colors.textSecondary, fontSize = 12.sp)
                    else CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                }
            } else {
                Row(
                    modifier = Modifier.clip(RoundedCornerShape(12.dp)).background(colors.surfaceContainerHigh)
                        .clickable { onDownload(source) }.padding(horizontal = 10.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(when {
                        playing -> Icons.Rounded.Stop
                        item.kind == "audio" -> Icons.Rounded.GraphicEq
                        else -> Icons.AutoMirrored.Rounded.InsertDriveFile
                    }, contentDescription = when {
                        playing -> "停止播放"
                        item.kind == "audio" -> "播放语音"
                        else -> "保存文件"
                    }, tint = colors.accent, modifier = Modifier.size(16.dp))
                    Text(item.name?.takeIf { it.isNotBlank() } ?: if (item.kind == "audio") "语音消息" else "文件附件",
                        color = colors.textPrimary, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

/** 附件和命令入口沿用原生面板样式，不负责业务或会话状态。 */
@Composable
private fun AgentActionCard(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    tint: Color,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(18.dp),
        color = colors.surfaceContainerHigh,
        modifier = modifier,
    ) {
        Column(
            modifier = Modifier.padding(vertical = 14.dp, horizontal = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(icon, contentDescription = label, tint = tint, modifier = Modifier.size(24.dp))
            Text(label, color = colors.textPrimary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

/**
 * 完整 Markdown 渲染引擎：
 * 支持标题（H1~H3）、围栏代码块（带语言标签与一键复制）、引用块、表格、有序/无序列表、分割线，
 * 以及行内粗体、斜体、删除线、行内代码与链接高亮。
 */
@Composable
private fun ExpressiveMarkdownContent(markdown: String) {
    val colors = LocalMoviePilotColors.current
    val clipboard = LocalClipboardManager.current
    val lines = remember(markdown) { markdown.replace("\r\n", "\n").split("\n") }

    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        var i = 0
        while (i < lines.size) {
            val raw = lines[i]
            val trimmed = raw.trim()
            when {
                trimmed.isEmpty() -> i++

                trimmed.startsWith("```") -> {
                    val lang = trimmed.removePrefix("```").trim()
                    val codeLines = mutableListOf<String>()
                    i++
                    while (i < lines.size && !lines[i].trim().startsWith("```")) {
                        codeLines.add(lines[i])
                        i++
                    }
                    if (i < lines.size) i++
                    val codeBody = codeLines.joinToString("\n")
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(if (colors.isDark) Color(0xFF0A0D14) else colors.surfaceContainerHigh)
                            .border(0.6.dp, colors.divider, RoundedCornerShape(12.dp)),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 5.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(lang.ifBlank { "code" }, color = colors.textMuted, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
                            IconButton(
                                onClick = { clipboard.setText(AnnotatedString(codeBody)) },
                            ) {
                                Icon(Icons.Rounded.ContentCopy, contentDescription = "复制代码", tint = colors.textSecondary, modifier = Modifier.size(16.dp))
                            }
                        }
                        HorizontalDivider(color = colors.divider)
                        Text(
                            text = codeBody,
                            color = colors.accent,
                            fontSize = 12.sp,
                            fontFamily = FontFamily.Monospace,
                            lineHeight = 18.sp,
                            modifier = Modifier.horizontalScroll(rememberScrollState()).padding(10.dp),
                        )
                    }
                }

                trimmed.startsWith("|") && i + 1 < lines.size && lines[i + 1].trim().contains("---") -> {
                    val tableRows = mutableListOf<List<String>>()
                    while (i < lines.size && lines[i].trim().startsWith("|")) {
                        val cells = lines[i].trim().trim('|').split("|").map { it.trim() }
                        if (!cells.all { c -> c.all { it == '-' || it == ':' || it == ' ' } }) {
                            tableRows.add(cells)
                        }
                        i++
                    }
                    if (tableRows.isNotEmpty()) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.chipFill)
                                .horizontalScroll(rememberScrollState())
                                .padding(8.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            tableRows.forEachIndexed { rIdx, cells ->
                                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                                    cells.forEach { cell ->
                                        Text(
                                            text = buildInlineMarkdown(cell, colors.accent, colors.surfaceContainerHigh),
                                            color = if (rIdx == 0) colors.textPrimary else colors.textSecondary,
                                            fontSize = 12.sp,
                                            fontWeight = if (rIdx == 0) FontWeight.Bold else FontWeight.Normal,
                                            modifier = Modifier.widthIn(min = 64.dp, max = 160.dp),
                                        )
                                    }
                                }
                                if (rIdx == 0) HorizontalDivider(color = colors.divider)
                            }
                        }
                    }
                }

                trimmed.startsWith("### ") -> {
                    Text(buildInlineMarkdown(trimmed.removePrefix("### "), colors.accent, colors.chipFill), color = colors.textPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                    i++
                }
                trimmed.startsWith("## ") -> {
                    Text(buildInlineMarkdown(trimmed.removePrefix("## "), colors.accent, colors.chipFill), color = colors.textPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                    i++
                }
                trimmed.startsWith("# ") -> {
                    Text(buildInlineMarkdown(trimmed.removePrefix("# "), colors.accent, colors.chipFill), color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.ExtraBold)
                    i++
                }

                trimmed == "---" || trimmed == "***" -> {
                    HorizontalDivider(color = colors.divider)
                    i++
                }

                trimmed.startsWith("> ") -> {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.chipFill)
                            .padding(horizontal = 10.dp, vertical = 7.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(Modifier.width(3.dp).height(18.dp).clip(CircleShape).background(colors.accent))
                        Text(
                            buildInlineMarkdown(trimmed.removePrefix("> "), colors.accent, colors.surfaceContainerHigh),
                            color = colors.textSecondary,
                            fontSize = 13.sp,
                            lineHeight = 19.sp,
                        )
                    }
                    i++
                }

                trimmed.startsWith("- ") || trimmed.startsWith("* ") -> {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("•", color = colors.accent, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                        Text(
                            buildInlineMarkdown(trimmed.drop(2), colors.accent, colors.chipFill),
                            color = colors.textSecondary,
                            fontSize = 14.sp,
                            lineHeight = 20.sp,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    i++
                }

                Regex("^\\d+\\.\\s+.*").matches(trimmed) -> {
                    val dotIdx = trimmed.indexOf('.')
                    val num = trimmed.substring(0, dotIdx + 1)
                    val body = trimmed.substring(dotIdx + 1).trim()
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(num, color = colors.accent, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                        Text(
                            buildInlineMarkdown(body, colors.accent, colors.chipFill),
                            color = colors.textSecondary,
                            fontSize = 14.sp,
                            lineHeight = 20.sp,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    i++
                }

                else -> {
                    Text(
                        text = buildInlineMarkdown(raw, colors.accent, colors.chipFill),
                        color = colors.textSecondary,
                        fontSize = 14.sp,
                        lineHeight = 20.sp,
                    )
                    i++
                }
            }
        }
    }
}

/** 普通正文中仅给完整的 HTTP 与 HTTPS 链接添加点击动作。 */
internal fun buildInlineMarkdown(text: String, accentColor: Color, codeBg: Color): AnnotatedString = buildAnnotatedString {
    val pattern = Regex("(\\*\\*[^*]+\\*\\*|~~[^~]+~~|`[^`]+`|\\[[^\\]]+\\]\\([^)]+\\)|\\*[^*]+\\*)")
    var last = 0
    for (match in pattern.findAll(text)) {
        if (match.range.first > last) append(text.substring(last, match.range.first))
        val token = match.value
        when {
            token.startsWith("**") && token.endsWith("**") -> {
                withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(token.removeSurrounding("**")) }
            }
            token.startsWith("~~") && token.endsWith("~~") -> {
                withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { append(token.removeSurrounding("~~")) }
            }
            token.startsWith("`") && token.endsWith("`") -> {
                withStyle(SpanStyle(fontFamily = FontFamily.Monospace, color = accentColor, background = codeBg)) {
                    append(" ${token.removeSurrounding("`")} ")
                }
            }
            token.startsWith("[") && token.contains("](") -> {
                val label = token.substringAfter("[").substringBefore("](")
                val target = token.substringAfter("](").dropLast(1)
                val uri = runCatching { java.net.URI(target) }.getOrNull()
                if (uri?.scheme?.lowercase() in setOf("http", "https") && !uri?.host.isNullOrEmpty() && uri?.userInfo == null) {
                    withLink(LinkAnnotation.Url(target)) {
                        withStyle(SpanStyle(color = accentColor, textDecoration = TextDecoration.Underline)) { append(label) }
                    }
                } else append(label)
            }
            token.startsWith("*") && token.endsWith("*") -> {
                withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { append(token.removeSurrounding("*")) }
            }
            else -> append(token)
        }
        last = match.range.last + 1
    }
    if (last < text.length) append(text.substring(last))
}

/** 查询系统选择器展示名称，提供方缺失时仅使用本次 URI 的非秘密文件名。 */
private fun queryFileName(context: Context, uri: Uri): String {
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
    return uri.lastPathSegment?.substringAfterLast('/')?.ifBlank { "attachment_${System.currentTimeMillis()}" }
        ?: "attachment_${System.currentTimeMillis()}"
}
