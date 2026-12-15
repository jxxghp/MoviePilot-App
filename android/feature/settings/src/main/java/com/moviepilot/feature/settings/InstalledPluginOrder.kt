package com.moviepilot.feature.settings

/** 保留更新期间暂时缺席的插件位置，只把首次出现的 ID 追加到末尾。 */
internal fun mergeInstalledPluginOrder(saved: List<String>, installed: List<String>): List<String> =
    (saved + installed).distinct()

/** 仅重排当前可见的槽位，搜索隐藏和更新中的插件保持原位。 */
internal fun moveInstalledPlugin(
    order: List<String>,
    visible: List<String>,
    from: String,
    to: String,
): List<String> {
    val start = visible.indexOf(from)
    val end = visible.indexOf(to)
    if (start < 0 || end < 0 || start == end) return order
    val slots = visible.toSet()
    val moved = visible.toMutableList().apply { add(end, removeAt(start)) }.iterator()
    return order.map { if (it in slots) moved.next() else it }
}
