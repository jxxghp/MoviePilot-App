package com.moviepilot.app

import com.moviepilot.designsystem.MainNavigation
import com.moviepilot.designsystem.MainTab
import com.moviepilot.rustcore.PermissionsFfi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** 原生入口与后端 manage/admin 权限边界及 `APP_RESOURCE_SEARCH_ENABLE` 策略一致。 */
class RoutePermissionTest {
    /** 4+1 主导航按用户权限严格过滤一级标签，且无权限标签自动隐藏不留空位。 */
    @Test fun bottomAndRailNavigationUseOnlyAuthorizedTabs() {
        val full = MainNavigation(discovery = true, canBrowse = true, subscribe = true, canSearch = true)
        assertEquals(listOf(MainTab.Discover, MainTab.Library, MainTab.Subscribe, MainTab.Dashboard), full.tabs)
        assertEquals(MainTab.Discover, full.homeTab)
        assertEquals("片库", full.title(MainTab.Library))

        val viewer = MainNavigation(discovery = false, canBrowse = true, subscribe = false, canSearch = true)
        assertEquals(listOf(MainTab.Library, MainTab.Dashboard), viewer.tabs)
        assertEquals(MainTab.Library, viewer.homeTab)

        val minimal = MainNavigation(discovery = false, canBrowse = false, subscribe = false, canSearch = false)
        assertEquals(listOf(MainTab.Dashboard), minimal.tabs)
        assertEquals(MainTab.Dashboard, minimal.homeTab)
    }

    /** 独立分类和订阅子项同时约束原生入口与深链。 */
    @Test fun libraryAgentAndSubscriptionFeaturesAreIndependent() {
        val user = PermissionsFfi(true, true, true, false, false, false, false,
            mapOf("subscribe.share" to false, "subscribe.calendar" to false))
        assertNotNull(checkRoutePermission(AppRoute.PlaybackSettings, user))
        assertNotNull(checkRoutePermission(AppRoute.Agent(), user))
        assertNotNull(checkRoutePermission(AppRoute.Calendar, user))
        assertNotNull(checkRoutePermission(AppRoute.SubscribeCommunity, user))
        val allowed = user.copy(library = true, agent = true, features = emptyMap())
        assertNull(checkRoutePermission(AppRoute.PlaybackSettings, allowed))
        assertNull(checkRoutePermission(AppRoute.Agent(), allowed))
        assertNull(checkRoutePermission(AppRoute.Calendar, allowed))
        assertNull(checkRoutePermission(AppRoute.SubscribeCommunity, allowed))
    }

    /** APP 助手关闭时在管理员权限前拦截会话，其他功能不受影响。 */
    @Test fun appAgentPolicyGatesRoutesBeforeAdministratorBypass() {
        val admin = PermissionsFfi(true, true, true, true, true, true, true, emptyMap())
        assertNotNull(checkRoutePermission(AppRoute.Agent(), admin, appAgentEnabled = false))
        assertNull(checkRoutePermission(AppRoute.Agent(), admin, appAgentEnabled = true))
        assertNull(checkRoutePermission(AppRoute.SettingsHub, admin, appAgentEnabled = false))
    }

    /** 有管理权限的普通账号可进入站点和工作流，不能进入超级管理员用户管理。 */
    @Test fun manageUserCanOpenManageRoutes() {
        val permissions = PermissionsFfi(false, false, false, true, false, false, false, emptyMap())
        assertNull(checkRoutePermission(AppRoute.Sites, permissions))
        assertNull(checkRoutePermission(AppRoute.Workflows, permissions))
        assertNotNull(checkRoutePermission(AppRoute.Users, permissions))
    }

    /** 缺少 manage 的普通账号仍被拦截，超级管理员维持既有全权限。 */
    @Test fun deniedAndAdministratorRoutesRemainProtected() {
        assertNotNull(checkRoutePermission(AppRoute.Workflows, PermissionsFfi(true, true, true, false, false, false, false, emptyMap())))
        assertNull(checkRoutePermission(AppRoute.Users, PermissionsFfi(false, false, false, false, true, true, true, emptyMap())))
    }

    /** 非超级管理员即使无任何业务子权限，也可进入设置、个人媒体服务器账号绑定及个人渠道授权页，而实例级媒体服务器与成员管理仍受保护。 */
    @Test fun nonAdminCanAccessSettingsAndPersonalMediaServerAccountBindings() {
        val memberPermissions = PermissionsFfi(false, false, false, false, false, false, false, emptyMap())
        assertNull(checkRoutePermission(AppRoute.SettingsHub, memberPermissions))
        assertNull(checkRoutePermission(AppRoute.MediaServerAccountBindings, memberPermissions))
        assertNull(checkRoutePermission(AppRoute.MembersAndAuth(initialTab = 1), memberPermissions))
        assertNotNull(checkRoutePermission(AppRoute.Users, memberPermissions))
        assertNotNull(checkRoutePermission(AppRoute.MediaServersSettings, memberPermissions))
    }

    /** 后端关闭 `APP_RESOURCE_SEARCH_ENABLE` 时，即使超级管理员也会被拦截资源搜索相关路由，而非受控路由保持放行。 */
    @Test fun resourceSearchPolicyGatesAffectedRoutesEvenForAdmin() {
        val adminPermissions = PermissionsFfi(true, true, true, true, true, true, true, emptyMap())
        val gatedRoutes = listOf(
            AppRoute.Sites,
            AppRoute.Resources("dune"),
            AppRoute.Downloads,
            AppRoute.SubscribeSearchSettings,
            AppRoute.MediaSourcesSettings,
            AppRoute.DownloadersSettings,
        )
        val nonGatedRoutes = listOf(
            AppRoute.Files(),
            AppRoute.History(),
            AppRoute.SettingsHub,
            AppRoute.GlobalSearch("dune"),
        )

        gatedRoutes.forEach { route ->
            assertNull("开启开关时应放行 $route", checkRoutePermission(route, adminPermissions, resourceSearchEnabled = true))
            assertEquals(
                "当前服务器已关闭 APP 资源搜索功能",
                checkRoutePermission(route, adminPermissions, resourceSearchEnabled = false),
            )
        }
        nonGatedRoutes.forEach { route ->
            assertNull("开启开关时非受控路由应放行 $route", checkRoutePermission(route, adminPermissions, resourceSearchEnabled = true))
            assertNull("关闭开关时非受控路由应保持放行 $route", checkRoutePermission(route, adminPermissions, resourceSearchEnabled = false))
        }
    }
    /** 关闭音乐时管理员同样不能通过深链进入音乐页，影视与设置入口保持可用。 */
    @Test fun musicPolicyGatesRoutesBeforeAdministratorBypass() {
        val admin = PermissionsFfi(true, true, true, true, true, true, true, emptyMap())
        for (route in listOf(AppRoute.Music, AppRoute.Explore("music"), AppRoute.Subscriptions("music"), AppRoute.SubscribeHistory("音乐"))) {
            assertNotNull(checkRoutePermission(route, admin, musicEnabled = false))
            assertNull(checkRoutePermission(route, admin))
        }
        assertNull(checkRoutePermission(AppRoute.Explore("tmdb_movies"), admin, musicEnabled = false))
        assertNull(checkRoutePermission(AppRoute.SettingsHub, admin, musicEnabled = false))
    }

    /** 仅沉浸、详情、画布与对话类页面隐藏底栏，主页面与常规二级列表页均保留底栏。 */
    @Test fun bottomNavHiddenOnlyForImmersiveDetailCanvasAndChatRoutes() {
        val hiddenRoutes = listOf(
            AppRoute.MediaDetail(com.moviepilot.rustbridge.MediaCardItem(title = "Dune")),
            AppRoute.MediaServerDetail(itemId = "1", server = "emby"),
            AppRoute.BlurayMenu(title = "BD"),
            AppRoute.PersonDetail(com.moviepilot.rustbridge.MediaPersonDto(id = "1", name = "Actor")),
            AppRoute.MusicAlbumDetail(com.moviepilot.rustbridge.MusicAlbumDto(id = "1", title = "Album")),
            AppRoute.MusicArtistDetail(artistId = "1", artistName = "Artist"),
            AppRoute.WorkflowCanvas(com.moviepilot.rustbridge.WorkflowItemDto(id = 1, name = "Flow")),
            AppRoute.Agent(),
            AppRoute.PluginDetail(com.moviepilot.rustbridge.PluginItemDto(id = "p1", name = "P1")),
        )
        val visibleRoutes = listOf(
            AppRoute.TabRoot,
            AppRoute.Explore(),
            AppRoute.GlobalSearch(),
            AppRoute.Calendar,
            AppRoute.SubscribeCommunity,
            AppRoute.Downloads,
            AppRoute.Files(),
            AppRoute.Workflows,
            AppRoute.SettingsHub,
            AppRoute.Appearance,
            AppRoute.Plugins(),
        )
        hiddenRoutes.forEach { route ->
            org.junit.Assert.assertTrue("应隐藏底栏: $route", shouldHideBottomNavForRoute(route))
        }
        visibleRoutes.forEach { route ->
            org.junit.Assert.assertFalse("应保留底栏: $route", shouldHideBottomNavForRoute(route))
        }
    }

}
