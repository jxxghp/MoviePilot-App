package com.moviepilot.feature.library

import org.junit.Assert.assertEquals
import org.junit.Test

/** 文件管理统一筛选完整目录，普通名称中的方括号没有特殊含义。 */
class DirectoryNameFilterTest {
    /** 验证首屏外的匹配、整名通配符与清空恢复。 */
    @Test
    fun findsTailAndRestoresDirectory() {
        val tail = "Z[剧]1.MKV"
        val names = (1..205).map { "part-$it.txt" } + tail
        assertEquals(listOf(tail), names.filter { matchesDirectoryName(it, "[剧]") })
        assertEquals(listOf(tail), names.filter { matchesDirectoryName(it, "z**[剧]?.mkv") })
        assertEquals(emptyList<String>(), names.filter { matchesDirectoryName(it, "[剧]?.mkv") })
        assertEquals(names, names.filter { matchesDirectoryName(it, "") })
    }
}
