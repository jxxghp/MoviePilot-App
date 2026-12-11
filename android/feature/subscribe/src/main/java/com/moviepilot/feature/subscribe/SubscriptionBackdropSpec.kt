package com.moviepilot.feature.subscribe

/** 网页背景层的归一化色标；位置始终相对于该层的完整画布。 */
internal data class SubscriptionGradientStop(val position: Float, val alpha: Float)

/** 对齐固定 Web v3 SubscribeCard.vue 的画窗、蒙版与渐变参数，供原生绘制和回归共同使用。 */
internal object SubscriptionBackdropSpec {
    const val phoneAspectRatio = 16f / 9f
    const val windowStart = 0.18f
    const val fadeMillis = 280
    const val cornerRadiusX = 70f
    const val cornerRadiusY = 56f
    const val toneLightness = 0.16f

    val mobileTop = listOf(
        SubscriptionGradientStop(0f, 0.38f),
        SubscriptionGradientStop(0.22f, 0.12f),
        SubscriptionGradientStop(0.42f, 0f),
    )
    // CSS 0deg 由下向上；原生画布从上向下，色标必须翻转而不是仅倒序 alpha。
    val mobileBottom = listOf(
        SubscriptionGradientStop(0.22f, 0f),
        SubscriptionGradientStop(0.34f, 0.04f),
        SubscriptionGradientStop(0.52f, 0.22f),
        SubscriptionGradientStop(0.76f, 0.58f),
        SubscriptionGradientStop(1f, 0.84f),
    )
    // 两条横向渐变都属于右侧 82% 画窗，不能按整张卡片的宽度计算。
    val windowMask = listOf(
        SubscriptionGradientStop(0f, 0f),
        SubscriptionGradientStop(0.05f, 0.10f),
        SubscriptionGradientStop(0.10f, 0.32f),
        SubscriptionGradientStop(0.15f, 0.60f),
        SubscriptionGradientStop(0.20f, 0.84f),
        SubscriptionGradientStop(0.25f, 0.96f),
        SubscriptionGradientStop(0.30f, 1f),
    )
    val windowShade = listOf(
        SubscriptionGradientStop(0f, 1f),
        SubscriptionGradientStop(0.08f, 0.97f),
        SubscriptionGradientStop(0.16f, 0.90f),
        SubscriptionGradientStop(0.24f, 0.78f),
        SubscriptionGradientStop(0.32f, 0.62f),
        SubscriptionGradientStop(0.40f, 0.45f),
        SubscriptionGradientStop(0.48f, 0.28f),
        SubscriptionGradientStop(0.56f, 0.14f),
        SubscriptionGradientStop(0.64f, 0.05f),
        SubscriptionGradientStop(0.72f, 0f),
    )
    val windowBottom = listOf(
        SubscriptionGradientStop(0.30f, 0f),
        SubscriptionGradientStop(0.60f, 0.35f),
        SubscriptionGradientStop(1f, 0.60f),
    )
}
