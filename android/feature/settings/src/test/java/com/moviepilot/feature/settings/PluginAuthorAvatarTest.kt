package com.moviepilot.feature.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 真实生产解析器的纯 JVM 回归；不连接 GitHub、用户实例或 Rust 动态库。 */
class PluginAuthorAvatarTest {
    @Test fun githubProfileResolvesToImageRatherThanHtml() {
        assertEquals("https://github.com/jxxghp.png?size=64", resolvePluginAuthorAvatarUrl("https://github.com/jxxghp", "显示名"))
    }

    @Test fun profileNormalizesSchemeHostAndTrailingSlash() {
        listOf("http://github.com/thsrite/", "HTTPS://GITHUB.COM/thsrite/", " https://www.github.com/thsrite ").forEach {
            assertEquals("https://github.com/thsrite.png?size=64", resolvePluginAuthorAvatarUrl(it, ""))
        }
    }

    @Test fun repositoryAndQueryUseAuthorOwnerOnly() {
        assertEquals("https://github.com/acme.png?size=64", resolvePluginAuthorAvatarUrl("https://github.com/acme/plugins/tree/main?tab=readme#header", ""))
    }

    @Test fun pngProfileDoesNotAppendDuplicateSuffix() {
        assertEquals("https://github.com/acme.png?size=64", resolvePluginAuthorAvatarUrl("https://github.com/acme.png?size=32", ""))
    }

    @Test fun jointAuthorUrlsUsePrimaryAuthor() {
        listOf(
            "https://github.com/lightolly,jxxghp",
            "https://github.com/lightolly,https://github.com/jxxghp",
            "https://github.com/lightolly，https://github.com/jxxghp",
            "https://github.com/lightolly；https://github.com/jxxghp",
        ).forEach {
            assertEquals("https://github.com/lightolly.png?size=64", resolvePluginAuthorAvatarUrl(it, "lightolly,jxxghp"))
        }
    }

    @Test fun missingOrNonGithubProfileFallsBackToCompletePrimaryHandle() {
        listOf(null, "", "https://example.invalid/about").forEach {
            assertEquals("https://github.com/andyxu8023.png?size=64", resolvePluginAuthorAvatarUrl(it, "andyxu8023，协作者"))
        }
    }

    @Test fun authorHomepageTakesPrecedenceOverDisplayName() {
        assertEquals("https://github.com/real-owner.png?size=64", resolvePluginAuthorAvatarUrl("https://github.com/real-owner", "OtherName"))
    }

    @Test fun displayNamesAreNotSplitIntoOtherPeoplesHandles() {
        listOf("Alice Smith", "作者", "Alice/Bob", "", " alice@example.invalid ", "a_b").forEach {
            assertNull(resolvePluginAuthorAvatarUrl(null, it))
        }
    }

    @Test fun invalidHandlesDoNotCreateRequests() {
        listOf("-alice", "alice-", "alice--bob", "a".repeat(40), "..", "a%2Fb").forEach {
            assertNull(resolvePluginAuthorAvatarUrl(null, it))
        }
    }

    @Test fun validBoundaryHandlesKeepTheirIdentity() {
        listOf("a", "a-b", "A9", "a".repeat(39)).forEach {
            assertEquals("https://github.com/$it.png?size=64", resolvePluginAuthorAvatarUrl(null, it))
        }
    }

    @Test fun untrustedUrlsCannotControlImageOriginOrCredentials() {
        listOf(
            "javascript:alert(1)", "file:///github.com/alice", "https://github.com.evil.invalid/alice",
            "https://github.com@evil.invalid/alice", "https://secret@github.com/alice", "//github.com/alice",
            "https://github.com/a%2Fb", "https://github.com/../alice", "https://github.com/", "not a url",
        ).forEach {
            assertNull(resolvePluginAuthorAvatarUrl(it, ""))
        }
    }

    @Test fun blankAuthorAndHomepageHaveNoNetworkCandidate() {
        assertNull(resolvePluginAuthorAvatarUrl(" \n ", " \t "))
    }
}
