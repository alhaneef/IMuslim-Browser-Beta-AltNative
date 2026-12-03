# CMakeLists.txt — IMuslim Browser AltNative (DESKTOP shell).
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# Builds libaltquickjs-desktop: the vendored upstream QuickJS interpreter
# (UNPATCHED — see ALT-QUICKJS-VENDOR-DESKTOP.md) plus this edition's own JNI
# host (alt_desktop_jni.c). The same CMake file drives Linux (so), macOS
# (dylib) and Windows/MinGW (dll) — the release-desktop workflow picks the
# generator per OS; locally the Android SDK's cmake 3.22.1 is used on Linux.
#
# The QuickJS sources live in src/main/cpp/quickjs/ and are staged by
# scripts/vendor-quickjs.sh (clone upstream at the pinned commit, copy the
# exact 15-file list, verify every sha256). If they are missing, this build
# fails loudly instead of silently producing a broken shell — and no WebView
# substitute exists or may be introduced.

cmake_minimum_required(VERSION 3.16)
project(altquickjs_desktop C)

# Library base name (hyphenated, per the edition's release contract):
#   Linux    libaltquickjs-desktop.so
#   macOS    libaltquickjs-desktop.dylib
#   Windows  altquickjs-desktop.dll
set(ALT_LIB_BASENAME "altquickjs-desktop")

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
            "Stage it with: scripts/vendor-quickjs.sh desktop/src/main/cpp/quickjs\n"
            "(clones https://github.com/bellard/quickjs at the commit pinned in "
            "ALT-QUICKJS-VENDOR-DESKTOP.md and verifies every sha256). The "
            "AltNative desktop shell has no fallback JS engine and no WebView.")
    endif()
endforeach()

# ---- JNI headers straight from JAVA_HOME (no FindJNI module needed) ----
if(NOT JAVA_HOME)
    if(DEFINED ENV{JAVA_HOME})
        set(JAVA_HOME $ENV{JAVA_HOME})
    else()
        message(FATAL_ERROR "JAVA_HOME is not set — pass -DJAVA_HOME=<jdk> (the Gradle build does).")
    endif()
endif()
if(WIN32)
    set(ALT_JNI_OS_INCLUDE win32)
elseif(APPLE)
    set(ALT_JNI_OS_INCLUDE darwin)
else()
    set(ALT_JNI_OS_INCLUDE linux)
endif()

# Output location (the Gradle build packages this into the fat jar).
if(NOT ALT_LIB_OUT)
    set(ALT_LIB_OUT ${CMAKE_CURRENT_BINARY_DIR} CACHE PATH "Where the built library lands")
endif()

add_library(altquickjs_desktop SHARED
    alt_desktop_jni.c
    ${QUICKJS_SOURCES}
)

set_target_properties(altquickjs_desktop PROPERTIES
    OUTPUT_NAME "${ALT_LIB_BASENAME}"
    LIBRARY_OUTPUT_DIRECTORY "${ALT_LIB_OUT}"
    RUNTIME_OUTPUT_DIRECTORY "${ALT_LIB_OUT}"
)

target_include_directories(altquickjs_desktop PRIVATE
    ${QUICKJS_DIR}
    ${JAVA_HOME}/include
    ${JAVA_HOME}/include/${ALT_JNI_OS_INCLUDE}
)

target_compile_definitions(altquickjs_desktop PRIVATE
    _GNU_SOURCE
    CONFIG_VERSION="bellard-quickjs-1febd3c"
)

if(WIN32)
    # MinGW-w64 gcc (MSVC is NOT supported: upstream QuickJS relies on GCC
    # extensions such as VLAs). winmm carries the QuickJS clock APIs.
    target_compile_options(altquickjs_desktop PRIVATE -O2 -fno-strict-aliasing)
    target_link_libraries(altquickjs_desktop winmm)
else()
    # -fno-strict-aliasing matters: QuickJS casts C function pointers for
    # js_call_c_function; -O2 with strict aliasing miscompiles it upstream.
    # -fvisibility=hidden keeps exactly the JNI surface exported (jni.h's
    # JNIEXPORT carries the default-visibility attribute).
    target_compile_options(altquickjs_desktop PRIVATE
        -O2 -fno-strict-aliasing -fvisibility=hidden)
    target_link_libraries(altquickjs_desktop m)
endif()
