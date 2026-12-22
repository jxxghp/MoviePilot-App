package com.moviepilot.media.subtitle

import com.moviepilot.media.subtitle.MpvSubtitleFontFallback.Candidate
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption

/** 文件与候选策略回归；字形渲染由无 font provider 的 libass 离线对照另外验证。 */
class MpvSubtitleFontFallbackTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun prefersKnownCjkWithoutEnumeratingAllSystemFonts() {
        val latin = font("Roboto-Regular.ttf")
        val cjk = font("NotoSansCJK-Regular.ttc")
        assertEquals(cjk, MpvSubtitleFontFallback.selectFont(listOf(Candidate(latin, false), Candidate(cjk, true))) {
            error("常见 CJK 字体存在时不应枚举系统字库")
        })
    }

    @Test fun oemCjkTakesPriorityOverKnownLatinFont() {
        val latin = font("Roboto-Regular.ttf")
        val oem = font("OEM-CJK.otf")
        assertEquals(oem, MpvSubtitleFontFallback.selectFont(listOf(Candidate(latin, false))) { listOf(Candidate(oem, true)) })
    }

    @Test fun skipsMissingEmptyAndDirectoryCandidates() {
        val missing = File(temporary.root, "missing.ttc")
        val empty = temporary.newFile("empty.ttc")
        val directory = temporary.newFolder("directory.ttc")
        val usable = font("usable.ttc")
        assertEquals(usable, MpvSubtitleFontFallback.selectFont(listOf(missing, empty, directory, usable).map { Candidate(it, true) }) {
            emptyList()
        })
    }

    @Test fun preservesCandidatePriorityWhenSeveralFontsAreAvailable() {
        val first = font("first.ttc")
        val second = font("second.ttc")
        assertEquals(first, MpvSubtitleFontFallback.selectFont(listOf(Candidate(first, true), Candidate(second, true))) { emptyList() })
    }

    @Test fun unavailableSystemEnumerationStillAllowsLatinFallback() {
        val latin = font("latin.ttf")
        assertEquals(latin, MpvSubtitleFontFallback.selectFont(listOf(Candidate(latin, false))) { throw SecurityException("synthetic") })
    }

    @Test fun discoversLatinFallbackWhenKnownPathsAreMissing() {
        val latin = font("OEM-Roboto.ttf")
        assertEquals(latin, MpvSubtitleFontFallback.selectFont(emptyList()) { listOf(Candidate(latin, false)) })
    }

    @Test fun noReadableFontsReturnsNullRatherThanInventingAPath() {
        assertNull(MpvSubtitleFontFallback.selectFont(listOf(Candidate(File(temporary.root, "missing"), true))) { emptyList() })
    }

    @Test fun publishesExactSubfontPathWithoutCopyingOrChangingSystemFile() {
        val source = font("system-cjk.ttc")
        val original = source.readBytes()
        val config = File(temporary.root, "private/mpv")
        val target = MpvSubtitleFontFallback.install(config, source)
        assertEquals(File(config, "subfont.ttf"), target)
        assertTrue(Files.isSymbolicLink(target.toPath()))
        assertEquals(source.toPath().toAbsolutePath(), Files.readSymbolicLink(target.toPath()))
        assertArrayEquals(original, source.readBytes())
        assertArrayEquals(original, target.readBytes())
        assertEquals(listOf("subfont.ttf"), config.listFiles()!!.map { it.name })
    }

    @Test fun sameFontDoesNotRewriteExistingLink() {
        val source = font("stable.ttc")
        val config = temporary.newFolder("stable-config")
        val target = MpvSubtitleFontFallback.install(config, source).toPath()
        val before = Files.getLastModifiedTime(target, LinkOption.NOFOLLOW_LINKS)
        MpvSubtitleFontFallback.install(config, source)
        assertEquals(before, Files.getLastModifiedTime(target, LinkOption.NOFOLLOW_LINKS))
        assertEquals(listOf("subfont.ttf"), config.listFiles()!!.map { it.name })
    }

    @Test fun replacesObsoleteLinkAndLeavesImportedFontsAndSettingsUntouched() {
        val old = font("old.ttc")
        val current = font("current.ttc")
        val config = temporary.newFolder("replace-config")
        val imported = File(config, "fonts/imported.otf").apply { parentFile!!.mkdirs(); writeText("imported") }
        val mode = File(config, "fonts_mode.txt").apply { writeText("system") }
        val order = File(config, "fonts_order.txt").apply { writeText("imported.otf") }
        val conf = File(config, "fonts.conf").apply { writeText("synthetic-existing-config") }
        val target = MpvSubtitleFontFallback.install(config, old)
        MpvSubtitleFontFallback.install(config, current)
        assertEquals(current.toPath().toAbsolutePath(), Files.readSymbolicLink(target.toPath()))
        assertEquals("imported", imported.readText())
        assertEquals("system", mode.readText())
        assertEquals("imported.otf", order.readText())
        assertEquals("synthetic-existing-config", conf.readText())
        assertTrue(old.isFile)
    }

    @Test fun replacesDanglingLinkAfterSystemFontPathChanges() {
        val config = temporary.newFolder("dangling-config")
        val target = File(config, "subfont.ttf")
        Files.createSymbolicLink(target.toPath(), File(temporary.root, "removed.ttc").toPath())
        val current = font("updated.ttc")
        MpvSubtitleFontFallback.install(config, current)
        assertTrue(target.isFile)
        assertEquals(current.toPath(), Files.readSymbolicLink(target.toPath()))
    }

    @Test fun missingNewSourceDoesNotRemoveLastUsableFallback() {
        val source = font("last-good.ttc")
        val config = temporary.newFolder("retain-config")
        val target = MpvSubtitleFontFallback.install(config, source)
        assertThrows(IllegalArgumentException::class.java) { MpvSubtitleFontFallback.install(config, File(temporary.root, "missing.ttc")) }
        assertTrue(target.isFile)
        assertEquals(source.toPath(), Files.readSymbolicLink(target.toPath()))
    }

    @Test fun failedPublicationCleansTemporaryLinkAndPreservesExistingTarget() {
        val config = temporary.newFolder("blocked-config")
        val target = File(config, "subfont.ttf").apply { mkdirs() }
        val marker = File(target, "keep").apply { writeText("keep") }
        assertThrows(Exception::class.java) { MpvSubtitleFontFallback.install(config, font("source.ttc")) }
        assertEquals("keep", marker.readText())
        assertEquals(listOf("subfont.ttf"), config.listFiles()!!.map { it.name })
    }

    @Test fun invalidConfigDirectoryNeverTouchesFontSource() {
        val config = font("not-a-directory")
        val source = font("source2.ttc")
        val bytes = source.readBytes()
        assertThrows(IllegalStateException::class.java) { MpvSubtitleFontFallback.install(config, source) }
        assertArrayEquals(bytes, source.readBytes())
        assertFalse(File(config, "subfont.ttf").exists())
    }

    @Test fun systemModeUsesNonEmptyIsolatedDirectoryAndCanRestoreImportedFonts() {
        val config = temporary.newFolder("mode-config")
        val imported = File(SubtitleFontStore.mpvFontsDir(config, false), "user.otf").apply { writeText("user-font") }
        val fallback = MpvSubtitleFontFallback.install(config, font("mode-fallback.ttc"))
        val disabled = SubtitleFontStore.mpvFontsDir(config, true)
        assertEquals(File(config, "system-fonts-only"), disabled)
        assertTrue(disabled.absolutePath.isNotBlank())
        assertTrue(disabled.isDirectory)
        assertEquals(0, disabled.listFiles()!!.size)
        assertEquals("user-font", imported.readText())
        assertTrue(fallback.isFile)
        assertEquals(imported.parentFile, SubtitleFontStore.mpvFontsDir(config, false))
        assertTrue(imported.isFile)
    }

    @Test fun invalidAndTruncatedHeadersCannotHideAValidFallback() {
        val invalid = temporary.newFile("not-a-font.ttc").apply { writeText("not a font at all") }
        val truncated = temporary.newFile("truncated.ttf").apply { writeBytes(byteArrayOf(0, 1, 0, 0)) }
        val valid = font("valid.otf")
        assertEquals(valid, MpvSubtitleFontFallback.selectFont(listOf(invalid, truncated, valid).map { Candidate(it, true) }) { emptyList() })
    }

    @Test fun acceptsTrueTypeOpenTypeAndCollectionSignaturesRegardlessOfExtension() {
        listOf(0x00010000, 0x4F54544F, 0x74746366, 0x74727565).forEachIndexed { index, signature ->
            val source = temporary.newFile("signature-$index.ttf").apply {
                java.io.DataOutputStream(outputStream()).use { it.writeInt(signature); it.writeLong(0L) }
            }
            assertEquals(source, MpvSubtitleFontFallback.selectFont(listOf(Candidate(source, true))) { emptyList() })
        }
    }

    private fun font(name: String): File = temporary.newFile(name).apply {
        writeBytes(byteArrayOf(0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    }
}
