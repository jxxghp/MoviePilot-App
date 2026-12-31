/*
 * libbluray JNI 桥：给 Kotlin 蓝光菜单提供原生解析、VFS 回调与 IG/PG 叠加层渲染。
 *
 * 设计要点：
 * - 所有文件读取都通过 Kotlin 的 BlurayVfs 回调完成，App 端自行解析/读取原始盘；
 * - overlay 回调在原生层完成 RLE 解码与 YUV->ARGB 转换，Kotlin 只接收整帧位图；
 * - 事件通过 BlurayCallback.onEvent 回传，Kotlin 负责在播放列表变化时切到正片。
 */
#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include <android/log.h>

#include "bluray.h"
#include "keys.h"
#include "overlay.h"
#include "filesystem.h"
#include "player_settings.h"

#define LOG_TAG "BlurayJni"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)
#define OVERLAY_PLANE_COUNT 2
/* HDMV 菜单按钮动画会频繁整帧刷新，限速避免每帧拷贝 8MB 位图导致卡顿/闪退。 */
#define OVERLAY_MIN_INTERVAL_MS 150

typedef struct VfsFile {
    void *engine;
    jlong token;
    /* 复用单个 JNI 字节数组，避免每次 6KB 蓝光对齐单元读取重复分配回收。 */
    jbyteArray jbuf;
    jsize jbuf_cap;
} VfsFile;

typedef struct VfsDir {
    void *engine;
    jlong token;
    int eof;
} VfsDir;

typedef struct OverlayPlane {
    uint32_t width;
    uint32_t height;
    int32_t *pixels;
    int visible;
} OverlayPlane;

typedef struct Engine {
    JavaVM *jvm;
    jobject vfs;
    jobject callback;

    jmethodID midOpenFile;
    jmethodID midReadFile;
    jmethodID midSeekFile;
    jmethodID midTellFile;
    jmethodID midCloseFile;
    jmethodID midOpenDir;
    jmethodID midReadDir;
    jmethodID midCloseDir;
    jmethodID midOnOverlay;
    jmethodID midOnEvent;
    jmethodID midOnError;

    BLURAY *bd;
    OverlayPlane planes[OVERLAY_PLANE_COUNT];
    /* 复用的 jintArray：避免每次叠加层刷新都在 JVM 里新建 8MB 整帧数组。 */
    jintArray overlay_array[OVERLAY_PLANE_COUNT];
    jsize overlay_array_size[OVERLAY_PLANE_COUNT];
    int overlay_dirty[OVERLAY_PLANE_COUNT];
    int64_t overlay_last_notify_ms[OVERLAY_PLANE_COUNT];
    int overlay_log_init[OVERLAY_PLANE_COUNT];
    int overlay_log_draw[OVERLAY_PLANE_COUNT];
    int overlay_log_flush[OVERLAY_PLANE_COUNT];
    uint32_t title_count;
    uint8_t *read_buf;
    int read_buf_size;
} Engine;

static JNIEnv *engine_env(Engine *engine) {
    JNIEnv *env = NULL;
    if ((*engine->jvm)->GetEnv(engine->jvm, (void **) &env, JNI_VERSION_1_6) != JNI_OK) {
        return NULL;
    }
    return env;
}

static void notify_error(Engine *engine, const char *message) {
    JNIEnv *env = engine_env(engine);
    if (!env || !engine->callback) return;
    jstring text = (*env)->NewStringUTF(env, message ? message : "原生蓝光引擎错误");
    (*env)->CallVoidMethod(env, engine->callback, engine->midOnError, text);
    (*env)->DeleteLocalRef(env, text);
}

static void notify_event(Engine *engine, int event, int param) {
    JNIEnv *env = engine_env(engine);
    if (!env || !engine->callback) return;
    (*env)->CallVoidMethod(env, engine->callback, engine->midOnEvent, event, param);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
    }
}

static int64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t) ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void notify_overlay(Engine *engine, int plane) {
    JNIEnv *env = engine_env(engine);
    if (!env || !engine->callback) return;

    OverlayPlane *p = &engine->planes[plane];
    int visible = p->pixels && p->visible && p->width > 0 && p->height > 0;
    jsize count = visible ? (jsize) (p->width * p->height) : 0;

    if (engine->overlay_array[plane] && engine->overlay_array_size[plane] != count) {
        (*env)->DeleteGlobalRef(env, engine->overlay_array[plane]);
        engine->overlay_array[plane] = NULL;
    }
    if (!engine->overlay_array[plane]) {
        jintArray local = (*env)->NewIntArray(env, count);
        if (!local) return;
        engine->overlay_array[plane] = (jintArray) (*env)->NewGlobalRef(env, local);
        (*env)->DeleteLocalRef(env, local);
        engine->overlay_array_size[plane] = count;
        if (!engine->overlay_array[plane]) return;
    }

    if (count > 0) {
        (*env)->SetIntArrayRegion(env, engine->overlay_array[plane], 0, count,
                                  (const jint *) p->pixels);
    }
    (*env)->CallVoidMethod(env, engine->callback, engine->midOnOverlay, plane,
                           visible ? (jint) p->width : 0,
                           visible ? (jint) p->height : 0,
                           engine->overlay_array[plane]);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
    }
}

/* 叠加层刷新限速：间隔内的变化先标记为 dirty，由 pump 循环稍后补发，保证最后一帧不丢。 */
static void overlay_try_notify(Engine *engine, int plane) {
    if (!engine->overlay_dirty[plane]) return;
    int64_t now = now_ms();
    if (engine->overlay_last_notify_ms[plane] > 0 &&
        now - engine->overlay_last_notify_ms[plane] < OVERLAY_MIN_INTERVAL_MS) {
        return;
    }
    notify_overlay(engine, plane);
    engine->overlay_dirty[plane] = 0;
    engine->overlay_last_notify_ms[plane] = now;
}

static int32_t yuv_to_argb(uint8_t y, uint8_t cr, uint8_t cb, uint8_t alpha) {
    int c = (int) y - 16;
    int d = (int) cb - 128;
    int e = (int) cr - 128;
    int r = (298 * c + 409 * e + 128) >> 8;
    int g = (298 * c - 100 * d - 208 * e + 128) >> 8;
    int b = (298 * c + 516 * d + 128) >> 8;
    if (r < 0) r = 0; else if (r > 255) r = 255;
    if (g < 0) g = 0; else if (g > 255) g = 255;
    if (b < 0) b = 0; else if (b > 255) b = 255;
    return ((int32_t) alpha << 24) | (r << 16) | (g << 8) | b;
}

static void plane_ensure(OverlayPlane *p, uint32_t width, uint32_t height) {
    if (width == 0 || height == 0) return;
    if (p->width == width && p->height == height && p->pixels) return;
    free(p->pixels);
    size_t count = (size_t) width * height;
    p->pixels = (int32_t *) calloc(count, sizeof(int32_t));
    p->width = width;
    p->height = height;
}

static void plane_fill(OverlayPlane *p, int32_t color) {
    if (!p->pixels) return;
    size_t count = (size_t) p->width * p->height;
    for (size_t i = 0; i < count; i++) p->pixels[i] = color;
}

static void plane_wipe(OverlayPlane *p, int x, int y, int w, int h) {
    if (!p->pixels) return;
    int x0 = x < 0 ? 0 : x;
    int y0 = y < 0 ? 0 : y;
    int x1 = x + w; if (x1 > (int) p->width) x1 = (int) p->width;
    int y1 = y + h; if (y1 > (int) p->height) y1 = (int) p->height;
    for (int row = y0; row < y1; row++) {
        int32_t *line = p->pixels + (size_t) row * p->width;
        for (int col = x0; col < x1; col++) line[col] = 0;
    }
}

/* 统计 RLE 实际引用到的调色板条目里最大的 T，判定该碟的 T 语义。 */
static int used_palette_max_t(const BD_OVERLAY *event, int region_w, int region_h) {
    int total = region_w * region_h;
    int cx = 0, cy = 0, drawn = 0, max_t = 0;
    const BD_PG_RLE_ELEM *rle = event->img;
    while (drawn < total && cy < region_h) {
        uint16_t len = rle->len;
        uint16_t color = rle->color;
        rle++;
        if (len == 0) {
            /* libbluray 每行结尾固定发一个 EOL(len==0)。整行已填满时像素循环已经换过行，
             * 这里的 EOL 只是行结束标记，不能再换一次，否则每隔一行丢一行（横纹/图像压扁）。 */
            if (cx != 0) {
                cx = 0;
                cy++;
            }
            continue;
        }
        if (color != 0xff && event->palette[color].T > max_t) {
            max_t = event->palette[color].T;
        }
        for (int i = 0; i < len && drawn < total; i++, drawn++) {
            cx++;
            if (cx >= region_w) {
                cx = 0;
                cy++;
            }
        }
    }
    return max_t;
}

static void plane_draw_rle(OverlayPlane *p, const BD_OVERLAY *event) {
    if (!p->pixels || !event->img || !event->palette) return;
    int region_w = event->w;
    int region_h = event->h;
    if (region_w <= 0 || region_h <= 0) return;
    int total = region_w * region_h;
    int drawn = 0;
    int cx = 0;
    int cy = 0;
    const BD_PG_RLE_ELEM *rle = event->img;
    const BD_PG_PALETTE_ENTRY *palette = event->palette;

    /*
     * HDMV 调色板 T 的语义在不同碟上不一致：
     * - 有的碟 T 直接是 alpha（不透明为 255）；
     * - 有的碟 T 是透明度（0 为不透明，常见取值 1..6），未使用条目可能残留 255。
     * 只看 RLE 实际引用的条目，最大值很小说明用的是后一种语义，需要取反。
     */
    int used_max_t = used_palette_max_t(event, region_w, region_h);
    int invert_alpha = used_max_t <= 128;

    while (drawn < total) {
        uint16_t len = rle->len;
        uint16_t color = rle->color;
        rle++;
        /* libbluray 用 len==0 作为行结束标记（EOL），不是数据结束。
         * 整行填满时像素循环已换行，EOL 只做校验，不能再换行，否则会丢行导致横纹/图像压扁。 */
        if (len == 0) {
            if (cx != 0) {
                cx = 0;
                cy++;
            }
            if (cy >= region_h) break;
            continue;
        }
        for (int i = 0; i < len && drawn < total; i++, drawn++) {
            int px = event->x + cx;
            int py = event->y + cy;
            if (px >= 0 && py >= 0 && px < (int) p->width && py < (int) p->height) {
                int32_t value = 0;
                if (color != 0xff) {
                    const BD_PG_PALETTE_ENTRY *entry = &palette[color];
                    uint8_t alpha = invert_alpha ? (uint8_t) (255 - entry->T) : entry->T;
                    value = yuv_to_argb(entry->Y, entry->Cr, entry->Cb, alpha);
                }
                p->pixels[(size_t) py * p->width + px] = value;
            }
            cx++;
            if (cx >= region_w) {
                cx = 0;
                cy++;
            }
        }
    }
}

static void overlay_proc(void *handle, const BD_OVERLAY *event) {
    Engine *engine = (Engine *) handle;
    if (!engine || !event) return;
    /* libbluray 1.5.0 新增 BD_OVERLAY_BG 背景层；App 的背景由播放器视频渲染，直接忽略。 */
    int plane;
    if (event->plane == BD_OVERLAY_IG) {
        plane = 1;
    } else if (event->plane == BD_OVERLAY_PG) {
        plane = 0;
    } else {
        return;
    }
    OverlayPlane *p = &engine->planes[plane];

    switch (event->cmd) {
        case BD_OVERLAY_INIT:
            if (!engine->overlay_log_init[plane]) {
                LOGI("overlay INIT plane=%d size=%ux%u", plane, event->w, event->h);
                engine->overlay_log_init[plane] = 1;
            }
            plane_ensure(p, event->w, event->h);
            if (p->pixels) plane_fill(p, 0);
            p->visible = 1;
            engine->overlay_dirty[plane] = 1;
            break;
        case BD_OVERLAY_CLOSE:
            LOGI("overlay CLOSE plane=%d", plane);
            free(p->pixels);
            p->pixels = NULL;
            p->width = 0;
            p->height = 0;
            p->visible = 0;
            /* 重开菜单后需要重新看到 INIT/DRAW/FLUSH，便于确认 IG 是否再次解码。 */
            engine->overlay_log_init[plane] = 0;
            engine->overlay_log_draw[plane] = 0;
            engine->overlay_log_flush[plane] = 0;
            engine->overlay_dirty[plane] = 1;
            notify_overlay(engine, plane);
            engine->overlay_dirty[plane] = 0;
            break;
        case BD_OVERLAY_CLEAR:
            plane_fill(p, 0);
            engine->overlay_dirty[plane] = 1;
            break;
        case BD_OVERLAY_DRAW: {
            int log_this = engine->overlay_log_draw[plane] < 3;
            if (log_this) {
                LOGI("overlay DRAW plane=%d x=%u y=%u w=%u h=%u img=%p pal=%p", plane, event->x,
                     event->y, event->w, event->h, (const void *) event->img,
                     (const void *) event->palette);
                if (event->palette) {
                    int used_max_t = event->img ? used_palette_max_t(event, event->w, event->h) : 0;
                    int pal_max_t = 0;
                    for (int i = 0; i < 256; i++) {
                        if (event->palette[i].T > pal_max_t) pal_max_t = event->palette[i].T;
                    }
                    LOGI("  palette maxT=%d usedMaxT=%d invert=%d", pal_max_t, used_max_t,
                         used_max_t <= 128);
                    for (int i = 0; i < 6; i++) {
                        LOGI("  pal[%d] Y=%u Cr=%u Cb=%u T=%u", i, event->palette[i].Y,
                             event->palette[i].Cr, event->palette[i].Cb, event->palette[i].T);
                    }
                }
                if (event->img) {
                    LOGI("  rle0 len=%u color=%u rle1 len=%u color=%u rle2 len=%u color=%u",
                         event->img[0].len, event->img[0].color, event->img[1].len,
                         event->img[1].color, event->img[2].len, event->img[2].color);
                }
                engine->overlay_log_draw[plane]++;
            }
            plane_draw_rle(p, event);
            if (log_this && p->pixels) {
                /* 统计落盘后的非零像素，确认是 RLE 没画上还是调色板全 0。 */
                int x0 = event->x, y0 = event->y;
                int x1 = x0 + event->w, y1 = y0 + event->h;
                if (x1 > (int) p->width) x1 = (int) p->width;
                if (y1 > (int) p->height) y1 = (int) p->height;
                int nonzero = 0;
                for (int row = y0; row < y1; row++) {
                    int32_t *line = p->pixels + (size_t) row * p->width;
                    for (int col = x0; col < x1; col++) {
                        if (line[col] != 0) nonzero++;
                    }
                }
                LOGI("  drawn nonzero=%d region=%dx%d", nonzero, event->w, event->h);
            }
            engine->overlay_dirty[plane] = 1;
            break;
        }
        case BD_OVERLAY_WIPE:
            plane_wipe(p, event->x, event->y, event->w, event->h);
            engine->overlay_dirty[plane] = 1;
            break;
        case BD_OVERLAY_HIDE:
            p->visible = 0;
            engine->overlay_dirty[plane] = 1;
            break;
        case BD_OVERLAY_FLUSH:
            if (engine->overlay_log_flush[plane] < 3) {
                LOGI("overlay FLUSH plane=%d visible=%d size=%ux%u", plane, p->visible, p->width,
                     p->height);
                engine->overlay_log_flush[plane]++;
            }
            engine->overlay_dirty[plane] = 1;
            overlay_try_notify(engine, plane);
            break;
        default:
            break;
    }
}

static BD_FILE_H *vfs_file_open(void *handle, const char *rel_path) {
    Engine *engine = (Engine *) handle;
    JNIEnv *env = engine_env(engine);
    if (!env) {
        notify_error(engine, "JNI 环境不可用");
        return NULL;
    }
    jstring path = (*env)->NewStringUTF(env, rel_path);
    jlong token = (*env)->CallLongMethod(env, engine->vfs, engine->midOpenFile, path);
    (*env)->DeleteLocalRef(env, path);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return NULL;
    }
    if (token == 0) return NULL;

    BD_FILE_H *file = (BD_FILE_H *) calloc(1, sizeof(BD_FILE_H));
    VfsFile *internal = (VfsFile *) calloc(1, sizeof(VfsFile));
    if (!file || !internal) {
        free(file);
        free(internal);
        return NULL;
    }
    internal->engine = engine;
    internal->token = token;
    file->internal = internal;
    return file;
}

static void vfs_file_close(BD_FILE_H *file) {
    if (!file) return;
    VfsFile *internal = (VfsFile *) file->internal;
    if (internal) {
        Engine *engine = (Engine *) internal->engine;
        JNIEnv *env = engine_env(engine);
        if (env) {
            if (internal->jbuf) {
                (*env)->DeleteGlobalRef(env, internal->jbuf);
                internal->jbuf = NULL;
                internal->jbuf_cap = 0;
            }
            (*env)->CallVoidMethod(env, engine->vfs, engine->midCloseFile, internal->token);
            if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
        }
        free(internal);
    }
    free(file);
}

static int64_t vfs_file_read(BD_FILE_H *file, uint8_t *buf, int64_t size) {
    if (!file || size <= 0) return 0;
    VfsFile *internal = (VfsFile *) file->internal;
    Engine *engine = (Engine *) internal->engine;
    JNIEnv *env = engine_env(engine);
    if (!env) return -1;

    jsize request = (jsize) size;
    if (!internal->jbuf || internal->jbuf_cap < request) {
        if (internal->jbuf) {
            (*env)->DeleteGlobalRef(env, internal->jbuf);
            internal->jbuf = NULL;
            internal->jbuf_cap = 0;
        }
        jbyteArray local = (*env)->NewByteArray(env, request);
        if (!local) return -1;
        internal->jbuf = (jbyteArray) (*env)->NewGlobalRef(env, local);
        (*env)->DeleteLocalRef(env, local);
        if (!internal->jbuf) return -1;
        internal->jbuf_cap = request;
    }
    jint read = (*env)->CallIntMethod(env, engine->vfs, engine->midReadFile,
                                      internal->token, internal->jbuf, request);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return -1;
    }
    if (read > 0) {
        (*env)->GetByteArrayRegion(env, internal->jbuf, 0, read, (jbyte *) buf);
    }
    return read < 0 ? -1 : read;
}

static int64_t vfs_file_seek(BD_FILE_H *file, int64_t offset, int32_t origin) {
    VfsFile *internal = (VfsFile *) file->internal;
    Engine *engine = (Engine *) internal->engine;
    JNIEnv *env = engine_env(engine);
    if (!env) return -1;
    jlong position = (*env)->CallLongMethod(env, engine->vfs, engine->midSeekFile,
                                            internal->token, offset, (jint) origin);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return -1;
    }
    return position;
}

static int64_t vfs_file_tell(BD_FILE_H *file) {
    VfsFile *internal = (VfsFile *) file->internal;
    Engine *engine = (Engine *) internal->engine;
    JNIEnv *env = engine_env(engine);
    if (!env) return -1;
    jlong position = (*env)->CallLongMethod(env, engine->vfs, engine->midTellFile, internal->token);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return -1;
    }
    return position;
}

static BD_DIR_H *vfs_dir_open(void *handle, const char *rel_path) {
    Engine *engine = (Engine *) handle;
    JNIEnv *env = engine_env(engine);
    if (!env) return NULL;
    jstring path = (*env)->NewStringUTF(env, rel_path);
    jlong token = (*env)->CallLongMethod(env, engine->vfs, engine->midOpenDir, path);
    (*env)->DeleteLocalRef(env, path);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return NULL;
    }
    if (token == 0) return NULL;

    BD_DIR_H *dir = (BD_DIR_H *) calloc(1, sizeof(BD_DIR_H));
    VfsDir *internal = (VfsDir *) calloc(1, sizeof(VfsDir));
    if (!dir || !internal) {
        free(dir);
        free(internal);
        return NULL;
    }
    internal->engine = engine;
    internal->token = token;
    dir->internal = internal;
    return dir;
}

static int vfs_dir_read(BD_DIR_H *dir, BD_DIRENT *entry) {
    if (!dir) return -1;
    VfsDir *internal = (VfsDir *) dir->internal;
    if (internal->eof) return 1;
    Engine *engine = (Engine *) internal->engine;
    JNIEnv *env = engine_env(engine);
    if (!env) return -1;

    jstring name = (jstring) (*env)->CallObjectMethod(env, engine->vfs, engine->midReadDir,
                                                     internal->token);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return -1;
    }
    if (!name) {
        internal->eof = 1;
        return 1;
    }
    const char *chars = (*env)->GetStringUTFChars(env, name, NULL);
    if (chars) {
        strncpy(entry->d_name, chars, sizeof(entry->d_name) - 1);
        entry->d_name[sizeof(entry->d_name) - 1] = '\0';
        (*env)->ReleaseStringUTFChars(env, name, chars);
    } else {
        entry->d_name[0] = '\0';
    }
    (*env)->DeleteLocalRef(env, name);
    return 0;
}

static void vfs_dir_close(BD_DIR_H *dir) {
    if (!dir) return;
    VfsDir *internal = (VfsDir *) dir->internal;
    if (internal) {
        Engine *engine = (Engine *) internal->engine;
        JNIEnv *env = engine_env(engine);
        if (env) {
            (*env)->CallVoidMethod(env, engine->vfs, engine->midCloseDir, internal->token);
            if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
        }
        free(internal);
    }
    free(dir);
}

static void install_vfs_callbacks(BD_FILE_H *file) {
    file->close = vfs_file_close;
    file->read = vfs_file_read;
    file->seek = vfs_file_seek;
    file->tell = vfs_file_tell;
    file->eof = NULL;
    file->write = NULL;
}

/* 打开文件时补充回调（calloc 后统一设置，避免在 open 中重复）。 */
static BD_FILE_H *vfs_open_file_entry(void *handle, const char *rel_path) {
    BD_FILE_H *file = vfs_file_open(handle, rel_path);
    if (file) install_vfs_callbacks(file);
    return file;
}

static void install_dir_callbacks(BD_DIR_H *dir) {
    dir->close = vfs_dir_close;
    dir->read = vfs_dir_read;
}

static BD_DIR_H *vfs_open_dir_entry(void *handle, const char *rel_path) {
    BD_DIR_H *dir = vfs_dir_open(handle, rel_path);
    if (dir) install_dir_callbacks(dir);
    return dir;
}

static void drain_events(Engine *engine) {
    BD_EVENT event;
    while (engine->bd && bd_get_event(engine->bd, &event)) {
        notify_event(engine, (int) event.event, (int) event.param);
    }
}

/*
 * 菜单启动阶段：bd_play() 的 FIRST PLAY 与 bd_play_title(0) 的顶层菜单
 * 可能依次排队多个 PLAYLIST 事件。只把最后一个（顶层菜单）交给 Kotlin，
 * 避免把 FIRST PLAY 的片头误当成菜单背景。
 */
static void drain_initial_menu_events(Engine *engine) {
    BD_EVENT event;
    BD_EVENT last_playlist;
    int has_playlist = 0;
    memset(&last_playlist, 0, sizeof(last_playlist));
    while (engine->bd && bd_get_event(engine->bd, &event)) {
        if (event.event == BD_EVENT_PLAYLIST) {
            last_playlist = event;
            has_playlist = 1;
            continue;
        }
        notify_event(engine, (int) event.event, (int) event.param);
    }
    if (has_playlist) {
        LOGI("initial menu playlist=%u", last_playlist.param);
        notify_event(engine, (int) last_playlist.event, (int) last_playlist.param);
    }
}

/* ------------------------- JNI 入口 ------------------------- */

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeAvailable(JNIEnv *env, jobject thiz) {
    (void) env;
    (void) thiz;
    return 1;
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeCreate(JNIEnv *env, jobject thiz,
                                                           jobject vfs, jobject callback) {
    (void) thiz;
    Engine *engine = (Engine *) calloc(1, sizeof(Engine));
    if (!engine) return 0;
    (*env)->GetJavaVM(env, &engine->jvm);
    engine->vfs = (*env)->NewGlobalRef(env, vfs);
    engine->callback = (*env)->NewGlobalRef(env, callback);

    jclass vfs_class = (*env)->FindClass(env, "com/moviepilot/media/bluray/BlurayVfs");
    jclass cb_class = (*env)->FindClass(env, "com/moviepilot/media/bluray/BlurayCallback");
    if (!vfs_class || !cb_class || !engine->vfs || !engine->callback) {
        LOGE("nativeCreate: class lookup failed");
        return 0;
    }
    engine->midOpenFile = (*env)->GetMethodID(env, vfs_class, "openFile", "(Ljava/lang/String;)J");
    engine->midReadFile = (*env)->GetMethodID(env, vfs_class, "readFile", "(J[BI)I");
    engine->midSeekFile = (*env)->GetMethodID(env, vfs_class, "seekFile", "(JJI)J");
    engine->midTellFile = (*env)->GetMethodID(env, vfs_class, "tellFile", "(J)J");
    engine->midCloseFile = (*env)->GetMethodID(env, vfs_class, "closeFile", "(J)V");
    engine->midOpenDir = (*env)->GetMethodID(env, vfs_class, "openDir", "(Ljava/lang/String;)J");
    engine->midReadDir = (*env)->GetMethodID(env, vfs_class, "readDir", "(J)Ljava/lang/String;");
    engine->midCloseDir = (*env)->GetMethodID(env, vfs_class, "closeDir", "(J)V");
    engine->midOnOverlay = (*env)->GetMethodID(env, cb_class, "onOverlay", "(III[I)V");
    engine->midOnEvent = (*env)->GetMethodID(env, cb_class, "onEvent", "(II)V");
    engine->midOnError = (*env)->GetMethodID(env, cb_class, "onError", "(Ljava/lang/String;)V");
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        LOGE("nativeCreate: method lookup failed");
        return 0;
    }

    engine->read_buf_size = 6144;
    engine->read_buf = (uint8_t *) malloc((size_t) engine->read_buf_size);
    return (jlong) (intptr_t) engine;
}

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeOpen(JNIEnv *env, jobject thiz,
                                                         jlong handle) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine) return 0;

    engine->bd = bd_init();
    if (!engine->bd) {
        notify_error(engine, "无法初始化蓝光引擎");
        return 0;
    }
    bd_set_player_setting_str(engine->bd, BLURAY_PLAYER_SETTING_MENU_LANG, "chi");
    bd_set_player_setting_str(engine->bd, BLURAY_PLAYER_SETTING_AUDIO_LANG, "chi");
    bd_set_player_setting_str(engine->bd, BLURAY_PLAYER_SETTING_PG_LANG, "chi");
    bd_set_player_setting(engine->bd, BLURAY_PLAYER_SETTING_DECODE_PG, 1);
#ifdef MP_BLURAY_1_5
    /* 正片里也要能通过 ROOT_MENU 回到菜单；部分碟会把 menu call 标记为 UO 屏蔽。 */
    bd_set_player_setting(engine->bd, BLURAY_PLAYER_SETTING_UO_RESTRICTION_LEVEL,
                          BLURAY_PLAYER_SETTING_UO_RESTRICTION_DISABLED);
#endif
    bd_register_overlay_proc(engine->bd, engine, overlay_proc);

    if (!bd_open_files(engine->bd, engine, vfs_open_dir_entry, vfs_open_file_entry)) {
        notify_error(engine, "无法打开蓝光目录");
        bd_close(engine->bd);
        engine->bd = NULL;
        return 0;
    }
    /* 标题枚举会解析全部 MPLS，网络存储上可能要十几秒；改为按需触发。 */
    engine->title_count = 0;
    const BLURAY_DISC_INFO *info = bd_get_disc_info(engine->bd);
    if (info) {
        LOGI("disc opened: titles deferred bdj=%d hdmv_titles=%u top_menu=%d",
             info->bdj_detected, info->num_hdmv_titles, info->top_menu_supported);
    }
    return 1;
}

/* 按需解析全部标题，返回标题数量。 */
JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeEnsureTitles(JNIEnv *env, jobject thiz,
                                                                 jlong handle) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return 0;
    if (engine->title_count == 0) {
        engine->title_count = bd_get_titles(engine->bd, TITLES_RELEVANT, 0);
    }
    return (jint) engine->title_count;
}

static const char *title_kind(const BLURAY_TITLE *title) {
    if (!title) return "none";
    return title->bdj ? "BDJ" : "HDMV";
}

/* 诊断用：返回碟片菜单类型摘要，供 App 端直接显示，避免必须抓 logcat。 */
JNIEXPORT jstring JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeDiscSummary(JNIEnv *env, jobject thiz,
                                                               jlong handle) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return NULL;
    const BLURAY_DISC_INFO *info = bd_get_disc_info(engine->bd);
    if (!info) return NULL;
    char buf[256];
    snprintf(buf, sizeof(buf), "titles=%u hdmv=%u bdj=%u top=%s first=%s",
             info->num_titles, info->num_hdmv_titles, info->bdj_detected,
             title_kind(info->top_menu), title_kind(info->first_play));
    return (*env)->NewStringUTF(env, buf);
}

/*
 * BD-J 判定位掩码（Kotlin 侧据此决定是否降级为正片播放）：
 * bit0 = bdj_detected，bit1 = 存在 BD-J 标题，bit2 = First Play 是 BD-J，
 * bit3 = Top Menu 是 BD-J，bit4 = no_menu_support。
 */
JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeDiscBdjMask(JNIEnv *env, jobject thiz,
                                                               jlong handle) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return 0;
    const BLURAY_DISC_INFO *info = bd_get_disc_info(engine->bd);
    if (!info) return 0;
    int mask = 0;
    if (info->bdj_detected) mask |= 1;
    if (info->num_bdj_titles > 0) mask |= 2;
    if (info->first_play && info->first_play->bdj) mask |= 4;
    if (info->top_menu && info->top_menu->bdj) mask |= 8;
    if (info->no_menu_support) mask |= 16;
    return (jint) mask;
}

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeTitleCount(JNIEnv *env, jobject thiz,
                                                              jlong handle) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    return engine ? (jint) engine->title_count : 0;
}

static BLURAY_TITLE_INFO *title_info(Engine *engine, jint index) {
    if (!engine || !engine->bd || index < 0 || index >= (jint) engine->title_count) return NULL;
    return bd_get_title_info(engine->bd, (uint32_t) index, 0);
}

JNIEXPORT jstring JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeTitleClip(JNIEnv *env, jobject thiz,
                                                             jlong handle, jint index) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    BLURAY_TITLE_INFO *info = title_info(engine, index);
    if (!info) return NULL;
    jstring clip = NULL;
    if (info->clip_count > 0 && info->clips) {
        clip = (*env)->NewStringUTF(env, info->clips[0].clip_id);
    }
    bd_free_title_info(info);
    return clip;
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeTitleDurationMs(JNIEnv *env, jobject thiz,
                                                                   jlong handle, jint index) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    BLURAY_TITLE_INFO *info = title_info(engine, index);
    if (!info) return 0;
    jlong duration = (jlong) (info->duration / 90);
    bd_free_title_info(info);
    return duration;
}

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeTitlePlaylist(JNIEnv *env, jobject thiz,
                                                                 jlong handle, jint index) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    BLURAY_TITLE_INFO *info = title_info(engine, index);
    if (!info) return -1;
    jint playlist = (jint) info->playlist;
    bd_free_title_info(info);
    return playlist;
}

/* 根据事件里的 playlist id 查询片段与时长，供 Kotlin 判断是否离开菜单。 */
JNIEXPORT jstring JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativePlaylistClip(JNIEnv *env, jobject thiz,
                                                                jlong handle, jint playlist) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return NULL;
    BLURAY_TITLE_INFO *info = bd_get_playlist_info(engine->bd, (uint32_t) playlist, 0);
    if (!info) return NULL;
    jstring clip = NULL;
    if (info->clip_count > 0 && info->clips) {
        clip = (*env)->NewStringUTF(env, info->clips[0].clip_id);
    }
    bd_free_title_info(info);
    return clip;
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativePlaylistDurationMs(JNIEnv *env, jobject thiz,
                                                                      jlong handle, jint playlist) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return 0;
    BLURAY_TITLE_INFO *info = bd_get_playlist_info(engine->bd, (uint32_t) playlist, 0);
    if (!info) return 0;
    jlong duration = (jlong) (info->duration / 90);
    bd_free_title_info(info);
    return duration;
}

/* 选择原盘完整列表，返回列表编号、总时长、字节数、主标题列表号和相对列表起点的章节。 */
JNIEXPORT jlongArray JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeSelectMainPlaylist(
        JNIEnv *env, jobject thiz, jlong handle, jint requested) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return NULL;
    BLURAY *disc = engine->bd;
    const BLURAY_DISC_INFO *disc_info = bd_get_disc_info(disc);
    if (!disc_info || !disc_info->bluray_detected || disc_info->aacs_detected || disc_info->bdplus_detected) {
        return NULL;
    }
    if (requested < -1 || requested > 99999) return NULL;
    // 枚举只用于推荐正片。多个剪辑版可能拥有相同片段，点播时必须按原始 MPLS 编号打开。
    engine->title_count = bd_get_titles(disc, TITLES_FILTER_DUP_TITLE, 0);
    int main_title = engine->title_count ? bd_get_main_title(disc) : -1;
    BLURAY_TITLE_INFO *title = main_title < 0 ? NULL : bd_get_title_info(disc, (uint32_t) main_title, 0);
    jlong main_playlist = title ? (jlong) title->playlist : -1;
    if (requested >= 0 && requested != main_playlist) {
        if (title) bd_free_title_info(title);
        title = bd_get_playlist_info(disc, (uint32_t) requested, 0);
    }
    if (!title) return NULL;
    jlongArray result = NULL;
    if (title->duration && title->clip_count && title->chapter_count <= 4096) {
        bd_set_player_setting(disc, BLURAY_PLAYER_SETTING_DECODE_PG, 0);
        // libbluray 根据各播放项的 IN/OUT 和 CLPI 访问点串接主角度，保留重复引用的区间。
        int selected = requested >= 0 ? bd_select_playlist(disc, (uint32_t) requested)
                                      : bd_select_title(disc, (uint32_t) main_title);
        if (selected) {
            uint64_t length = bd_get_title_size(disc);
            if (length > 0 && length <= INT64_MAX) {
                jsize count = (jsize) title->chapter_count + 4;
                jlong *values = calloc((size_t) count, sizeof(*values));
                if (values) {
                    values[0] = (jlong) title->playlist;
                    values[1] = (jlong) (title->duration / 90u);
                    values[2] = (jlong) length;
                    values[3] = main_playlist;
                    for (jsize i = 4; i < count; ++i) {
                        values[i] = (jlong) (title->chapters[i - 4].start / 90u);
                    }
                    result = (*env)->NewLongArray(env, count);
                    if (result) (*env)->SetLongArrayRegion(env, result, 0, count, values);
                    free(values);
                }
            }
        }
    }
    bd_free_title_info(title);
    return result;
}

/* 只接受时间有效且仅含一条原生 48 kHz AC-3 的片段，不使用增强音轨的兼容核心。 */
static uint16_t single_ac3_pid(const BLURAY_CLIP_INFO *clip) {
    if (!clip->pkt_count || clip->in_time >= clip->out_time || clip->out_time >= (UINT64_C(1) << 33) ||
        clip->audio_stream_count != 1 || clip->sec_audio_stream_count || !clip->audio_streams) {
        return 0;
    }
    const BLURAY_STREAM_INFO *audio = clip->audio_streams;
    if (audio->coding_type != BLURAY_STREAM_TYPE_AUDIO_AC3 || audio->rate != BLURAY_AUDIO_RATE_48 ||
        audio->pid < 0x20 || audio->pid >= 0x1fff) {
        return 0;
    }
    return audio->pid;
}

/* 提取主角度相邻片段的候选拼接点，按字节偏移、原始 90 kHz PTS、PID 依次返回。 */
JNIEXPORT jlongArray JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeAudioJoins(
        JNIEnv *env, jobject thiz, jlong handle, jint playlist) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd || playlist < 0 || playlist > 99999) return NULL;
    BLURAY_TITLE_INFO *info = bd_get_playlist_info(engine->bd, (uint32_t) playlist, 0);
    if (!info) return NULL;
    jlongArray result = NULL;
    if (info->playlist == (uint32_t) playlist && info->duration && info->clips &&
        info->clip_count >= 2 && info->clip_count <= 4096) {
        jlong *joins = calloc((size_t) (info->clip_count - 1) * 3, sizeof(*joins));
        if (joins) {
            jsize count = 0;
            uint64_t offset = 0;
            uint16_t previous_pid = single_ac3_pid(&info->clips[0]);
            for (uint32_t i = 1; i < info->clip_count; ++i) {
                const BLURAY_CLIP_INFO *previous = &info->clips[i - 1];
                const BLURAY_CLIP_INFO *current = &info->clips[i];
                // 未命中的片段也占用输出字节。先扩展到 64 位，防止长片的包数乘法溢出。
                offset += (uint64_t) previous->pkt_count * 192u;
                uint16_t pid = single_ac3_pid(current);
                if (pid && pid == previous_pid && previous->out_time == current->in_time) {
                    joins[count++] = (jlong) offset;
                    joins[count++] = (jlong) current->in_time;
                    joins[count++] = (jlong) pid;
                }
                previous_pid = pid;
            }
            result = (*env)->NewLongArray(env, count);
            if (result && count) (*env)->SetLongArrayRegion(env, result, 0, count, joins);
            free(joins);
        }
    }
    bd_free_title_info(info);
    return result;
}

/* 读取完整列表的一段。libbluray seek 到访问点后，跳过此前的原始传输包。 */
JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeReadPlaylistAt(
        JNIEnv *env, jobject thiz, jlong handle, jlong offset, jbyteArray output, jint length) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd || offset < 0 || !output || length <= 0
        || length > (*env)->GetArrayLength(env, output)) return -1;
    BLURAY *disc = engine->bd;
    uint64_t wanted = (uint64_t) offset;
    if (bd_tell(disc) != wanted && bd_seek(disc, wanted) < 0) return -1;

    uint8_t *buffer = engine->read_buf;
    if (!buffer) return -1;
    jint copied = 0;
    while (copied < length) {
        uint64_t current = bd_tell(disc);
        if (current > wanted) return -1;
        uint64_t gap = wanted - current;
        uint64_t remaining = gap + (uint64_t) (length - copied);
        int count = bd_read(disc, buffer,
                            remaining < (uint64_t) engine->read_buf_size ? (int) remaining : engine->read_buf_size);
        if (count < 0) return -1;
        if (!count) break;
        uint64_t end = bd_tell(disc);
        if (end < (uint64_t) count || end - (uint64_t) count > wanted
            || (end <= current && current < wanted)) return -1;
        if (end <= wanted) continue;
        int trim = (int) (wanted - (end - (uint64_t) count));
        int take = count - trim;
        if (take > length - copied) take = length - copied;
        (*env)->SetByteArrayRegion(env, output, copied, take, (const jbyte *) (buffer + trim));
        if ((*env)->ExceptionCheck(env)) return -1;
        copied += take;
        wanted += (uint64_t) take;
    }
    return copied;
}

/*
 * 从 libbluray 已解析的 MPLS 章节标记生成「片段名|片段内起始毫秒|章节名」数组。
 * 章节时间由 libbluray 统一换算到播放列表时间轴（90kHz），再折算到对应 m2ts 片段内位置，
 * 避免多片段/无缝分支播放列表直接按播放列表时间跳转产生偏移。
 */
JNIEXPORT jobjectArray JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativePlaylistChapters(JNIEnv *env, jobject thiz,
                                                                     jlong handle, jint playlist) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return NULL;
    BLURAY_TITLE_INFO *info = bd_get_playlist_info(engine->bd, (uint32_t) playlist, 0);
    if (!info) return NULL;
    jobjectArray result = NULL;
    if (info->chapter_count > 0 && info->chapters) {
        jclass string_class = (*env)->FindClass(env, "java/lang/String");
        if (!string_class) {
            bd_free_title_info(info);
            return NULL;
        }
        result = (*env)->NewObjectArray(env, (jsize) info->chapter_count, string_class, NULL);
        if (result) {
            for (uint32_t i = 0; i < info->chapter_count; i++) {
                char buffer[512];
                const BLURAY_TITLE_CHAPTER *chapter = &info->chapters[i];
                const char *clip_id = "";
                int64_t local_ms = (int64_t) (chapter->start / 90);
                if (info->clips && chapter->clip_ref < info->clip_count) {
                    const BLURAY_CLIP_INFO *clip = &info->clips[chapter->clip_ref];
                    clip_id = clip->clip_id;
                    /* 播放器按 m2ts 文件起点计时（0 起点），章节只需减去片段在播放列表里的起点；
                     * 叠加 clip->in_time 会把整条时间轴推到该片段的绝对 PTS 位置（表现为章节整体后移）。 */
                    local_ms = ((int64_t) chapter->start - (int64_t) clip->start_time) / 90;
                }
                /* libbluray 1.4 的章节只有时间点，没有章节名称字段。 */
#ifdef MP_BLURAY_1_5
                const char *name = chapter->chapter_name;
#else
                const char *name = NULL;
#endif
                if (name && name[0]) {
                    snprintf(buffer, sizeof(buffer), "%s|%lld|%s",
                             clip_id, (long long) local_ms, name);
                } else {
                    snprintf(buffer, sizeof(buffer), "%s|%lld|",
                             clip_id, (long long) local_ms);
                }
                jstring item = (*env)->NewStringUTF(env, buffer);
                if (item) {
                    (*env)->SetObjectArrayElement(env, result, (jsize) i, item);
                    (*env)->DeleteLocalRef(env, item);
                }
            }
        }
    }
    bd_free_title_info(info);
    return result;
}

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeStartMenu(JNIEnv *env, jobject thiz,
                                                             jlong handle) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return 0;

    const BLURAY_DISC_INFO *info = bd_get_disc_info(engine->bd);
    /* 只运行原生 HDMV 动态菜单；BD-J 菜单需要完整 JVM，交由 Kotlin 回退标题列表。 */
    int hdmv_menu = 0;
    if (info && !info->no_menu_support) {
        if (info->top_menu_supported && info->top_menu && !info->top_menu->bdj) {
            hdmv_menu = 1;
        } else if (!info->top_menu_supported && info->first_play && !info->first_play->bdj) {
            hdmv_menu = 1;
        }
    }
    if (!hdmv_menu) return 0;

    if (!bd_play(engine->bd)) {
        notify_error(engine, "无法开始蓝光播放");
        return 0;
    }
    if (info->top_menu_supported) {
        bd_play_title(engine->bd, 0);
    }
    drain_initial_menu_events(engine);
    return 1;
}

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativePump(JNIEnv *env, jobject thiz,
                                                         jlong handle) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd || !engine->read_buf) return -1;
    BD_EVENT event;
    memset(&event, 0, sizeof(event));
    int read = bd_read_ext(engine->bd, engine->read_buf, engine->read_buf_size, &event);
    if (event.event != BD_EVENT_NONE) {
        notify_event(engine, (int) event.event, (int) event.param);
    }
    drain_events(engine);
    /* 补发限速期间积压的叠加层帧，保证菜单最终画面与按键高亮不会停在旧帧。 */
    for (int i = 0; i < OVERLAY_PLANE_COUNT; i++) {
        overlay_try_notify(engine, i);
    }
    return read;
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeSeek(JNIEnv *env, jobject thiz,
                                                          jlong handle, jlong pts90k) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return -1;
    // 菜单同步传入 90 kHz 时间，不能当成字节偏移。
    if (pts90k < 0) return -1;
    int64_t pos = bd_seek_time(engine->bd, (uint64_t) pts90k);
    LOGI("bd_seek_time to %lld -> %lld", (long long) pts90k, (long long) pos);
    drain_events(engine);
    return (jlong) pos;
}

JNIEXPORT void JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeSendKey(JNIEnv *env, jobject thiz,
                                                            jlong handle, jint key) {
    (void) env;
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine || !engine->bd) return;
    LOGI("user input key=%d", key);
    bd_user_input(engine->bd, -1, (uint32_t) key);
    drain_events(engine);
}

JNIEXPORT void JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeClose(JNIEnv *env, jobject thiz,
                                                          jlong handle) {
    (void) thiz;
    Engine *engine = (Engine *) (intptr_t) handle;
    if (!engine) return;
    if (engine->bd) {
        bd_close(engine->bd);
        engine->bd = NULL;
    }
    for (int i = 0; i < OVERLAY_PLANE_COUNT; i++) {
        free(engine->planes[i].pixels);
        if (engine->overlay_array[i]) {
            (*env)->DeleteGlobalRef(env, engine->overlay_array[i]);
            engine->overlay_array[i] = NULL;
        }
    }
    free(engine->read_buf);
    if (engine->vfs) (*env)->DeleteGlobalRef(env, engine->vfs);
    if (engine->callback) (*env)->DeleteGlobalRef(env, engine->callback);
    free(engine);
}
