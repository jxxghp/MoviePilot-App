package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证内容失效登记表的作用域隔离、消费方独立游标与会话清理边界。 */
class ContentInvalidationTrackerTest {
    @Test
    fun normalizeOriginAndScopeKeyIgnoreDefaultPortAndTrailingSlash() {
        assertEquals("https://mp.test/base", ContentInvalidationTracker.normalizeOrigin("https://MP.test:443/base/"))
        assertEquals("http://mp.test:8080", ContentInvalidationTracker.normalizeOrigin("http://mp.test:8080/"))
        assertNull(ContentInvalidationTracker.normalizeOrigin("ftp://mp.test"))
        assertEquals(
            "https://mp.test|admin",
            ContentInvalidationTracker.scopeKey("https://MP.test:443/", "Admin"),
        )
    }

    @Test
    fun eachConsumerSeesTheSameSignalIndependently() {
        val scope = "https://multi-page.test|admin"
        ContentInvalidationTracker.clear(scope)
        ContentInvalidationTracker.mark(scope, setOf(InvalidatedContentKind.Library, InvalidatedContentKind.Subscriptions))

        assertEquals(
            setOf(InvalidatedContentKind.Library),
            ContentInvalidationTracker.consume(scope, "discover", setOf(InvalidatedContentKind.Library)),
        )
        // 发现页已消费同一标记，媒体库详情页仍须收到自己的那份。
        assertEquals(
            setOf(InvalidatedContentKind.Library),
            ContentInvalidationTracker.consume(scope, "media-library", setOf(InvalidatedContentKind.Library)),
        )
        // 同一消费方重复读取不应再次触发刷新。
        assertTrue(ContentInvalidationTracker.consume(scope, "discover", setOf(InvalidatedContentKind.Library)).isEmpty())
        assertEquals(
            setOf(InvalidatedContentKind.Subscriptions),
            ContentInvalidationTracker.consume(scope, "subscriptions", setOf(InvalidatedContentKind.Subscriptions)),
        )
    }

    @Test
    fun scopesAreIsolatedAndClearedOnSessionChange() {
        val first = "https://a.test|admin"
        val second = "https://b.test|admin"
        ContentInvalidationTracker.clear(first)
        ContentInvalidationTracker.clear(second)
        ContentInvalidationTracker.mark(first, setOf(InvalidatedContentKind.Library))

        assertTrue(ContentInvalidationTracker.consume(second, "discover", setOf(InvalidatedContentKind.Library)).isEmpty())
        ContentInvalidationTracker.clear(first)
        assertTrue(ContentInvalidationTracker.consume(first, "discover", setOf(InvalidatedContentKind.Library)).isEmpty())
    }
}
