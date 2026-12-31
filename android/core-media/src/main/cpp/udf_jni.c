/*
 * libudfread 桥：把 ISO 镜像的 UDF 文件系统映射成目录/文件读取接口。
 *
 * 设计要点：
 * - 镜像字节由 Kotlin 的 IsoImageReader 提供（SMB 随机读 / 本地文件 / HTTP Range），
 *   本层不关心来源，只按 2048 字节逻辑块回调读取；
 * - libbluray 与播放器都不感知 ISO，只看到普通的路径与字节流；
 * - 各目标架构按上游头文件使用正确宽度的 size_t 和 ssize_t。
 */
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <android/log.h>

#define UDF_LOG_TAG "UdfJni"
#define UDF_LOGI(...) __android_log_print(ANDROID_LOG_INFO, UDF_LOG_TAG, __VA_ARGS__)
#define UDF_LOGE(...) __android_log_print(ANDROID_LOG_ERROR, UDF_LOG_TAG, __VA_ARGS__)

#include "udfread.h"
#include "blockinput.h"

/* input 必须是第一个成员：libudfread 回传的 self 就是 input 的地址。 */
typedef struct UdfEngine {
    udfread_block_input input;
    JavaVM *jvm;
    jobject reader;
    jmethodID midReadAt;
    udfread *udf;
    uint32_t blockCount;
    int readCalls;
    /* 复用 JNI 读缓冲，避免高频 NewByteArray 与 GetByteArrayElements 拷贝开销。 */
    pthread_mutex_t bufLock;
    jbyteArray blockArray;
    jsize blockArrayCap;
    uint8_t *fileBuf;
    size_t fileBufCap;
} UdfEngine;

/* 将 UDF 扇区范围换算为 Kotlin 读取器的 64 位字节偏移。 */
static int udf_read_blocks(udfread_block_input *input, uint32_t lba, void *buf,
                           uint32_t blocks, int flags) {
    (void) flags;
    UdfEngine *engine = (UdfEngine *) input;
    if (!engine || !engine->jvm || !engine->reader || blocks == 0) return -1;
    if (blocks > INT32_MAX / UDF_BLOCK_SIZE || lba >= engine->blockCount ||
        blocks > engine->blockCount - lba) return -1;
    JNIEnv *env = NULL;
    int attached = 0;
    jint status = (*engine->jvm)->GetEnv(engine->jvm, (void **) &env, JNI_VERSION_1_6);
    if (status != JNI_OK) {
        if ((*engine->jvm)->AttachCurrentThread(engine->jvm, &env, NULL) != JNI_OK) return -1;
        attached = 1;
    }
    int result = -1;
    jint got = -1;
    jsize size = (jsize) (blocks * UDF_BLOCK_SIZE);
    pthread_mutex_lock(&engine->bufLock);
    if (!engine->blockArray || engine->blockArrayCap < size) {
        if (engine->blockArray) {
            (*env)->DeleteGlobalRef(env, engine->blockArray);
            engine->blockArray = NULL;
            engine->blockArrayCap = 0;
        }
        jbyteArray local = (*env)->NewByteArray(env, size);
        if (local) {
            engine->blockArray = (jbyteArray) (*env)->NewGlobalRef(env, local);
            (*env)->DeleteLocalRef(env, local);
            if (engine->blockArray) engine->blockArrayCap = size;
        }
    }
    jbyteArray array = engine->blockArray;
    if (array) {
        jlong offset = (jlong) lba * (jlong) UDF_BLOCK_SIZE;
        got = (*env)->CallIntMethod(env, engine->reader, engine->midReadAt, offset, array, size);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
        } else if (got == size) {
            (*env)->GetByteArrayRegion(env, array, 0, size, (jbyte *) buf);
            /* libudfread 要求返回成功读取的块数，返回 0 会被当成读失败。 */
            result = (int) blocks;
        }
    }
    pthread_mutex_unlock(&engine->bufLock);
    if (attached) (*engine->jvm)->DetachCurrentThread(engine->jvm);
    /* 仅打印开头的卷结构读取，避免菜单解析时日志过多。 */
    if (result <= 0 || engine->readCalls < 24) {
        if (result > 0 && lba <= 20) {
            UDF_LOGI("read lba=%u blocks=%u got=%d id=%.6s", lba, blocks, got,
                     (const char *) buf + 1);
        } else {
            UDF_LOGI("read lba=%u blocks=%u got=%d tag=%u", lba, blocks, got,
                     result > 0 ? (unsigned) (*(uint16_t *) buf) : 0u);
        }
        engine->readCalls++;
    }
    return result;
}

/* 返回打开镜像时验证过的扇区总数。 */
static uint32_t udf_block_count(udfread_block_input *input) {
    UdfEngine *engine = (UdfEngine *) input;
    return engine ? engine->blockCount : 0;
}

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeAvailable(JNIEnv *env, jobject thiz) {
    (void) env;
    (void) thiz;
    return 1;
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeOpen(JNIEnv *env, jobject thiz,
                                                      jobject reader, jlong sizeBytes) {
    (void) thiz;
    if (!reader || sizeBytes <= 0 || sizeBytes > (jlong) UINT32_MAX * UDF_BLOCK_SIZE) return 0;
    uint32_t blocks = (uint32_t) ((sizeBytes + UDF_BLOCK_SIZE - 1) / UDF_BLOCK_SIZE);
    if (blocks == 0) return 0;
    UdfEngine *engine = (UdfEngine *) calloc(1, sizeof(UdfEngine));
    if (!engine) return 0;
    pthread_mutex_init(&engine->bufLock, NULL);
    (*env)->GetJavaVM(env, &engine->jvm);
    engine->reader = (*env)->NewGlobalRef(env, reader);
    jclass cls = (*env)->GetObjectClass(env, reader);
    engine->midReadAt = cls
        ? (*env)->GetMethodID(env, cls, "readAt", "(J[BI)I")
        : NULL;
    if (cls) (*env)->DeleteLocalRef(env, cls);
    if (!engine->reader || !engine->midReadAt) {
        UDF_LOGE("nativeOpen: reader method lookup failed");
        if (engine->reader) (*env)->DeleteGlobalRef(env, engine->reader);
        pthread_mutex_destroy(&engine->bufLock);
        free(engine);
        return 0;
    }
    engine->blockCount = blocks;
    engine->input.close = NULL;
    engine->input.read = udf_read_blocks;
    engine->input.size = udf_block_count;
    engine->udf = udfread_init();
    if (!engine->udf) {
        UDF_LOGE("nativeOpen: udfread_init failed");
        (*env)->DeleteGlobalRef(env, engine->reader);
        pthread_mutex_destroy(&engine->bufLock);
        free(engine);
        return 0;
    }
    int opened = udfread_open_input(engine->udf, &engine->input);
    if (opened < 0) {
        UDF_LOGE("nativeOpen: udfread open failed result=%d blocks=%u", opened, blocks);
        udfread_close(engine->udf);
        (*env)->DeleteGlobalRef(env, engine->reader);
        pthread_mutex_destroy(&engine->bufLock);
        free(engine);
        return 0;
    }
    UDF_LOGI("nativeOpen ok result=%d blocks=%u size=%lld", opened, blocks, (long long) sizeBytes);
    return (jlong) (intptr_t) engine;
}

JNIEXPORT void JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeClose(JNIEnv *env, jobject thiz, jlong handle) {
    (void) thiz;
    UdfEngine *engine = (UdfEngine *) (intptr_t) handle;
    if (!engine) return;
    if (engine->udf) udfread_close(engine->udf);
    if (engine->blockArray) (*env)->DeleteGlobalRef(env, engine->blockArray);
    if (engine->fileBuf) free(engine->fileBuf);
    if (engine->reader) (*env)->DeleteGlobalRef(env, engine->reader);
    pthread_mutex_destroy(&engine->bufLock);
    free(engine);
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeOpenDir(JNIEnv *env, jobject thiz,
                                                         jlong handle, jstring path) {
    (void) thiz;
    UdfEngine *engine = (UdfEngine *) (intptr_t) handle;
    if (!engine || !engine->udf || !path) return 0;
    const char *raw = (*env)->GetStringUTFChars(env, path, NULL);
    if (!raw) return 0;
    UDFDIR *dir = udfread_opendir(engine->udf, raw);
    (*env)->ReleaseStringUTFChars(env, path, raw);
    return (jlong) (intptr_t) dir;
}

/** 返回 "1|名称" 表示目录，"0|名称" 表示文件，NULL 表示枚举结束。 */
JNIEXPORT jstring JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeReadDir(JNIEnv *env, jobject thiz,
                                                         jlong handle, jlong dirToken) {
    (void) thiz;
    (void) handle;
    UDFDIR *dir = (UDFDIR *) (intptr_t) dirToken;
    if (!dir) return NULL;
    struct udfread_dirent ent;
    memset(&ent, 0, sizeof(ent));
    if (!udfread_readdir(dir, &ent) || !ent.d_name) return NULL;
    char buffer[512];
    snprintf(buffer, sizeof(buffer), "%d|%s", ent.d_type == UDF_DT_DIR ? 1 : 0, ent.d_name);
    return (*env)->NewStringUTF(env, buffer);
}

JNIEXPORT void JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeCloseDir(JNIEnv *env, jobject thiz,
                                                          jlong handle, jlong dirToken) {
    (void) env;
    (void) thiz;
    (void) handle;
    UDFDIR *dir = (UDFDIR *) (intptr_t) dirToken;
    if (dir) udfread_closedir(dir);
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeOpenFile(JNIEnv *env, jobject thiz,
                                                          jlong handle, jstring path) {
    (void) thiz;
    UdfEngine *engine = (UdfEngine *) (intptr_t) handle;
    if (!engine || !engine->udf || !path) return 0;
    const char *raw = (*env)->GetStringUTFChars(env, path, NULL);
    if (!raw) return 0;
    UDFFILE *file = udfread_file_open(engine->udf, raw);
    (*env)->ReleaseStringUTFChars(env, path, raw);
    return (jlong) (intptr_t) file;
}

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeReadFile(JNIEnv *env, jobject thiz,
                                                          jlong handle, jlong fileToken,
                                                          jbyteArray buffer, jint size) {
    (void) thiz;
    UdfEngine *engine = (UdfEngine *) (intptr_t) handle;
    UDFFILE *file = (UDFFILE *) (intptr_t) fileToken;
    if (!engine || !file || !buffer || size <= 0 || size > (*env)->GetArrayLength(env, buffer)) return -1;
    uint8_t stackBuf[8192];
    uint8_t *dst = stackBuf;
    int heapAllocated = 0;
    if ((size_t) size > sizeof(stackBuf)) {
        dst = (uint8_t *) malloc((size_t) size);
        if (!dst) return -1;
        heapAllocated = 1;
    }
    ssize_t read = udfread_file_read(file, dst, (size_t) size);
    if (read > 0) {
        (*env)->SetByteArrayRegion(env, buffer, 0, (jsize) read, (const jbyte *) dst);
    }
    if (heapAllocated) free(dst);
    return (jint) read;
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeSeekFile(JNIEnv *env, jobject thiz,
                                                          jlong handle, jlong fileToken,
                                                          jlong offset, jint origin) {
    (void) env;
    (void) thiz;
    (void) handle;
    UDFFILE *file = (UDFFILE *) (intptr_t) fileToken;
    if (!file) return -1;
    return (jlong) udfread_file_seek(file, (int64_t) offset, (int) origin);
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeTellFile(JNIEnv *env, jobject thiz,
                                                          jlong handle, jlong fileToken) {
    (void) env;
    (void) thiz;
    (void) handle;
    UDFFILE *file = (UDFFILE *) (intptr_t) fileToken;
    if (!file) return -1;
    return (jlong) udfread_file_tell(file);
}

JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeFileSize(JNIEnv *env, jobject thiz,
                                                          jlong handle, jlong fileToken) {
    (void) env;
    (void) thiz;
    (void) handle;
    UDFFILE *file = (UDFFILE *) (intptr_t) fileToken;
    if (!file) return -1;
    return (jlong) udfread_file_size(file);
}

/** 文件首个 extent 的镜像内起始偏移（字节）；多 extent 文件返回首段偏移。 */
JNIEXPORT jlong JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeFileOffset(JNIEnv *env, jobject thiz,
                                                            jlong handle, jlong fileToken) {
    (void) env;
    (void) thiz;
    (void) handle;
    UDFFILE *file = (UDFFILE *) (intptr_t) fileToken;
    if (!file) return -1;
    uint32_t lba = udfread_file_lba(file, 0);
    if (!lba) return -1;
    return (jlong) (lba * (int64_t) UDF_BLOCK_SIZE);
}

/**
 * 以 O(E log N) 二分探测文件在镜像内的所有连续物理区段，返回 [offset0, length0, ...]；
 * 含稀疏空洞或区段过多时返回 NULL，交由 libbluray 标准路径读取。
 */
JNIEXPORT jlongArray JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeFileExtents(JNIEnv *env, jobject thiz,
                                                             jlong handle, jlong fileToken) {
    (void) thiz;
    (void) handle;
    UDFFILE *file = (UDFFILE *) (intptr_t) fileToken;
    if (!file) return NULL;
    int64_t fileSize = udfread_file_size(file);
    if (fileSize <= 0) return NULL;
    uint64_t totalBlocks64 = ((uint64_t) fileSize + UDF_BLOCK_SIZE - 1) / UDF_BLOCK_SIZE;
    if (totalBlocks64 == 0 || totalBlocks64 > UINT32_MAX) return NULL;
    uint32_t totalBlocks = (uint32_t) totalBlocks64;

    const int MAX_EXTENTS = 64;
    jlong pairs[MAX_EXTENTS * 2];
    int count = 0;
    uint32_t block = 0;
    int64_t remaining = fileSize;

    while (block < totalBlocks) {
        if (count >= MAX_EXTENTS) return NULL;
        uint32_t baseLba = udfread_file_lba(file, block);
        if (baseLba == 0) return NULL;
        uint32_t lo = block;
        uint32_t hi = totalBlocks - 1;
        /* 快速校验整段是否连续（同时检查中点与四分位避免非单调空洞误判）。 */
        uint32_t span = hi - block;
        int fullContiguous = 0;
        if (udfread_file_lba(file, hi) == baseLba + span) {
            fullContiguous = 1;
            if (span >= 4) {
                uint32_t q1 = block + span / 4;
                uint32_t q2 = block + span / 2;
                uint32_t q3 = block + (span / 4) * 3;
                if (udfread_file_lba(file, q1) != baseLba + (q1 - block) ||
                    udfread_file_lba(file, q2) != baseLba + (q2 - block) ||
                    udfread_file_lba(file, q3) != baseLba + (q3 - block)) {
                    fullContiguous = 0;
                }
            }
        }
        if (fullContiguous) {
            lo = hi;
        } else {
            while (lo < hi) {
                uint32_t mid = lo + (hi - lo + 1) / 2;
                if (udfread_file_lba(file, mid) == baseLba + (mid - block)) {
                    lo = mid;
                } else {
                    hi = mid - 1;
                }
            }
        }
        uint64_t runBlocks = (uint64_t) (lo - block) + 1;
        int64_t runBytes = (int64_t) (runBlocks * (uint64_t) UDF_BLOCK_SIZE);
        if (runBytes > remaining) runBytes = remaining;
        pairs[count * 2] = (jlong) ((uint64_t) baseLba * (uint64_t) UDF_BLOCK_SIZE);
        pairs[count * 2 + 1] = (jlong) runBytes;
        count++;
        remaining -= runBytes;
        block = lo + 1;
    }
    if (remaining != 0 || count == 0) return NULL;
    jlongArray out = (*env)->NewLongArray(env, count * 2);
    if (!out) return NULL;
    (*env)->SetLongArrayRegion(env, out, 0, count * 2, pairs);
    return out;
}

JNIEXPORT void JNICALL
Java_com_moviepilot_media_bluray_UdfNative_nativeCloseFile(JNIEnv *env, jobject thiz,
                                                           jlong handle, jlong fileToken) {
    (void) env;
    (void) thiz;
    (void) handle;
    UDFFILE *file = (UDFFILE *) (intptr_t) fileToken;
    if (file) udfread_file_close(file);
}
