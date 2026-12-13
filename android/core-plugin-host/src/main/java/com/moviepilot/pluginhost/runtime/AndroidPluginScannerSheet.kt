package com.moviepilot.pluginhost.runtime

import androidx.activity.compose.BackHandler
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LocalLifecycleOwner

/** 原生扫码半屏，仅按钮和返回可取消；遮罩或滑动不能静默结束请求。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AndroidPluginScannerSheet(session: AndroidPluginScanPresentation, launcher: AndroidPluginScannerLauncher) {
    val context = LocalContext.current
    val compactHeight = LocalConfiguration.current.screenHeightDp < 480
    val lifecycleOwner = LocalLifecycleOwner.current
    val preview = remember(session) { PreviewView(context).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE } }
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = { it != SheetValue.Hidden })
    DisposableEffect(session, lifecycleOwner) {
        launcher.startCamera(session, preview, lifecycleOwner)
        onDispose {
            launcher.detached(session)
        }
    }
    ModalBottomSheet(
        onDismissRequest = { launcher.outcome(session, AndroidPluginScanOutcome.Failed("SCAN_INTERRUPTED", 409, "扫码界面已中断")) },
        sheetState = sheet,
        properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false),
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        BackHandler { launcher.cancelByUser(session) }
        Column(Modifier.fillMaxWidth().padding(20.dp)) {
            Text(session.options.prompt, Modifier.padding(bottom = 16.dp), style = MaterialTheme.typography.titleMedium)
            AndroidView(factory = { preview }, modifier = Modifier.fillMaxWidth().height(if (compactHeight) 160.dp else 320.dp))
            Button(onClick = { launcher.cancelByUser(session) }, modifier = Modifier.fillMaxWidth().padding(top = 16.dp)) { Text("取消") }
        }
    }
}
