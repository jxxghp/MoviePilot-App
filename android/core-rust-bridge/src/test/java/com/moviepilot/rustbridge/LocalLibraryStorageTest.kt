package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 核对新旧服务端的存储字段和跨实例编辑的写入边界。 */
class LocalLibraryStorageTest {
    /** 开关和目录共同控制服务，新客户端连接旧后端时保持原有行为。 */
    @Test fun librarySwitchUsesExplicitValueAndRevision() {
        val folder = LibraryFolder(id = "a", users = listOf(9), root = "/film")
        val snapshot = LibrarySnapshot("r1", mapOf("9" to "a"), listOf(folder))
        assertTrue(snapshot.active)
        assertFalse(snapshot.copy(enabled = false).active)
        assertFalse(snapshot.copy(enabled = true, folders = emptyList()).active)
        val body = Json.encodeToString(LibraryFolder.serializer(), snapshot.copy(enabled = true).switchCommand(false))
        assertTrue(body.contains("\"enabled\":false"))
        assertFalse(body.contains("/film"))
        val command = Json.decodeFromString(LibraryFolder.serializer(), body)
        assertEquals("r1", command.revision)
        assertEquals("set_enabled", command.action)
    }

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

    /** 草稿回传不携带预览地址，空串与省略字段含义不同。 */
    @Test fun coverSubmission() {
        val row = LibraryFolder(action = "save", coverUrl = "/api/preview")
        assertFalse(Json.encodeToString(LibraryFolder.serializer(), row.forSubmission()).contains("cover"))
        assertEquals("", row.copy(coverData = "").forSubmission().coverData)
        assertEquals("abc", row.copy(coverData = "abc").forSubmission().coverData)
        assertEquals(null, row.copy(coverData = "abc", action = "remove").forSubmission().coverData)
    }
}
