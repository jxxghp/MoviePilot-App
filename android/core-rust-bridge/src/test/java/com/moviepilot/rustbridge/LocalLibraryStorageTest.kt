package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Test

/** 核对新旧服务端的存储字段和跨实例编辑的写入边界。 */
class LocalLibraryStorageTest {
    /** 旧服务未返回账号清单，默认配置不应增加旧端不认识的字段。 */
    @Test fun legacyLocalPath() {
        val option = Json.decodeFromString(LibraryFolder.serializer(), """{"root":"/movies"}""")
        assertEquals("local", option.storageKey)
        assertSame(option, option.withStorage("local"))
        assertFalse(Json.encodeToString(LibraryFolder.serializer(), option).contains("storage"))
    }

    /** 两个同类型账号具有独立标识，切换后仅清空目录和转码设置。 */
    @Test fun changeAccountPreservesMembers() {
        val snapshot = Json { ignoreUnknownKeys = true }.decodeFromString(
            LibrarySnapshot.serializer(),
            """{"revision":"r1","members":{"4":"user"},"storages":{"a":"NAS 1","b":"NAS 2"},
               "storage_types":{"a":"smb","b":"smb"},"folders":[{"storage":"a","storage_type":"smb",
               "users":[4],"allowed_ratings":{"4":["G"]},"root":"/movies"}]}""",
        )
        val old = snapshot.folders.single()
        val updated = old.withStorage("b")
        assertEquals("NAS 2", snapshot.storages[updated.storageKey])
        assertEquals("smb", snapshot.storageTypes[updated.storageKey])
        assertEquals("", updated.root)
        assertEquals(old.users, updated.users)
        assertEquals(old.ratings, updated.ratings)
        assertFalse(updated.convert)
        assertFalse(Json.encodeToString(LibraryFolder.serializer(), updated).contains("storage_type"))
    }
}
