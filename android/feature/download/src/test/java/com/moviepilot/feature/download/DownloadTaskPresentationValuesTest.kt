package com.moviepilot.feature.download

import com.moviepilot.rustbridge.DownloadTaskDto
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 下载卡片进度、速率、ETA 和文件大小边界；与标题测试拆分以便独立审阅。 */
class DownloadTaskPresentationValuesTest {
    /** NaN 和正负无穷均回到真实零进度，避免非法范围或百分比。 */
    @Test fun nonFiniteProgressIsZero() {
        listOf(Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY).forEach { progress ->
            val info = DownloadTaskDto(progress = progress).cardPresentation()
            assertEquals("0%", info.progressText)
            assertEquals(0f, info.progress, 0f)
        }
    }

    /** 限制到零至一，负数和超过百分百的数据不能溢出绘制区域。 */
    @Test fun outOfRangeProgressIsClamped() {
        val low = DownloadTaskDto(progress = -3.0).cardPresentation()
        val high = DownloadTaskDto(progress = 103.0).cardPresentation()
        assertEquals("0%", low.progressText)
        assertEquals(0f, low.progress, 0f)
        assertEquals("100%", high.progressText)
        assertEquals(1f, high.progress, 0f)
    }

    /** 文案向下取整，99.99 不能显示完成；零进度不人为添加百分之二填充。 */
    @Test fun percentageFloorsWithoutMinimumFill() {
        listOf(0.0 to "0%", 0.01 to "0%", 0.99 to "0%", 1.99 to "1%",
            40.5 to "40%", 99.99 to "99%", 100.0 to "100%").forEach { (progress, text) ->
            val info = DownloadTaskDto(progress = progress).cardPresentation()
            assertEquals(text, info.progressText)
            assertEquals((progress / 100).toFloat(), info.progress, 0.000001f)
        }
    }

    /** 速率补齐每秒单位但不重复追加，保留已有大小写并将空值展示为零。 */
    @Test fun speedSuffixAndBlankFallbackApplyToBothDirections() {
        listOf(" 2 MiB " to "2 MiB/s", " 2 MiB/s " to "2 MiB/s",
            "1 MiB/S" to "1 MiB/S", "0" to "0/s", "" to "0 B/s", "  " to "0 B/s")
            .forEach { (raw, expected) ->
                val info = DownloadTaskDto(dlspeed = raw, upspeed = raw).cardPresentation()
                assertEquals(expected, info.downloadSpeed)
                assertEquals(expected, info.uploadSpeed)
            }
    }

    /** 活动颜色只由数值前缀大于零决定，不靠字符串是否等于零判断。 */
    @Test fun numericSpeedPrefixesControlIdleFlags() {
        listOf("2 MiB", " +.5 KB/s", "1e-3 B", ".01 MiB", "2suffix").forEach { raw ->
            val info = DownloadTaskDto(dlspeed = raw, upspeed = raw).cardPresentation()
            assertTrue(raw, info.hasDownloadSpeed)
            assertTrue(raw, info.hasUploadSpeed)
        }
        listOf("", " ", "0", "0.00 MiB", "-0 KB/s", "-1 MiB", "NaN", "MiB 2").forEach { raw ->
            val info = DownloadTaskDto(dlspeed = raw, upspeed = raw).cardPresentation()
            assertFalse(raw, info.hasDownloadSpeed)
            assertFalse(raw, info.hasUploadSpeed)
        }
        val mixed = DownloadTaskDto(dlspeed = "0 B", upspeed = "1 B").cardPresentation()
        assertFalse(mixed.hasDownloadSpeed)
        assertTrue(mixed.hasUploadSpeed)
    }

    /** 暂停或停止时隐藏历史 ETA，不把剩余时间或旧速率误当成下载状态。 */
    @Test fun pausedTasksHideEtaRegardlessOfSpeeds() {
        listOf("paused", "stopped").forEach { state ->
            val info = DownloadTaskDto(state = state, leftTime = "2天3小时", dlspeed = "9 MiB").cardPresentation()
            assertFalse(info.isDownloading)
            assertEquals("已暂停", info.stateText)
            assertNull(info.remainingTime)
        }
    }

    /** 下载中只展示真实 ETA，未知占位和空格不生成剩余时间行。 */
    @Test fun downloadingEtaIsTrimmedAndMissingEstimateHidden() {
        val task = DownloadTaskDto(leftTime = " 999天23时59分59秒 ")
        assertTrue(task.cardPresentation().isDownloading)
        assertEquals("下载中", task.cardPresentation().stateText)
        assertEquals("剩余 999天23时59分59秒", task.cardPresentation().remainingTime)
        listOf("", " ", "--", " -- ").forEach { assertNull(task.copy(leftTime = it).cardPresentation().remainingTime) }
    }

    /** 文件大小使用 1024 进位、固定两位小数和 Web 的 B 至 TB 标签。 */
    @Test fun fileSizeUsesBinaryStepsAndTwoDecimals() {
        listOf(0.0 to "0.00 B", 1.0 to "1.00 B", 1023.0 to "1023.00 B",
            1024.0 to "1.00 KB", 1536.0 to "1.50 KB", -1536.0 to "-1.50 KB",
            1048576.0 to "1.00 MB", 1073741824.0 to "1.00 GB",
            1099511627776.0 to "1.00 TB", 1125899906842624.0 to "1024.00 TB")
            .forEach { (bytes, expected) ->
                assertEquals(expected, downloadCardFileSize(bytes))
                assertEquals(expected, DownloadTaskDto(size = bytes).cardPresentation().size)
            }
    }

    /** 系统为德语等逗号小数区域时仍使用点号，且测试结束恢复原区域。 */
    @Test fun fileSizeFormattingIsLocaleIndependent() {
        val previous = Locale.getDefault()
        try {
            Locale.setDefault(Locale.GERMANY)
            assertEquals("1.50 KB", downloadCardFileSize(1536.0))
            assertEquals("12.25 B", DownloadTaskDto(size = 12.25).cardPresentation().size)
        } finally {
            Locale.setDefault(previous)
        }
    }
}
