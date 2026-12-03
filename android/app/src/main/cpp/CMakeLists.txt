# CMakeLists.txt — IMuslim Browser AltNative (Android shell).
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# Builds libaltquickjs.so: the vendored upstream QuickJS interpreter (unpatched
# — see ALT-QUICKJS-VENDOR.md) plus this edition's own JNI host (alt_jni.c).
#
# The QuickJS sources live in app/src/main/cpp/quickjs/ and are staged by
# scripts/vendor-quickjs.sh (clone upstream at the pinned commit, copy the
# exact 15-file list, verify sha256 per ALT-QUICKJS-VENDOR.md). If they are
# missing, this build fails loudly instead of silently producing a broken
# shell — and no WebView substitute exists or may be introduced.

cmake_minimum_required(VERSION 3.22.1)
project(altquickjs C)

set(QUICKJS_DIR ${CMAKE_CURRENT_SOURCE_DIR}/quickjs)
set(QUICKJS_SOURCES
    ${QUICKJS_DIR}/quickjs.c
    ${QUICKJS_DIR}/cutils.c
    ${QUICKJS_DIR}/libregexp.c
    ${QUICKJS_DIR}/libunicode.c
    ${QUICKJS_DIR}/dtoa.c
)

foreach(quickjs_source IN LISTS QUICKJS_SOURCES)
    if(NOT EXISTS ${quickjs_source})
        message(FATAL_ERROR
            "QuickJS upstream source missing: ${quickjs_source}\n"
            "Stage it with: scripts/vendor-quickjs.sh\n"
            "(clones https://github.com/bellard/quickjs at the commit pinned in "
            "ALT-QUICKJS-VENDOR.md and verifies every sha256). The AltNative "
            "edition has no fallback JS engine and no WebView.")
    endif()
endforeach()

add_library(altquickjs SHARED
    alt_jni.c
    ${QUICKJS_SOURCES}
)

target_include_directories(altquickjs PRIVATE ${QUICKJS_DIR})
target_compile_options(altquickjs PRIVATE -O2 -fno-strict-aliasing)
target_compile_definitions(altquickjs PRIVATE
    _GNU_SOURCE
    CONFIG_VERSION="bellard-quickjs-1febd3c"
)

# Pure C, no C++ runtime needed (ANDROID_STL=none). libm for QuickJS math.
# liblog is intentionally NOT linked: all diagnostics route through the JNI
# bridge (altHost.log), keeping behavior auditable from a single channel.
target_link_libraries(altquickjs m)
