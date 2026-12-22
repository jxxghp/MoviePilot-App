package com.moviepilot.pluginhost

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

/** 保存成功通知的纯 JVM 回归，验证发布顺序、草稿水位和取消卸载边界，不连接宿主或 Rust。 */
class NativePluginFormRefreshNotificationTest {
    /** finish 必须先发布 saving=false 和 clean，宿主才可同步发起成功后的刷新。 */
    @Test fun publishesFinishedSavingAndDirtyBeforeNotifyingHost() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        var visibleSaving = state.isSaving
        var visibleDirty = state.isDirty
        var notifications = 0
        val events = mutableListOf<String>()
        val success = coordinateNativePluginFormSave(
            submit = { events += "submit"; true },
            isCurrent = { true },
            onSaved = {
                assertFalse(state.isSaving)
                assertFalse(state.isDirty)
                assertFalse(visibleSaving)
                assertFalse(visibleDirty)
                notifications += 1
                events += "saved"
            },
            finish = { accepted, publish ->
                assertEquals(0, notifications)
                assertTrue(accepted)
                assertTrue(publish)
                events += "finish"
                state = state.finishSave(accepted)
                visibleSaving = state.isSaving
                events += "saving:$visibleSaving"
                visibleDirty = state.isDirty
                events += "dirty:$visibleDirty"
            },
        )
        assertTrue(success)
        assertEquals(1, notifications)
        assertEquals(listOf("submit", "finish", "saving:false", "dirty:false", "saved"), events)
    }

    /** 在途保存后继续编辑仍应通知宿主刷新页面，但新编辑不能被旧提交清除。 */
    @Test fun editsDuringSuspendedSaveRemainDirtyButStillNotify() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        val submittedRevision = checkNotNull(state.savingRevision)
        val response = CompletableDeferred<Boolean>()
        var notifications = 0
        var finishCalls = 0
        val save = async(start = CoroutineStart.UNDISPATCHED) {
            coordinateNativePluginFormSave(
                submit = { response.await() },
                isCurrent = { true },
                onSaved = {
                    assertEquals(1, finishCalls)
                    assertFalse(state.isSaving)
                    assertTrue(state.isDirty)
                    assertEquals(submittedRevision, state.savedRevision)
                    notifications += 1
                },
                finish = { accepted, publish ->
                    assertTrue(accepted)
                    assertTrue(publish)
                    assertEquals(0, notifications)
                    state = state.finishSave(accepted)
                    finishCalls += 1
                },
            )
        }
        assertTrue(state.isSaving)
        assertFalse(save.isCompleted)
        state = state.edited()
        response.complete(true)
        assertTrue(save.await())
        assertEquals(1, notifications)
        assertEquals(1, finishCalls)
        assertEquals(submittedRevision + 1L, state.revision)
        assertEquals(submittedRevision, state.savedRevision)
        assertTrue(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** 业务返回 false 只释放保存互斥并保留草稿，不能发送成功通知。 */
    @Test fun falseResultKeepsDirtyAndDoesNotNotify() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        var notifications = 0
        var finishCalls = 0
        val success = coordinateNativePluginFormSave(
            submit = { false },
            isCurrent = { true },
            onSaved = { notifications += 1 },
            finish = { accepted, publish ->
                assertFalse(accepted)
                assertTrue(publish)
                state = state.finishSave(accepted)
                finishCalls += 1
            },
        )
        assertFalse(success)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertTrue(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** 保存异常原样传播并运行失败收尾，不得误报成功或清空草稿。 */
    @Test fun submitExceptionPropagatesWithoutNotification() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        val expected = IllegalStateException("synthetic save failure")
        var notifications = 0
        var finishCalls = 0
        val actual = runCatching {
            coordinateNativePluginFormSave(
                submit = { throw expected },
                isCurrent = { true },
                onSaved = { notifications += 1 },
                finish = { accepted, publish ->
                    assertFalse(accepted)
                    assertTrue(publish)
                    state = state.finishSave(accepted)
                    finishCalls += 1
                },
            )
        }.exceptionOrNull()
        assertSame(expected, actual)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertTrue(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** 协调器进入前已经取消时不提交网络请求，仍释放本次保存且不通知。 */
    @Test fun cancellationBeforeSubmitDoesNotNotifyOrCallSubmit() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        var submits = 0
        var notifications = 0
        var finishCalls = 0
        val save = launch(start = CoroutineStart.UNDISPATCHED) {
            currentCoroutineContext()[Job]!!.cancel()
            coordinateNativePluginFormSave(
                submit = { submits += 1; true },
                isCurrent = { true },
                onSaved = { notifications += 1 },
                finish = { accepted, publish ->
                    assertFalse(accepted)
                    assertFalse(publish)
                    state = state.finishSave(accepted)
                    finishCalls += 1
                },
            )
        }
        save.join()
        assertTrue(save.isCancelled)
        assertEquals(0, submits)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertTrue(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** 等待网络结果时取消必须发布 publish=false，不得通知已取消的刷新链路。 */
    @Test fun cancellationWhileAwaitingResponseDoesNotNotify() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        val response = CompletableDeferred<Boolean>()
        var notifications = 0
        var finishCalls = 0
        val save = launch(start = CoroutineStart.UNDISPATCHED) {
            coordinateNativePluginFormSave(
                submit = { response.await() },
                isCurrent = { true },
                onSaved = { notifications += 1 },
                finish = { accepted, publish ->
                    assertFalse(accepted)
                    assertFalse(publish)
                    state = state.finishSave(accepted)
                    finishCalls += 1
                },
            )
        }
        assertFalse(save.isCompleted)
        save.cancel()
        save.join()
        response.complete(true)
        assertTrue(save.isCancelled)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertTrue(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** submit 刚返回 true 就取消也不能清除 dirty 或通知，覆盖返回后的取消检查。 */
    @Test fun cancellationImmediatelyAfterAcceptedSubmitDoesNotNotify() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        var notifications = 0
        var finishCalls = 0
        val save = launch(start = CoroutineStart.UNDISPATCHED) {
            coordinateNativePluginFormSave(
                submit = { currentCoroutineContext()[Job]!!.cancel(); true },
                isCurrent = { true },
                onSaved = { notifications += 1 },
                finish = { accepted, publish ->
                    assertFalse(accepted)
                    assertFalse(publish)
                    state = state.finishSave(accepted)
                    finishCalls += 1
                },
            )
        }
        save.join()
        assertTrue(save.isCancelled)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertTrue(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** 表单在请求期间卸载后，即便服务端返回成功也只能收尾，不能通知新页面。 */
    @Test fun disposedFormDoesNotNotifyOnLateSuccess() = runBlocking {
        val lifetime = NativePluginFormLifetime()
        var state = NativePluginFormSaveState().edited().beginSave()
        val response = CompletableDeferred<Boolean>()
        var notifications = 0
        var finishCalls = 0
        val save = async(start = CoroutineStart.UNDISPATCHED) {
            coordinateNativePluginFormSave(
                submit = { response.await() },
                isCurrent = { lifetime.isCurrent },
                onSaved = { notifications += 1 },
                finish = { accepted, publish ->
                    assertFalse(accepted)
                    assertFalse(publish)
                    state = state.finishSave(accepted)
                    finishCalls += 1
                },
            )
        }
        lifetime.dispose()
        response.complete(true)
        assertFalse(save.await())
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertTrue(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** finish 同步切换文档使实例失效时，收尾前已接受的成功也不得再发送通知。 */
    @Test fun synchronousDisposalInsideFinishSuppressesNotification() = runBlocking {
        val lifetime = NativePluginFormLifetime()
        var state = NativePluginFormSaveState().edited().beginSave()
        var notifications = 0
        var finishCalls = 0
        val success = coordinateNativePluginFormSave(
            submit = { true },
            isCurrent = { lifetime.isCurrent },
            onSaved = { notifications += 1 },
            finish = { accepted, publish ->
                assertTrue(accepted)
                assertTrue(publish)
                state = state.finishSave(accepted)
                finishCalls += 1
                lifetime.dispose()
            },
        )
        assertTrue(success)
        assertFalse(lifetime.isCurrent)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertFalse(state.isDirty)
        assertFalse(state.isSaving)
    }

    /** finish 同步取消当前协程后也必须重新检查活跃性，不向宿主发送成功通知。 */
    @Test fun synchronousCancellationInsideFinishSuppressesNotification() = runBlocking {
        var state = NativePluginFormSaveState().edited().beginSave()
        var notifications = 0
        var finishCalls = 0
        val save = launch(start = CoroutineStart.UNDISPATCHED) {
            val savingJob = currentCoroutineContext()[Job]!!
            coordinateNativePluginFormSave(
                submit = { true },
                isCurrent = { true },
                onSaved = { notifications += 1 },
                finish = { accepted, publish ->
                    assertTrue(accepted)
                    assertTrue(publish)
                    state = state.finishSave(accepted)
                    finishCalls += 1
                    savingJob.cancel()
                },
            )
        }
        save.join()
        assertTrue(save.isCancelled)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
        assertFalse(state.isSaving)
    }

    /** finish 抛出异常时成功通知不得越过失败收尾，异常保持原样向上传播。 */
    @Test fun finishExceptionPropagatesWithoutNotification() = runBlocking {
        val expected = IllegalStateException("synthetic finish failure")
        var notifications = 0
        var finishCalls = 0
        val actual = runCatching {
            coordinateNativePluginFormSave(
                submit = { true },
                isCurrent = { true },
                onSaved = { notifications += 1 },
                finish = { accepted, publish ->
                    assertTrue(accepted)
                    assertTrue(publish)
                    finishCalls += 1
                    throw expected
                },
            )
        }.exceptionOrNull()
        assertSame(expected, actual)
        assertEquals(0, notifications)
        assertEquals(1, finishCalls)
    }
}
