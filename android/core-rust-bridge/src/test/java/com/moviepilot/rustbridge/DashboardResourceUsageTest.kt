package com.moviepilot.rustbridge

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 纯 JVM 回归：资源协议兼容、严格数值校验与缺失值不补零。 */
class DashboardResourceUsageTest {
    /** CPU 支持原始数字、业务包装与逐层 data 包装，零与百分百均是有效读数。 */
    @Test fun cpuAcceptsNumericPayloadsAndEnvelopes() {
        val cases = listOf(
            "0" to 0.0, "100" to 100.0, "12.75" to 12.75, "1.25e1" to 12.5,
            "  25.5 \n" to 25.5,
            """{"data":42.5}""" to 42.5,
            """{"success":true,"data":0}""" to 0.0,
            """{"success":true,"data":{"data":99.9}}""" to 99.9,
        )
        cases.forEach { (body, expected) ->
            assertEquals(body, expected, DashboardResourceUsageParser.cpuPercent(body)!!, 0.000001)
        }
    }

    /** 失败、空响应、非数字和越界读数不能变为零，也不能钳制为正常百分比。 */
    @Test fun cpuRejectsMissingMalformedFailedAndInvalidNumbers() {
        val cases = listOf(
            null, "", " ", "null", "true", "false", "{}", "[]", "[12]", "{broken}",
            """"12.5"""", "-0.01", "100.01", "NaN", "Infinity", "-Infinity", "1e309",
            "01", "+1", ".5", "0x10", """{"data":null}""", """{"usage":15}""",
            """{"success":false,"data":25}""", """{"success":"true","data":25}""",
            """{"success":null,"data":25}""", """{"success":1,"data":25}""",
            """{"data":{"success":false,"data":25}}""",
            """{"data":"NaN"}""", """{"data":{"value":25}}""",
        )
        cases.forEach { body -> assertNull(body, DashboardResourceUsageParser.cpuPercent(body)) }
    }

    /** 内存支持 usage 百分比和完整 used/total，使用先除后乘避免大数相乘溢出。 */
    @Test fun memoryAcceptsUsageAndUsedTotalIncludingWrappedData() {
        val cases = listOf(
            """{"usage":0}""" to 0.0,
            """{"usage":100}""" to 100.0,
            """{"usage":42.25,"used":1,"total":2}""" to 42.25,
            """{"used":0,"total":1024}""" to 0.0,
            """{"used":512,"total":1024}""" to 50.0,
            """{"used":1024,"total":1024}""" to 100.0,
            """{"used":1e308,"total":1e308}""" to 100.0,
            """{"success":true,"data":{"usage":25.5}}""" to 25.5,
            """{"data":{"data":{"used":1,"total":4}}}""" to 25.0,
        )
        cases.forEach { (body, expected) ->
            assertEquals(body, expected, DashboardResourceUsageParser.memoryPercent(body)!!, 0.000001)
        }
    }

    /** used 与 total 缺一不可，零分母、负数、非有限数与业务失败均不提供读数。 */
    @Test fun memoryRejectsMissingMalformedFailedAndInvalidNumbers() {
        val cases = listOf(
            null, "", "null", "{}", "[]", "20", "{broken}",
            """{"used":0}""", """{"total":1024}""", """{"used":null,"total":1024}""",
            """{"used":1,"total":0}""", """{"used":0,"total":0}""",
            """{"used":1,"total":-1}""", """{"used":-1,"total":2}""",
            """{"used":3,"total":2}""", """{"used":1e309,"total":1e309}""",
            """{"used":1,"total":1e309}""", """{"used":"1","total":2}""",
            """{"usage":null}""", """{"usage":true}""", """{"usage":"25"}""",
            """{"usage":-1}""", """{"usage":101}""", """{"usage":NaN}""",
            """{"usage":1e309}""", """{"usage":null,"used":1,"total":2}""",
            """{"usage":101,"used":1,"total":2}""",
            """{"success":false,"usage":25}""", """{"success":false,"data":{"usage":25}}""",
            """{"data":{"success":false,"usage":25}}""", """{"data":null,"usage":25}""",
            """{"success":"false","data":{"usage":25}}""",
        )
        cases.forEach { body -> assertNull(body, DashboardResourceUsageParser.memoryPercent(body)) }
    }

    /** 异常深度的包装不递归拆解，防止后端格式漂移被默默解释。 */
    @Test fun excessiveDataWrappingIsRejected() {
        val cpu = (1..10).fold("25") { value, _ -> """{"data":$value}""" }
        val memory = (1..10).fold("""{"usage":25}""") { value, _ -> """{"data":$value}""" }
        assertNull(DashboardResourceUsageParser.cpuPercent(cpu))
        assertNull(DashboardResourceUsageParser.memoryPercent(memory))
    }

    /** 公开会话标识按仓库身份和代次相等；同值但不同归属不能复用。 */
    @Test fun sessionSnapshotsAreOpaqueAndOwnerGenerationScoped() {
        val owner = Any()
        val first = DashboardResourceSessionSnapshot(owner, 7)
        val hydrated = DashboardResourceSessionSnapshot(owner, 7)
        assertEquals(first, hydrated)
        assertEquals(first.hashCode(), hydrated.hashCode())
        assertNotEquals(first, DashboardResourceSessionSnapshot(owner, 8))
        assertNotEquals(first, DashboardResourceSessionSnapshot(Any(), 7))
        assertEquals("DashboardResourceSessionSnapshot", first.toString())
        assertEquals(DashboardResourceUsageResult(null, null), DashboardResourceUsageResult())
    }
}
