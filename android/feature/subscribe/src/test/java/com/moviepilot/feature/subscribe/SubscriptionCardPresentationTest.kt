package com.moviepilot.feature.subscribe

import com.moviepilot.rustbridge.SubscribeItemDto
import com.moviepilot.rustbridge.UserIdentity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 订阅背景回退与用户头像权限边界的本地回归。 */
class SubscriptionCardPresentationTest {
    @Test fun backdropIsPreferredAndPosterIsUsedOnlyWhenBackdropIsMissing() {
        assertEquals(
            listOf("https://image.test/backdrop.jpg"),
            subscriptionArtworkCandidates(
                SubscribeItemDto(backdrop = "https://image.test/backdrop.jpg", poster = "https://image.test/poster.jpg"),
            ),
        )
        assertEquals(
            listOf("https://image.test/poster.jpg"),
            subscriptionArtworkCandidates(SubscribeItemDto(backdrop = "null", poster = "https://image.test/poster.jpg")),
        )
        assertTrue(subscriptionArtworkCandidates(SubscribeItemDto(backdrop = "none", poster = " ")).isEmpty())
    }

    @Test fun posterToneIsIndependentFromBackdropArtworkAndOnlyFallsBackForMissingFields() {
        val sub = SubscribeItemDto(backdrop = "https://image.test/backdrop.jpg", poster = " https://image.test/poster.jpg ")
        assertEquals("https://image.test/poster.jpg", subscriptionToneImageUrl(sub))
        assertEquals(listOf("https://image.test/backdrop.jpg"), subscriptionArtworkCandidates(sub))
        // 有效 poster 即使最终加载失败，也不在图源选择层切到 backdrop。
        assertEquals("not-a-downloadable-poster", subscriptionToneImageUrl(sub.copy(poster = "not-a-downloadable-poster")))
        listOf<String?>(null, "", " ", "null", " NoNe ").forEach { missing ->
            assertEquals("https://image.test/backdrop.jpg", subscriptionToneImageUrl(sub.copy(poster = missing)))
        }
        assertNull(subscriptionToneImageUrl(SubscribeItemDto(backdrop = "null", poster = "none")))
    }

    @Test fun posterFallbackDetectionFlagsMissingOrDuplicateBackdropOnly() {
        assertFalse(
            subscriptionUsesPosterFallbackAsBackdrop(
                SubscribeItemDto(backdrop = "https://image.test/backdrop.jpg", poster = "https://image.test/poster.jpg"),
            ),
        )
        assertTrue(
            subscriptionUsesPosterFallbackAsBackdrop(
                SubscribeItemDto(backdrop = null, poster = "https://image.test/poster.jpg"),
            ),
        )
        assertTrue(
            subscriptionUsesPosterFallbackAsBackdrop(
                SubscribeItemDto(backdrop = " null ", poster = "https://image.test/poster.jpg"),
            ),
        )
        assertTrue(
            subscriptionUsesPosterFallbackAsBackdrop(
                SubscribeItemDto(backdrop = "https://image.test/poster.jpg", poster = " https://image.test/poster.jpg "),
            ),
        )
        assertFalse(
            subscriptionUsesPosterFallbackAsBackdrop(
                SubscribeItemDto(backdrop = "https://image.test/backdrop.jpg", poster = null),
            ),
        )
    }

    @Test fun onlyTrimmedNonBlankSubscriptionNamesNeedAvatarLookup() {
        assertEquals(
            setOf("alice", "Alice", "bob"),
            subscriptionOwnerNames(
                listOf(
                    SubscribeItemDto(username = " alice "), SubscribeItemDto(username = "alice"),
                    SubscribeItemDto(username = "Alice"), SubscribeItemDto(username = "\tbob\n"),
                    SubscribeItemDto(username = "   "), SubscribeItemDto(),
                ),
            ),
        )
    }

    @Test fun regularUserOnlyUsesOwnExactNameEvenIfDirectoryCacheIsProvided() {
        val urls = subscriptionUserAvatars(
            currentUser = UserIdentity(name = "alice", avatar = "data:image/png;base64,SELF"),
            ownerNames = setOf("alice", "Alice", "bob"),
            directoryAvatars = mapOf("alice" to "old:self", "Alice" to "wrong:case", "bob" to "other"),
            resolveImage = { if (it?.startsWith("data:image/") == true) "resolved:self" else null },
        )
        assertEquals(mapOf("alice" to "resolved:self"), urls)
    }

    @Test fun administratorsOnlyMapExactVisibleNamesAndNeverReplaceSelfFromDirectory() {
        val current = UserIdentity(name = "admin", isSuperuser = true, avatar = "self")
        val directory = mapOf("admin" to "stale:self", "alice" to "ALICE", "Alice" to "wrong:case", "unlisted" to "hidden")
        assertEquals(
            mapOf("alice" to "ALICE", "admin" to "self"),
            subscriptionUserAvatars(current, setOf("alice", "admin"), directory) { it },
        )
        assertEquals(
            mapOf("alice" to "ALICE"),
            subscriptionUserAvatars(current.copy(avatar = null), setOf("alice", "admin"), directory) { it },
        )
    }

    @Test fun trimsOnlySubscriptionUsernameNotIdentityOrDirectoryNames() {
        val owners = subscriptionOwnerNames(listOf(SubscribeItemDto(username = " alice ")))
        assertTrue(subscriptionUserAvatars(UserIdentity(name = " alice ", avatar = "wrong"), owners, emptyMap()) { it }.isEmpty())
        assertTrue(
            subscriptionUserAvatars(UserIdentity(name = "admin", isSuperuser = true), owners, mapOf(" alice " to "wrong")) { it }.isEmpty(),
        )
        assertEquals(
            "self",
            subscriptionUserAvatars(UserIdentity(name = "alice", avatar = "self"), owners, emptyMap()) { it }[" alice ".trim()],
        )
    }

    @Test fun listProjectionImmediatelyDropsRemovedOwnersIncludingLastOne() {
        val admin = UserIdentity(name = "admin", isSuperuser = true, avatar = "self")
        val directory = mapOf("alice" to "A", "bob" to "B")
        assertEquals(mapOf("alice" to "A"), subscriptionUserAvatars(admin, setOf("alice"), directory) { it })
        assertEquals(mapOf("bob" to "B"), subscriptionUserAvatars(admin, setOf("bob"), directory) { it })
        assertTrue(subscriptionUserAvatars(admin, emptySet(), directory) { it }.isEmpty())
        assertTrue(subscriptionUserAvatars(null, setOf("alice"), directory) { it }.isEmpty())
    }

    @Test fun hydrationOnlyChangesSelfAndDemotionImmediatelyRemovesDirectoryAvatars() {
        val admin = UserIdentity(name = "admin", isSuperuser = true)
        val directory = mapOf("alice" to "A", "admin" to "stale")
        val owners = setOf("alice", "admin")
        assertEquals(mapOf("alice" to "A"), subscriptionUserAvatars(admin, owners, directory) { it })
        assertEquals(mapOf("alice" to "A", "admin" to "hydrated"), subscriptionUserAvatars(admin.copy(avatar = "hydrated"), owners, directory) { it })
        assertEquals(mapOf("admin" to "hydrated"), subscriptionUserAvatars(admin.copy(isSuperuser = false, avatar = "hydrated"), owners, directory) { it })
    }

    @Test fun installedPluginDisplayNameUsesItsAlreadyResolvedIconWithoutAnotherResolverCall() {
        val icon = "https://server.test/plugin_icon/%E8%87%AA%E5%8A%A8%20%2B.png"
        val directory = SubscriptionAvatarDirectory(plugins = mapOf("自动订阅" to icon))
        val owners = subscriptionOwnerNames(listOf(SubscribeItemDto(username = " 自动订阅 ")))
        assertEquals(
            mapOf("自动订阅" to SubscriptionAvatarSource(icon, isPlugin = true)),
            subscriptionAvatarSources(UserIdentity(name = "admin", isSuperuser = true), owners, directory) {
                error("plugin icon must not be normalized again")
            },
        )
    }

    @Test fun exactAccountIncludingMissingAvatarTakesPrecedenceOverSameNamedInstalledPlugin() {
        val admin = UserIdentity(name = "admin", isSuperuser = true, avatar = null)
        val directory = SubscriptionAvatarDirectory(
            users = mapOf("alice" to "https://image.test/alice.png", "blank" to null),
            plugins = mapOf("admin" to "plugin:self", "alice" to "plugin:alice", "blank" to "plugin:blank"),
        )
        assertEquals(
            mapOf(
                "admin" to SubscriptionAvatarSource(),
                "alice" to SubscriptionAvatarSource("https://image.test/alice.png"),
                "blank" to SubscriptionAvatarSource(),
            ),
            subscriptionAvatarSources(admin, setOf("admin", "alice", "blank"), directory) { it },
        )
    }

    @Test fun unknownSourcesPluginIdsPrefixesEncodedNamesAndNearMatchesDoNotGuessInstalledPlugin() {
        val directory = SubscriptionAvatarDirectory(plugins = mapOf("自动订阅" to "plugin:icon", "AutoSubscribe" to "plugin:exact"))
        val owners = setOf("AutoSubscribePluginId", "plugin:自动订阅", "插件:自动订阅", "%E8%87%AA%E5%8A%A8%E8%AE%A2%E9%98%85", "autosubscribe", "自动订阅扩展", "Seerr", " ")
        assertTrue(subscriptionAvatarSources(UserIdentity(name = "admin", isSuperuser = true), owners, directory) { it }.isEmpty())
        assertEquals(
            mapOf("AutoSubscribe" to SubscriptionAvatarSource("plugin:exact", isPlugin = true)),
            subscriptionAvatarSources(UserIdentity(name = "admin", isSuperuser = true), setOf("AutoSubscribe"), directory) { it },
        )
    }

    @Test fun directoryNamesAreNotTrimmedAndKnownPluginWithoutIconStillKeepsPluginFallback() {
        val directory = SubscriptionAvatarDirectory(plugins = mapOf(" 自动订阅 " to "wrong", "missing" to null, "blank" to "  "))
        assertEquals(
            mapOf("missing" to SubscriptionAvatarSource(isPlugin = true), "blank" to SubscriptionAvatarSource(isPlugin = true)),
            subscriptionAvatarSources(UserIdentity(name = "admin", isSuperuser = true), setOf("自动订阅", "missing", "blank"), directory) { it },
        )
    }

    @Test fun resolvedProxyApiDataAndEncodedPluginUrlsRemainByteForByteUnchanged() {
        val icons = listOf(
            "https://server.test/api/v1/system/cache/image?url=https%3A%2F%2Fimage.test%2Ficon%2520%2B.png",
            "https://server.test/api/v1/plugin/file/Demo/icon.png",
            "https://server.test/plugin_icon/a%20%2B%25.png",
            "data:image/png;base64,iVBORw0KGgo=",
        )
        val plugins = icons.mapIndexed { index, icon -> "plugin$index" to icon }.toMap()
        val sources = subscriptionAvatarSources(
            UserIdentity(name = "admin", isSuperuser = true), plugins.keys, SubscriptionAvatarDirectory(plugins = plugins),
        ) { error("resolved plugin images must not be sent through generic image resolver") }
        plugins.forEach { (name, image) -> assertEquals(SubscriptionAvatarSource(image, isPlugin = true), sources[name]) }
        listOf<String?>(null, "", " ", "null", " NoNe ").forEach { image ->
            assertEquals(
                SubscriptionAvatarSource(isPlugin = true),
                subscriptionAvatarSources(
                    UserIdentity(name = "admin", isSuperuser = true), setOf("plugin"), SubscriptionAvatarDirectory(plugins = mapOf("plugin" to image)),
                ) { it }["plugin"],
            )
        }
    }

    @Test fun ordinaryUsersAndDemotionNeverConsumeCachedPluginOrOtherUserMetadata() {
        val admin = UserIdentity(name = "alice", isSuperuser = true, avatar = "self")
        val directory = SubscriptionAvatarDirectory(users = mapOf("bob" to "BOB"), plugins = mapOf("自动订阅" to "PLUGIN", "alice" to "wrong:self"))
        val owners = setOf("alice", "bob", "自动订阅")
        assertEquals(
            mapOf("alice" to SubscriptionAvatarSource("self")),
            subscriptionAvatarSources(admin.copy(isSuperuser = false), owners, directory) { it },
        )
        assertTrue(subscriptionAvatarSources(null, owners, directory) { it }.isEmpty())
        assertTrue(subscriptionAvatarSources(admin, emptySet(), directory) { it }.isEmpty())
        assertEquals(
            mapOf("自动订阅" to SubscriptionAvatarSource("PLUGIN", isPlugin = true)),
            subscriptionAvatarSources(admin, setOf("自动订阅"), directory) { it },
        )
    }
}
