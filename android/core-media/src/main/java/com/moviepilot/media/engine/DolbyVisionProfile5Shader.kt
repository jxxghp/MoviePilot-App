package com.moviepilot.media.engine

import android.content.Context
import java.io.File

/**
 * 杜比视界 Profile 5（IPTPQc2）硬件解码色彩兜底着色器。
 *
 * Android `hevc_mediacodec` 硬件解码器会剥离 HEVC RPU 元数据，导致 `libplacebo` 无法识别
 * Profile 5 的 IPTPQc2 色彩空间而输出偏绿/偏紫画面。检测到该组合时动态挂载此纯 GPU 着色器，
 * 在不回退 CPU 软解的前提下将 IPTPQc2 还原至 BT.709 / sRGB。
 */
internal object DolbyVisionProfile5Shader {
    private const val SHADER_FILE_NAME = "mp_dv_p5_iptpqc2_v2.glsl"

    /**
     * 仅在 `hevc` + `mediacodec*` 硬解且 `libplacebo` 未启用原生杜比视界色彩管线，
     * 同时输入流符合 Profile 5 规范（全范围 `full` 且矩阵/色域/传输特性均未指定）时启用。
     */
    fun shouldApply(
        codec: String?,
        hwdecCurrent: String?,
        decMatrix: String?,
        decPrimaries: String?,
        decGamma: String?,
        decLevels: String?,
        activeMatrix: String?,
    ): Boolean {
        if (!codec.equals("hevc", ignoreCase = true)) return false
        if (hwdecCurrent.orEmpty().lowercase().startsWith("mediacodec").not()) return false
        if (activeMatrix.equals("dolbyvision", ignoreCase = true)) return false
        if (!decLevels.equals("full", ignoreCase = true)) return false
        return isUnspecified(decMatrix) && isUnspecified(decPrimaries) && isUnspecified(decGamma)
    }

    /** 判定视频流 VUI 色彩属性是否为未指定（ETSI TS 103 572 Profile 5 规定值为 2 / auto）。 */
    private fun isUnspecified(value: String?): Boolean {
        val normalized = value?.trim()?.lowercase().orEmpty()
        return normalized.isEmpty() || normalized == "auto" || normalized == "unknown" || normalized == "unspecified"
    }

    /** 确保着色器文件已写入应用缓存目录，返回供 mpv `glsl-shaders` 加载的绝对路径。 */
    fun ensureShaderFile(context: Context): String? = runCatching {
        val dir = File(context.cacheDir, "mpv_shaders").apply { mkdirs() }
        val file = File(dir, SHADER_FILE_NAME)
        if (!file.exists() || file.length() != SHADER_SOURCE.length.toLong()) {
            file.writeText(SHADER_SOURCE, Charsets.UTF_8)
        }
        file.absolutePath
    }.getOrNull()

    /**
     * 仅作用于 `MAIN` 阶段的纯 GPU IPTPQc2 -> LMS -> PQ EOTF -> BT.2020 -> BT.709 色调映射着色器。
     */
    private val SHADER_SOURCE = """
        //!HOOK MAIN
        //!BIND HOOKED
        //!DESC Dolby Vision Profile 5 (IPTPQc2) hardware fallback

        vec3 pq_eotf(vec3 n) {
            vec3 c = clamp(n, 0.0, 1.0);
            const float inv_m1 = 16384.0 / 2610.0;
            const float inv_m2 = 32.0 / 2523.0;
            const float c1 = 3424.0 / 4096.0;
            const float c2 = 2413.0 / 128.0;
            const float c3 = 2392.0 / 128.0;
            vec3 p = pow(c, vec3(inv_m2));
            vec3 num = max(p - vec3(c1), vec3(0.0));
            vec3 den = max(vec3(c2) - vec3(c3) * p, vec3(1e-6));
            return pow(num / den, vec3(inv_m1));
        }

        vec3 linear_to_srgb(vec3 c) {
            vec3 x = clamp(c, 0.0, 1.0);
            vec3 lo = x * 12.92;
            vec3 hi = 1.055 * pow(max(x, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055;
            return mix(lo, hi, step(vec3(0.0031308), x));
        }

        vec4 hook() {
            vec4 px = HOOKED_texOff(0);
            vec3 rgb = px.rgb;

            // 还原全范围 BT.709 矩阵前的原始 IPTPQc2 (I, P, T)
            float I =  0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b;
            float P = -0.1145721 * rgb.r - 0.3854279 * rgb.g + 0.5 * rgb.b;
            float T =  0.5 * rgb.r - 0.4541529 * rgb.g - 0.0458471 * rgb.b;

            // IPTPQc2 -> 非线性 L'M'S' -> PQ EOTF -> 线性 LMS
            vec3 lms_pq = vec3(
                I + 0.097534 * P + 0.205200 * T,
                I - 0.113892 * P + 0.133179 * T,
                I + 0.032593 * P - 0.676880 * T
            );
            vec3 lms = pq_eotf(lms_pq);

            // 线性 LMS (2% crosstalk) -> BT.2020 -> BT.709
            vec3 bt2020 = vec3(
                 2.846201 * lms.x - 1.908220 * lms.y + 0.062019 * lms.z,
                -0.665249 * lms.x + 1.840702 * lms.y - 0.175453 * lms.z,
                 0.005618 * lms.x - 0.088269 * lms.y + 1.082651 * lms.z
            );
            vec3 lin709 = max(vec3(
                 1.660491 * bt2020.x - 0.587641 * bt2020.y - 0.072850 * bt2020.z,
                -0.124550 * bt2020.x + 1.132900 * bt2020.y - 0.008349 * bt2020.z,
                -0.018151 * bt2020.x - 0.100579 * bt2020.y + 1.118730 * bt2020.z
            ) * (10000.0 / 250.0), vec3(0.0));

            // 亮度保持的扩展 Reinhard 色调映射（严格收敛到 1.0）
            float lum = dot(lin709, vec3(0.2126, 0.7152, 0.0722));
            if (lum > 1e-6) {
                const float inv_w2 = (250.0 * 250.0) / (1000.0 * 1000.0);
                float mapped = min(lum * (1.0 + lum * inv_w2) / (1.0 + lum), 1.0);
                lin709 *= mapped / lum;
                float peak = max(lin709.r, max(lin709.g, lin709.b));
                if (peak > 1.0) lin709 /= peak;
            }

            return vec4(linear_to_srgb(lin709), px.a);
        }
    """.trimIndent() + "\n"
}
