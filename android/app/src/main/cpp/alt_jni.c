/*
 * alt_jni.c — the AltNative JNI host binding QuickJS to the Android platform.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * This is the ONLY JS VM host of the IMuslim Browser AltNative edition. It is
 * an independent implementation written for this edition (no other edition's
 * C code is used). Vendored upstream QuickJS (bellard/quickjs, pinned — see
 * ALT-QUICKJS-VENDOR.md) is compiled UNPATCHED alongside this file into
 * libaltquickjs.so.
 *
 * Surface injected into the VM:
 *
 *   globalThis.__altNativeHost (raw C functions):
 *     httpFetch(url, optionsJson) -> Promise  resolved later through
 *                                     resolveFetch / rejectFetch (JNI)
 *     now(), log(msg), patch(json), event(name, payloadJson)
 *     storageGet/Set/Delete/Keys(prefix)      (SQLite via android.database.sqlite)
 *     isCapabilityGranted(name), capabilitiesJson
 *     encodeUtf8(str) -> ArrayBuffer, decodeUtf8(buffer) -> string
 *
 *   globalThis.setTimeout / clearTimeout — a minimal timer list driven by the
 *   Kotlin pump (nextDeadline / runDueTimers on a single JS HandlerThread).
 *
 * The Kotlin glue (AltQuickJsHost.HOST_GLUE_JS) wraps __altNativeHost into the
 * friendly globalThis.altHost consumed by the engine and app bundles.
 *
 * Threading: every JS entry point (evalScript, resolveFetch, rejectFetch,
 * runDueTimers) is invoked from the single "AltJsThread"; no locking anywhere.
 * Strings crossing JNI use modified UTF-8; the converters below translate both
 * ways so supplementary code points (e.g. rare Qur'anic marks) survive intact.
 */

#include <jni.h>
#include <string.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include "quickjs.h"

/* ================================================================== */
/* Constants and data structures                                      */
/* ================================================================== */

#define ALT_MAX_FETCH_SLOTS 64

typedef struct AltTimerNode {
    int id;
    int64_t at; /* CLOCK_MONOTONIC milliseconds */
    JSValue fn;
    struct AltTimerNode *prev;
    struct AltTimerNode *next;
} AltTimerNode;

typedef struct AltFetchSlot {
    int id; /* <= 0 means the slot is free */
    JSValue on_ok;
    JSValue on_err;
} AltFetchSlot;

typedef struct AltHandle {
    JSRuntime *rt;
    JSContext *ctx;
    jobject bridge; /* AltQuickJsHost.AltNativeBridge global ref */
    jmethodID m_queueFetch;
    jmethodID m_nowMs;
    jmethodID m_logLine;
    jmethodID m_storageGet;
    jmethodID m_storageSet;
    jmethodID m_storageDelete;
    jmethodID m_storageKeys;
    jmethodID m_renderPatch;
    jmethodID m_hostEvent;
    jmethodID m_capabilityGranted;
    AltFetchSlot fetchSlots[ALT_MAX_FETCH_SLOTS];
    AltTimerNode *timersHead; /* ordered by insertion; pump scans all */
    int lastTimerId;
} AltHandle;

static JavaVM *alt_vm = NULL;

/* ================================================================== */
/* Small helpers                                                      */
/* ================================================================== */

static AltHandle *alt_from(jlong raw) {
    return (AltHandle *)(intptr_t)raw;
}

static AltHandle *alt_of_ctx(JSContext *ctx) {
    return (AltHandle *)JS_GetContextOpaque(ctx);
}

static JNIEnv *alt_thread_env(void) {
    JNIEnv *env = NULL;
    if (alt_vm == NULL) return NULL;
    if ((*alt_vm)->GetEnv(alt_vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK) return env;
    if ((*alt_vm)->AttachCurrentThread(alt_vm, (void **)&env, NULL) == JNI_OK) return env;
    return NULL;
}

static int64_t alt_mono_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + (int64_t)ts.tv_nsec / 1000000;
}

static void alt_drop_exception(JSContext *ctx) {
    JSValue dropped = JS_GetException(ctx);
    JS_FreeValue(ctx, dropped);
}

/* ================================================================== */
/* JNI <-> standard UTF-8 conversion                                  */
/*                                                                    */
/* JNI strings are "modified UTF-8": BMP sequences match UTF-8, U+0000 */
/* is C0 80, and supplementary planes ride as surrogate pairs. The    */
/* corpora carry Arabic (BMP) but web text is arbitrary, so both      */
/* directions are converted properly.                                 */
/* ================================================================== */

static char *alt_std_to_modified(const char *src) {
    size_t n, i, w;
    char *dst;
    if (src == NULL) return NULL;
    n = strlen(src);
    dst = (char *)malloc(n * 3 + 1);
    if (dst == NULL) return NULL;
    i = 0; w = 0;
    while (i < n) {
        unsigned char lead = (unsigned char)src[i];
        if (lead < 0x80) {
            if (lead == 0x00) { dst[w++] = (char)0xC0; dst[w++] = (char)0x80; }
            else dst[w++] = (char)lead;
            i += 1;
        } else if ((lead & 0xE0) == 0xC0 && i + 1 < n) {
            dst[w++] = src[i]; dst[w++] = src[i + 1]; i += 2;
        } else if ((lead & 0xF0) == 0xE0 && i + 2 < n) {
            dst[w++] = src[i]; dst[w++] = src[i + 1]; dst[w++] = src[i + 2]; i += 3;
        } else if ((lead & 0xF8) == 0xF0 && i + 3 < n) {
            uint32_t cp = ((uint32_t)(lead & 0x07) << 18)
                        | ((uint32_t)((unsigned char)src[i + 1] & 0x3F) << 12)
                        | ((uint32_t)((unsigned char)src[i + 2] & 0x3F) << 6)
                        | (uint32_t)((unsigned char)src[i + 3] & 0x3F);
            uint32_t hi = 0xD800 + ((cp - 0x10000) >> 10);
            uint32_t lo = 0xDC00 + ((cp - 0x10000) & 0x3FF);
            dst[w++] = (char)(0xE0 | (hi >> 12));
            dst[w++] = (char)(0x80 | ((hi >> 6) & 0x3F));
            dst[w++] = (char)(0x80 | (hi & 0x3F));
            dst[w++] = (char)(0xE0 | (lo >> 12));
            dst[w++] = (char)(0x80 | ((lo >> 6) & 0x3F));
            dst[w++] = (char)(0x80 | (lo & 0x3F));
            i += 4;
        } else {
            i += 1; /* truncated/invalid byte dropped */
        }
    }
    dst[w] = '\0';
    return dst;
}

static char *alt_modified_to_std(const char *src) {
    size_t n, i, w;
    char *dst;
    if (src == NULL) return NULL;
    n = strlen(src);
    dst = (char *)malloc(n + 1); /* only ever shrinks */
    if (dst == NULL) return NULL;
    i = 0; w = 0;
    while (i < n) {
        unsigned char c = (unsigned char)src[i];
        if (c == 0xC0 && i + 1 < n && (unsigned char)src[i + 1] == 0x80) {
            dst[w++] = '\0'; i += 2;
        } else if (c == 0xED && i + 2 < n
                   && (unsigned char)src[i + 1] >= 0xA0 && (unsigned char)src[i + 1] <= 0xBF
                   && (unsigned char)src[i + 2] >= 0x80 && (unsigned char)src[i + 2] <= 0xBF) {
            if (i + 5 < n && (unsigned char)src[i + 3] == 0xED
                && (unsigned char)src[i + 4] >= 0xB0 && (unsigned char)src[i + 4] <= 0xBF
                && (unsigned char)src[i + 5] >= 0x80 && (unsigned char)src[i + 5] <= 0xBF) {
                uint32_t hi = ((uint32_t)((unsigned char)src[i + 1] & 0x0F) << 6)
                            | (uint32_t)((unsigned char)src[i + 2] & 0x3F);
                uint32_t lo = ((uint32_t)((unsigned char)src[i + 4] & 0x0F) << 6)
                            | (uint32_t)((unsigned char)src[i + 5] & 0x3F);
                uint32_t cp = 0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00);
                dst[w++] = (char)(0xF0 | (cp >> 18));
                dst[w++] = (char)(0x80 | ((cp >> 12) & 0x3F));
                dst[w++] = (char)(0x80 | ((cp >> 6) & 0x3F));
                dst[w++] = (char)(0x80 | (cp & 0x3F));
                i += 6;
            } else {
                dst[w++] = src[i]; dst[w++] = src[i + 1]; dst[w++] = src[i + 2];
                i += 3; /* lone surrogate kept verbatim */
            }
        } else {
            dst[w++] = src[i]; i += 1;
        }
    }
    dst[w] = '\0';
    return dst;
}

static jstring alt_java_string(JNIEnv *env, const char *utf8) {
    char *modified;
    jstring out;
    if (utf8 == NULL) return NULL;
    modified = alt_std_to_modified(utf8);
    out = (*env)->NewStringUTF(env, modified ? modified : "");
    free(modified);
    return out;
}

static char *alt_copy_js_string(JSContext *ctx, JSValueConst value) {
    size_t len = 0;
    const char *raw;
    char *out;
    raw = JS_ToCStringLen(ctx, &len, value);
    if (raw == NULL) return NULL;
    out = (char *)malloc(len + 1);
    if (out != NULL) {
        memcpy(out, raw, len);
        out[len] = '\0';
    }
    JS_FreeCString(ctx, raw);
    return out;
}

static char *alt_copy_java_string(JNIEnv *env, jstring value) {
    const char *modified;
    char *utf8;
    if (value == NULL) return NULL;
    modified = (*env)->GetStringUTFChars(env, value, NULL);
    if (modified == NULL) return NULL;
    utf8 = alt_modified_to_std(modified);
    (*env)->ReleaseStringUTFChars(env, value, modified);
    return utf8;
}

/* ================================================================== */
/* Bridge helpers                                                     */
/* ================================================================== */

static void alt_log_to_java(JNIEnv *env, AltHandle *h, const char *message) {
    jstring jmsg;
    if (env == NULL || h == NULL || h->m_logLine == NULL) return;
    jmsg = alt_java_string(env, message ? message : "");
    if (jmsg == NULL) return;
    (*env)->CallVoidMethod(env, h->bridge, h->m_logLine, jmsg);
    (*env)->DeleteLocalRef(env, jmsg);
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
}

/* "where: message\n stack" — consumes the pending exception. */
static void alt_report_exception(JNIEnv *env, JSContext *ctx, const char *where) {
    JSValue thrown;
    char *message = NULL;
    char *stack = NULL;
    JSValue stackValue;
    AltHandle *h;
    size_t budget;
    char *combined;

    thrown = JS_GetException(ctx);
    if (JS_IsNull(thrown) || JS_IsUndefined(thrown)) {
        JS_FreeValue(ctx, thrown);
        alt_log_to_java(env, alt_of_ctx(ctx), "exception reported without a value");
        return;
    }
    message = alt_copy_js_string(ctx, thrown);
    stackValue = JS_GetPropertyStr(ctx, thrown, "stack");
    if (!JS_IsUndefined(stackValue) && !JS_IsNull(stackValue)) {
        stack = alt_copy_js_string(ctx, stackValue);
    }
    JS_FreeValue(ctx, stackValue);
    JS_FreeValue(ctx, thrown);

    h = alt_of_ctx(ctx);
    budget = strlen(where) + 4 + (message ? strlen(message) : 16) + 2 + (stack ? strlen(stack) : 0) + 1;
    combined = (char *)malloc(budget);
    if (combined != NULL) {
        snprintf(combined, budget, "%s: %s%s%s", where, message ? message : "(exception)",
                 stack ? "\n" : "", stack ? stack : "");
        alt_log_to_java(env, h, combined);
        free(combined);
    }
    free(message);
    free(stack);
}

/* Drain promise microtasks; exceptions are reported, never swallowed silently. */
static void alt_drain_jobs(AltHandle *h) {
    JNIEnv *env = alt_thread_env();
    for (;;) {
        JSContext *owner = NULL;
        int status = JS_ExecutePendingJob(h->rt, &owner);
        if (status <= 0) {
            if (status < 0 && owner != NULL) {
                if (env != NULL) alt_report_exception(env, owner, "<microtask>");
                else alt_drop_exception(owner);
            }
            break;
        }
    }
}

/* ================================================================== */
/* __altNativeHost raw functions (called BY QuickJS)                  */
/* ================================================================== */

static JSValue alt_js_now(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    jdouble now;
    (void)self; (void)argc; (void)argv;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.now: host unavailable");
    now = (*env)->CallDoubleMethod(env, h->bridge, h->m_nowMs);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_ThrowInternalError(ctx, "altHost.now failed");
    }
    return JS_NewFloat64(ctx, (double)now);
}

static JSValue alt_js_log(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *message;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.log: host unavailable");
    if (argc < 1) return JS_UNDEFINED;
    message = alt_copy_js_string(ctx, argv[0]);
    if (message == NULL) return JS_EXCEPTION;
    alt_log_to_java(env, h, message);
    free(message);
    return JS_UNDEFINED;
}

static JSValue alt_js_storage_get(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *key;
    jstring jkey, jvalue;
    char *raw;
    JSValue out;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.storageGet: host unavailable");
    if (argc < 1) return JS_ThrowTypeError(ctx, "storageGet(key) requires a key");
    key = alt_copy_js_string(ctx, argv[0]);
    if (key == NULL) return JS_EXCEPTION;
    jkey = alt_java_string(env, key);
    free(key);
    if (jkey == NULL) return JS_ThrowInternalError(ctx, "altHost.storageGet: key conversion failed");
    jvalue = (jstring)(*env)->CallObjectMethod(env, h->bridge, h->m_storageGet, jkey);
    (*env)->DeleteLocalRef(env, jkey);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_ThrowInternalError(ctx, "altHost.storageGet: storage error");
    }
    if (jvalue == NULL) return JS_UNDEFINED;
    raw = alt_copy_java_string(env, jvalue);
    (*env)->DeleteLocalRef(env, jvalue);
    if (raw == NULL) return JS_ThrowInternalError(ctx, "altHost.storageGet: value conversion failed");
    out = JS_NewStringLen(ctx, raw, strlen(raw));
    free(raw);
    return out;
}

static JSValue alt_js_storage_set(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *key, *value;
    jstring jkey, jvalue;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.storageSet: host unavailable");
    if (argc < 2) return JS_ThrowTypeError(ctx, "storageSet(key, value) requires two arguments");
    key = alt_copy_js_string(ctx, argv[0]);
    value = alt_copy_js_string(ctx, argv[1]);
    if (key == NULL || value == NULL) { free(key); free(value); return JS_EXCEPTION; }
    jkey = alt_java_string(env, key);
    jvalue = alt_java_string(env, value);
    free(key); free(value);
    if (jkey == NULL || jvalue == NULL) {
        (*env)->DeleteLocalRef(env, jkey);
        return JS_ThrowInternalError(ctx, "altHost.storageSet: conversion failed");
    }
    (*env)->CallVoidMethod(env, h->bridge, h->m_storageSet, jkey, jvalue);
    (*env)->DeleteLocalRef(env, jkey);
    (*env)->DeleteLocalRef(env, jvalue);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_ThrowInternalError(ctx, "altHost.storageSet: storage error");
    }
    return JS_UNDEFINED;
}

static JSValue alt_js_storage_delete(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *key;
    jstring jkey;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.storageDelete: host unavailable");
    if (argc < 1) return JS_ThrowTypeError(ctx, "storageDelete(key) requires a key");
    key = alt_copy_js_string(ctx, argv[0]);
    if (key == NULL) return JS_EXCEPTION;
    jkey = alt_java_string(env, key);
    free(key);
    if (jkey == NULL) return JS_ThrowInternalError(ctx, "altHost.storageDelete: key conversion failed");
    (*env)->CallVoidMethod(env, h->bridge, h->m_storageDelete, jkey);
    (*env)->DeleteLocalRef(env, jkey);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_ThrowInternalError(ctx, "altHost.storageDelete: storage error");
    }
    return JS_UNDEFINED;
}

static JSValue alt_js_storage_keys(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *prefix;
    jstring jprefix, jjson;
    char *raw;
    JSValue out;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.storageKeys: host unavailable");
    if (argc < 1) return JS_ThrowTypeError(ctx, "storageKeys(prefix) requires a prefix (empty string for all)");
    prefix = alt_copy_js_string(ctx, argv[0]);
    if (prefix == NULL) return JS_EXCEPTION;
    jprefix = alt_java_string(env, prefix);
    free(prefix);
    if (jprefix == NULL) return JS_ThrowInternalError(ctx, "altHost.storageKeys: prefix conversion failed");
    jjson = (jstring)(*env)->CallObjectMethod(env, h->bridge, h->m_storageKeys, jprefix);
    (*env)->DeleteLocalRef(env, jprefix);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_ThrowInternalError(ctx, "altHost.storageKeys: storage error");
    }
    if (jjson == NULL) return JS_ThrowInternalError(ctx, "altHost.storageKeys: null key list");
    raw = alt_copy_java_string(env, jjson);
    (*env)->DeleteLocalRef(env, jjson);
    if (raw == NULL) return JS_ThrowInternalError(ctx, "altHost.storageKeys: conversion failed");
    out = JS_ParseJSON(ctx, raw, strlen(raw), "<alt-storage-keys>");
    free(raw);
    return out;
}

static JSValue alt_js_patch(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *json;
    jstring jjson;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.patch: host unavailable");
    if (argc < 1) return JS_ThrowTypeError(ctx, "patch(json) requires a JSON patch string");
    json = alt_copy_js_string(ctx, argv[0]);
    if (json == NULL) return JS_EXCEPTION;
    jjson = alt_java_string(env, json);
    free(json);
    if (jjson == NULL) return JS_ThrowInternalError(ctx, "altHost.patch: conversion failed");
    (*env)->CallVoidMethod(env, h->bridge, h->m_renderPatch, jjson);
    (*env)->DeleteLocalRef(env, jjson);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_ThrowInternalError(ctx, "altHost.patch: forwarding failed");
    }
    return JS_UNDEFINED;
}

static JSValue alt_js_event(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *name, *payload;
    jstring jname, jpayload;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.event: host unavailable");
    if (argc < 1) return JS_ThrowTypeError(ctx, "event(name, payloadJson?) requires a name");
    name = alt_copy_js_string(ctx, argv[0]);
    if (name == NULL) return JS_EXCEPTION;
    payload = (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1]))
        ? alt_copy_js_string(ctx, argv[1]) : NULL;
    jname = alt_java_string(env, name);
    jpayload = payload != NULL ? alt_java_string(env, payload) : NULL;
    free(name); free(payload);
    if (jname == NULL) return JS_ThrowInternalError(ctx, "altHost.event: conversion failed");
    (*env)->CallVoidMethod(env, h->bridge, h->m_hostEvent, jname, jpayload);
    (*env)->DeleteLocalRef(env, jname);
    if (jpayload != NULL) (*env)->DeleteLocalRef(env, jpayload);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_ThrowInternalError(ctx, "altHost.event: forwarding failed");
    }
    return JS_UNDEFINED;
}

static JSValue alt_js_capability(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *name;
    jstring jname;
    jboolean granted;
    (void)self;
    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.isCapabilityGranted: host unavailable");
    if (argc < 1) return JS_FALSE;
    name = alt_copy_js_string(ctx, argv[0]);
    if (name == NULL) return JS_EXCEPTION;
    jname = alt_java_string(env, name);
    free(name);
    if (jname == NULL) return JS_ThrowInternalError(ctx, "altHost.isCapabilityGranted: conversion failed");
    granted = (*env)->CallBooleanMethod(env, h->bridge, h->m_capabilityGranted, jname);
    (*env)->DeleteLocalRef(env, jname);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return JS_FALSE;
    }
    return JS_NewBool(ctx, granted ? 1 : 0);
}

/* decodeUtf8(buffer) -> string : stays in C, no Java round-trip. */
static JSValue alt_js_decode_utf8(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    uint8_t *bytes = NULL;
    size_t size = 0;
    (void)self;
    if (argc < 1 || !JS_IsObject(argv[0])) {
        return JS_ThrowTypeError(ctx, "decodeUtf8 expects an ArrayBuffer or typed array");
    }
    bytes = JS_GetArrayBuffer(ctx, &size, argv[0]);
    if (bytes == NULL) {
        size_t offset = 0, length = 0, elementSize = 0;
        JSValue backing;
        alt_drop_exception(ctx);
        backing = JS_GetTypedArrayBuffer(ctx, argv[0], &offset, &length, &elementSize);
        if (JS_IsException(backing)) {
            JS_FreeValue(ctx, backing);
            return JS_ThrowTypeError(ctx, "decodeUtf8 expects an ArrayBuffer or typed array");
        }
        bytes = JS_GetArrayBuffer(ctx, &size, backing);
        JS_FreeValue(ctx, backing);
        if (bytes == NULL) {
            alt_drop_exception(ctx);
            return JS_ThrowTypeError(ctx, "decodeUtf8: detached or invalid buffer");
        }
        if (offset + length > size) {
            return JS_ThrowTypeError(ctx, "decodeUtf8: view exceeds buffer bounds");
        }
        return JS_NewStringLen(ctx, (const char *)(bytes + offset), length);
    }
    return JS_NewStringLen(ctx, (const char *)bytes, size);
}

/* encodeUtf8(string) -> ArrayBuffer : stays in C. */
static JSValue alt_js_encode_utf8(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    size_t len = 0;
    const char *raw;
    JSValue out;
    (void)self;
    if (argc < 1) return JS_ThrowTypeError(ctx, "encodeUtf8(string) requires a string");
    raw = JS_ToCStringLen(ctx, &len, argv[0]);
    if (raw == NULL) return JS_EXCEPTION;
    out = JS_NewArrayBufferCopy(ctx, (const uint8_t *)raw, len);
    JS_FreeCString(ctx, raw);
    return out;
}

/* ================================================================== */
/* Timers (setTimeout / clearTimeout)                                 */
/* ================================================================== */

static JSValue alt_js_set_timeout(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    AltTimerNode *node;
    int32_t delay = 0;
    (void)self;
    if (h == NULL) return JS_ThrowInternalError(ctx, "setTimeout: host unavailable");
    if (argc < 1 || !JS_IsFunction(ctx, argv[0])) {
        return JS_ThrowTypeError(ctx, "setTimeout(callback, delayMs?) requires a function");
    }
    if (argc >= 2 && !JS_IsUndefined(argv[1])) {
        if (JS_ToInt32(ctx, &delay, argv[1]) < 0) return JS_EXCEPTION;
        if (delay < 0) delay = 0;
    }
    node = (AltTimerNode *)malloc(sizeof(AltTimerNode));
    if (node == NULL) return JS_ThrowInternalError(ctx, "setTimeout: out of memory");
    node->id = ++h->lastTimerId;
    node->at = alt_mono_ms() + (int64_t)delay;
    node->fn = JS_DupValue(ctx, argv[0]);
    node->prev = NULL;
    node->next = h->timersHead;
    if (h->timersHead != NULL) h->timersHead->prev = node;
    h->timersHead = node;
    return JS_NewInt32(ctx, node->id);
}

static JSValue alt_js_clear_timeout(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    AltTimerNode *cursor;
    int32_t id = 0;
    (void)self;
    if (h == NULL) return JS_UNDEFINED;
    if (argc < 1 || JS_ToInt32(ctx, &id, argv[0]) < 0) return JS_UNDEFINED;
    cursor = h->timersHead;
    while (cursor != NULL) {
        AltTimerNode *following = cursor->next;
        if (cursor->id == id) {
            if (cursor->prev != NULL) cursor->prev->next = cursor->next;
            else h->timersHead = cursor->next;
            if (cursor->next != NULL) cursor->next->prev = cursor->prev;
            JS_FreeValue(ctx, cursor->fn);
            free(cursor);
            return JS_UNDEFINED;
        }
        cursor = following;
    }
    return JS_UNDEFINED;
}

/* Run every due callback, drain microtasks, report the next deadline (0 = none). */
static int64_t alt_fire_due_timers(AltHandle *h) {
    JNIEnv *env = alt_thread_env();
    AltTimerNode *cursor = h->timersHead;
    int64_t now = alt_mono_ms();
    int64_t next = 0;

    while (cursor != NULL) {
        AltTimerNode *following = cursor->next;
        if (cursor->at <= now) {
            JSValue returned;
            /* unlink first so a rescheduling callback cannot corrupt the walk */
            if (cursor->prev != NULL) cursor->prev->next = cursor->next;
            else h->timersHead = cursor->next;
            if (cursor->next != NULL) cursor->next->prev = cursor->prev;
            returned = JS_Call(h->ctx, cursor->fn, JS_UNDEFINED, 0, NULL);
            if (JS_IsException(returned)) {
                if (env != NULL) alt_report_exception(env, h->ctx, "<timer>");
                else alt_drop_exception(h->ctx);
            }
            JS_FreeValue(h->ctx, returned);
            JS_FreeValue(h->ctx, cursor->fn);
            free(cursor);
        }
        cursor = following;
    }

    alt_drain_jobs(h);

    for (cursor = h->timersHead; cursor != NULL; cursor = cursor->next) {
        if (next == 0 || cursor->at < next) next = cursor->at;
    }
    return next;
}

/* ================================================================== */
/* Pending fetch slots                                                */
/* ================================================================== */

static AltFetchSlot *alt_claim_slot(AltHandle *h, int id, JSValue on_ok, JSValue on_err) {
    int i;
    for (i = 0; i < ALT_MAX_FETCH_SLOTS; i++) {
        if (h->fetchSlots[i].id <= 0) {
            h->fetchSlots[i].id = id;
            h->fetchSlots[i].on_ok = on_ok;
            h->fetchSlots[i].on_err = on_err;
            return &h->fetchSlots[i];
        }
    }
    return NULL;
}

static AltFetchSlot *alt_take_slot(AltHandle *h, int id) {
    int i;
    for (i = 0; i < ALT_MAX_FETCH_SLOTS; i++) {
        if (h->fetchSlots[i].id == id) {
            return &h->fetchSlots[i];
        }
    }
    return NULL;
}

static void alt_release_slot(JSContext *ctx, AltFetchSlot *slot) {
    if (slot == NULL) return;
    JS_FreeValue(ctx, slot->on_ok);
    JS_FreeValue(ctx, slot->on_err);
    slot->id = 0;
    slot->on_ok = JS_UNDEFINED;
    slot->on_err = JS_UNDEFINED;
}

/* Reject inline (used when the Java transport could not even be queued). */
static void alt_reject_inline(AltHandle *h, AltFetchSlot *slot, const char *code, const char *message) {
    JSValue error;
    JSValue returned;
    JSValueConst argument;
    error = JS_NewObject(h->ctx);
    JS_SetPropertyStr(h->ctx, error, "code", JS_NewString(h->ctx, code));
    JS_SetPropertyStr(h->ctx, error, "message", JS_NewString(h->ctx, message));
    argument = error;
    returned = JS_Call(h->ctx, slot->on_err, JS_UNDEFINED, 1, &argument);
    if (JS_IsException(returned)) alt_drop_exception(h->ctx);
    JS_FreeValue(h->ctx, returned);
    JS_FreeValue(h->ctx, error);
    alt_release_slot(h->ctx, slot);
    alt_drain_jobs(h);
}

/* ------------------------------------------------------------------ */
/* httpFetch                                                          */
/* ------------------------------------------------------------------ */

static JSValue alt_js_http_fetch(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
    AltHandle *h = alt_of_ctx(ctx);
    JNIEnv *env = alt_thread_env();
    char *url = NULL;
    char *options = NULL;
    jstring jurl = NULL, joptions = NULL;
    int id;
    JSValue settle[2];
    JSValue promise;
    AltFetchSlot *slot;
    (void)self;

    if (h == NULL || env == NULL) return JS_ThrowInternalError(ctx, "altHost.httpFetch: host unavailable");
    if (argc < 1) return JS_ThrowTypeError(ctx, "httpFetch(url, options?) requires a url");

    url = alt_copy_js_string(ctx, argv[0]);
    if (url == NULL) return JS_EXCEPTION;
    if (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1])) {
        JSValue asJson = JS_JSONStringify(ctx, argv[1], JS_UNDEFINED, JS_UNDEFINED);
        if (JS_IsException(asJson)) return JS_EXCEPTION;
        options = alt_copy_js_string(ctx, asJson);
        JS_FreeValue(ctx, asJson);
        if (options == NULL) return JS_EXCEPTION;
    } else {
        options = (char *)malloc(3);
        if (options == NULL) { free(url); return JS_ThrowInternalError(ctx, "out of memory"); }
        memcpy(options, "{}", 3);
    }

    promise = JS_NewPromiseCapability(ctx, settle);
    if (JS_IsException(promise)) { free(url); free(options); return JS_EXCEPTION; }

    id = (int)(alt_mono_ms() & 0x7fffffff);
    do { id = (id % 1000000) + 1; } while (alt_take_slot(h, id) != NULL);

    slot = alt_claim_slot(h, id, settle[0], settle[1]);
    if (slot == NULL) {
        JSValue err = JS_NewObject(ctx);
        JSValueConst argument;
        JSValue returned;
        JS_SetPropertyStr(ctx, err, "code", JS_NewString(ctx, "OVERLOADED"));
        JS_SetPropertyStr(ctx, err, "message", JS_NewString(ctx, "too many concurrent fetches"));
        argument = err;
        returned = JS_Call(ctx, settle[1], JS_UNDEFINED, 1, &argument);
        if (JS_IsException(returned)) alt_drop_exception(ctx);
        JS_FreeValue(ctx, returned);
        JS_FreeValue(ctx, err);
        JS_FreeValue(ctx, settle[0]);
        JS_FreeValue(ctx, settle[1]);
        free(url);
        free(options);
        return promise;
    }

    jurl = alt_java_string(env, url);
    joptions = alt_java_string(env, options);
    free(url);
    free(options);
    if (jurl == NULL || joptions == NULL) {
        alt_reject_inline(h, slot, "INTERNAL", "url conversion failed");
        return promise;
    }

    (*env)->CallVoidMethod(env, h->bridge, h->m_queueFetch,
                           (jlong)(intptr_t)h, (jint)id, jurl, joptions);
    (*env)->DeleteLocalRef(env, jurl);
    (*env)->DeleteLocalRef(env, joptions);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        alt_reject_inline(h, slot, "INTERNAL", "native transport unavailable");
    }
    return promise;
}

/* ================================================================== */
/* JNI entry points (called BY Kotlin)                                */
/* ================================================================== */

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void)reserved;
    alt_vm = vm;
    return JNI_VERSION_1_6;
}

JNIEXPORT jlong JNICALL Java_com_imuslim_alt_engine_AltQuickJsHost_openRuntime(
        JNIEnv *env, jobject thiz, jobject bridge, jstring capabilities_json) {
    AltHandle *h;
    jclass bridgeClass;
    JSValue hostObject;
    JSValue globalObject;
    char *capsText;
    (void)thiz;

    h = (AltHandle *)calloc(1, sizeof(AltHandle));
    if (h == NULL) return 0;
    h->rt = JS_NewRuntime();
    if (h->rt == NULL) { free(h); return 0; }
    h->ctx = JS_NewContext(h->rt);
    if (h->ctx == NULL) { JS_FreeRuntime(h->rt); free(h); return 0; }
    JS_SetContextOpaque(h->ctx, h);

    h->bridge = (*env)->NewGlobalRef(env, bridge);
    if (h->bridge == NULL) {
        JS_FreeContext(h->ctx); JS_FreeRuntime(h->rt); free(h);
        return 0;
    }

    bridgeClass = (*env)->GetObjectClass(env, bridge);
    if (bridgeClass == NULL) goto alt_fail;
    h->m_queueFetch = (*env)->GetMethodID(env, bridgeClass, "queueFetch",
        "(JILjava/lang/String;Ljava/lang/String;)V");
    h->m_nowMs = (*env)->GetMethodID(env, bridgeClass, "nowMs", "()D");
    h->m_logLine = (*env)->GetMethodID(env, bridgeClass, "logLine", "(Ljava/lang/String;)V");
    h->m_storageGet = (*env)->GetMethodID(env, bridgeClass, "storageGet",
        "(Ljava/lang/String;)Ljava/lang/String;");
    h->m_storageSet = (*env)->GetMethodID(env, bridgeClass, "storageSet",
        "(Ljava/lang/String;Ljava/lang/String;)V");
    h->m_storageDelete = (*env)->GetMethodID(env, bridgeClass, "storageDelete",
        "(Ljava/lang/String;)V");
    h->m_storageKeys = (*env)->GetMethodID(env, bridgeClass, "storageKeys",
        "(Ljava/lang/String;)Ljava/lang/String;");
    h->m_renderPatch = (*env)->GetMethodID(env, bridgeClass, "renderPatch", "(Ljava/lang/String;)V");
    h->m_hostEvent = (*env)->GetMethodID(env, bridgeClass, "hostEvent",
        "(Ljava/lang/String;Ljava/lang/String;)V");
    h->m_capabilityGranted = (*env)->GetMethodID(env, bridgeClass, "capabilityGranted",
        "(Ljava/lang/String;)Z");
    (*env)->DeleteLocalRef(env, bridgeClass);
    if (h->m_queueFetch == NULL || h->m_nowMs == NULL || h->m_logLine == NULL
            || h->m_storageGet == NULL || h->m_storageSet == NULL
            || h->m_storageDelete == NULL || h->m_storageKeys == NULL
            || h->m_renderPatch == NULL || h->m_hostEvent == NULL
            || h->m_capabilityGranted == NULL) {
        goto alt_fail;
    }

    /* Inject the raw host surface. */
    hostObject = JS_NewObject(h->ctx);
    if (JS_IsException(hostObject)) goto alt_fail;
    JS_SetPropertyStr(h->ctx, hostObject, "httpFetch",
        JS_NewCFunction(h->ctx, alt_js_http_fetch, "httpFetch", 2));
    JS_SetPropertyStr(h->ctx, hostObject, "now", JS_NewCFunction(h->ctx, alt_js_now, "now", 0));
    JS_SetPropertyStr(h->ctx, hostObject, "log", JS_NewCFunction(h->ctx, alt_js_log, "log", 1));
    JS_SetPropertyStr(h->ctx, hostObject, "storageGet",
        JS_NewCFunction(h->ctx, alt_js_storage_get, "storageGet", 1));
    JS_SetPropertyStr(h->ctx, hostObject, "storageSet",
        JS_NewCFunction(h->ctx, alt_js_storage_set, "storageSet", 2));
    JS_SetPropertyStr(h->ctx, hostObject, "storageDelete",
        JS_NewCFunction(h->ctx, alt_js_storage_delete, "storageDelete", 1));
    JS_SetPropertyStr(h->ctx, hostObject, "storageKeys",
        JS_NewCFunction(h->ctx, alt_js_storage_keys, "storageKeys", 1));
    JS_SetPropertyStr(h->ctx, hostObject, "patch", JS_NewCFunction(h->ctx, alt_js_patch, "patch", 1));
    JS_SetPropertyStr(h->ctx, hostObject, "event", JS_NewCFunction(h->ctx, alt_js_event, "event", 2));
    JS_SetPropertyStr(h->ctx, hostObject, "decodeUtf8",
        JS_NewCFunction(h->ctx, alt_js_decode_utf8, "decodeUtf8", 1));
    JS_SetPropertyStr(h->ctx, hostObject, "encodeUtf8",
        JS_NewCFunction(h->ctx, alt_js_encode_utf8, "encodeUtf8", 1));
    JS_SetPropertyStr(h->ctx, hostObject, "isCapabilityGranted",
        JS_NewCFunction(h->ctx, alt_js_capability, "isCapabilityGranted", 1));

    capsText = alt_copy_java_string(env, capabilities_json);
    if (capsText == NULL) capsText = strdup("[]");
    JS_SetPropertyStr(h->ctx, hostObject, "capabilitiesJson", JS_NewString(h->ctx, capsText));
    free(capsText);

    globalObject = JS_GetGlobalObject(h->ctx);
    JS_SetPropertyStr(h->ctx, globalObject, "__altNativeHost", hostObject);
    JS_SetPropertyStr(h->ctx, globalObject, "setTimeout",
        JS_NewCFunction(h->ctx, alt_js_set_timeout, "setTimeout", 2));
    JS_SetPropertyStr(h->ctx, globalObject, "clearTimeout",
        JS_NewCFunction(h->ctx, alt_js_clear_timeout, "clearTimeout", 1));
    JS_FreeValue(h->ctx, globalObject);

    return (jlong)(intptr_t)h;

alt_fail:
    if (h->bridge != NULL) (*env)->DeleteGlobalRef(env, h->bridge);
    if (h->ctx != NULL) JS_FreeContext(h->ctx);
    if (h->rt != NULL) JS_FreeRuntime(h->rt);
    free(h);
    return 0;
}

JNIEXPORT jstring JNICALL Java_com_imuslim_alt_engine_AltQuickJsHost_evalScript(
        JNIEnv *env, jobject thiz, jlong rawHandle, jbyteArray script, jstring filename) {
    AltHandle *h = alt_from(rawHandle);
    jsize length;
    jbyte *bytes;
    char *name = NULL;
    const char *nameChars;
    JSValue returned;
    jstring failure = NULL;
    (void)thiz;
    if (h == NULL || h->ctx == NULL) {
        return alt_java_string(env, "AltQuickJsHost: runtime already closed");
    }
    length = (*env)->GetArrayLength(env, script);
    bytes = (*env)->GetByteArrayElements(env, script, NULL);
    if (bytes == NULL) return alt_java_string(env, "AltQuickJsHost: script read failed");
    nameChars = filename != NULL ? (*env)->GetStringUTFChars(env, filename, NULL) : NULL;
    if (nameChars != NULL) {
        name = alt_modified_to_std(nameChars);
        (*env)->ReleaseStringUTFChars(env, filename, nameChars);
    }
    returned = JS_Eval(h->ctx, (const char *)bytes, (size_t)length,
                       name != NULL ? name : "<eval>", JS_EVAL_TYPE_GLOBAL);
    (*env)->ReleaseByteArrayElements(env, script, bytes, JNI_ABORT);
    free(name);
    if (JS_IsException(returned)) {
        JSValue thrown = JS_GetException(h->ctx);
        char *message = NULL;
        char *stack = NULL;
        JSValue stackValue;
        if (!JS_IsNull(thrown) && !JS_IsUndefined(thrown)) {
            message = alt_copy_js_string(h->ctx, thrown);
            stackValue = JS_GetPropertyStr(h->ctx, thrown, "stack");
            if (!JS_IsUndefined(stackValue) && !JS_IsNull(stackValue)) {
                stack = alt_copy_js_string(h->ctx, stackValue);
            }
            JS_FreeValue(h->ctx, stackValue);
        }
        JS_FreeValue(h->ctx, thrown);
        {
            size_t budget = strlen("JS exception: ") + (message ? strlen(message) : 0)
                + (stack ? strlen(stack) + 1 : 0) + 1;
            char *combined = (char *)malloc(budget);
            if (combined != NULL) {
                snprintf(combined, budget, "JS exception: %s%s%s", message ? message : "",
                         stack ? "\n" : "", stack ? stack : "");
                failure = alt_java_string(env, combined);
                free(combined);
            } else {
                failure = alt_java_string(env, "JS exception (out of memory formatting it)");
            }
        }
        free(message);
        free(stack);
        return failure;
    }
    JS_FreeValue(h->ctx, returned);
    alt_drain_jobs(h);
    return NULL;
}

JNIEXPORT void JNICALL Java_com_imuslim_alt_engine_AltQuickJsHost_closeRuntime(
        JNIEnv *env, jobject thiz, jlong rawHandle) {
    AltHandle *h = alt_from(rawHandle);
    AltTimerNode *cursor;
    int i;
    (void)thiz;
    if (h == NULL) return;
    for (i = 0; i < ALT_MAX_FETCH_SLOTS; i++) {
        if (h->fetchSlots[i].id > 0) alt_release_slot(h->ctx, &h->fetchSlots[i]);
    }
    cursor = h->timersHead;
    while (cursor != NULL) {
        AltTimerNode *following = cursor->next;
        JS_FreeValue(h->ctx, cursor->fn);
        free(cursor);
        cursor = following;
    }
    if (h->ctx != NULL) JS_FreeContext(h->ctx);
    if (h->rt != NULL) JS_FreeRuntime(h->rt);
    if (h->bridge != NULL) (*env)->DeleteGlobalRef(env, h->bridge);
    free(h);
}

static void alt_put_string_or_null(JSContext *ctx, JSValue target, const char *key,
                                   JNIEnv *env, jstring value) {
    char *utf8;
    if (value == NULL) {
        JS_SetPropertyStr(ctx, target, key, JS_NULL);
        return;
    }
    utf8 = alt_copy_java_string(env, value);
    if (utf8 != NULL) {
        JS_SetPropertyStr(ctx, target, key, JS_NewStringLen(ctx, utf8, strlen(utf8)));
        free(utf8);
    } else {
        JS_SetPropertyStr(ctx, target, key, JS_NULL);
    }
}

JNIEXPORT void JNICALL Java_com_imuslim_alt_engine_AltQuickJsHost_resolveFetch(
        JNIEnv *env, jobject thiz, jlong rawHandle, jint fetchId, jint status,
        jstring statusText, jstring headersJson, jbyteArray body,
        jstring finalUrl, jboolean redirected) {
    AltHandle *h = alt_from(rawHandle);
    AltFetchSlot *slot;
    JSValue response;
    char *headersText = NULL;
    JSValue headers;
    jbyte *bodyBytes;
    jsize bodyLength;
    JSValueConst argument;
    JSValue returned;
    (void)thiz;
    if (h == NULL || h->ctx == NULL) return;
    slot = alt_take_slot(h, (int)fetchId);
    if (slot == NULL) return;

    response = JS_NewObject(h->ctx);
    JS_SetPropertyStr(h->ctx, response, "status", JS_NewInt32(h->ctx, (int)status));
    alt_put_string_or_null(h->ctx, response, "statusText", env, statusText);

    headersText = alt_copy_java_string(env, headersJson);
    headers = (headersText != NULL)
        ? JS_ParseJSON(h->ctx, headersText, strlen(headersText), "<alt-fetch-headers>")
        : JS_NewObject(h->ctx);
    if (JS_IsException(headers)) {
        alt_drop_exception(h->ctx);
        headers = JS_NewObject(h->ctx);
    }
    free(headersText);
    JS_SetPropertyStr(h->ctx, response, "headers", headers);

    bodyBytes = (*env)->GetByteArrayElements(env, body, NULL);
    bodyLength = (*env)->GetArrayLength(env, body);
    if (bodyBytes != NULL && bodyLength > 0) {
        JS_SetPropertyStr(h->ctx, response, "body",
            JS_NewArrayBufferCopy(h->ctx, (const uint8_t *)bodyBytes, (size_t)bodyLength));
        {
            /* Convenience decode; the canonical body is the ArrayBuffer. */
            JSValue text = JS_NewStringLen(h->ctx, (const char *)bodyBytes, (size_t)bodyLength);
            if (JS_IsException(text)) {
                alt_drop_exception(h->ctx);
                JS_SetPropertyStr(h->ctx, response, "bodyText", JS_NULL);
            } else {
                JS_SetPropertyStr(h->ctx, response, "bodyText", text);
            }
        }
    } else {
        JS_SetPropertyStr(h->ctx, response, "body", JS_NewArrayBufferCopy(h->ctx, (const uint8_t *)"", 0));
        JS_SetPropertyStr(h->ctx, response, "bodyText", JS_NewString(h->ctx, ""));
    }
    if (bodyBytes != NULL) (*env)->ReleaseByteArrayElements(env, body, bodyBytes, JNI_ABORT);

    alt_put_string_or_null(h->ctx, response, "finalUrl", env, finalUrl);
    JS_SetPropertyStr(h->ctx, response, "redirected", JS_NewBool(h->ctx, redirected ? 1 : 0));

    argument = response;
    returned = JS_Call(h->ctx, slot->on_ok, JS_UNDEFINED, 1, &argument);
    if (JS_IsException(returned)) alt_report_exception(env, h->ctx, "<fetch-resolve>");
    JS_FreeValue(h->ctx, returned);
    JS_FreeValue(h->ctx, response);
    alt_release_slot(h->ctx, slot);
    alt_drain_jobs(h);
}

JNIEXPORT void JNICALL Java_com_imuslim_alt_engine_AltQuickJsHost_rejectFetch(
        JNIEnv *env, jobject thiz, jlong rawHandle, jint fetchId, jstring errorJson) {
    AltHandle *h = alt_from(rawHandle);
    AltFetchSlot *slot;
    char *errorText;
    JSValue error;
    JSValue returned;
    JSValueConst argument;
    (void)thiz;
    if (h == NULL || h->ctx == NULL) return;
    slot = alt_take_slot(h, (int)fetchId);
    if (slot == NULL) return;
    errorText = alt_copy_java_string(env, errorJson);
    if (errorText != NULL) {
        error = JS_ParseJSON(h->ctx, errorText, strlen(errorText), "<alt-fetch-error>");
        free(errorText);
    } else {
        error = JS_NewObject(h->ctx);
        JS_SetPropertyStr(h->ctx, error, "code", JS_NewString(h->ctx, "INTERNAL"));
        JS_SetPropertyStr(h->ctx, error, "message", JS_NewString(h->ctx, "fetch failed"));
    }
    if (JS_IsException(error)) {
        JSValue thrown = JS_GetException(h->ctx);
        argument = thrown;
        returned = JS_Call(h->ctx, slot->on_err, JS_UNDEFINED, 1, &argument);
        JS_FreeValue(h->ctx, thrown);
    } else {
        argument = error;
        returned = JS_Call(h->ctx, slot->on_err, JS_UNDEFINED, 1, &argument);
        JS_FreeValue(h->ctx, error);
    }
    if (JS_IsException(returned)) alt_drop_exception(h->ctx);
    JS_FreeValue(h->ctx, returned);
    alt_release_slot(h->ctx, slot);
    alt_drain_jobs(h);
}

JNIEXPORT jlong JNICALL Java_com_imuslim_alt_engine_AltQuickJsHost_nextDeadline(
        JNIEnv *env, jobject thiz, jlong rawHandle) {
    AltHandle *h = alt_from(rawHandle);
    AltTimerNode *cursor;
    int64_t next = 0;
    (void)env; (void)thiz;
    if (h == NULL) return 0;
    for (cursor = h->timersHead; cursor != NULL; cursor = cursor->next) {
        if (next == 0 || cursor->at < next) next = cursor->at;
    }
    return (jlong)next;
}

JNIEXPORT jlong JNICALL Java_com_imuslim_alt_engine_AltQuickJsHost_runDueTimers(
        JNIEnv *env, jobject thiz, jlong rawHandle) {
    AltHandle *h = alt_from(rawHandle);
    (void)env; (void)thiz;
    if (h == NULL || h->ctx == NULL) return 0;
    return (jlong)alt_fire_due_timers(h);
}
