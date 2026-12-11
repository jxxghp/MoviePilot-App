package com.moviepilot.feature.subscribe

import com.moviepilot.rustbridge.PluginItemDto
import com.moviepilot.rustbridge.UserIdentity
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * 页面的一代头像认证作用域。完整 token 只用于内存等值核验，不输出、不落盘，也不生成包含凭据的 toString。
 * 头像等资料水合不属于作用域键；仓库、实例、token、身份 id/name/管理员角色变化均需新建对象。
 */
internal class SubscriptionAvatarScope(
    private val repositoryOwner: Any,
    private val serverUrl: String?,
    private val token: String?,
    currentUser: UserIdentity?,
) {
    private val identityId = currentUser?.id
    private val identityName = currentUser?.name
    private val isSuperuser = currentUser?.isSuperuser
    private val directoryMutex = Mutex()
    private var usersAttempted = false
    private var pluginsAttempted = false
    private val mutableDirectory = MutableStateFlow(SubscriptionAvatarDirectory())
    private val mutableDirectoryAvatars = MutableStateFlow<Map<String, String>>(emptyMap())

    /** 本代账号与插件目录；只能按当前列表同步投影，不在刷新或新增来源时重读。 */
    val directory = mutableDirectory.asStateFlow()

    /** 兼容仅消费用户 URL 的调用者；新页面使用保留空头像账号键与插件类别的 directory。 */
    val directoryAvatars = mutableDirectoryAvatars.asStateFlow()

    /** 精确核验真实认证字段；不能用 token 尾部、头像字段或会话数据对象相等代替。 */
    fun matches(
        repositoryOwner: Any,
        serverUrl: String?,
        token: String?,
        currentUser: UserIdentity?,
    ): Boolean = this.repositoryOwner === repositoryOwner &&
        this.serverUrl == serverUrl && this.token == token &&
        identityId == currentUser?.id && identityName == currentUser?.name &&
        isSuperuser == currentUser?.isSuperuser

    /** 只有已认证管理员列表中出现其他精确名称时，才需要一次批量目录；空列表和仅自己均不读取。 */
    fun needsDirectory(ownerNames: Set<String>): Boolean = !serverUrl.isNullOrBlank() && !token.isNullOrBlank() &&
        identityId != null && isSuperuser == true && ownerNames.any { it.isNotBlank() && it != identityName }

    /** 兼容只读取账号目录的旧调用者；不占用插件目录的单次读取额度。 */
    suspend fun loadDirectoryIfNeeded(
        ownerNames: Set<String>,
        fetchUsers: suspend () -> List<UserIdentity>,
        resolveImage: (String?) -> String?,
        isCurrentScope: () -> Boolean,
    ) = loadDirectory(ownerNames, fetchUsers, null, resolveImage, isCurrentScope)

    /**
     * 同代并行各读取一次账号与已安装插件目录，失败彼此独立；只向已认证管理员按需开放。
     * 插件 icon 已经仓库标准化，不得重复调用图片代理解析器；两个结果一起提交以保证账号优先。
     */
    suspend fun loadDirectoryIfNeeded(
        ownerNames: Set<String>,
        fetchUsers: suspend () -> List<UserIdentity>,
        fetchPlugins: suspend () -> List<PluginItemDto>,
        resolveImage: (String?) -> String?,
        isCurrentScope: () -> Boolean,
    ) = loadDirectory(ownerNames, fetchUsers, fetchPlugins, resolveImage, isCurrentScope)

    /** Mutex 合并并发需求；提交前复核取消及认证代次，拒绝吞掉取消的非协作回调。 */
    private suspend fun loadDirectory(
        ownerNames: Set<String>,
        fetchUsers: suspend () -> List<UserIdentity>,
        fetchPlugins: (suspend () -> List<PluginItemDto>)?,
        resolveImage: (String?) -> String?,
        isCurrentScope: () -> Boolean,
    ) {
        currentCoroutineContext().ensureActive()
        if (needsDirectory(ownerNames) && isCurrentScope()) {
            directoryMutex.withLock {
                currentCoroutineContext().ensureActive()
                if (isCurrentScope()) coroutineScope {
                    val usersTask = if (!usersAttempted) {
                        usersAttempted = true
                        async { readDirectoryRows(fetchUsers, isCurrentScope) }
                    } else null
                    val pluginsTask = if (fetchPlugins != null && !pluginsAttempted) {
                        pluginsAttempted = true
                        async { readDirectoryRows(fetchPlugins, isCurrentScope) }
                    } else null
                    val users = usersTask?.await()
                    val plugins = pluginsTask?.await()
                    currentCoroutineContext().ensureActive()
                    if (isCurrentScope() && (users != null || plugins != null)) {
                        val current = mutableDirectory.value
                        val userAvatars = users?.let { rows ->
                            buildMap {
                                rows.forEach { user ->
                                    // 目录名不 trim；即使头像为空也保留账号键，同名账号优先于插件。
                                    if (user.name.isNotBlank() && user.name != identityName) {
                                        put(user.name, resolveImage(user.avatar)?.takeIf(String::isNotBlank))
                                    }
                                }
                            }
                        } ?: current.users
                        val pluginIcons = plugins?.let { rows ->
                            buildMap {
                                rows.forEach { plugin ->
                                    // fetchPlugins(installedOnly=true) 已限定目录，按 plugin_name 精确匹配。
                                    if (plugin.name.isNotBlank()) put(plugin.name, plugin.icon?.takeIf(String::isNotBlank))
                                }
                            }
                        } ?: current.plugins
                        currentCoroutineContext().ensureActive()
                        if (isCurrentScope()) {
                            mutableDirectory.value = SubscriptionAvatarDirectory(userAvatars, pluginIcons)
                            mutableDirectoryAvatars.value = userAvatars.mapNotNull { (name, image) -> image?.let { name to it } }.toMap()
                        }
                    }
                }
            }
        }
        currentCoroutineContext().ensureActive()
    }

    /** 单个目录失败退为空；取消必须继续传播，且网络回调返回后再验取消与代次。 */
    private suspend fun <T> readDirectoryRows(
        fetch: suspend () -> List<T>,
        isCurrentScope: () -> Boolean,
    ): List<T>? {
        currentCoroutineContext().ensureActive()
        if (!isCurrentScope()) return null
        val rows = try {
            fetch()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            emptyList()
        }
        currentCoroutineContext().ensureActive()
        return rows.takeIf { isCurrentScope() }
    }
}
