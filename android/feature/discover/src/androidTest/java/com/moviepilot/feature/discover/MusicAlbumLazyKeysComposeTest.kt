package com.moviepilot.feature.discover

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.items as rowItems
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.moviepilot.rustbridge.MusicAlbumDto
import org.junit.Assert.assertSame
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** 仅用离线专辑夹具验证真实 Lazy 布局、筛选和 key 状态恢复，不请求后端。 */
@RunWith(AndroidJUnit4::class)
class MusicAlbumLazyKeysComposeTest {
    @get:Rule
    val compose = createComposeRule()

    private val reportedAlbum = MusicAlbumDto(
        id = "21159e3f-172e-43f6-aa7d-8e06a81fea49",
        albumId = "21159e3f-172e-43f6-aa7d-8e06a81fea49",
        title = "ARIRANG",
        source = "musicbrainz",
    )

    /** 真实网格同时测量重复条目不冲突，点击仍返回对应的原始专辑对象。 */
    @Test
    fun duplicateAlbumsAreMeasuredTogetherInGridAndClickKeepsOriginalAlbum() {
        val albums = listOf(reportedAlbum, reportedAlbum.copy(artist = "second"))
        val entries = buildMusicAlbumLazyItems(albums)
        var selected: MusicAlbumDto? = null
        compose.setContent {
            LazyVerticalGrid(columns = GridCells.Fixed(2), modifier = Modifier.size(240.dp)) {
                item(key = "header", span = { GridItemSpan(maxLineSpan) }) { Text("Music") }
                gridItems(entries, key = { it.key }) { entry ->
                    Text(
                        entry.album.title,
                        modifier = Modifier.size(80.dp).testTag(entry.key)
                            .clickable { selected = entry.album },
                    )
                }
            }
        }

        entries.forEach { compose.onNodeWithTag(it.key).assertTextEquals("ARIRANG") }
        compose.onNodeWithTag(entries[1].key).performClick()
        compose.runOnIdle { assertSame(albums[1], selected) }
    }

    /** 真实横向列表可同时测量和展示两个相同专辑，不触发重复 key 异常。 */
    @Test
    fun duplicateAlbumsAreMeasuredTogetherInMusicRow() {
        val entries = buildMusicAlbumLazyItems(listOf(reportedAlbum, reportedAlbum.copy()))
        compose.setContent {
            LazyRow(modifier = Modifier.size(240.dp, 90.dp)) {
                rowItems(entries, key = { it.key }) { entry ->
                    Text(entry.album.title, modifier = Modifier.size(80.dp).testTag(entry.key))
                }
            }
        }

        entries.forEach { compose.onNodeWithTag(it.key).assertTextEquals("ARIRANG") }
    }

    /** 筛选、数据刷新和恢复完整列表时，后续重复条目的可保存状态保持独立。 */
    @Test
    fun filterAndRefreshKeepLaterDuplicateSaveableState() {
        val first = reportedAlbum.copy(artist = "first")
        val second = reportedAlbum.copy(artist = "second")
        var albums by mutableStateOf(listOf(first, second))
        var query by mutableStateOf("")
        val secondKey = buildMusicAlbumLazyItems(albums)[1].key
        compose.setContent {
            val entries = remember(albums) { buildMusicAlbumLazyItems(albums) }
            val filtered = entries.filter { query.isEmpty() || it.album.artist.contains(query) }
            LazyVerticalGrid(columns = GridCells.Fixed(2), modifier = Modifier.size(240.dp)) {
                gridItems(filtered, key = { it.key }) { entry ->
                    var clicks by rememberSaveable { mutableStateOf(0) }
                    Text(
                        "${entry.album.artist}:$clicks",
                        modifier = Modifier.size(80.dp).testTag(entry.key).clickable { clicks++ },
                    )
                }
            }
        }

        compose.onNodeWithTag(secondKey).performClick()
        compose.runOnIdle { query = "second" }
        compose.onNodeWithTag(secondKey).assertTextEquals("second:1")
        compose.runOnIdle { albums = albums.map { it.copy(year = "2026") } }
        compose.onNodeWithTag(secondKey).assertTextEquals("second:1")
        compose.runOnIdle { query = "" }
        compose.onNodeWithTag(secondKey).assertTextEquals("second:1")
    }

    /** 模拟系统状态恢复后，字符串 key 为各个重复条目恢复各自的点击状态。 */
    @Test
    fun stringKeysRestoreEachDuplicateSaveableStateIndependently() {
        val entries = buildMusicAlbumLazyItems(listOf(reportedAlbum, reportedAlbum.copy()))
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            LazyVerticalGrid(columns = GridCells.Fixed(2), modifier = Modifier.size(240.dp)) {
                gridItems(entries, key = { it.key }) { entry ->
                    var clicks by rememberSaveable { mutableStateOf(0) }
                    Text(
                        clicks.toString(),
                        modifier = Modifier.size(80.dp).testTag(entry.key).clickable { clicks++ },
                    )
                }
            }
        }

        compose.onNodeWithTag(entries[1].key).performClick()
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithTag(entries[0].key).assertTextEquals("0")
        compose.onNodeWithTag(entries[1].key).assertTextEquals("1")
    }
}
