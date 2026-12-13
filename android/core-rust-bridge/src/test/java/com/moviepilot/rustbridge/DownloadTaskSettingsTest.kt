package com.moviepilot.rustbridge

import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class DownloadTaskSettingsTest {
    private val identity = DownloadTaskSettingsIdentity("abc123", "客厅下载器")
    private val qb = DownloadTaskSettingsCapabilities("qBittorrent")
    private val baseline = DownloadTaskSettingsForm(savePath = "/data/old", category = "Movies", downloadLimit = "100", uploadLimit = "0", ratioLimit = "-2", seedingTimeLimit = "-1")
    private val snapshot = DownloadTaskSettingsSnapshot(identity, qb, baseline)
    private fun response(body: String, status: Int = 200) = NativeHttpResponse(status, body, emptyMap())
    private fun patch(form: DownloadTaskSettingsForm) = createDownloadTaskSettingsPatch(snapshot, form)
    private fun expectFailure(block: () -> Unit) {
        try { block(); fail("Expected explicit failure") } catch (_: IllegalArgumentException) { } catch (_: IllegalStateException) { }
    }
    private fun mutation(patch: DownloadTaskSettingsPatch, results: String, success: Boolean = false, status: Int = 200): DownloadTaskSettingsMutation =
        DownloadTaskSettingsProtocol.mutation(response("""{"success":$success,"data":{"hash":"abc123","downloader":"客厅下载器","results":$results}}""", status), identity, patch)

    @Test fun unchangedSnapshotNeverSubmitsExistingValues() {
        val payload = patch(baseline)
        assertFalse(payload.hasChanges)
        assertEquals(setOf("downloader"), payload.body.keys)
        assertEquals(identity.downloader, payload.body["downloader"]?.jsonPrimitive?.content)
    }

    @Test fun changedValuesUseWebUnitsAndAllFourNumericFields() {
        val payload = patch(baseline.copy(downloadLimit = "256.5", uploadLimit = "32", ratioLimit = "2.5", seedingTimeLimit = "90"))
        assertEquals("256.5", payload.body["download_limit"]?.jsonPrimitive?.content)
        assertEquals("32", payload.body["upload_limit"]?.jsonPrimitive?.content)
        assertEquals("2.5", payload.body["ratio_limit"]?.jsonPrimitive?.content)
        assertEquals(90, payload.body["seeding_time_limit"]?.jsonPrimitive?.int)
        assertEquals(setOf("limits"), payload.operations)
    }

    @Test fun numericFormattingIsNotAChangeAndZeroIsExplicitlySent() {
        assertFalse(patch(baseline.copy(downloadLimit = "1e2", uploadLimit = "0.000", ratioLimit = "-2.0", seedingTimeLimit = "-1.0")).hasChanges)
        assertEquals(0.0, patch(baseline.copy(downloadLimit = "0")).body["download_limit"]?.jsonPrimitive?.double)
    }

    @Test fun missingNumericBaselineStillAllowsExplicitNewValue() {
        val empty = snapshot.copy(initial = DownloadTaskSettingsForm())
        val payload = createDownloadTaskSettingsPatch(empty, DownloadTaskSettingsForm(downloadLimit = "0", ratioLimit = "2"))
        assertTrue(payload.hasChanges)
        assertEquals(0, payload.body["download_limit"]?.jsonPrimitive?.int)
        assertEquals(2, payload.body["ratio_limit"]?.jsonPrimitive?.int)
    }

    @Test fun blanksDoNotClearPathCategoryOrNumericValues() {
        assertFalse(patch(DownloadTaskSettingsForm()).hasChanges)
        assertFalse(patch(baseline.copy(savePath = " /data/old ", category = " Movies ")).hasChanges)
        val payload = patch(baseline.copy(savePath = " /data/new ", category = " TV "))
        assertEquals("/data/new", payload.body["save_path"]?.jsonPrimitive?.content)
        assertEquals("TV", payload.body["category"]?.jsonPrimitive?.content)
    }

    @Test fun tagsAndTrackersAreIncrementalTrimmedAndStableDeduplicated() {
        val payload = patch(baseline.copy(tags = " New label，电影, New label\r\n电影\nTV ", trackers = " https://one.example/announce \r\nudp://two.example:6969/announce\nhttps://one.example/announce\n"))
        assertEquals(listOf("New label", "电影", "TV"), payload.body["tags"]?.jsonArray?.map { it.jsonPrimitive.content })
        assertEquals(listOf("https://one.example/announce", "udp://two.example:6969/announce"), payload.body["trackers"]?.jsonArray?.map { it.jsonPrimitive.content })
    }

    @Test fun acceptsOnlyHttpHttpsUdpTrackerUrls() {
        for (url in listOf("http://one.example/a", "HTTPS://two.example/a?passkey=fake", "udp://three.example:6969/a", "https://[::1]/a")) {
            assertTrue(url, validateDownloadTaskSettings(baseline.copy(trackers = url), qb).isEmpty())
        }
        for (url in listOf("ftp://one.example/a", "magnet:?xt=fake", "udp://", "https:///announce", "https://a b/announce", "not a URL")) {
            assertTrue(url, DownloadTaskSettingsField.TRACKERS in validateDownloadTaskSettings(baseline.copy(trackers = url), qb))
        }
    }

    @Test fun rejectsInvalidFiniteLimitsAndNegativeSpeeds() {
        for (value in listOf("NaN", "Infinity", "-Infinity", "oops", "1e400", "1e-99999999", "-0.5")) {
            val errors = validateDownloadTaskSettings(baseline.copy(downloadLimit = value, uploadLimit = value), qb)
            assertTrue(value, DownloadTaskSettingsField.DOWNLOAD_LIMIT in errors)
            assertTrue(value, DownloadTaskSettingsField.UPLOAD_LIMIT in errors)
        }
        expectFailure { patch(baseline.copy(downloadLimit = "wrong")) }
    }

    @Test fun seedingMinutesRequireIntegerButRetainDownloaderSentinels() {
        for (value in listOf("1.5", "NaN", "2147483648", "-2147483649")) {
            assertTrue(value, DownloadTaskSettingsField.SEEDING_TIME_LIMIT in validateDownloadTaskSettings(baseline.copy(seedingTimeLimit = value), qb))
        }
        assertTrue(validateDownloadTaskSettings(baseline.copy(ratioLimit = "-1", seedingTimeLimit = "-2"), qb).isEmpty())
    }

    @Test fun capabilitiesComeFromTypeNotFriendlyName() {
        val tr = DownloadTaskSettingsCapabilities(" Transmission ")
        assertTrue(tr.known); assertTrue(tr.trackers); assertTrue(tr.seedingPolicy); assertFalse(tr.category)
        val rt = DownloadTaskSettingsCapabilities("rTorrent")
        assertTrue(rt.known); assertFalse(rt.trackers); assertFalse(rt.seedingPolicy); assertFalse(rt.category)
        val rtSnapshot = snapshot.copy(capabilities = rt)
        val payload = createDownloadTaskSettingsPatch(rtSnapshot, baseline.copy(downloadLimit = "20", tags = "new", trackers = "bad", category = "new", ratioLimit = "bad", seedingTimeLimit = "bad"))
        assertEquals(setOf("downloader", "tags", "download_limit"), payload.body.keys)
        assertFalse(createDownloadTaskSettingsPatch(snapshot.copy(capabilities = DownloadTaskSettingsCapabilities("unknown")), baseline.copy(tags = "new")).hasChanges)
    }

    @Test fun failedSnapshotsAndMissingTasksNeverBecomeAnEmptyForm() {
        for (body in listOf("not json", "{}", "[]", "{\"success\":false,\"data\":[]}", "[{\"hash\":\"abc123\",\"downloader\":\"other\",\"save_path\":\"/wrong\"}]", "[{\"hash\":\"abc123\",\"downloader\":\"客厅下载器\"}]")) {
            expectFailure { DownloadTaskSettingsProtocol.snapshot(response(body), identity, qb) }
        }
        expectFailure { DownloadTaskSettingsProtocol.snapshot(response("[]", 500), identity, qb) }
    }

    @Test fun snapshotMatchesBothHashAndDownloaderAndNeverCopiesExistingTags() {
        val loaded = DownloadTaskSettingsProtocol.snapshot(response("""[
            {"hash":"abc123","downloader":"other","save_path":"/wrong"},
            {"hash":"abc123","downloader":"客厅下载器","save_path":"/correct","category":"TV","tags":["existing"],"download_limit":64.5,"upload_limit":0,"ratio_limit":-2,"seeding_time_limit":-1}
        ]"""), identity, qb)
        assertEquals("/correct", loaded.initial.savePath)
        assertEquals("64.5", loaded.initial.downloadLimit)
        assertEquals("-1", loaded.initial.seedingTimeLimit)
        assertEquals("", loaded.initial.tags)
        assertEquals("", loaded.initial.trackers)
        assertFalse(createDownloadTaskSettingsPatch(loaded, loaded.initial).hasChanges)
    }

    @Test fun duplicateOrInvalidSnapshotFieldsAreRejected() {
        val row = """{"hash":"abc123","downloader":"客厅下载器","save_path":"/old"}"""
        expectFailure { DownloadTaskSettingsProtocol.snapshot(response("[$row,$row]"), identity, qb) }
        expectFailure { DownloadTaskSettingsProtocol.snapshot(response("""[{"hash":"abc123","downloader":"客厅下载器","download_limit":"bad"}]"""), identity, qb) }
    }

    @Test fun downloaderMetadataMustMatchExactlyAndBeUnique() {
        assertEquals("transmission", DownloadTaskSettingsProtocol.capabilities(response("""[{"name":"客厅下载器","type":"transmission","config":{"password":"not-consumed"}}]"""), identity).type)
        expectFailure { DownloadTaskSettingsProtocol.capabilities(response("[]"), identity) }
        expectFailure { DownloadTaskSettingsProtocol.capabilities(response("""[{"name":"客厅下载器","type":"qbittorrent"},{"name":"客厅下载器","type":"rtorrent"}]"""), identity) }
    }

    @Test fun partialFailureAcceptsOnlyAcknowledgedOperationsAndKeepsFailedDraft() {
        val draft = baseline.copy(tags = "new", trackers = "https://one.example/a", savePath = "/data/new", category = "TV", downloadLimit = "200")
        val submitted = patch(draft)
        val receipt = mutation(submitted, """[
            {"operation":"tags","success":true,"message":"tags saved"},
            {"operation":"trackers","success":false,"message":"unsupported"},
            {"operation":"save_path","success":true,"message":"path saved"},
            {"operation":"category","success":false,"message":"denied"},
            {"operation":"limits","success":true,"message":"limits saved"}
        ]""")
        assertFalse(receipt.success)
        assertEquals(5, receipt.results.size)
        val accepted = acceptDownloadTaskSettingsChanges(snapshot, draft, submitted, receipt)
        assertEquals("", accepted.form.tags)
        assertEquals(draft.trackers, accepted.form.trackers)
        assertEquals("/data/new", accepted.snapshot.initial.savePath)
        assertEquals("200", accepted.snapshot.initial.downloadLimit)
        assertEquals("Movies", accepted.snapshot.initial.category)
        val retry = createDownloadTaskSettingsPatch(accepted.snapshot, accepted.form)
        assertEquals(setOf("downloader", "trackers", "category"), retry.body.keys)
    }

    @Test fun limitsAreOneAtomicAcknowledgementForAllFourSubmittedValues() {
        val draft = baseline.copy(downloadLimit = "200", uploadLimit = "30", ratioLimit = "3", seedingTimeLimit = "120")
        val submitted = patch(draft)
        val failed = mutation(submitted, """[{"operation":"limits","success":false,"message":"not supported"}]""")
        val failedAccepted = acceptDownloadTaskSettingsChanges(snapshot, draft, submitted, failed)
        assertEquals(baseline, failedAccepted.snapshot.initial)
        assertEquals(submitted.body, createDownloadTaskSettingsPatch(failedAccepted.snapshot, failedAccepted.form).body)
        val receipt = mutation(submitted, """[{"operation":"limits","success":true,"message":"ok"}]""", success = true)
        assertTrue(receipt.success)
        val accepted = acceptDownloadTaskSettingsChanges(snapshot, draft, submitted, receipt)
        assertFalse(createDownloadTaskSettingsPatch(accepted.snapshot, accepted.form).hasChanges)
    }

    @Test fun baselineComesFromSubmittedPayloadAndKeepsLaterIncrementalEdits() {
        val submittedForm = baseline.copy(downloadLimit = "200", tags = "one", trackers = "https://one.example/a")
        val submitted = patch(submittedForm)
        val laterForm = submittedForm.copy(downloadLimit = "300", tags = "one,two", trackers = "https://one.example/a\nhttps://two.example/a")
        val receipt = mutation(submitted, """[
            {"operation":"tags","success":true,"message":"ok"},
            {"operation":"trackers","success":true,"message":"ok"},
            {"operation":"limits","success":true,"message":"ok"}
        ]""", true)
        val accepted = acceptDownloadTaskSettingsChanges(snapshot, laterForm, submitted, receipt)
        assertEquals("200", accepted.snapshot.initial.downloadLimit)
        assertEquals("300", accepted.form.downloadLimit)
        assertEquals("two", accepted.form.tags)
        assertEquals("https://two.example/a", accepted.form.trackers)
        assertEquals(setOf("downloader", "tags", "trackers", "download_limit"), createDownloadTaskSettingsPatch(accepted.snapshot, accepted.form).body.keys)
    }

    @Test fun missingAcknowledgementsAreExplicitFailuresEvenIfEnvelopeSaysSuccess() {
        val submitted = patch(baseline.copy(tags = "new", downloadLimit = "200"))
        val receipt = mutation(submitted, """[{"operation":"tags","success":true,"message":"ok"}]""", success = true)
        assertFalse(receipt.success)
        assertTrue(receipt.results.any { it.operation == "limits" && !it.success })
        val accepted = acceptDownloadTaskSettingsChanges(snapshot, baseline.copy(tags = "new", downloadLimit = "200"), submitted, receipt)
        assertEquals("100", accepted.snapshot.initial.downloadLimit)
    }

    @Test fun explicitResultsSurviveNon2xxAndWrongTaskIsRejected() {
        val submitted = patch(baseline.copy(tags = "new", category = "TV"))
        val receipt = mutation(submitted, """[{"operation":"tags","success":true,"message":"ok"},{"operation":"category","success":false,"message":"bad"}]""", status = 409)
        assertFalse(receipt.success)
        assertTrue(receipt.results.first().success)
        expectFailure { DownloadTaskSettingsProtocol.mutation(response("""{"success":true,"data":{"hash":"other","downloader":"客厅下载器","results":[]}}"""), identity, submitted) }
        expectFailure { DownloadTaskSettingsProtocol.mutation(response("""{"success":true,"data":{"hash":"abc123","downloader":"other","results":[]}}"""), identity, submitted) }
    }

    @Test fun duplicateOrMalformedMutationAcknowledgementsAreRejected() {
        val submitted = patch(baseline.copy(tags = "new"))
        expectFailure { mutation(submitted, """[{"operation":"tags","success":true,"message":"ok"},{"operation":"tags","success":false,"message":"bad"}]""") }
        expectFailure { mutation(submitted, """[{"operation":"tags","success":"true","message":"not boolean"}]""") }
    }

    @Test fun invalidHashNeverBecomesAPathSegment() {
        for (hash in listOf("", " ", "../x", "hash/extra", "hash?x", "hash%2fx", "..")) {
            expectFailure { DownloadTaskSettingsIdentity(hash, "one").validate() }
        }
    }
}
