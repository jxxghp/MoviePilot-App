package com.moviepilot.feature.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.moviepilot.designsystem.ExpressiveHeaderActionButton
import com.moviepilot.designsystem.ExpressivePillTabRow
import com.moviepilot.designsystem.ExpressiveTintedScaffold
import com.moviepilot.designsystem.rememberMoviePilotStrings
import com.moviepilot.rustbridge.MoviePilotRepository

/**
 * 统一的「成员与授权」管理页（对齐 iOS `NativeMembersAndAuthPage`）：
 * 通过顶栏胶囊分段在「成员管理」与「渠道授权」间无缝切换，复用全部账号权限与机器人审批能力。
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
    var selectedTab by rememberSaveable(initialTab) { mutableIntStateOf(initialTab.coerceIn(0, 1)) }
    var addUserTrigger by rememberSaveable { mutableIntStateOf(0) }
    var addAuthTrigger by rememberSaveable { mutableIntStateOf(0) }
    var batchToggleTrigger by rememberSaveable { mutableIntStateOf(0) }

    ExpressiveTintedScaffold(
        title = strings.text("成员与授权"),
        onBack = onBack,
        actions = {
            if (selectedTab == 0) {
                ExpressiveHeaderActionButton(
                    icon = Icons.Outlined.PersonAdd,
                    contentDescription = strings.text("新增用户"),
                    onClick = { addUserTrigger += 1 },
                )
            } else if (isAdmin) {
                ExpressiveHeaderActionButton(
                    icon = Icons.Rounded.Checklist,
                    contentDescription = strings.text("批量管理"),
                    onClick = { batchToggleTrigger += 1 },
                )
                ExpressiveHeaderActionButton(
                    icon = Icons.Rounded.Add,
                    contentDescription = strings.text("直接添加渠道授权"),
                    onClick = { addAuthTrigger += 1 },
                )
            }
        },
        headerExtra = {
            ExpressivePillTabRow(
                tabs = listOf(strings.text("成员管理"), strings.text("渠道授权")),
                selectedIndex = selectedTab,
                onSelect = { selectedTab = it },
                onTintedHeader = true,
            )
        },
    ) {
        if (selectedTab == 0) {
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
