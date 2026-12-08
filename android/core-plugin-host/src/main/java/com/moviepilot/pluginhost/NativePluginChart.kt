package com.moviepilot.pluginhost

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** 图表类别及其原生渲染语义。 */
enum class NativePluginChartKind { PIE, DONUT, RADIAL_BAR, BAR, LINE, AREA, UNSUPPORTED }

/** 一个点；y=null 表示显式缺测，x 保留分类或数字轴值。 */
data class NativePluginChartPoint(val x: String?, val numericX: Double?, val y: Double?)

/** 单个序列，缺测点不移除，以便折线断开并维持 X 对齐。 */
data class NativePluginChartSeries(val name: String, val points: List<NativePluginChartPoint>)

data class NativePluginChartSegment(val start: Double, val end: Double)

/** 正负值分别从零点累计，返回每系列每分类的堆叠区间；null 点保留空位。 */
internal fun planNativePluginStackedBarSegments(
    series: List<NativePluginChartSeries>,
): List<List<NativePluginChartSegment?>> {
    val categoryCount = series.maxOfOrNull { it.points.size } ?: 0
    val positives = DoubleArray(categoryCount)
    val negatives = DoubleArray(categoryCount)
    return series.map { item ->
        item.points.mapIndexed { index, point ->
            val value = point.y ?: return@mapIndexed null
            if (value >= 0.0) {
                val start = positives[index]
                val end = start + value
                positives[index] = end
                NativePluginChartSegment(start, end)
            } else {
                val start = negatives[index]
                val end = start + value
                negatives[index] = end
                NativePluginChartSegment(start, end)
            }
        }
    }
}

/** 纯数据图表规格，供 Compose 渲染及 JVM 单元测试复用。 */
data class NativePluginChartSpec(
    val title: String,
    val kind: NativePluginChartKind,
    val labels: List<String>,
    val categories: List<String>,
    val series: List<NativePluginChartSeries>,
    val colors: List<Long>,
    val legend: Boolean,
    val horizontal: Boolean,
    val stacked: Boolean,
    val min: Double?,
    val max: Double?,
    val domainMin: Double,
    val domainMax: Double,
    val heightDp: Float,
    val warnings: List<String>,
    val dataState: NativePluginChartDataState,
    val pointCountExceeded: Boolean,
)

/** 区分无数据、全零与有效数值，避免空白图和零值图混淆。 */
enum class NativePluginChartDataState { NO_DATA, ALL_ZERO, HAS_VALUES }

private const val NATIVE_PLUGIN_CHART_POINT_LIMIT = 2_000
private val DEFAULT_CHART_COLORS = listOf(0xFF8B6EFFL, 0xFFE95C96L, 0xFF2DC98AL, 0xFF42A5F5L, 0xFFFFB74DL, 0xFF26C6DAL)

private fun JsonElement?.chartObject(): JsonObject? = this as? JsonObject
private fun JsonElement?.chartArray(): JsonArray? = this as? JsonArray
private fun JsonElement?.chartString(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content
private fun JsonElement?.chartNumber(): Double? = (this as? JsonPrimitive)?.takeUnless { it.isString }?.content?.toDoubleOrNull()?.takeIf { it.isFinite() }
private fun JsonElement?.chartBoolean(): Boolean? = (this as? JsonPrimitive)?.content?.toBooleanStrictOrNull()
private fun JsonElement?.chartDimension(): Double? = chartNumber()
    ?: (this as? JsonPrimitive)?.takeIf { it.isString }?.content?.trim()?.removeSuffix("px")?.toDoubleOrNull()?.takeIf { it.isFinite() }

private fun JsonObject.chartLabels(key: String): List<String> = this[key].chartArray()?.map { item ->
    when (item) {
        JsonNull -> ""
        is JsonPrimitive -> item.content
        else -> ""
    }
}.orEmpty()

private fun chartPoint(element: JsonElement, index: Int, categories: List<String>): NativePluginChartPoint {
    if (element == JsonNull) return NativePluginChartPoint(categories.getOrNull(index) ?: index.toString(), null, null)
    if (element is JsonPrimitive) {
        val y = element.takeUnless { it.isString }?.content?.toDoubleOrNull()?.takeIf { it.isFinite() }
        return NativePluginChartPoint(categories.getOrNull(index) ?: index.toString(), index.toDouble(), y)
    }
    if (element is JsonObject) {
        val xElement = element["x"]
        val yElement = element["y"] ?: element["value"]
        val nx = xElement.chartNumber()
        val x = xElement.chartString() ?: nx?.let(::formatChartNumber) ?: categories.getOrNull(index) ?: index.toString()
        return NativePluginChartPoint(x, nx, yElement.chartNumber())
    }
    if (element is JsonArray) {
        val xElement = element.getOrNull(0)
        val yElement = element.getOrNull(1)
        val nx = xElement.chartNumber()
        val x = xElement.chartString() ?: nx?.let(::formatChartNumber) ?: categories.getOrNull(index) ?: index.toString()
        return NativePluginChartPoint(x, nx, yElement.chartNumber())
    }
    return NativePluginChartPoint(categories.getOrNull(index) ?: index.toString(), index.toDouble(), null)
}

private fun formatChartNumber(value: Double): String = if (value % 1.0 == 0.0) value.toLong().toString() else value.toString()

/** 解析 Apex/Vuetify 插件图表属性，不丢弃 null 点、序列或原始数值 X。 */
internal fun parseNativePluginChart(props: JsonObject): NativePluginChartSpec {
    val options = props["options"].chartObject() ?: JsonObject(emptyMap())
    val chart = options["chart"].chartObject() ?: JsonObject(emptyMap())
    val plotBar = options["plotOptions"].chartObject()?.get("bar").chartObject() ?: JsonObject(emptyMap())
    val title = options["title"].chartObject()?.get("text").chartString()
        ?: props["title"].chartString() ?: "数据统计"
    val rawType = (chart["type"].chartString() ?: props["type"].chartString() ?: "donut").lowercase()
    val kind = when (rawType) {
        "pie" -> NativePluginChartKind.PIE
        "donut" -> NativePluginChartKind.DONUT
        "radialbar", "radial_bar" -> NativePluginChartKind.RADIAL_BAR
        "bar", "column" -> NativePluginChartKind.BAR
        "line" -> NativePluginChartKind.LINE
        "area" -> NativePluginChartKind.AREA
        else -> NativePluginChartKind.UNSUPPORTED
    }
    val labels = options.chartLabels("labels")
    val categories = options["xaxis"].chartObject()?.chartLabels("categories").orEmpty().ifEmpty { labels }
    val rawSeries = props["series"].chartArray().orEmpty()
    val pieLike = kind in setOf(NativePluginChartKind.PIE, NativePluginChartKind.DONUT, NativePluginChartKind.RADIAL_BAR)
    val parsedSeries = if (pieLike) {
        val values = rawSeries.flatMapIndexed { i, item ->
            val data = item.chartObject()?.get("data").chartArray()
            when {
                data != null -> data.mapIndexed { pointIndex, point ->
                    val parsed = chartPoint(point, pointIndex, labels)
                    val objectName = item.chartObject()?.get("name").chartString()
                    if (labels.getOrNull(pointIndex) == null && objectName != null && data.size == 1) parsed.copy(x = objectName) else parsed
                }
                item is JsonArray -> item.mapIndexed { pointIndex, point -> chartPoint(point, pointIndex, labels) }
                item.chartObject() != null -> {
                    val obj = item.chartObject()!!
                    val y = obj["y"].chartNumber() ?: obj["value"].chartNumber()
                    listOf(NativePluginChartPoint(labels.getOrNull(i) ?: obj["name"].chartString() ?: "${i + 1}", i.toDouble(), y))
                }
                else -> listOf(chartPoint(item, i, labels))
            }
        }
        if (values.isEmpty()) emptyList() else listOf(NativePluginChartSeries(title, values))
    } else {
        val objectSeries = rawSeries.mapIndexedNotNull { i, item ->
            val obj = item.chartObject() ?: return@mapIndexedNotNull null
            val data = obj["data"].chartArray() ?: return@mapIndexedNotNull null
            NativePluginChartSeries(obj["name"].chartString() ?: "系列 ${i + 1}", data.mapIndexed { pointIndex, point -> chartPoint(point, pointIndex, categories) })
        }
        if (objectSeries.isNotEmpty()) objectSeries else if (rawSeries.isNotEmpty()) {
            listOf(NativePluginChartSeries(title, rawSeries.mapIndexed { i, point -> chartPoint(point, i, categories) }))
        } else emptyList()
    }
    val configuredColors = options.chartLabels("colors") + options["colors"].chartArray().orEmpty().mapNotNull { it.chartString() }
    val parsedColors = configuredColors.mapNotNull(::parseChartColor)
    val palette = parsedColors.ifEmpty { DEFAULT_CHART_COLORS }
    val values = parsedSeries.flatMap { it.points }.mapNotNull { it.y }
    val stackedTotals = if (kind == NativePluginChartKind.BAR && chart["stacked"].chartBoolean() == true) {
        val count = parsedSeries.maxOfOrNull { it.points.size } ?: 0
        (0 until count).flatMap { pointIndex ->
            val ys = parsedSeries.mapNotNull { it.points.getOrNull(pointIndex)?.y }
            listOf(ys.filter { it > 0 }.sum(), ys.filter { it < 0 }.sum())
        }
    } else emptyList()
    val verticalValueAxis = if (kind == NativePluginChartKind.BAR && plotBar["horizontal"].chartBoolean() == true) "xaxis" else "yaxis"
    val configuredValueAxis = options[verticalValueAxis].chartObject()
    val domainMin = configuredValueAxis?.get("min").chartNumber()
        ?: minOf(0.0, values.minOrNull() ?: 0.0, stackedTotals.minOrNull() ?: 0.0)
    val domainMax = configuredValueAxis?.get("max").chartNumber()
        ?: maxOf(0.0, values.maxOrNull() ?: 0.0, stackedTotals.maxOrNull() ?: 0.0)
    val hasDataPoints = parsedSeries.any { it.points.isNotEmpty() }
    val dataState = when {
        !hasDataPoints || values.isEmpty() -> NativePluginChartDataState.NO_DATA
        values.all { it == 0.0 } -> NativePluginChartDataState.ALL_ZERO
        else -> NativePluginChartDataState.HAS_VALUES
    }
    val pointCountExceeded = parsedSeries.sumOf { it.points.size } > NATIVE_PLUGIN_CHART_POINT_LIMIT
    val warnings = buildList {
        if (kind == NativePluginChartKind.UNSUPPORTED) add("暂不支持“$rawType”图表类型，未绘制近似图表。")
        if (pointCountExceeded) add("图表总点数超过 $NATIVE_PLUGIN_CHART_POINT_LIMIT，已停止绘图以避免卡顿；完整数值仍可展开查看。")
        if (chart["stacked"].chartBoolean() == true && kind != NativePluginChartKind.BAR) add("当前原生绘制仅支持 stacked bar，已忽略该选项。")
        if (configuredColors.isNotEmpty() && parsedColors.isEmpty()) add("colors 格式暂不支持，已使用默认调色板。")
        if ((kind == NativePluginChartKind.PIE || kind == NativePluginChartKind.DONUT) && values.any { it < 0.0 }) add("pie/donut 不绘制负数扇区；负值仅保留在可展开明细中。")
        if (kind == NativePluginChartKind.RADIAL_BAR && values.any { it !in 0.0..100.0 }) add("radialBar 绘图范围为 0–100%；超出范围的圆弧按边界显示，明细保留原值。")
    }
    val height = (props["height"].chartDimension() ?: chart["height"].chartDimension() ?: 180.0).toFloat().coerceIn(96f, 640f)
    return NativePluginChartSpec(
        title = title,
        kind = kind,
        labels = labels,
        categories = categories,
        series = parsedSeries,
        colors = palette,
        legend = options["legend"].chartObject()?.get("show").chartBoolean()
            ?: options["legend"].chartBoolean() ?: true,
        horizontal = plotBar["horizontal"].chartBoolean() ?: false,
        stacked = chart["stacked"].chartBoolean() ?: false,
        min = configuredValueAxis?.get("min").chartNumber(),
        max = configuredValueAxis?.get("max").chartNumber(),
        domainMin = domainMin,
        domainMax = domainMax,
        heightDp = height,
        warnings = warnings,
        dataState = dataState,
        pointCountExceeded = pointCountExceeded,
    )
}

private fun parseChartColor(value: String): Long? = runCatching {
    val text = value.trim().removePrefix("#").removePrefix("0x")
    when (text.length) {
        6 -> (0xFF000000L or text.toLong(16))
        8 -> text.toLong(16)
        else -> null
    }
}.getOrNull()
