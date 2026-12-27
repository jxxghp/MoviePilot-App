/*
 * 未纳入发布的其它 ABI 的空壳库：保证 System.loadLibrary 不崩溃，
 * Kotlin 侧通过 nativeAvailable() 返回 0 判定当前设备不启用原生蓝光菜单。
 */
#include <jni.h>

JNIEXPORT jint JNICALL
Java_com_moviepilot_media_bluray_BlurayNative_nativeAvailable(JNIEnv *env, jobject thiz) {
    (void) env;
    (void) thiz;
    return 0;
}
