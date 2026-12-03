/*
 * alt_desktop_jni.c — the AltNative desktop JNI host binding QuickJS to the
 * JVM (Kotlin Swing shell).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * This is an independent implementation written for the IMuslim Browser
 * AltNative edition's DESKTOP shell — no other edition's C code is used. It
 * compiles vendored upstream QuickJS (bellard/quickjs, pin
 * 1febd3c32a91a246a452428b33020a4a5ebc2c21, sha256-verified by
 * scripts/vendor-quickjs.sh against ALT-QUICKJS-VENDOR-DESKTOP.md) UNPATCHED
 * alongside this file into libaltquickjs-desktop (so / dylib / dll).
 * quickjs-libc is deliberately NOT linked: there is no std/os/filesystem
 * surface in JS — the ONLY capability channel is the injected
 * globalThis.birrHost object, and every one of its calls lands in the Kotlin
 * shell (AltJsEngine) which routes to java.net.http.HttpClient, the JSON
 * storage file (~/.imuslim-alt-desktop/storage.json), and the Swing applier.
 *
 * Wire discipline (correctness-critical):
 *   - ALL strings crossing the JNI boundary are UTF-8 BYTE ARRAYS
 *     (jbyteArray), never jstring. Java decodes with String(bytes, UTF_8) and
 *     encodes with toByteArray(UTF_8); C converts with JS_NewStringLen /
 *     JS_ToCStringLen. Qur'anic text and supplementary code points survive
 *     byte-exact and the modified-UTF-8 pitfall of jstring is designed out.
 *
 * Threading model (single-writer discipline, keep when editing):
 *   - QuickJS state is touched ONLY on the engine thread: the Java thread
 *     that calls nativeOpen / nativeLoadScript / nativeRunLoop.
 *   - cross-thread entries (nativeTimerFired, nativeFetchCompleted,
 *     nativeEnqueueEval, nativeShutdown) ONLY push into a mutex-protected
 *     queue and signal the engine thread; no JS API is called there.
 *   - C->Java bridge calls (altHttpFetch, altScheduleTimer, altStorage*,
 *     altReadAsset, altLog, altPatch, altHostEvent, altCapabilityGranted)
 *     happen ON the engine thread, which is a Java thread with a valid JNIEnv.
 *
 * Surface injected into the VM (globalThis.birrHost, raw C functions):
 *   httpFetch(url, optionsJson) -> Promise  (manual redirects; GET/HEAD/POST;
 *                              16 MiB default body cap) resolved later through
 *                              nativeFetchCompleted (JNI)
 *   now() -> ms, log(msg), patch(json), event(name, payloadJson)
 *   readAsset(name) -> string|null          (staged classpath resources)
 *   storageGet/Set/Delete/Keys(prefix)      (Kotlin JSON file storage,
 *                              ~/.imuslim-alt-desktop/storage.json, atomic)
 *   isCapabilityGranted(name), capabilitiesJson  (deny-by-default:
 *                              network / storage / events from alt/app.json)
 *   encodeUtf8(str) -> ArrayBuffer, decodeUtf8(buffer) -> string
 *   timers{setTimeout,setInterval,clearTimeout,clearInterval} (+ flat aliases
 *                              for the global timer functions)
 *
 * The Kotlin glue (AltJsEngine.ALT_HOST_GLUE_JS, evaluated FIRST, before the
 * bundles) augments this raw object in place — friendly storage aliases,
 * console, WHATWG-shaped global fetch over birrHost.httpFetch,
 * AbortController — and aliases it as globalThis.altHost, so the SAME engine
 * bundle and app bundle the Android APK carries mount unchanged through
 * AltApp.mount(birrHost).
 */

#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include <jni.h>
#include <quickjs.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <pthread.h>
#endif

/* ================================================================== */
/* Portable primitives                                                */
/* ================================================================== */

typedef struct AltLock {
#ifdef _WIN32
    CRITICAL_SECTION handle;
#else
    pthread_mutex_t handle;
#endif
} AltLock;

typedef struct AltSignal {
#ifdef _WIN32
    CONDITION_VARIABLE handle;
#else
    pthread_cond_t handle;
#endif
} AltSignal;

static void alt_lock_init(AltLock *l) {
#ifdef _WIN32
    InitializeCriticalSection(&l->handle);
#else
    pthread_mutex_init(&l->handle, NULL);
#endif
}

static void alt_lock_enter(AltLock *l) {
#ifdef _WIN32
    EnterCriticalSection(&l->handle);
#else
    pthread_mutex_lock(&l->handle);
#endif
}

static void alt_lock_exit(AltLock *l) {
#ifdef _WIN32
    LeaveCriticalSection(&l->handle);
#else
    pthread_mutex_unlock(&l->handle);
#endif
}

static void alt_lock_free(AltLock *l) {
#ifdef _WIN32
    DeleteCriticalSection(&l->handle);
#else
    pthread_mutex_destroy(&l->handle);
#endif
}

static void alt_signal_init(AltSignal *s) {
#ifdef _WIN32
    InitializeConditionVariable(&s->handle);
#else
    pthread_cond_init(&s->handle, NULL);
#endif
}

static void alt_signal_sleep(AltSignal *s, AltLock *l) {
#ifdef _WIN32
    SleepConditionVariableCS(&s->handle, &l->handle, INFINITE);
#else
    pthread_cond_wait(&s->handle, &l->handle);
#endif
}

static void alt_signal_wake(AltSignal *s) {
#ifdef _WIN32
    WakeConditionVariable(&s->handle);
#else
    pthread_cond_signal(&s->handle);
#endif
}

static void alt_signal_free(AltSignal *s) {
#ifdef _WIN32
    /* Windows condition variables need no destruction */
#else
    pthread_cond_destroy(&s->handle);
#endif
}

static long long alt_wall_ms(void) {
#ifdef _WIN32
    FILETIME ft;
    ULARGE_INTEGER ticks;
    GetSystemTimeAsFileTime(&ft);
    ticks.LowPart = ft.dwLowDateTime;
    ticks.HighPart = ft.dwHighDateTime;
    return (long long)((ticks.QuadPart - 116444736000000000ULL) / 10000ULL);
#else
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (long long)ts.tv_sec * 1000LL + ts.tv_nsec / 1000000LL;
#endif
}

/* ================================================================== */
/* Work queue                                                         */
/* ================================================================== */

typedef enum AltJobKind {
    ALT_JOB_TIMER = 1,      /* a scheduled timer id fired */
    ALT_JOB_FETCH_OK = 2,   /* fetch resolved: bytes1 = response JSON */
    ALT_JOB_FETCH_ERR = 3,  /* fetch rejected: bytes1 = error message */
    ALT_JOB_EVAL = 4,       /* evaluate bytes1 as a script */
    ALT_JOB_QUIT = 5        /* leave the run loop */
} AltJobKind;

typedef struct AltJob {
    AltJobKind kind;
    long long id;      /* timer / fetch id */
    char *bytes1;      /* UTF-8 payload (owned) */
    int len1;
    struct AltJob *next;
} AltJob;

/* ================================================================== */
/* Engine state                                                       */
/* ================================================================== */

#define ALT_FETCH_SLOTS 64

typedef struct AltFetchSlot {
    int occupied;
    long long id;
    JSValue resolve;
    JSValue reject;
} AltFetchSlot;

typedef struct AltTimerSlot {
    long long id;
    JSValue fn;
    struct AltTimerSlot *next;
} AltTimerSlot;

typedef struct AltEngine {
    JavaVM *jvm;
    jobject engine_obj;              /* global ref of AltJsEngine */
    jmethodID mid_httpFetch;         /* (J[B[B)V */
    jmethodID mid_scheduleTimer;     /* (JJZ)V */
    jmethodID mid_cancelTimer;       /* (J)V */
    jmethodID mid_storageGet;        /* ([B)[B */
    jmethodID mid_storageSet;        /* ([B[B)V */
    jmethodID mid_storageRemove;     /* ([B)V */
    jmethodID mid_storageKeys;       /* ([B)[B */
    jmethodID mid_readAsset;         /* ([B)[B */
    jmethodID mid_log;               /* ([B)V */
    jmethodID mid_patch;             /* ([B)V */
    jmethodID mid_hostEvent;         /* ([B[B)V */
    jmethodID mid_capabilityGranted; /* ([B)Z */

    JSRuntime *rt;
    JSContext *ctx;
    int opened;
    int quitting;

    long long next_timer_id;
    long long next_fetch_id;
    AltTimerSlot *timers;
    AltFetchSlot fetches[ALT_FETCH_SLOTS];

    AltLock queue_lock;
    AltSignal queue_signal;
    AltJob *queue_head;
    AltJob *queue_tail;
} AltEngine;

static AltEngine g_alt; /* one engine per JVM process — the shell contract */

/* ================================================================== */
/* Queue plumbing                                                     */
/* ================================================================== */

static void alt_job_push(AltJobKind kind, long long id, char *bytes1, int len1) {
    AltJob *job = (AltJob *)malloc(sizeof(AltJob));
    if (!job) {
        free(bytes1);
        return;
    }
    job->kind = kind;
    job->id = id;
    job->bytes1 = bytes1;
    job->len1 = len1;
    job->next = NULL;
    alt_lock_enter(&g_alt.queue_lock);
    if (g_alt.queue_tail) g_alt.queue_tail->next = job; else g_alt.queue_head = job;
    g_alt.queue_tail = job;
    alt_signal_wake(&g_alt.queue_signal);
    alt_lock_exit(&g_alt.queue_lock);
}

static AltJob *alt_job_pop(void) {
    AltJob *job;
    alt_lock_enter(&g_alt.queue_lock);
    while (!g_alt.queue_head && !g_alt.quitting) {
        alt_signal_sleep(&g_alt.queue_signal, &g_alt.queue_lock);
    }
    job = g_alt.queue_head;
    if (job) {
        g_alt.queue_head = job->next;
        if (!g_alt.queue_head) g_alt.queue_tail = NULL;
    }
    alt_lock_exit(&g_alt.queue_lock);
    return job;
}

static void alt_job_free(AltJob *job) {
    if (!job) return;
    free(job->bytes1);
    free(job);
}

static char *alt_copy_bytes(const unsigned char *src, int len) {
    char *copy = (char *)malloc((size_t)(len > 0 ? len : 1));
    if (!copy) return NULL;
    if (len > 0 && src) memcpy(copy, src, (size_t)len);
    return copy;
}

/* ================================================================== */
/* JNI helpers (byte-array bridge)                                    */
/* ================================================================== */

/**
 * jbyteArray payload -> malloc'd UTF-8 copy, NUL-TERMINATED at copy[len]
 * (NULL if arr NULL or OOM). The trailing NUL is mandatory: the QuickJS
 * tokenizer and JSON parser read the byte AT buf_end as their EOF sentinel
 * (next_token: `c = *p; case 0: if (p >= s->buf_end) TOK_EOF`), so a buffer
 * without it makes the parser read heap slack past the declared length —
 * phantom-token parse errors that vary with heap contents. *out_len stays
 * the payload length (the NUL is not counted).
 */
static char *alt_bytes_from_java(JNIEnv *env, jbyteArray arr, int *out_len) {
    jsize n;
    char *copy;
    if (!arr) return NULL;
    n = (*env)->GetArrayLength(env, arr);
    copy = (char *)malloc((size_t)(n + 1));
    if (!copy) return NULL;
    if (n > 0) (*env)->GetByteArrayRegion(env, arr, 0, n, (jbyte *)copy);
    copy[n] = '\0';
    if (out_len) *out_len = (int)n;
    return copy;
}

/** UTF-8 buffer -> new jbyteArray (NULL on failure). */
static jbyteArray alt_bytes_to_java(JNIEnv *env, const char *utf8, int len) {
    jbyteArray arr;
    if (!utf8) return NULL;
    arr = (*env)->NewByteArray(env, len > 0 ? len : 0);
    if (!arr) return NULL;
    if (len > 0) (*env)->SetByteArrayRegion(env, arr, 0, len, (const jbyte *)utf8);
    return arr;
}

/** Engine thread's JNIEnv (the engine thread is a Java thread). */
static JNIEnv *alt_engine_env(void) {
    JNIEnv *env = NULL;
    if (!g_alt.jvm) return NULL;
    if ((*g_alt.jvm)->GetEnv(g_alt.jvm, (void **)&env, JNI_VERSION_1_8) != JNI_OK) {
        return NULL;
    }
    return env;
}

static void alt_java_log(JNIEnv *env, const char *message) {
    jbyteArray msg;
    if (!env || !g_alt.engine_obj || !message) return;
    msg = alt_bytes_to_java(env, message, (int)strlen(message));
    if (!msg) return;
    (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_log, msg);
    (*env)->DeleteLocalRef(env, msg);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
    }
}

/* ================================================================== */
/* JS exception reporting                                             */
/* ================================================================== */

static void alt_report_js_exception(const char *where) {
    JSValue exc;
    JSValue msg;
    const char *text;
    JNIEnv *env;
    if (!g_alt.ctx) return;
    env = alt_engine_env();
    exc = JS_GetException(g_alt.ctx);
    msg = JS_GetPropertyStr(g_alt.ctx, exc, "message");
    text = JS_ToCString(g_alt.ctx, msg);
    if (text) {
        char line[512];
        snprintf(line, sizeof(line), "%s: %s", where, text);
        alt_java_log(env, line);
        JS_FreeCString(g_alt.ctx, text);
    } else {
        alt_java_log(env, where);
    }
    JS_FreeValue(g_alt.ctx, msg);
    {
        JSValue stack = JS_GetPropertyStr(g_alt.ctx, exc, "stack");
        if (!JS_IsUndefined(stack)) {
            const char *st = JS_ToCString(g_alt.ctx, stack);
            if (st) {
                alt_java_log(env, st);
                JS_FreeCString(g_alt.ctx, st);
            }
        }
        JS_FreeValue(g_alt.ctx, stack);
    }
    JS_FreeValue(g_alt.ctx, exc);
}

/* ================================================================== */
/* birrHost natives (the ONLY capability channel)                     */
/* ================================================================== */

static JSValue js_alt_now(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)ctx; (void)this_val; (void)argc; (void)argv;
    return JS_NewFloat64(ctx, (double)alt_wall_ms());
}

static JSValue js_alt_log(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *text;
    size_t len;
    JNIEnv *env;
    (void)this_val;
    if (argc < 1) return JS_ThrowTypeError(ctx, "altHost.log: expected a message string");
    text = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!text) return JS_EXCEPTION;
    env = alt_engine_env();
    if (env) {
        jbyteArray msg = alt_bytes_to_java(env, text, (int)len);
        if (msg) {
            (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_log, msg);
            (*env)->DeleteLocalRef(env, msg);
            if ((*env)->ExceptionCheck(env)) {
                (*env)->ExceptionDescribe(env);
                (*env)->ExceptionClear(env);
            }
        }
    }
    JS_FreeCString(ctx, text);
    return JS_UNDEFINED;
}

static JSValue js_alt_patch(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *json;
    size_t len;
    JNIEnv *env;
    (void)this_val;
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.patch: expected a JSON string");
    }
    json = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!json) return JS_EXCEPTION;
    env = alt_engine_env();
    if (env) {
        jbyteArray payload = alt_bytes_to_java(env, json, (int)len);
        if (payload) {
            (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_patch, payload);
            (*env)->DeleteLocalRef(env, payload);
            if ((*env)->ExceptionCheck(env)) {
                (*env)->ExceptionDescribe(env);
                (*env)->ExceptionClear(env);
            }
        }
    }
    JS_FreeCString(ctx, json);
    return JS_UNDEFINED;
}

static JSValue js_alt_event(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *name;
    size_t name_len;
    const char *payload = NULL;
    size_t payload_len = 0;
    int payload_is_cstring = 0;
    JNIEnv *env;
    (void)this_val;
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.event: expected an event name string");
    }
    name = JS_ToCStringLen(ctx, &name_len, argv[0]);
    if (!name) return JS_EXCEPTION;
    if (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1])) {
        if (!JS_IsString(argv[1])) {
            JS_FreeCString(ctx, name);
            return JS_ThrowTypeError(ctx, "altHost.event: payload must be a JSON string or null");
        }
        payload = JS_ToCStringLen(ctx, &payload_len, argv[1]);
        if (!payload) {
            JS_FreeCString(ctx, name);
            return JS_EXCEPTION;
        }
        payload_is_cstring = 1;
    }
    env = alt_engine_env();
    if (env && g_alt.engine_obj) {
        jbyteArray name_arr = alt_bytes_to_java(env, name, (int)name_len);
        jbyteArray payload_arr = payload ? alt_bytes_to_java(env, payload, (int)payload_len) : NULL;
        if (name_arr) {
            (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_hostEvent, name_arr, payload_arr);
            (*env)->DeleteLocalRef(env, name_arr);
            if (payload_arr) (*env)->DeleteLocalRef(env, payload_arr);
            if ((*env)->ExceptionCheck(env)) {
                (*env)->ExceptionDescribe(env);
                (*env)->ExceptionClear(env);
            }
        } else if (payload_arr) {
            (*env)->DeleteLocalRef(env, payload_arr);
        }
    }
    JS_FreeCString(ctx, name);
    if (payload_is_cstring) JS_FreeCString(ctx, payload);
    return JS_UNDEFINED;
}

static JSValue js_alt_read_asset(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *name;
    size_t name_len;
    JNIEnv *env;
    jbyteArray name_arr;
    jbyteArray result;
    jsize result_len;
    char *bytes;
    JSValue out;
    (void)this_val;
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.readAsset: expected an asset name string");
    }
    name = JS_ToCStringLen(ctx, &name_len, argv[0]);
    if (!name) return JS_EXCEPTION;
    if (name_len == 0 || strstr(name, "..") != NULL || name[0] == '/') {
        JS_FreeCString(ctx, name);
        return JS_NULL;
    }
    env = alt_engine_env();
    if (!env || !g_alt.engine_obj) {
        JS_FreeCString(ctx, name);
        return JS_NULL;
    }
    name_arr = alt_bytes_to_java(env, name, (int)name_len);
    JS_FreeCString(ctx, name);
    if (!name_arr) return JS_NULL;
    result = (jbyteArray)(*env)->CallObjectMethod(env, g_alt.engine_obj, g_alt.mid_readAsset, name_arr);
    (*env)->DeleteLocalRef(env, name_arr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return JS_NULL;
    }
    if (!result) return JS_NULL;
    result_len = (*env)->GetArrayLength(env, result);
    bytes = alt_bytes_from_java(env, result, NULL);
    (*env)->DeleteLocalRef(env, result);
    if (!bytes) return JS_NULL;
    out = JS_NewStringLen(ctx, bytes, (size_t)result_len);
    free(bytes);
    return out;
}

static JSValue js_alt_storage_get(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *key;
    size_t key_len;
    JNIEnv *env;
    jbyteArray key_arr;
    jbyteArray result;
    jsize result_len;
    char *bytes;
    JSValue out;
    (void)this_val;
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.storageGet: expected a key string");
    }
    key = JS_ToCStringLen(ctx, &key_len, argv[0]);
    if (!key) return JS_EXCEPTION;
    env = alt_engine_env();
    if (!env || !g_alt.engine_obj) {
        JS_FreeCString(ctx, key);
        return JS_NULL;
    }
    key_arr = alt_bytes_to_java(env, key, (int)key_len);
    JS_FreeCString(ctx, key);
    if (!key_arr) return JS_NULL;
    result = (jbyteArray)(*env)->CallObjectMethod(env, g_alt.engine_obj, g_alt.mid_storageGet, key_arr);
    (*env)->DeleteLocalRef(env, key_arr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return JS_NULL;
    }
    if (!result) return JS_NULL;
    result_len = (*env)->GetArrayLength(env, result);
    bytes = alt_bytes_from_java(env, result, NULL);
    (*env)->DeleteLocalRef(env, result);
    if (!bytes) return JS_NULL;
    out = JS_NewStringLen(ctx, bytes, (size_t)result_len);
    free(bytes);
    return out;
}

static JSValue js_alt_storage_set(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *key, *value;
    size_t key_len, value_len;
    JNIEnv *env;
    jbyteArray key_arr, value_arr;
    (void)this_val;
    if (argc < 2 || !JS_IsString(argv[0]) || !JS_IsString(argv[1])) {
        return JS_ThrowTypeError(ctx, "altHost.storageSet: expected key and value strings");
    }
    key = JS_ToCStringLen(ctx, &key_len, argv[0]);
    value = JS_ToCStringLen(ctx, &value_len, argv[1]);
    if (!key || !value) {
        if (key) JS_FreeCString(ctx, key);
        if (value) JS_FreeCString(ctx, value);
        return JS_EXCEPTION;
    }
    env = alt_engine_env();
    if (!env || !g_alt.engine_obj) {
        JS_FreeCString(ctx, key);
        JS_FreeCString(ctx, value);
        return JS_UNDEFINED;
    }
    key_arr = alt_bytes_to_java(env, key, (int)key_len);
    value_arr = alt_bytes_to_java(env, value, (int)value_len);
    JS_FreeCString(ctx, key);
    JS_FreeCString(ctx, value);
    if (!key_arr || !value_arr) {
        if (key_arr) (*env)->DeleteLocalRef(env, key_arr);
        if (value_arr) (*env)->DeleteLocalRef(env, value_arr);
        return JS_UNDEFINED;
    }
    (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_storageSet, key_arr, value_arr);
    (*env)->DeleteLocalRef(env, key_arr);
    (*env)->DeleteLocalRef(env, value_arr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
    }
    return JS_UNDEFINED;
}

static JSValue js_alt_storage_delete(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *key;
    size_t key_len;
    JNIEnv *env;
    jbyteArray key_arr;
    (void)this_val;
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.storageDelete: expected a key string");
    }
    key = JS_ToCStringLen(ctx, &key_len, argv[0]);
    if (!key) return JS_EXCEPTION;
    env = alt_engine_env();
    if (!env || !g_alt.engine_obj) {
        JS_FreeCString(ctx, key);
        return JS_UNDEFINED;
    }
    key_arr = alt_bytes_to_java(env, key, (int)key_len);
    JS_FreeCString(ctx, key);
    if (!key_arr) return JS_UNDEFINED;
    (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_storageRemove, key_arr);
    (*env)->DeleteLocalRef(env, key_arr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
    }
    return JS_UNDEFINED;
}

static JSValue js_alt_storage_keys(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *prefix = NULL;
    size_t prefix_len = 0;
    JNIEnv *env;
    jbyteArray prefix_arr;
    jbyteArray result;
    jsize result_len;
    char *bytes;
    JSValue out;
    (void)this_val;
    if (argc >= 1 && JS_IsString(argv[0])) {
        prefix = JS_ToCStringLen(ctx, &prefix_len, argv[0]);
        if (!prefix) return JS_EXCEPTION;
    } else {
        prefix = "";
        prefix_len = 0;
    }
    env = alt_engine_env();
    if (!env || !g_alt.engine_obj) {
        if (argc >= 1 && JS_IsString(argv[0])) JS_FreeCString(ctx, prefix);
        return JS_NewString(ctx, "[]");
    }
    prefix_arr = alt_bytes_to_java(env, prefix, (int)prefix_len);
    if (argc >= 1 && JS_IsString(argv[0])) JS_FreeCString(ctx, prefix);
    if (!prefix_arr) return JS_NewString(ctx, "[]");
    result = (jbyteArray)(*env)->CallObjectMethod(env, g_alt.engine_obj, g_alt.mid_storageKeys, prefix_arr);
    (*env)->DeleteLocalRef(env, prefix_arr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return JS_NewString(ctx, "[]");
    }
    if (!result) return JS_NewString(ctx, "[]");
    result_len = (*env)->GetArrayLength(env, result);
    bytes = alt_bytes_from_java(env, result, NULL);
    (*env)->DeleteLocalRef(env, result);
    if (!bytes) return JS_NewString(ctx, "[]");
    out = JS_NewStringLen(ctx, bytes, (size_t)result_len);
    free(bytes);
    return out;
}

static JSValue js_alt_capability_granted(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *name;
    size_t name_len;
    JNIEnv *env;
    jbyteArray name_arr;
    jboolean granted;
    (void)this_val;
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.isCapabilityGranted: expected a name string");
    }
    name = JS_ToCStringLen(ctx, &name_len, argv[0]);
    if (!name) return JS_EXCEPTION;
    env = alt_engine_env();
    if (!env || !g_alt.engine_obj) {
        JS_FreeCString(ctx, name);
        return JS_FALSE;
    }
    name_arr = alt_bytes_to_java(env, name, (int)name_len);
    JS_FreeCString(ctx, name);
    if (!name_arr) return JS_FALSE;
    granted = (*env)->CallBooleanMethod(env, g_alt.engine_obj, g_alt.mid_capabilityGranted, name_arr);
    (*env)->DeleteLocalRef(env, name_arr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        return JS_FALSE;
    }
    return JS_NewBool(ctx, granted ? 1 : 0);
}

/* ---------------- encodeUtf8 / decodeUtf8 (byte-exact bridge) ------ */

static JSValue js_alt_encode_utf8(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *text;
    size_t len;
    JSValue out;
    (void)this_val;
    if (argc < 1) return JS_ThrowTypeError(ctx, "altHost.encodeUtf8: expected a string");
    text = JS_ToCStringLen(ctx, &len, argv[0]);
    if (!text) return JS_EXCEPTION;
    out = JS_NewArrayBufferCopy(ctx, (const uint8_t *)text, len);
    JS_FreeCString(ctx, text);
    return out;
}

static JSValue js_alt_decode_utf8(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    size_t size = 0;
    uint8_t *buffer;
    (void)this_val;
    if (argc < 1) return JS_ThrowTypeError(ctx, "altHost.decodeUtf8: expected an ArrayBuffer");
    buffer = JS_GetArrayBuffer(ctx, &size, argv[0]);
    if (!buffer) return JS_EXCEPTION;
    return JS_NewStringLen(ctx, (const char *)buffer, size);
}

/* ---------------- httpFetch (Promise-based, resolves via JNI) ------ */

static JSValue js_alt_http_fetch(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    const char *url;
    const char *options = "{}";
    size_t url_len = 0, options_len = 2;
    int options_is_cstring = 0;
    char *url_copy = NULL, *options_copy = NULL;
    JSValueConst funcs[2];
    JSValue promise;
    JNIEnv *env;
    jbyteArray url_arr, options_arr;
    long long fetch_id;
    int slot = -1;
    int i;

    (void)this_val;
    if (argc < 1 || !JS_IsString(argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.httpFetch: expected a URL string");
    }
    if (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1])) {
        if (!JS_IsString(argv[1])) {
            return JS_ThrowTypeError(ctx, "altHost.httpFetch: options must be a JSON string (the glue serializes them)");
        }
        options = JS_ToCStringLen(ctx, &options_len, argv[1]);
        if (!options) return JS_EXCEPTION;
        options_is_cstring = 1;
    }
    url = JS_ToCStringLen(ctx, &url_len, argv[0]);
    if (!url) {
        if (options_is_cstring) JS_FreeCString(ctx, options);
        return JS_EXCEPTION;
    }

    for (i = 0; i < ALT_FETCH_SLOTS; i++) {
        if (!g_alt.fetches[i].occupied) { slot = i; break; }
    }
    if (slot < 0) {
        JS_FreeCString(ctx, url);
        if (options_is_cstring) JS_FreeCString(ctx, options);
        return JS_ThrowInternalError(ctx, "altHost.httpFetch: too many concurrent fetches (slot table full)");
    }

    promise = JS_NewPromiseCapability(ctx, funcs);
    if (JS_IsException(promise)) {
        JS_FreeCString(ctx, url);
        if (options_is_cstring) JS_FreeCString(ctx, options);
        return JS_EXCEPTION;
    }

    fetch_id = ++g_alt.next_fetch_id;
    g_alt.fetches[slot].occupied = 1;
    g_alt.fetches[slot].id = fetch_id;
    g_alt.fetches[slot].resolve = JS_DupValue(ctx, funcs[0]);
    g_alt.fetches[slot].reject = JS_DupValue(ctx, funcs[1]);

    url_copy = alt_copy_bytes((const unsigned char *)url, (int)url_len);
    JS_FreeCString(ctx, url);
    options_copy = alt_copy_bytes((const unsigned char *)options, (int)options_len);
    if (options_is_cstring) JS_FreeCString(ctx, options);
    if (!url_copy || !options_copy) {
        free(url_copy);
        free(options_copy);
        g_alt.fetches[slot].occupied = 0;
        JS_FreeValue(ctx, g_alt.fetches[slot].resolve);
        JS_FreeValue(ctx, g_alt.fetches[slot].reject);
        JS_FreeValue(ctx, promise);
        JS_FreeValue(ctx, funcs[0]);
        JS_FreeValue(ctx, funcs[1]);
        return JS_ThrowInternalError(ctx, "altHost.httpFetch: out of memory");
    }

    env = alt_engine_env();
    if (!env || !g_alt.engine_obj) {
        free(url_copy);
        free(options_copy);
        g_alt.fetches[slot].occupied = 0;
        JS_FreeValue(ctx, g_alt.fetches[slot].resolve);
        JS_FreeValue(ctx, g_alt.fetches[slot].reject);
        JS_FreeValue(ctx, promise);
        JS_FreeValue(ctx, funcs[0]);
        JS_FreeValue(ctx, funcs[1]);
        return JS_ThrowInternalError(ctx, "altHost.httpFetch: host unavailable");
    }
    url_arr = alt_bytes_to_java(env, url_copy, (int)url_len);
    options_arr = alt_bytes_to_java(env, options_copy, (int)options_len);
    free(url_copy);
    free(options_copy);
    if (!url_arr || !options_arr) {
        if (url_arr) (*env)->DeleteLocalRef(env, url_arr);
        if (options_arr) (*env)->DeleteLocalRef(env, options_arr);
        g_alt.fetches[slot].occupied = 0;
        JS_FreeValue(ctx, g_alt.fetches[slot].resolve);
        JS_FreeValue(ctx, g_alt.fetches[slot].reject);
        JS_FreeValue(ctx, promise);
        JS_FreeValue(ctx, funcs[0]);
        JS_FreeValue(ctx, funcs[1]);
        return JS_ThrowInternalError(ctx, "altHost.httpFetch: bridge allocation failed");
    }
    (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_httpFetch, (jlong)fetch_id, url_arr, options_arr);
    (*env)->DeleteLocalRef(env, url_arr);
    (*env)->DeleteLocalRef(env, options_arr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionDescribe(env);
        (*env)->ExceptionClear(env);
        g_alt.fetches[slot].occupied = 0;
        JS_FreeValue(ctx, g_alt.fetches[slot].resolve);
        JS_FreeValue(ctx, g_alt.fetches[slot].reject);
        JS_FreeValue(ctx, promise);
        JS_FreeValue(ctx, funcs[0]);
        JS_FreeValue(ctx, funcs[1]);
        return JS_ThrowInternalError(ctx, "altHost.httpFetch: host rejected the request");
    }
    JS_FreeValue(ctx, funcs[0]);
    JS_FreeValue(ctx, funcs[1]);
    return promise;
}

/* ---------------- timers (fn table in C, scheduler in Kotlin) ------ */

static JSValue js_alt_timers_set(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv, int is_interval) {
    long long id;
    AltTimerSlot *slot;
    JNIEnv *env;
    double ms = 0.0;
    (void)this_val;
    if (argc < 1 || !JS_IsFunction(ctx, argv[0])) {
        return JS_ThrowTypeError(ctx, "altHost.timers: expected a callback function");
    }
    if (argc >= 2 && !JS_IsUndefined(argv[1]) && !JS_IsNull(argv[1])) {
        if (JS_ToFloat64(ctx, &ms, argv[1]) != 0) return JS_EXCEPTION;
        if (ms < 0.0) ms = 0.0;
        if (ms > 2147483647.0) ms = 2147483647.0;
    }
    slot = (AltTimerSlot *)malloc(sizeof(AltTimerSlot));
    if (!slot) return JS_ThrowInternalError(ctx, "altHost.timers: out of memory");
    id = ++g_alt.next_timer_id;
    slot->id = id;
    slot->fn = JS_DupValue(ctx, argv[0]);
    slot->next = g_alt.timers;
    g_alt.timers = slot;

    env = alt_engine_env();
    if (env && g_alt.engine_obj) {
        (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_scheduleTimer,
                               (jlong)id, (jlong)ms, is_interval ? JNI_TRUE : JNI_FALSE);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionDescribe(env);
            (*env)->ExceptionClear(env);
        }
    }
    return JS_NewInt64(ctx, id);
}

static JSValue js_alt_timers_set_timeout(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    return js_alt_timers_set(ctx, this_val, argc, argv, 0);
}

static JSValue js_alt_timers_set_interval(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    return js_alt_timers_set(ctx, this_val, argc, argv, 1);
}

static JSValue js_alt_timers_clear(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    AltTimerSlot **cursor;
    long long id = -1;
    JNIEnv *env;
    (void)this_val;
    if (argc >= 1) {
        int64_t value = 0;
        if (JS_ToInt64(ctx, &value, argv[0]) == 0) id = (long long)value;
    }
    cursor = &g_alt.timers;
    while (*cursor) {
        if ((*cursor)->id == id) {
            AltTimerSlot *found = *cursor;
            *cursor = found->next;
            JS_FreeValue(ctx, found->fn);
            free(found);
            break;
        }
        cursor = &(*cursor)->next;
    }
    env = alt_engine_env();
    if (env && g_alt.engine_obj && id >= 0) {
        (*env)->CallVoidMethod(env, g_alt.engine_obj, g_alt.mid_cancelTimer, (jlong)id);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionDescribe(env);
            (*env)->ExceptionClear(env);
        }
    }
    return JS_UNDEFINED;
}

static JSValue js_alt_timers_clear_timeout(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    return js_alt_timers_clear(ctx, this_val, argc, argv);
}

static JSValue js_alt_timers_clear_interval(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    return js_alt_timers_clear(ctx, this_val, argc, argv);
}

/* ================================================================== */
/* Run-loop dispatch                                                  */
/* ================================================================== */

static void alt_fire_timer(long long id) {
    AltTimerSlot *cursor = g_alt.timers;
    JSValue result;
    while (cursor) {
        if (cursor->id == id) break;
        cursor = cursor->next;
    }
    if (!cursor) return; /* cleared while the job was queued */
    if (JS_IsFunction(g_alt.ctx, cursor->fn)) {
        result = JS_Call(g_alt.ctx, cursor->fn, JS_UNDEFINED, 0, NULL);
        if (JS_IsException(result)) {
            alt_report_js_exception("timer callback threw");
        } else {
            JS_FreeValue(g_alt.ctx, result);
        }
    }
}

static void alt_complete_fetch(long long id, const char *bytes1, int len1, int is_error) {
    int slot = -1;
    int i;
    JSValue argument;
    int use_reject = is_error;
    JSValue completion;
    for (i = 0; i < ALT_FETCH_SLOTS; i++) {
        if (g_alt.fetches[i].occupied && g_alt.fetches[i].id == id) { slot = i; break; }
    }
    if (slot < 0) return; /* stale completion (engine restarted) — drop */
    if (is_error) {
        argument = JS_NewObject(g_alt.ctx);
        JS_SetPropertyStr(g_alt.ctx, argument, "message",
                          JS_NewStringLen(g_alt.ctx, bytes1 ? bytes1 : "", (size_t)(bytes1 ? len1 : 0)));
    } else {
        argument = JS_ParseJSON(g_alt.ctx, bytes1 ? bytes1 : "", (size_t)(bytes1 ? len1 : 0), "<alt-fetch-response>");
        if (JS_IsException(argument)) {
            argument = JS_UNDEFINED;
            {
                JSValue pending = JS_GetException(g_alt.ctx);
                JS_FreeValue(g_alt.ctx, pending);
            }
            argument = JS_NewObject(g_alt.ctx);
            JS_SetPropertyStr(g_alt.ctx, argument, "message",
                              JS_NewString(g_alt.ctx, "FETCH_RESPONSE_UNREADABLE: response JSON could not be parsed"));
            use_reject = 1;
        }
    }
    completion = JS_Call(g_alt.ctx,
                         use_reject ? g_alt.fetches[slot].reject : g_alt.fetches[slot].resolve,
                         JS_UNDEFINED, 1, (JSValueConst *)&argument);
    if (JS_IsException(completion)) {
        alt_report_js_exception(use_reject ? "fetch reject handler threw" : "fetch resolve handler threw");
    } else {
        JS_FreeValue(g_alt.ctx, completion);
    }
    JS_FreeValue(g_alt.ctx, argument);
    JS_FreeValue(g_alt.ctx, g_alt.fetches[slot].resolve);
    JS_FreeValue(g_alt.ctx, g_alt.fetches[slot].reject);
    g_alt.fetches[slot].occupied = 0;
    g_alt.fetches[slot].resolve = JS_UNDEFINED;
    g_alt.fetches[slot].reject = JS_UNDEFINED;
}

static void alt_run_loop(void) {
    while (!g_alt.quitting) {
        AltJob *job = alt_job_pop();
        if (!job) break; /* quitting was set */
        switch (job->kind) {
            case ALT_JOB_TIMER:
                alt_fire_timer(job->id);
                break;
            case ALT_JOB_FETCH_OK:
                alt_complete_fetch(job->id, job->bytes1, job->len1, 0);
                break;
            case ALT_JOB_FETCH_ERR:
                alt_complete_fetch(job->id, job->bytes1, job->len1, 1);
                break;
            case ALT_JOB_EVAL: {
                JSValue result = JS_Eval(g_alt.ctx, job->bytes1 ? job->bytes1 : "",
                                         (size_t)(job->len1 > 0 ? job->len1 : 0),
                                         "<alt-desktop-eval>", JS_EVAL_TYPE_GLOBAL);
                if (JS_IsException(result)) {
                    alt_report_js_exception("eval failed");
                } else {
                    JS_FreeValue(g_alt.ctx, result);
                }
                break;
            }
            case ALT_JOB_QUIT:
                g_alt.quitting = 1;
                break;
        }
        alt_job_free(job);
        /* Drain promise jobs after every dispatch so chained work runs. */
        for (;;) {
            JSContext *ctx1 = NULL;
            int err = JS_ExecutePendingJob(g_alt.rt, &ctx1);
            if (err <= 0) {
                if (err < 0) alt_report_js_exception("pending job threw");
                break;
            }
        }
    }
}

/* ================================================================== */
/* Runtime open / close                                               */
/* ================================================================== */

static const char ALT_TEXTENCODER_SHIM[] =
    "function AltTextEncoder(){}\n"
    "AltTextEncoder.prototype.encode=function(s){return new Uint8Array(birrHost.encodeUtf8(String(s)));};\n"
    "AltTextEncoder.prototype.encoding='utf-8';\n"
    "function AltTextDecoder(){}\n"
    "AltTextDecoder.prototype.decode=function(b){\n"
    "  var buf = (b instanceof ArrayBuffer) ? b : (b && b.buffer) ? b.buffer : new ArrayBuffer(0);\n"
    "  return birrHost.decodeUtf8(buf);\n"
    "};\n"
    "AltTextDecoder.prototype.encoding='utf-8';\n";

static int alt_inject_host(const char *capabilities_json) {
    JSValue global, host, timers, caps;
    JSValue shim_result, rename;

    global = JS_GetGlobalObject(g_alt.ctx);
    host = JS_NewObject(g_alt.ctx);
    timers = JS_NewObject(g_alt.ctx);

#define ALT_HOST_FN(name, fn) \
    do { \
        JSValue f = JS_NewCFunction(g_alt.ctx, (fn), name, -1); \
        JS_SetPropertyStr(g_alt.ctx, host, name, f); \
    } while (0)

    ALT_HOST_FN("now", js_alt_now);
    ALT_HOST_FN("log", js_alt_log);
    ALT_HOST_FN("patch", js_alt_patch);
    ALT_HOST_FN("event", js_alt_event);
    ALT_HOST_FN("readAsset", js_alt_read_asset);
    ALT_HOST_FN("storageGet", js_alt_storage_get);
    ALT_HOST_FN("storageSet", js_alt_storage_set);
    ALT_HOST_FN("storageDelete", js_alt_storage_delete);
    ALT_HOST_FN("storageKeys", js_alt_storage_keys);
    ALT_HOST_FN("isCapabilityGranted", js_alt_capability_granted);
    ALT_HOST_FN("encodeUtf8", js_alt_encode_utf8);
    ALT_HOST_FN("decodeUtf8", js_alt_decode_utf8);
    ALT_HOST_FN("httpFetch", js_alt_http_fetch);
    ALT_HOST_FN("setTimeout", js_alt_timers_set_timeout);
    ALT_HOST_FN("setInterval", js_alt_timers_set_interval);
    ALT_HOST_FN("clearTimeout", js_alt_timers_clear_timeout);
    ALT_HOST_FN("clearInterval", js_alt_timers_clear_interval);

#undef ALT_HOST_FN

    /* timers sub-object shares the same JSCFunction values */
    {
        JSValue f;
        f = JS_GetPropertyStr(g_alt.ctx, host, "setTimeout");
        JS_SetPropertyStr(g_alt.ctx, timers, "setTimeout", f);
        f = JS_GetPropertyStr(g_alt.ctx, host, "setInterval");
        JS_SetPropertyStr(g_alt.ctx, timers, "setInterval", f);
        f = JS_GetPropertyStr(g_alt.ctx, host, "clearTimeout");
        JS_SetPropertyStr(g_alt.ctx, timers, "clearTimeout", f);
        f = JS_GetPropertyStr(g_alt.ctx, host, "clearInterval");
        JS_SetPropertyStr(g_alt.ctx, timers, "clearInterval", f);
        JS_SetPropertyStr(g_alt.ctx, host, "timers", timers);
    }

    caps = JS_NewString(g_alt.ctx, capabilities_json ? capabilities_json : "[]");
    JS_SetPropertyStr(g_alt.ctx, host, "capabilitiesJson", caps);

    JS_SetPropertyStr(g_alt.ctx, global, "birrHost", host);
    JS_FreeValue(g_alt.ctx, global);

    /* global timer functions + TextEncoder/TextDecoder shims (QuickJS core
     * ships none of these; quickjs-libc is deliberately absent). */
    shim_result = JS_Eval(g_alt.ctx, ALT_TEXTENCODER_SHIM, sizeof(ALT_TEXTENCODER_SHIM) - 1,
                          "<alt-desktop-text-shim>", JS_EVAL_TYPE_GLOBAL);
    rename = JS_Eval(g_alt.ctx,
                     "globalThis.setTimeout=birrHost.setTimeout;"
                     "globalThis.setInterval=birrHost.setInterval;"
                     "globalThis.clearTimeout=birrHost.clearTimeout;"
                     "globalThis.clearInterval=birrHost.clearInterval;"
                     "globalThis.TextEncoder=AltTextEncoder;globalThis.TextDecoder=AltTextDecoder;",
                     (size_t)(sizeof("globalThis.setTimeout=birrHost.setTimeout;"
                                    "globalThis.setInterval=birrHost.setInterval;"
                                    "globalThis.clearTimeout=birrHost.clearTimeout;"
                                    "globalThis.clearInterval=birrHost.clearInterval;"
                                    "globalThis.TextEncoder=AltTextEncoder;globalThis.TextDecoder=AltTextDecoder;") - 1),
                     "<alt-desktop-globals-alias>", JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(shim_result) || JS_IsException(rename)) {
        alt_report_js_exception("host shim install failed");
        if (JS_IsException(shim_result)) JS_FreeValue(g_alt.ctx, shim_result);
        if (JS_IsException(rename)) JS_FreeValue(g_alt.ctx, rename);
        return -1;
    }
    JS_FreeValue(g_alt.ctx, shim_result);
    JS_FreeValue(g_alt.ctx, rename);
    return 0;
}

/* ================================================================== */
/* JNI entry points (package com.imuslim.alt.desktop.AltJsEngine)     */
/* ================================================================== */

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void)vm; (void)reserved;
    return JNI_VERSION_1_8;
}

JNIEXPORT jboolean JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeOpen(JNIEnv *env, jobject thiz,
                                                    jint memory_limit_mb, jbyteArray capabilities_json) {
    char *caps = NULL;
    int caps_len = 0;
    jclass cls;
    JSRuntime *rt;
    JSContext *ctx;

    memset(&g_alt, 0, sizeof(g_alt));
    if ((*env)->GetJavaVM(env, &g_alt.jvm) != JNI_OK) {
        return JNI_FALSE;
    }
    caps = alt_bytes_from_java(env, capabilities_json, &caps_len);
    if (!caps) return JNI_FALSE;

    cls = (*env)->GetObjectClass(env, thiz);
    if (!cls) {
        free(caps);
        return JNI_FALSE;
    }
    g_alt.engine_obj = (*env)->NewGlobalRef(env, thiz);
#define ALT_BRIDGE_METHOD(field, name, sig) \
    g_alt.mid_##field = (*env)->GetMethodID(env, cls, name, sig); \
    if (!g_alt.mid_##field) { \
        (*env)->ExceptionClear(env); \
        alt_java_log(env, "nativeOpen: bridge method not found: " name); \
        free(caps); \
        return JNI_FALSE; \
    }
    ALT_BRIDGE_METHOD(httpFetch, "altHttpFetch", "(J[B[B)V")
    ALT_BRIDGE_METHOD(scheduleTimer, "altScheduleTimer", "(JJZ)V")
    ALT_BRIDGE_METHOD(cancelTimer, "altCancelTimer", "(J)V")
    ALT_BRIDGE_METHOD(storageGet, "altStorageGet", "([B)[B")
    ALT_BRIDGE_METHOD(storageSet, "altStorageSet", "([B[B)V")
    ALT_BRIDGE_METHOD(storageRemove, "altStorageRemove", "([B)V")
    ALT_BRIDGE_METHOD(storageKeys, "altStorageKeys", "([B)[B")
    ALT_BRIDGE_METHOD(readAsset, "altReadAsset", "([B)[B")
    ALT_BRIDGE_METHOD(log, "altLog", "([B)V")
    ALT_BRIDGE_METHOD(patch, "altPatch", "([B)V")
    ALT_BRIDGE_METHOD(hostEvent, "altHostEvent", "([B[B)V")
    ALT_BRIDGE_METHOD(capabilityGranted, "altCapabilityGranted", "([B)Z")
#undef ALT_BRIDGE_METHOD
    (*env)->DeleteLocalRef(env, cls);

    alt_lock_init(&g_alt.queue_lock);
    alt_signal_init(&g_alt.queue_signal);

    rt = JS_NewRuntime();
    if (!rt) {
        alt_java_log(env, "nativeOpen: JS_NewRuntime failed");
        free(caps);
        return JNI_FALSE;
    }
    if (memory_limit_mb > 0) {
        JS_SetMemoryLimit(rt, (size_t)memory_limit_mb * 1024ULL * 1024ULL);
    }
    /* 6 MB JS stack cap (AltJsEngine creates the engine thread with a 16 MB
     * JVM stack; QuickJS's own default is 1 MB, which deep engine recursion
     * can exceed). */
    JS_SetMaxStackSize(rt, 6ULL * 1024ULL * 1024ULL);
    ctx = JS_NewContext(rt);
    if (!ctx) {
        JS_FreeRuntime(rt);
        alt_java_log(env, "nativeOpen: JS_NewContext failed");
        free(caps);
        return JNI_FALSE;
    }
    g_alt.rt = rt;
    g_alt.ctx = ctx;
    g_alt.opened = 1;
    g_alt.quitting = 0;

    if (alt_inject_host(caps) != 0) {
        free(caps);
        alt_java_log(env, "nativeOpen: birrHost injection failed");
        return JNI_FALSE;
    }
    free(caps);
    return JNI_TRUE;
}

JNIEXPORT jboolean JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeLoadScript(JNIEnv *env, jobject thiz,
                                                          jbyteArray name, jbyteArray code) {
    char *name_bytes = NULL, *code_bytes = NULL, *name_z = NULL;
    int name_len = 0, code_len = 0;
    JSValue result;
    (void)thiz;
    if (!g_alt.opened) return JNI_FALSE;
    name_bytes = alt_bytes_from_java(env, name, &name_len);
    code_bytes = alt_bytes_from_java(env, code, &code_len);
    if (!code_bytes) {
        free(name_bytes);
        return JNI_FALSE;
    }
    if (!name_bytes) {
        name_bytes = alt_copy_bytes((const unsigned char *)"<script>", 8);
        name_len = 8;
        if (!name_bytes) {
            free(code_bytes);
            return JNI_FALSE;
        }
    }
    /* JS_Eval reads the code buffer with an explicit length (no NUL needed);
     * the filename argument must be NUL-terminated. */
    name_z = (char *)malloc((size_t)name_len + 1);
    if (!name_z) {
        free(name_bytes);
        free(code_bytes);
        return JNI_FALSE;
    }
    memcpy(name_z, name_bytes, (size_t)name_len);
    name_z[name_len] = 0;
    result = JS_Eval(g_alt.ctx, code_bytes, (size_t)code_len, name_z, JS_EVAL_TYPE_GLOBAL);
    free(name_z);
    free(name_bytes);
    free(code_bytes);
    if (JS_IsException(result)) {
        alt_report_js_exception("script evaluation failed");
        return JNI_FALSE;
    }
    JS_FreeValue(g_alt.ctx, result);
    return JNI_TRUE;
}

JNIEXPORT void JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeEnqueueEval(JNIEnv *env, jobject thiz, jbyteArray script) {
    char *bytes = NULL;
    int len = 0;
    (void)thiz;
    bytes = alt_bytes_from_java(env, script, &len);
    if (!bytes) return;
    alt_job_push(ALT_JOB_EVAL, 0, bytes, len);
}

JNIEXPORT void JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeTimerFired(JNIEnv *env, jobject thiz, jlong id) {
    (void)env; (void)thiz;
    alt_job_push(ALT_JOB_TIMER, (long long)id, NULL, 0);
}

JNIEXPORT void JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeFetchCompleted(JNIEnv *env, jobject thiz,
                                                              jlong id, jbyteArray response_json, jbyteArray error) {
    char *bytes = NULL;
    int len = 0;
    (void)thiz;
    if (error) {
        bytes = alt_bytes_from_java(env, error, &len);
        alt_job_push(ALT_JOB_FETCH_ERR, (long long)id, bytes, len);
    } else {
        bytes = alt_bytes_from_java(env, response_json, &len);
        alt_job_push(ALT_JOB_FETCH_OK, (long long)id, bytes, len);
    }
}

JNIEXPORT void JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeRunLoop(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    alt_run_loop();
}

JNIEXPORT void JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeShutdown(JNIEnv *env, jobject thiz) {
    (void)env; (void)thiz;
    alt_lock_enter(&g_alt.queue_lock);
    g_alt.quitting = 1;
    alt_signal_wake(&g_alt.queue_signal);
    alt_lock_exit(&g_alt.queue_lock);
}

JNIEXPORT void JNICALL
Java_com_imuslim_alt_desktop_AltJsEngine_nativeClose(JNIEnv *env, jobject thiz) {
    AltTimerSlot *cursor;
    int i;
    (void)env; (void)thiz;
    if (!g_alt.opened) return;
    cursor = g_alt.timers;
    while (cursor) {
        AltTimerSlot *next = cursor->next;
        JS_FreeValue(g_alt.ctx, cursor->fn);
        free(cursor);
        cursor = next;
    }
    g_alt.timers = NULL;
    for (i = 0; i < ALT_FETCH_SLOTS; i++) {
        if (g_alt.fetches[i].occupied) {
            JS_FreeValue(g_alt.ctx, g_alt.fetches[i].resolve);
            JS_FreeValue(g_alt.ctx, g_alt.fetches[i].reject);
            g_alt.fetches[i].occupied = 0;
        }
    }
    /* drain the queue without dispatching */
    for (;;) {
        AltJob *job;
        alt_lock_enter(&g_alt.queue_lock);
        job = g_alt.queue_head;
        if (job) {
            g_alt.queue_head = job->next;
            if (!g_alt.queue_head) g_alt.queue_tail = NULL;
        }
        alt_lock_exit(&g_alt.queue_lock);
        if (!job) break;
        alt_job_free(job);
    }
    alt_lock_free(&g_alt.queue_lock);
    alt_signal_free(&g_alt.queue_signal);
    if (g_alt.ctx) JS_FreeContext(g_alt.ctx);
    if (g_alt.rt) JS_FreeRuntime(g_alt.rt);
    g_alt.ctx = NULL;
    g_alt.rt = NULL;
    g_alt.opened = 0;
    if (g_alt.engine_obj) {
        (*env)->DeleteGlobalRef(env, g_alt.engine_obj);
        g_alt.engine_obj = NULL;
    }
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
