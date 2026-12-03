/**
 * AltQuickJsHost.kt — the AltNative JS VM host (Kotlin side of the JNI bridge).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * All JavaScript in the IMuslim Browser AltNative edition runs in a real
 * standalone QuickJS interpreter compiled into libaltquickjs.so (vendored
 * upstream bellard/quickjs C sources plus this edition's own C host,
 * alt_jni.c — see app/src/main/cpp/ALT-QUICKJS-VENDOR.md). There is no
 * WebView and no android.webkit involvement anywhere: rendering is native
 * Android views (AltViewRuntime) and the VM is QuickJS. Nothing else.
 *
 * Threading model (single-writer discipline):
 *   - every JS entry point (evalScript, resolveFetch, rejectFetch, runDueTimers)
 *     is invoked from ONE dedicated HandlerThread ("AltJsThread") in FIFO
 *     order; QuickJS runtimes are not thread-safe, so no locking is needed.
 *   - altHost.httpFetch queues work onto a separate IO executor
 *     (HttpURLConnection — the platform's audited TLS stack) and resolves the
 *     JS Promise back on the JS thread through resolveFetch/rejectFetch.
 *   - renderPatch and hostEvent cross to the MAIN thread before touching views.
 *
 * Capability gating (deny-by-default): network, storage and events are each
 * checked against the allowlist loaded from assets/alt/app.json before the
 * corresponding bridge method executes anything.
 *
 * STATUS (Amanah/honesty): this class and alt_jni.c compile together through
 * the gradle NDK build in this repo; on-device behavior must be confirmed on a
 * real device/emulator before any on-device claim (see FEATURES.md).
 */

package com.imuslim.alt.engine

import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class AltQuickJsHost(
    private val context: Context,
    private val capabilities: Set<String>,
    private val onPatch: (String) -> Unit,
    private val onHostEvent: (name: String, payload: String?) -> Unit,
    private val onEngineError: (String) -> Unit,
) {

    companion object {
        private const val TAG = "AltQuickJsHost"

        init {
            // libaltquickjs.so = vendored upstream QuickJS + this edition's alt_jni.c.
            System.loadLibrary("altquickjs")
        }

        /**
         * Host glue: installs the friendly `altHost` object from the raw
         * functions injected by alt_jni.c (`globalThis.__altNativeHost`). This
         * is the documented host contract consumed by the engine bundle and
         * the AltNative app bundle (see android/README.md).
         */
        const val HOST_GLUE_JS: String = """
(function () {
  'use strict';
  var raw = globalThis.__altNativeHost;
  if (!raw) { throw new Error('altHost: native host functions not present'); }
  var host = {};
  host.capabilities = JSON.parse(raw.capabilitiesJson);
  host.isCapabilityGranted = function (name) { return raw.isCapabilityGranted(String(name)); };
  host.now = function () { return raw.now(); };
  host.log = function (message) { raw.log(String(message)); };
  host.patch = function (json) { raw.patch(String(json)); };
  host.event = function (name, payloadJson) {
    raw.event(String(name), payloadJson === undefined || payloadJson === null ? null : String(payloadJson));
  };
  // Promise<{ status, statusText, headers, body:ArrayBuffer, bodyText, finalUrl, redirected }>
  host.httpFetch = function (url, options) {
    var optsJson = '{}';
    if (options !== undefined && options !== null) { optsJson = JSON.stringify(options); }
    return raw.httpFetch(String(url), optsJson);
  };
  host.decodeUtf8 = function (buffer) { return raw.decodeUtf8(buffer); };
  host.encodeUtf8 = function (string) { return raw.encodeUtf8(String(string)); };
  host.storageGet = function (key) { return raw.storageGet(String(key)); };
  host.storageSet = function (key, value) { raw.storageSet(String(key), String(value)); };
  host.storageDelete = function (key) { raw.storageDelete(String(key)); };
  host.storageKeys = function (prefix) {
    var json = raw.storageKeys(prefix === undefined || prefix === null ? '' : String(prefix));
    return JSON.parse(json);
  };
  globalThis.altHost = host;
})();
"""
    }

    // ---------------- lifecycle ----------------

    private val jsThread = HandlerThread("AltJsThread").apply { start() }
    private val jsHandler = Handler(jsThread.looper)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor: ExecutorService =
        Executors.newSingleThreadExecutor { r -> Thread(r, "AltFetchThread") }

    /** Native handle (AltHandle* inside libaltquickjs.so); 0 until opened. */
    private var handle: Long = 0L
    private var closed = false

    /** Deny-by-default persistent key-value area backed by SQLite. */
    private val storage = AltHostStorage(context)

    /**
     * The ONLY channel from QuickJS to the platform. Declared before init so
     * openRuntime receives it as a JNI global reference.
     */
    private val bridge = AltNativeBridge()

    init {
        jsHandler.post {
            handle = openRuntime(bridge, JSONArray(capabilities.toList()).toString())
            if (handle == 0L) {
                fail("AltQuickJsHost: libaltquickjs could not open the runtime")
            } else {
                evalInternal(HOST_GLUE_JS, "<alt-host-glue>")
                schedulePump()
            }
        }
    }

    // ---------------- public surface ----------------

    /** Evaluate a script with an explicit source filename (surfaced in errors). */
    fun evaluate(script: String, filename: String) {
        jsHandler.post { evalInternal(script, filename) }
    }

    fun destroy() {
        if (closed) return
        closed = true
        jsHandler.removeCallbacks(pumpRunnable)
        jsHandler.post {
            if (handle != 0L) {
                closeRuntime(handle)
                handle = 0L
            }
        }
        jsThread.quitSafely()
        ioExecutor.shutdown()
    }

    // ---------------- evaluation ----------------

    private fun evalInternal(script: String, filename: String) {
        if (closed || handle == 0L) return
        val error: String? = evalScript(handle, script.toByteArray(Charsets.UTF_8), filename)
        if (error != null) fail("$filename: $error")
        // Scripts may register timers or queue promise jobs.
        schedulePump()
    }

    private fun fail(message: String) {
        Log.e(TAG, message)
        mainHandler.post { onEngineError(message) }
    }

    // ---------------- JNI declarations (implemented in alt_jni.c) ----------------

    private external fun openRuntime(bridge: AltNativeBridge, capabilitiesJson: String): Long
    private external fun evalScript(handle: Long, script: ByteArray, filename: String): String?
    private external fun closeRuntime(handle: Long)
    private external fun resolveFetch(
        handle: Long,
        fetchId: Int,
        status: Int,
        statusText: String?,
        headersJson: String,
        body: ByteArray,
        finalUrl: String,
        redirected: Boolean,
    )
    private external fun rejectFetch(handle: Long, fetchId: Int, errorJson: String)
    /** Earliest pending timer deadline (CLOCK_MONOTONIC ms); 0 when none. */
    private external fun nextDeadline(handle: Long): Long
    /** Run all due timers + drain microtasks; returns the next deadline (0 = none). */
    private external fun runDueTimers(handle: Long): Long

    // ---------------- timer pump ----------------

    private val pumpRunnable = Runnable { pump() }

    private fun schedulePump() {
        if (closed || handle == 0L) return
        val next = nextDeadline(handle)
        jsHandler.removeCallbacks(pumpRunnable)
        if (next > 0L) {
            jsHandler.postDelayed(pumpRunnable, (next - SystemClock.elapsedRealtime()).coerceAtLeast(0L))
        }
    }

    private fun pump() {
        if (closed || handle == 0L) return
        val next = runDueTimers(handle)
        if (next > 0L) {
            jsHandler.postDelayed(pumpRunnable, (next - SystemClock.elapsedRealtime()).coerceAtLeast(0L))
        }
    }

    // ---------------- AltNativeBridge (called from alt_jni.c by name) ----------------

    /**
     * The ONLY channel from QuickJS to the platform. Methods are resolved by
     * name via GetMethodID in alt_jni.c — proguard-rules.pro keeps this class
     * intact for exactly that reason.
     */
    inner class AltNativeBridge {

        /** Queue an HTTP fetch on the IO executor (resolves via JNI later). */
        fun queueFetch(nativeHandle: Long, fetchId: Int, url: String, optionsJson: String) {
            ioExecutor.execute { performFetch(nativeHandle, fetchId, url, optionsJson) }
        }

        /** Wall-clock milliseconds (altHost.now). */
        fun nowMs(): Double = System.currentTimeMillis().toDouble()

        fun logLine(message: String) {
            Log.i("AltHost", message)
        }

        fun storageGet(key: String): String? {
            if (!capabilityGranted("storage")) return deny("storageGet", "storage")
            return try {
                storage.get(key)
            } catch (e: Exception) {
                Log.w(TAG, "storageGet failed", e); null
            }
        }

        fun storageSet(key: String, value: String) {
            if (!capabilityGranted("storage")) {
                deny("storageSet", "storage")
                return
            }
            try {
                storage.set(key, value)
            } catch (e: Exception) {
                Log.w(TAG, "storageSet failed", e)
            }
        }

        fun storageDelete(key: String) {
            if (!capabilityGranted("storage")) {
                deny("storageDelete", "storage")
                return
            }
            try {
                storage.delete(key)
            } catch (e: Exception) {
                Log.w(TAG, "storageDelete failed", e)
            }
        }

        /** JSON array of keys sharing the prefix (SQLite BINARY collation order). */
        fun storageKeys(prefix: String): String {
            if (!capabilityGranted("storage")) return deny("storageKeys", "storage") ?: "[]"
            return try {
                storage.keys(prefix)
            } catch (e: Exception) {
                Log.w(TAG, "storageKeys failed", e); "[]"
            }
        }

        /** Forward patch JSON to AltViewRuntime (MAIN thread). */
        fun renderPatch(json: String) {
            mainHandler.post { onPatch(json) }
        }

        /** Forward a host event to the shell (MAIN thread). */
        fun hostEvent(name: String, payload: String?) {
            mainHandler.post { onHostEvent(name, payload) }
        }

        fun capabilityGranted(name: String): Boolean = capabilities.contains(name)
    }

    private fun deny(method: String, capability: String): Nothing? {
        Log.w(TAG, "denied by capability allowlist: $method requires '$capability'")
        return null
    }

    // ---------------- HTTP transport (platform audited TLS) ----------------

    /**
     * Real HTTPS fetch through HttpURLConnection. Redirect policy: bounded
     * hops, 301/302/303 rewrite POST to GET, Authorization/Cookie stripped on
     * cross-origin hops, bounded body size. Cleartext HTTP is refused by the
     * manifest network security config, never by choice.
     */
    private fun performFetch(nativeHandle: Long, fetchId: Int, url: String, optionsJson: String) {
        val options = try {
            org.json.JSONObject(optionsJson)
        } catch (e: Exception) {
            reject(nativeHandle, fetchId, "BAD_OPTION", "options must be a JSON object: ${e.message}")
            return
        }

        val method = options.optString("method", "GET").uppercase().let {
            if (it == "GET" || it == "HEAD" || it == "POST") it else null
        }
        if (method == null) {
            reject(nativeHandle, fetchId, "BAD_METHOD", "only GET, HEAD and POST are allowed")
            return
        }
        val timeoutMs = options.optInt("timeoutMs", 30000).coerceIn(1, 300000)
        val maxRedirects = options.optInt("maxRedirects", 20).coerceIn(0, 50)
        val maxBodyBytes = options.optLong("maxBodyBytes", 20971520L).coerceIn(1024L, 104857600L)
        val headers = HashMap<String, String>()
        options.optJSONObject("headers")?.let { requestHeaders ->
            for (key in requestHeaders.keys()) headers[key.lowercase()] = requestHeaders.optString(key)
        }
        var requestBody: ByteArray? = null
        if (method == "POST") {
            val bodyBase64 = options.optString("bodyBase64", "")
            val bodyText = options.optString("bodyText", "")
            requestBody = when {
                bodyBase64.isNotEmpty() -> try {
                    android.util.Base64.decode(bodyBase64, android.util.Base64.NO_WRAP)
                } catch (e: IllegalArgumentException) {
                    reject(nativeHandle, fetchId, "BAD_OPTION", "bodyBase64 is not valid base64")
                    return
                }
                bodyText.isNotEmpty() -> bodyText.toByteArray(Charsets.UTF_8)
                else -> ByteArray(0)
            }
        }

        if (!capabilities.contains("network")) {
            reject(nativeHandle, fetchId, "PERMISSION_DENIED", "network capability not granted")
            return
        }
        if (context.checkSelfPermission(android.Manifest.permission.INTERNET) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            reject(nativeHandle, fetchId, "PERMISSION_DENIED", "android.permission.INTERNET not granted")
            return
        }

        try {
            var currentUrl = url
            var currentMethod = method
            var currentBody = requestBody
            var finalUrl = url
            var wasRedirected = false
            var hops = 0

            while (true) {
                val connection = URL(currentUrl).openConnection() as HttpURLConnection
                try {
                    connection.instanceFollowRedirects = false
                    connection.connectTimeout = timeoutMs
                    connection.readTimeout = timeoutMs
                    connection.requestMethod = currentMethod
                    for ((name, value) in headers) connection.setRequestProperty(name, value)
                    if (currentMethod == "POST") {
                        connection.doOutput = true
                        connection.setFixedLengthStreamingMode(currentBody?.size ?: 0)
                        connection.outputStream.use { it.write(currentBody ?: ByteArray(0)) }
                    }
                    val status = connection.responseCode
                    val statusText = connection.responseMessage

                    val responseHeaders = org.json.JSONObject()
                    for (entry in connection.headerFields.entries) {
                        entry.key ?: continue
                        responseHeaders.put(entry.key, JSONArray(entry.value))
                    }

                    val location = connection.getHeaderField("Location")
                    if (status in 300..399 && location != null) {
                        hops += 1
                        if (hops > maxRedirects) {
                            reject(nativeHandle, fetchId, "TOO_MANY_REDIRECTS", "more than $maxRedirects redirect hops")
                            return
                        }
                        val next = URL(URL(currentUrl), location).toString()
                        if (crossOrigin(currentUrl, next)) {
                            headers.remove("authorization")
                            headers.remove("cookie")
                        }
                        if (currentMethod == "POST" && status in intArrayOf(301, 302, 303)) {
                            currentMethod = "GET"
                            currentBody = null
                        }
                        currentUrl = next
                        finalUrl = next
                        wasRedirected = true
                        connection.disconnect()
                        continue
                    }

                    val stream = if (status in 200..299 || status in 400..599) {
                        connection.inputStream
                    } else {
                        connection.errorStream ?: connection.inputStream
                    }
                    val sink = java.io.ByteArrayOutputStream()
                    if (stream != null) {
                        stream.use { input ->
                            val chunk = ByteArray(16384)
                            var total = 0L
                            while (true) {
                                val n = input.read(chunk)
                                if (n <= 0) break
                                total += n
                                if (total > maxBodyBytes) {
                                    reject(nativeHandle, fetchId, "BODY_TOO_LARGE", "response body exceeds $maxBodyBytes bytes")
                                    return
                                }
                                sink.write(chunk, 0, n)
                            }
                        }
                    }

                    val bodyBytes = sink.toByteArray()
                    val statusFinal = status
                    val statusTextFinal = statusText
                    val headersJson = responseHeaders.toString()
                    jsHandler.post {
                        if (!closed && handle != 0L) {
                            resolveFetch(
                                handle, fetchId, statusFinal, statusTextFinal,
                                headersJson, bodyBytes, finalUrl, wasRedirected,
                            )
                            schedulePump()
                        }
                    }
                    return
                } finally {
                    connection.disconnect()
                }
            }
        } catch (e: Exception) {
            reject(nativeHandle, fetchId, "NETWORK_ERROR", e.message ?: e.javaClass.simpleName)
        }
    }

    private fun reject(nativeHandle: Long, fetchId: Int, code: String, message: String) {
        val errorJson = org.json.JSONObject()
            .put("code", code)
            .put("message", message ?: "")
            .toString()
        jsHandler.post {
            if (!closed && handle != 0L) rejectFetch(handle, fetchId, errorJson)
        }
    }

    private fun crossOrigin(from: String, to: String): Boolean = try {
        val a = URL(from)
        val b = URL(to)
        a.protocol != b.protocol || a.host != b.host || effectivePort(a) != effectivePort(b)
    } catch (e: Exception) {
        true
    }

    private fun effectivePort(url: URL): Int = if (url.port != -1) url.port else url.defaultPort

    // ---------------- SQLite-backed host storage ----------------

    /**
     * Web-Storage-like persistent key/value area (string keys, string values),
     * backed by android.database.sqlite — a real durable database, no
     * in-memory stand-in.
     */
    private class AltHostStorage(context: Context) : SQLiteOpenHelper(
        context.applicationContext, "alt_host_storage.db", null, 1,
    ) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE IF NOT EXISTS alt_storage (k TEXT PRIMARY KEY NOT NULL, v TEXT NOT NULL)")
        }

        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
            // Version 1 is the first schema; nothing to migrate yet.
        }

        fun get(key: String): String? = readableDatabase.query(
            "alt_storage", arrayOf("v"), "k = ?", arrayOf(key), null, null, null,
        ).use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }

        fun set(key: String, value: String) {
            val values = ContentValues().apply {
                put("k", key)
                put("v", value)
            }
            writableDatabase.insertWithOnConflict(
                "alt_storage", null, values, SQLiteDatabase.CONFLICT_REPLACE,
            )
        }

        fun delete(key: String) {
            writableDatabase.delete("alt_storage", "k = ?", arrayOf(key))
        }

        fun keys(prefix: String): String {
            val array = JSONArray()
            // substr() keeps this an exact prefix match (LIKE would need escaping).
            val selection = if (prefix.isEmpty()) null else "substr(k,1,${prefix.length}) = ?"
            val args = if (prefix.isEmpty()) null else arrayOf(prefix)
            readableDatabase.query("alt_storage", arrayOf("k"), selection, args, null, null, "k ASC")
                .use { cursor ->
                    while (cursor.moveToNext()) array.put(cursor.getString(0))
                }
            return array.toString()
        }
    }
}
