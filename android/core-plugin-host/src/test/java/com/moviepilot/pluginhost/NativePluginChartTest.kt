package com.moviepilot.pluginhost

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 原生插件图表 parser 的纯 JVM 回归测试，不启动 Compose 或 Android。 */
class NativePluginChartTest {
    private fun parse(json: String) = parseNativePluginChart(Json.parseToJsonElement(json).jsonObject)

    @Test fun radialBarKeepsRealPercentInsteadOfNormalizingSeriesSum() {
        val spec = parse("""{"series":[75],"options":{"chart":{"type":"radialBar"},"labels":["完成"]}}""")
        assertEquals(NativePluginChartKind.RADIAL_BAR, spec.kind)
        assertEquals(75.0, spec.series.single().points.single().y!!, 0.0)
        assertEquals("完成", spec.series.single().points.single().x)
        val multi = parse("""{"series":[75,35],"options":{"chart":{"type":"radialBar"},"labels":["完成","命中"]}}""")
        assertEquals(listOf(75.0, 35.0), multi.series.single().points.map { it.y })
    }

    @Test fun pieAndDonutAreDistinctKinds() {
        assertEquals(NativePluginChartKind.PIE, parse("""{"series":[1],"options":{"chart":{"type":"pie"}}}""").kind)
        assertEquals(NativePluginChartKind.DONUT, parse("""{"series":[1],"options":{"chart":{"type":"donut"}}}""").kind)
    }

    @Test fun parsesAllSeriesAndPreservesNullGapsAndNumericX() {
        val spec = parse("""{"series":[{"name":"A","data":[{"x":10,"y":-2},null,{"x":40,"y":5}]},{"name":"B","data":[[10,3],[40,null]]}],"options":{"chart":{"type":"line"}}}""")
        assertEquals(2, spec.series.size)
        assertEquals(3, spec.series[0].points.size)
        assertEquals(null, spec.series[0].points[1].y)
        assertEquals(10.0, spec.series[0].points[0].numericX!!, 0.0)
        assertEquals(40.0, spec.series[1].points[1].numericX!!, 0.0)
        assertEquals(-2.0, spec.series[0].points[0].y!!, 0.0)
    }

    @Test fun supportsHorizontalBarsHeightStackingAndAxisBounds() {
        val spec = parse("""{"height":240,"series":[{"name":"A","data":[1]}],"options":{"chart":{"type":"bar","stacked":true,"height":300},"plotOptions":{"bar":{"horizontal":true}},"xaxis":{"min":-5,"max":8}}}""")
        assertTrue(spec.horizontal)
        assertTrue(spec.stacked)
        assertEquals(240f, spec.heightDp)
        assertEquals(-5.0, spec.min!!, 0.0)
        assertEquals(8.0, spec.max!!, 0.0)
        assertEquals(-5.0, spec.domainMin, 0.0)
        assertEquals(8.0, spec.domainMax, 0.0)
    }

    @Test fun noDataAndAllZeroAreDifferentStates() {
        assertEquals(NativePluginChartDataState.NO_DATA, parse("""{"series":[],"options":{"chart":{"type":"line"}}}""").dataState)
        assertEquals(NativePluginChartDataState.ALL_ZERO, parse("""{"series":[{"data":[0,0]}],"options":{"chart":{"type":"line"}}}""").dataState)
        assertEquals(NativePluginChartDataState.HAS_VALUES, parse("""{"series":[{"data":[0,2]}],"options":{"chart":{"type":"line"}}}""").dataState)
    }

    @Test fun nonPositiveValuesDoNotLoseZeroInDomainByDefault() {
        val negative = parse("""{"series":[{"data":[-4,-1]}],"options":{"chart":{"type":"bar"}}}""")
        assertEquals(-4.0, negative.domainMin, 0.0)
        assertEquals(0.0, negative.domainMax, 0.0)
        assertEquals(NativePluginChartDataState.HAS_VALUES, negative.dataState)
        val positive = parse("""{"series":[{"data":[2,4]}],"options":{"chart":{"type":"bar"}}}""")
        assertEquals(0.0, positive.domainMin, 0.0)
        assertEquals(4.0, positive.domainMax, 0.0)
    }

    @Test fun explicitLegendLabelsAndColorsAreParsed() {
        val spec = parse("""{"series":[{"name":"Downloads","data":[{"x":"Mon","y":4}]}],"options":{"chart":{"type":"line"},"legend":{"show":false},"colors":["#123456"],"xaxis":{"categories":["Mon"]}}}""")
        assertFalse(spec.legend)
        assertEquals(0xFF123456L, spec.colors.first())
        assertEquals("Mon", spec.series.single().points.single().x)
    }

    @Test fun hugeSeriesIsNotSilentlyTruncated() {
        val data = (0..2000).joinToString(",")
        val spec = parse("""{"series":[{"data":[$data]}],"options":{"chart":{"type":"line"}}}""")
        assertTrue(spec.pointCountExceeded)
        assertTrue(spec.warnings.any { it.contains("2000") })
        assertEquals(2001, spec.series.single().points.size)
    }

    @Test fun stackedBarSegmentsAccumulatePositiveAndNegativeValuesIndependently() {
        val series = listOf(
            NativePluginChartSeries("A", listOf(NativePluginChartPoint("x", null, 10.0), NativePluginChartPoint("y", null, -4.0))),
            NativePluginChartSeries("B", listOf(NativePluginChartPoint("x", null, 20.0), NativePluginChartPoint("y", null, -3.0))),
            NativePluginChartSeries("C", listOf(NativePluginChartPoint("x", null, 30.0), NativePluginChartPoint("y", null, 2.0))),
            NativePluginChartSeries("D", listOf(NativePluginChartPoint("x", null, null), NativePluginChartPoint("y", null, 5.0))),
        )
        val segments = planNativePluginStackedBarSegments(series)
        assertEquals(NativePluginChartSegment(0.0, 10.0), segments[0][0])
        assertEquals(NativePluginChartSegment(10.0, 30.0), segments[1][0])
        assertEquals(NativePluginChartSegment(30.0, 60.0), segments[2][0])
        assertEquals(null, segments[3][0])
        assertEquals(NativePluginChartSegment(0.0, -4.0), segments[0][1])
        assertEquals(NativePluginChartSegment(-4.0, -7.0), segments[1][1])
        assertEquals(NativePluginChartSegment(0.0, 2.0), segments[2][1])
        assertEquals(NativePluginChartSegment(2.0, 7.0), segments[3][1])
    }

    @Test fun unsupportedTypeIsExplicitAndDoesNotPretendToRender() {
        val spec = parse("""{"series":[1],"options":{"chart":{"type":"polarArea"}}}""")
        assertEquals(NativePluginChartKind.UNSUPPORTED, spec.kind)
        assertTrue(spec.warnings.isNotEmpty())
    }
}
