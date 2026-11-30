package com.moviepilot.rustbridge

import org.junit.Assert.*
import org.junit.Test

/** 完整性必须取当前指定季的缺失信息，不能把部分入库、旧历史或失败当作完整。 */
class MediaSubscriptionCoverageTest {
    /** 空清单才证明电影完整，缺失对象即使未带具体集号也表示不完整。 */
    @Test fun moviesRequireConfirmedEmptyMissingList() {
        assertEquals(true, MediaSubscriptionCoverage.isComplete("[]", null))
        assertEquals(false, MediaSubscriptionCoverage.isComplete("[{}]", null))
        assertEquals(true, MediaSubscriptionCoverage.isComplete("""{"success":true,"data":[]}""", null))
    }

    /** 同季无论部分缺集还是全季缺失都不能默认洗版，其他季缺失不影响完整的当前季。 */
    @Test fun seasonsRemainIndependent() {
        val missing = """[{"season":1,"episodes":[2],"total_episode":12},{"season":2,"episodes":[],"total_episode":10}]"""
        assertEquals(false, MediaSubscriptionCoverage.isComplete(missing, 1))
        assertEquals(false, MediaSubscriptionCoverage.isComplete(missing, 2))
        assertEquals(true, MediaSubscriptionCoverage.isComplete(missing, 3))
        assertEquals(false, MediaSubscriptionCoverage.isComplete("[{}]", 3))
        assertEquals(false, MediaSubscriptionCoverage.isComplete("""[{"season":0,"episodes":[1]}]""", 0))
    }

    /** 格式错误、空对象和业务失败保留未知，防止网络失败被当作空清单。 */
    @Test fun failedCoverageNeverDefaultsToUpgrade() {
        for (body in listOf("{}", "null", "invalid", "[null]", """{"success":false,"data":[]}""")) {
            assertNull(body, MediaSubscriptionCoverage.isComplete(body, 1))
        }
    }
}
