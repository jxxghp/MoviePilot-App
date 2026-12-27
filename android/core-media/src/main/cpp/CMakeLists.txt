cmake_minimum_required(VERSION 3.22.1)
project(blurayjni C)

# 三种发布架构都在仓库内保留自包含静态归档，日常构建无需联网。
if(ANDROID_ABI MATCHES "^(arm64-v8a|armeabi-v7a|x86_64)$")
    add_library(blurayjni SHARED bluray_jni.c udf_jni.c)
    set(disc_root "${CMAKE_CURRENT_SOURCE_DIR}/libbluray")
    # 1.5 增加了片段与章节字段，必须按静态库版本匹配结构体布局。
    if(ANDROID_ABI STREQUAL "arm64-v8a")
        target_include_directories(blurayjni PRIVATE "${disc_root}/include")
        target_compile_definitions(blurayjni PRIVATE MP_BLURAY_1_5=1)
    else()
        target_include_directories(blurayjni PRIVATE "${disc_root}/include-1.4.0")
    endif()
    target_include_directories(blurayjni PRIVATE "${disc_root}/udfread")
    target_compile_definitions(blurayjni PRIVATE _FILE_OFFSET_BITS=64)
    foreach(lib IN ITEMS bluray udfread)
        add_library(${lib}_prebuilt STATIC IMPORTED)
        set_target_properties(${lib}_prebuilt PROPERTIES
            IMPORTED_LOCATION "${disc_root}/${ANDROID_ABI}/lib${lib}.a")
    endforeach()
    target_link_libraries(blurayjni bluray_prebuilt udfread_prebuilt log dl m)
else()
    add_library(blurayjni SHARED bluray_stub.c)
    target_link_libraries(blurayjni log)
endif()

# 旧版 NDK 也按可支持的最大页尺寸布置蓝光运行库和能力空壳。
target_link_options(blurayjni PRIVATE "-Wl,-z,max-page-size=16384" "-Wl,-z,common-page-size=16384")
