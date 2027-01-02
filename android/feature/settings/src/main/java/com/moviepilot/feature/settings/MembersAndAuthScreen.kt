package com.moviepilot.feature.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.rustbridge.MoviePilotRepository

/**
 * 统一的「成员与授权」管理页（对齐 iOS `NativeMembersAndAuthPage`）：
 * 管理员通过顶栏胶囊分段在「成员管理」与「渠道授权」间无缝切换；普通成员仅展示「渠道授权」个人绑定视图。
 */
@Composable
fun MembersAndAuthScreen(
    repository: MoviePilotRepository,
    currentUserName: String,
    isAdmin: Boolean = true,
    initialTab: Int = 0,
    onBack: () -> Unit,
) {
    val strings = rememberMoviePilotStrings()
    var selectedTab by rememberSaveable(initialTab, isAdmin) {
        mutableIntStateOf(if (isAdmin) initialTab.coerceIn(0, 1) else 1)
    }
    var addUserTrigger by rememberSaveable { mutableIntStateOf(0) }
    var addAuthTrigger by rememberSaveable { mutableIntStateOf(0) }
    var batchToggleTrigger by rememberSaveable { mutableIntStateOf(0) }
    var isBatchActive by rememberSaveable { mutableStateOf(false) }

    ExpressiveTintedScaffold(
        title = if (isAdmin) strings.text("成员与授权") else strings.text("渠道授权"),
        onBack = onBack,
        actions = {
            if (isAdmin && selectedTab == 0) {
                ExpressiveHeaderActionButton(
                    icon = Icons.Outlined.PersonAdd,
                    contentDescription = strings.text("新增用户"),
                    onClick = { addUserTrigger += 1 },
                )
            } else if (isAdmin) {
                ExpressiveHeaderActionButton(
                    icon = if (isBatchActive) Icons.Rounded.Check else Icons.Rounded.Checklist,
                    contentDescription = strings.text(if (isBatchActive) "退出批量管理" else "批量管理"),
                    onClick = {
                        isBatchActive = !isBatchActive
                        batchToggleTrigger += 1
                    },
                )
                ExpressiveHeaderActionButton(
                    icon = Icons.Rounded.Add,
                    contentDescription = strings.text("直接添加渠道授权"),
                    onClick = { addAuthTrigger += 1 },
                )
            }
        },
        headerExtra = if (isAdmin) {
            {
                ExpressivePillTabRow(
                    tabs = listOf(strings.text("成员管理"), strings.text("渠道授权")),
                    selectedIndex = selectedTab,
                    onSelect = {
                        selectedTab = it
                        if (it == 0) isBatchActive = false
                    },
                    onTintedHeader = true,
                )
            }
        } else {
            null
        },
    ) {
        if (isAdmin && selectedTab == 0) {
            UsersManagementScreen(
                repository = repository,
                currentUserName = currentUserName,
                onBack = onBack,
                embedded = true,
                addTrigger = addUserTrigger,
            )
        } else {
            ChannelAuthorizationScreen(
                repository = repository,
                isAdmin = isAdmin,
                onBack = onBack,
                embedded = true,
                addTrigger = addAuthTrigger,
                batchToggleTrigger = batchToggleTrigger,
            )
        }
    }
}
