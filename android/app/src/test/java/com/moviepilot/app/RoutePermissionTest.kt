package com.moviepilot.app

import com.moviepilot.rustcore.PermissionsFfi
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** 原生入口与后端 manage/admin 权限边界一致。 */
class RoutePermissionTest {
    /** 发现和订阅仍按各自权限门禁，管理员可管理用户。 */
    @Test fun discoveryAndSubscriptionRoutesRemainProtected() {
        assertNotNull(checkRoutePermission(AppRoute.Explore(), PermissionsFfi(false, false, false, false, false)))
        assertNull(checkRoutePermission(AppRoute.Subscriptions(), PermissionsFfi(false, false, false, false, true)))
        assertNull(checkRoutePermission(AppRoute.Users, PermissionsFfi(false, false, false, false, true)))
        assertNotNull(checkRoutePermission(AppRoute.Users, PermissionsFfi(false, false, false, false, false)))
    }

    /** 非超级管理员即使无任何业务子权限，也可进入设置与个人媒体服务器账号绑定，而实例级媒体服务器配置仍受保护。 */
    @Test fun nonAdminCanAccessSettingsAndPersonalMediaServerAccountBindings() {
        val memberPermissions = PermissionsFfi(false, false, false, false, false)
        assertNull(checkRoutePermission(AppRoute.MediaServerAccountBindings, memberPermissions))
        assertNotNull(checkRoutePermission(AppRoute.MediaServersSettings, memberPermissions))
    }
}
