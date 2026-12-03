package com.moviepilot.feature.dashboard

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.moviepilot.designsystem.LocalMoviePilotColors
import com.moviepilot.designsystem.NativeAdaptivePill
import com.moviepilot.designsystem.NativeEntityLogo
import com.moviepilot.designsystem.NativeGlassSheet
import com.moviepilot.rustbridge.PluginDashboardMetaDto

/** 插件仪表盘多选面板：确认后统一保存，返回或点击遮罩丢弃本次草稿。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun PluginDashboardSelectionSheet(
    metas: List<PluginDashboardMetaDto>,
    selected: Set<String>,
    moduleEnabled: Boolean,
    onDismiss: () -> Unit,
    onApply: (Set<String>) -> Unit,
) {
    val colors = LocalMoviePilotColors.current
    // 面板打开后仅初始化一次，后台清单刷新不覆盖正在编辑的草稿。
    var draft by remember { mutableStateOf(selected.toSet()) }
    NativeGlassSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text("选择插件仪表盘", color = colors.textPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            Text(
                "可选择任意数量，按服务器返回顺序展示；仅保存在当前设备的当前实例与账号下。",
                color = colors.textSecondary,
                fontSize = 12.5.sp,
            )
            if (!moduleEnabled) {
                Text("插件仪表盘模块已隐藏，请先在“自定义我的模块”中开启。", color = colors.textSecondary, fontSize = 12.5.sp)
            }
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                NativeAdaptivePill("全选", selected = false, onClick = {
                    draft = draft + metas.map(::pluginDashboardSelectionKey)
                })
                NativeAdaptivePill("清空", selected = false, onClick = { draft = emptySet() })
                NativeAdaptivePill("默认前四", selected = false, onClick = {
                    draft = defaultPluginDashboardSelection(metas)
                })
            }
            if (metas.isEmpty()) {
                Text("当前没有可用的插件仪表盘，可关闭面板并下拉刷新后重试。", color = colors.textSecondary)
            } else {
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f, fill = false),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    items(metas, key = ::pluginDashboardSelectionKey) { meta ->
                        val checked = pluginDashboardSelectionKey(meta) in draft
                        Row(
                            modifier = Modifier.fillMaxWidth()
                                .toggleable(value = checked, role = Role.Checkbox, onValueChange = {
                                    draft = updatePluginDashboardSelection(draft, meta, it)
                                })
                                .padding(vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Checkbox(checked = checked, onCheckedChange = null)
                            NativeEntityLogo(kind = "plugin", value = meta.id, size = 32.dp)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(meta.name.ifBlank { meta.id }, color = colors.textPrimary, fontWeight = FontWeight.SemiBold)
                                Text(
                                    listOf(meta.id, meta.key).filter(String::isNotBlank).joinToString(" · "),
                                    color = colors.textSecondary,
                                    fontSize = 12.sp,
                                )
                            }
                        }
                    }
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("已选 ${selectedPluginDashboardMetas(metas, draft).size}/${metas.size}", color = colors.textSecondary, fontSize = 13.sp)
                NativeAdaptivePill(title = "完成", selected = true, onClick = { onApply(draft.toSet()) })
            }
        }
    }
}
