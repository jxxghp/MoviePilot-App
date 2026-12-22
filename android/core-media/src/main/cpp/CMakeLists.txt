cmake_minimum_required(VERSION 3.22.1)
project(blurayjni C)

# 只有 arm64-v8a 附带预编译 libbluray；其它 ABI 构建空壳，由 Kotlin 侧检测不可用。
if(ANDROID_ABI STREQUAL "arm64-v8a")
    add_library(blurayjni SHARED bluray_jni.c udf_jni.c)
    target_include_directories(blurayjni PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/libbluray/include)
    add_library(bluray_prebuilt STATIC IMPORTED)
    set_target_properties(bluray_prebuilt PROPERTIES
        IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/libbluray/arm64-v8a/libbluray.a)
    # 1.5.0 起 UDF/ISO 读取依赖 libudfread，静态链接顺序必须放在 libbluray 之后。
    add_library(udfread_prebuilt STATIC IMPORTED)
    set_target_properties(udfread_prebuilt PROPERTIES
        IMPORTED_LOCATION ${CMAKE_CURRENT_SOURCE_DIR}/libbluray/arm64-v8a/libudfread.a)
    target_link_libraries(blurayjni bluray_prebuilt udfread_prebuilt log dl m)
else()
    add_library(blurayjni SHARED bluray_stub.c)
    target_link_libraries(blurayjni log)
endif()

# 旧版 NDK 也按可支持的最大页尺寸布置蓝光运行库和能力空壳。
target_link_options(blurayjni PRIVATE "-Wl,-z,max-page-size=16384" "-Wl,-z,common-page-size=16384")
