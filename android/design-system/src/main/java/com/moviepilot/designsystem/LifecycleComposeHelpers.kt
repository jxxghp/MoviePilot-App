package com.moviepilot.designsystem

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.collectAsState
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner

/**
 * 宿主当前是否处于 `RESUMED`（用户可见且可交互）。
 *
 * 通知同步可能在后台 Tab 仍保持组合时触发页面刷新，用它可以把补拉限制在真正的前台，
 * 未消费的失效标记会保留到下一次 `ON_RESUME`。
 */
@Composable
fun rememberIsResumed(): Boolean {
    val lifecycleOwner = LocalLifecycleOwner.current
    val state by lifecycleOwner.lifecycle.currentStateFlow.collectAsState()
    return state == Lifecycle.State.RESUMED
}

/**
 * 每次宿主进入 `ON_RESUME` 时递增的版本号（首次组合时不触发，初始为 0）。
 *
 * 页面以它为 `LaunchedEffect` 的 key，即可在「从后台切回」「点击通知拉起」「二级页返回」时
 * 执行一次轻量补拉，而不需要让客户端常驻后台轮询全部业务列表。
 */
@Composable
fun rememberForegroundRevision(): Int {
    val lifecycleOwner = LocalLifecycleOwner.current
    var revision by remember { mutableIntStateOf(0) }
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) revision++
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    return revision
}
