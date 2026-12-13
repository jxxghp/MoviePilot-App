package com.moviepilot.rustbridge

import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

/** Offline fixtures exercise the production request planner and decoder, without any account/network. */
class DownloadTaskSettingsApiTest {
    private val identity = DownloadTaskSettingsIdentity("abc123", "客厅下载器")
    private val snapshot = DownloadTaskSettingsSnapshot(identity, DownloadTaskSettingsCapabilities("qbittorrent"), DownloadTaskSettingsForm(savePath = "/old"))
    private fun response(body: String, status: Int = 200) = NativeHttpResponse(status, body, emptyMap())
    private fun clients() = response("""[{"name":"客厅下载器","type":"qbittorrent"}]""")
    private fun tasks() = response("""[{"hash":"abc123","downloader":"客厅下载器","save_path":"/old","download_limit":0}]""")
    private fun classification(execute: Boolean = false, changed: Boolean = true) = response("""{"success":true,"data":{"hash":"abc123","downloader":"客厅下载器","category":"电影","current_save_path":"/old","target_save_path":"/movies","current_content_path":"/old/file.mkv","proposed_root_name":"Title (2020)","changed":$changed,"executed":$execute}}""")

    @Test fun loadMakesOnlyTwoReadRequestsAndTargetsExactDownloader() = runBlocking {
        val requests = mutableListOf<DownloadTaskSettingsRequest>()
        val api = DownloadTaskSettingsApi(identity) { request ->
            requests += request
            if (request.segments == listOf("download", "clients")) clients() else tasks()
        }
        val loaded = api.load()
        assertEquals("/old", loaded.initial.savePath)
        assertEquals(2, requests.size)
        assertEquals(listOf("download", "clients"), requests[0].segments)
        assertEquals(listOf("download"), requests[1].segments)
        assertEquals(listOf("name" to identity.downloader), requests[1].query)
        assertTrue(requests[1].trailingSlash)
        assertTrue(requests.all { it.method == "GET" && it.body == null })
    }

    @Test fun noRequestsHappenUntilAnApiMethodIsExplicitlyCalled() = runBlocking {
        var calls = 0
        DownloadTaskSettingsApi(identity) { calls++; error("not called") }
        assertEquals(0, calls)
    }

    @Test fun failedLoadIsExplicitAndRetryReadsAgain() = runBlocking {
        var fail = true
        val api = DownloadTaskSettingsApi(identity) { request ->
            if (request.segments.last() == "clients") clients()
            else if (fail) response("{\"success\":false,\"message\":\"offline\"}", 503) else tasks()
        }
        try { api.load(); fail("failed reads cannot return defaults") } catch (error: IllegalStateException) { assertTrue(error.message.orEmpty().contains("offline")) }
        fail = false
        assertEquals("/old", api.load().initial.savePath)
    }

    @Test fun saveUsesPatchAndKeepsAllFourNumbersInApiUnits() = runBlocking {
        val requests = mutableListOf<DownloadTaskSettingsRequest>()
        val api = DownloadTaskSettingsApi(identity) { request ->
            requests += request
            response("""{"success":true,"data":{"hash":"abc123","downloader":"客厅下载器","results":[{"operation":"limits","success":true,"message":"ok"}]}}""")
        }
        val result = api.save(snapshot, snapshot.initial.copy(downloadLimit = "128", uploadLimit = "16.5", ratioLimit = "2", seedingTimeLimit = "90"))
        assertTrue(result.success)
        val request = requests.single()
        assertEquals("PATCH", request.method)
        assertEquals(listOf("download", "abc123"), request.segments)
        val body = Json.parseToJsonElement(request.body!!).jsonObject
        assertEquals(128, body["download_limit"]!!.jsonPrimitive.int)
        assertEquals(16.5, body["upload_limit"]!!.jsonPrimitive.double, 0.0)
        assertEquals(90, body["seeding_time_limit"]!!.jsonPrimitive.int)
        assertEquals(identity.downloader, body["downloader"]!!.jsonPrimitive.content)
    }

    @Test fun noOpOrInvalidInputOrMismatchedSnapshotNeverSendsPatch() = runBlocking {
        var calls = 0
        val api = DownloadTaskSettingsApi(identity) { calls++; error("not called") }
        for ((source, form) in listOf(snapshot to snapshot.initial,
            snapshot to snapshot.initial.copy(downloadLimit = "NaN"),
            snapshot.copy(identity = identity.copy(downloader = "other")) to snapshot.initial.copy(tags = "new"))) {
            try { api.save(source, form); fail("must reject invalid request") } catch (_: IllegalArgumentException) { }
        }
        assertEquals(0, calls)
    }

    @Test fun previewIsNotExecutionAndManualCategoryInvalidatesTheOldPreviewAtUiBoundary() = runBlocking {
        val requests = mutableListOf<DownloadTaskSettingsRequest>()
        val api = DownloadTaskSettingsApi(identity) { request ->
            requests += request
            classification(Json.parseToJsonElement(request.body!!).jsonObject["execute"]!!.jsonPrimitive.boolean)
        }
        val preview = api.preview("  电影  ")
        assertFalse(preview.executed)
        assertEquals(1, requests.size)
        val previewBody = Json.parseToJsonElement(requests.single().body!!).jsonObject
        assertFalse(previewBody["execute"]!!.jsonPrimitive.boolean)
        assertEquals("电影", previewBody["media_category"]!!.jsonPrimitive.content)
        assertEquals(listOf("download", "abc123", "classify-source"), requests.single().segments)
        assertEquals("POST", requests.single().method)
        val executed = api.execute(preview)
        assertTrue(executed.executed)
        assertEquals(2, requests.size)
        val executeBody = Json.parseToJsonElement(requests.last().body!!).jsonObject
        assertTrue(executeBody["execute"]!!.jsonPrimitive.boolean)
        assertEquals("电影", executeBody["media_category"]!!.jsonPrimitive.content)
        assertEquals("/old", executeBody["expected_current_path"]!!.jsonPrimitive.content)
        assertEquals("/movies", executeBody["expected_target_path"]!!.jsonPrimitive.content)
        assertEquals("/old/file.mkv", executeBody["expected_content_path"]!!.jsonPrimitive.content)
        assertEquals("Title (2020)", executeBody["expected_root_name"]!!.jsonPrimitive.content)
    }

    @Test fun executeCarriesNullContentAndRootNameAsExplicitExpectedNulls() = runBlocking {
        var body: JsonObject? = null
        val api = DownloadTaskSettingsApi(identity) { request ->
            val execute = Json.parseToJsonElement(request.body!!).jsonObject["execute"]!!.jsonPrimitive.boolean
            if (!execute) response("""{"success":true,"data":{"hash":"abc123","downloader":"客厅下载器","category":"电影","current_save_path":"/old","target_save_path":"/new","current_content_path":null,"proposed_root_name":null,"changed":true,"executed":false}}""")
            else {
                body = Json.parseToJsonElement(request.body!!).jsonObject
                classification(execute = true)
            }
        }
        api.execute(api.preview(""))
        assertTrue(body!!["expected_content_path"] is JsonNull)
        assertTrue(body!!["expected_root_name"] is JsonNull)
    }

    @Test fun executeRequiresChangedPreviewForTheSameTaskAndDownloader() = runBlocking {
        var calls = 0
        val api = DownloadTaskSettingsApi(identity) { calls++; classification() }
        val preview = DownloadTaskSourceClassification(identity, "", "电影", "/old", "/new", "/old/item.mkv", "Title (2020)", true, false)
        for (invalid in listOf(preview.copy(changed = false), preview.copy(executed = true), preview.copy(identity = identity.copy(hash = "other")))) {
            try { api.execute(invalid); fail("cannot execute an invalid preview") } catch (_: IllegalArgumentException) { }
        }
        assertEquals(0, calls)
    }

    @Test fun noChangePreviewHasNoExecutionAndEmptyCategoryIsOmitted() = runBlocking {
        var body: JsonObject? = null
        val api = DownloadTaskSettingsApi(identity) { request -> body = Json.parseToJsonElement(request.body!!).jsonObject; classification(changed = false) }
        assertFalse(api.preview("  ").changed)
        assertFalse(body!!.containsKey("media_category"))
        assertFalse(body!!["execute"]!!.jsonPrimitive.boolean)
    }

    @Test fun businessFailureDoesNotBecomeASuccessfulPreview() = runBlocking {
        val api = DownloadTaskSettingsApi(identity) { response("""{"success":false,"message":"无法识别媒体"}""") }
        try { api.preview(""); fail("must keep error visible") } catch (error: IllegalStateException) { assertEquals("无法识别媒体", error.message) }
    }

    @Test fun cancellationIsRethrownAndNeverConvertedToEmptySnapshot() = runBlocking {
        val cancellation = CancellationException("closed")
        val api = DownloadTaskSettingsApi(identity) { throw cancellation }
        try { api.load(); fail("cancelled load cannot return a form") } catch (error: CancellationException) { assertSame(cancellation, error) }
        try { api.save(snapshot, snapshot.initial.copy(tags = "new")); fail("cancelled save cannot succeed") } catch (error: CancellationException) { assertSame(cancellation, error) }
        try { api.preview(""); fail("cancelled preview cannot succeed") } catch (error: CancellationException) { assertSame(cancellation, error) }
    }

    @Test fun cancelledReadIgnoresNonCancellableLateResponseAndDoesNotIssueNextRead() = runBlocking {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var calls = 0
        var accepted = false
        val api = DownloadTaskSettingsApi(identity) {
            calls++
            entered.complete(Unit)
            withContext(NonCancellable) { release.await() }
            clients()
        }
        val pending = launch { api.load(); accepted = true }
        entered.await()
        pending.cancel()
        release.complete(Unit)
        withTimeout(1500) { pending.join() }
        assertTrue(pending.isCancelled)
        assertFalse(accepted)
        assertEquals(1, calls)
    }

    @Test fun cancelledSaveIgnoresLateSuccessfulReceiptAndDoesNotCallSaved() = runBlocking {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var savedCallback = 0
        val api = DownloadTaskSettingsApi(identity) {
            entered.complete(Unit)
            withContext(NonCancellable) { release.await() }
            response("""{"success":true,"data":{"hash":"abc123","downloader":"客厅下载器","results":[{"operation":"tags","success":true,"message":"ok"}]}}""")
        }
        val pending = launch { api.save(snapshot, snapshot.initial.copy(tags = "new")); savedCallback++ }
        entered.await()
        pending.cancel()
        release.complete(Unit)
        withTimeout(1500) { pending.join() }
        assertTrue(pending.isCancelled)
        assertEquals(0, savedCallback)
    }

    @Test fun cancelledClassificationIgnoresLatePreview() = runBlocking {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var accepted = false
        val api = DownloadTaskSettingsApi(identity) {
            entered.complete(Unit)
            withContext(NonCancellable) { release.await() }
            classification()
        }
        val pending = launch { api.preview("电影"); accepted = true }
        entered.await()
        pending.cancel()
        release.complete(Unit)
        withTimeout(1500) { pending.join() }
        assertTrue(pending.isCancelled)
        assertFalse(accepted)
    }
}
