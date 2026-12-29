package com.moviepilot.app

import com.moviepilot.rustcore.PermissionsFfi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** 原生入口与后端 manage/admin 权限边界及 `APP_RESOURCE_SEARCH_ENABLE` 策略一致。 */
class RoutePermissionTest {
    /** APP 助手关闭时在管理员权限前拦截会话与设置，其他功能不受影响。 */
    @Test fun appAgentPolicyGatesRoutesBeforeAdministratorBypass() {
        val admin = PermissionsFfi(true, true, true, true, true)
        for (route in listOf(AppRoute.Agent(), AppRoute.AssistantSettings)) {
            assertNotNull(checkRoutePermission(route, admin, appAgentEnabled = false))
            assertNull(checkRoutePermission(route, admin, appAgentEnabled = true))
        }
        assertNull(checkRoutePermission(AppRoute.SettingsHub, admin, appAgentEnabled = false))
    }

    /** 有管理权限的普通账号可进入站点和工作流，不能进入超级管理员用户管理。 */
    @Test fun manageUserCanOpenManageRoutes() {
        val permissions = PermissionsFfi(false, false, false, true, false)
        assertNull(checkRoutePermission(AppRoute.Sites, permissions))
        assertNull(checkRoutePermission(AppRoute.Workflows, permissions))
        assertNotNull(checkRoutePermission(AppRoute.Users, permissions))
        assertNotNull(checkRoutePermission(AppRoute.SystemSettings, permissions))
    }

    /** 缺少 manage 的普通账号仍被拦截，超级管理员维持既有全权限。 */
    @Test fun deniedAndAdministratorRoutesRemainProtected() {
        assertNotNull(checkRoutePermission(AppRoute.Workflows, PermissionsFfi(true, true, true, false, false)))
        assertNull(checkRoutePermission(AppRoute.Users, PermissionsFfi(false, false, false, false, true)))
    }

    /** 非超级管理员即使无任何业务子权限，也可进入设置与个人媒体服务器账号绑定，而实例级媒体服务器配置仍受保护。 */
    @Test fun nonAdminCanAccessSettingsAndPersonalMediaServerAccountBindings() {
        val memberPermissions = PermissionsFfi(false, false, false, false, false)
        assertNull(checkRoutePermission(AppRoute.SettingsHub, memberPermissions))
        assertNull(checkRoutePermission(AppRoute.MediaServerAccountBindings, memberPermissions))
        assertNotNull(checkRoutePermission(AppRoute.MediaServersSettings, memberPermissions))
    }

    /** 后端关闭 `APP_RESOURCE_SEARCH_ENABLE` 时，即使超级管理员也会被拦截资源搜索相关路由，而非受控路由保持放行。 */
    @Test fun resourceSearchPolicyGatesAffectedRoutesEvenForAdmin() {
        val adminPermissions = PermissionsFfi(true, true, true, true, true)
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
            AppRoute.SystemSettings,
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
        val admin = PermissionsFfi(true, true, true, true, true)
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
