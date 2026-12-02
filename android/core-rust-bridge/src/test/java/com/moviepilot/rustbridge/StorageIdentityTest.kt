package com.moviepilot.rustbridge

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.*
import org.junit.Test

/** 回归原生消费者实际使用的身份、完整文件项与浏览回执边界。 */
class StorageIdentityTest {
    private val storages = listOf(
        StorageConfigDto("本地", "local", "local"),
        StorageConfigDto("家庭", "smb", "account-SMB-a"),
        StorageConfigDto("工作", "smb", "account-SMB-A"),
        StorageConfigDto("自定义", "plugin-provider", "plugin-account"),
    )

    /** 新选项优先精确 ID；旧类型随配置首项变化，未知 ID 和大小写均保留。 */
    @Test fun resolvesExactIdsBeforeFirstLegacyType() {
        assertEquals("account-SMB-a", StorageIdentity.resolve(storages, "smb"))
        assertEquals("account-SMB-A", StorageIdentity.resolve(storages, "account-SMB-A"))
        assertEquals("家庭", StorageIdentity.find(storages, "smb")?.name)
        assertEquals("account-SMB-A", StorageIdentity.resolve(listOf(storages[2], storages[1]), "smb"))
        assertEquals("account-smb-a", StorageIdentity.resolve(storages, "account-smb-a"))
        assertEquals("deleted-account", StorageIdentity.resolve(storages, "deleted-account"))
        assertNull(StorageIdentity.find(storages, "deleted-account"))
        assertEquals("plugin-account", StorageIdentity.resolve(storages, "plugin-provider"))
        val collision = listOf(StorageConfigDto("类型首项", "smb", "first"), StorageConfigDto("精确 ID", "other", "smb"))
        assertEquals("精确 ID", StorageIdentity.find(collision, "smb")?.name)
    }

    /** 老后端及原有两个位置参数构造方式继续工作，不把名字当身份。 */
    @Test fun decodesLegacyAndInstanceOptions() {
        val old = Json.decodeFromString<StorageConfigDto>("""{"name":"旧 SMB","type":"smb"}""")
        val current = Json.decodeFromString<StorageConfigDto>("""{"name":"自定义名称","type":"smb","id":"account-SMB-A"}""")
        assertEquals("smb", old.reference)
        assertEquals("account-SMB-A", current.reference)
        assertEquals("smb", StorageConfigDto("旧构造器", "smb").reference)
        assertEquals("smb", StorageConfigDto("空 ID", "smb", "").reference)
        assertEquals("account-SMB-A", current.copy(name = "改名").reference)
    }

    /** 原始 JSON 的远端标识、扩展对象和大整数逐项保留，只替换请求账号。 */
    @Test fun preservesCompleteFilePayload() {
        val raw = """{"storage":"smb","type":"file","path":"/same.mkv","name":"same.mkv","fileid":"same-id","parent_fileid":"same-parent","size":9007199254740993,"drive_id":"provider-drive","extra":{"nested":[1,true,null]}}"""
        val file = StorageFileDto(storage = "smb", rawJson = raw)
        val payload = file.requestPayload("account-SMB-A")
        val original = Json.parseToJsonElement(raw).jsonObject
        assertEquals(original - "storage", payload - "storage")
        assertEquals("account-SMB-A", payload["storage"]?.jsonPrimitive?.content)
        assertEquals("9007199254740993", payload["size"]?.jsonPrimitive?.content)
        assertEquals("smb", file.storage)
        assertEquals(raw, file.rawJson)
        val fallback = StorageFileDto("smb", "dir", "/media/", "media", null, 17L, "", "folder-id", "root-id", "media")
        assertEquals("folder-id", fallback.requestPayload("account-SMB-a")["fileid"]?.jsonPrimitive?.content)
        assertEquals("root-id", fallback.requestPayload()["parent_fileid"]?.jsonPrimitive?.content)
    }

    /** 同路径账号、同目录刷新以及离页后的回执都必须被正确区分。 */
    @Test fun rejectsStaleDirectoryReceipts() {
        val session = StorageDirectorySession()
        val first = session.begin("account-SMB-a", "/media/")
        assertTrue(session.accepts(first, "account-SMB-a", "/media/"))
        assertFalse(session.accepts(first, "account-SMB-A", "/media/"))
        assertFalse(session.accepts(first, "account-SMB-a", "/"))
        val refresh = session.begin("account-SMB-a", "/media/")
        assertFalse(session.accepts(first, "account-SMB-a", "/media/"))
        assertTrue(session.accepts(refresh, "account-SMB-a", "/media/"))
        session.invalidate()
        assertFalse(session.accepts(refresh, "account-SMB-a", "/media/"))
    }

    /** 父目录定位项仅在原账号内复用，路径尾斜杠差异不丢失 fileid。 */
    @Test fun keepsParentDirectoryItemsScopedToTheirAccount() {
        val session = StorageDirectorySession()
        val first = StorageFileDto(storage = "smb", type = "dir", path = "/media/", fileId = "same-folder", rawJson = """{"storage":"smb","path":"/media/","fileid":"same-folder","drive_id":"a-drive"}""")
        session.remember("account-SMB-a", first)
        assertNull(session.directory("account-SMB-A", "/media/"))
        val second = first.copy(rawJson = """{"storage":"smb","path":"/media/","fileid":"same-folder","drive_id":"b-drive"}""")
        session.remember("account-SMB-A", second)
        assertEquals("a-drive", session.directory("account-SMB-a", "/media")?.requestPayload()?.get("drive_id")?.jsonPrimitive?.content)
        assertEquals("b-drive", session.directory("account-SMB-A", "/media/")?.requestPayload()?.get("drive_id")?.jsonPrimitive?.content)
        assertEquals("account-SMB-a", session.directory("account-SMB-a", "/media/")?.storage)
        assertNull(session.directory("account-SMB-a", "/"))
    }

    /** 在根目录重复选择当前账号不能清空列表或丢弃唯一的在途回执。 */
    @Test fun sameRootSelectionKeepsTheActiveRequest() {
        val session = StorageDirectorySession()
        val request = session.begin("account-SMB-a", "/")
        assertFalse(session.invalidateForNavigation("account-SMB-a", "/", "account-SMB-a", "/"))
        assertTrue(session.accepts(request, "account-SMB-a", "/"))
        assertTrue(session.invalidateForNavigation("account-SMB-a", "/", "account-SMB-A", "/"))
        assertFalse(session.accepts(request, "account-SMB-a", "/"))
        val child = session.begin("account-SMB-A", "/media/")
        assertTrue(session.invalidateForNavigation("account-SMB-A", "/media/", "account-SMB-A", "/"))
        assertFalse(session.accepts(child, "account-SMB-A", "/media/"))
    }

    /** 相同提供方的两个账号仍不能链接；旧类型只与其固定首实例相同。 */
    @Test fun linksRequireTheSameInstance() {
        assertTrue(StorageIdentity.allowsLinks(storages, "smb", "account-SMB-a"))
        assertFalse(StorageIdentity.allowsLinks(storages, "smb", "account-SMB-A"))
        assertFalse(StorageIdentity.allowsLinks(storages, "account-SMB-a", "account-SMB-A"))
        assertTrue(StorageIdentity.allowsLinks(storages, "local", "local"))
        assertFalse(StorageIdentity.allowsLinks(storages, "missing-a", "missing-A"))
    }

    /** 两账号相同目录不能共用预设值，旧前缀与 Windows 盘符继续兼容。 */
    @Test fun downloadDirectoryUrisKeepAccountIdentity() {
        assertEquals("account-SMB-a:/same", StorageIdentity.directoryUri(storages, "smb", "/same"))
        assertEquals("account-SMB-A:/same", StorageIdentity.directoryUri(storages, "account-SMB-A", "/same"))
        assertEquals("account-SMB-a:/same", StorageIdentity.directoryUri(storages, "local", "smb:/same"))
        assertEquals("C:\\media", StorageIdentity.directoryUri(storages, "local", "C:\\media"))
        assertEquals("Z:relative", StorageIdentity.directoryUri(storages, "local", "Z:relative"))
        assertEquals("plugin-account:/same", StorageIdentity.directoryUri(storages, "plugin-provider", "/same"))
        assertEquals("deleted-ID:/same", StorageIdentity.directoryUri(storages, "deleted-ID", "/same"))
    }
}
