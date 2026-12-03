/**
 * AltJsEngine.kt — the JS VM host of the AltNative DESKTOP shell (Kotlin side
 * of the JNI bridge).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * All JavaScript in the AltNative desktop shell runs in a real standalone
 * QuickJS interpreter compiled into libaltquickjs-desktop (vendored upstream
 * bellard/quickjs C sources plus this edition's own C host, alt_desktop_jni.c
 * — see src/main/cpp/ALT-QUICKJS-VENDOR-DESKTOP.md). There is no WebView and
 * no HTML rendering surface anywhere in this shell: rendering is 100% Swing
 * (AltSwingApplier) and the VM is QuickJS. Nothing else.
 *
 * The C host injects globalThis.birrHost (raw functions); the glue below
 * (ALT_HOST_GLUE_JS) augments it in place into the friendly host surface,
 * installs console / WHATWG-shaped global fetch / AbortController over it,
 * and aliases it as globalThis.altHost — the SAME contract the Android shell
 * serves, so the SAME engine bundle and app bundle run unmodified. Strings
 * cross the bridge as UTF-8 byte arrays in both directions, so Arabic corpora
 * text survives byte-exact.
 *
 * Threading model (single-writer discipline — the C host depends on it):
 *   - every JS entry point runs on ONE dedicated engine thread ("AltEngine"),
 *     the thread that calls nativeOpen / nativeLoadScript / nativeRunLoop;
 *   - cross-thread native calls (enqueueEval, nativeTimerFired,
 *     nativeFetchCompleted, shutdown) only push into the C-side queue;
 *   - the C host calls the alt* bridge methods back ON the engine thread;
 *     altPatch hops to the caller's chosen sink (the window hops to the EDT;
 *     the headless smoke applies inline) — this class stays thread-neutral.
 *
 * Transport: java.net.http.HttpClient with MANUAL redirects — bounded hops,
 * 301/302/303 rewrite POST to GET, Authorization/Cookie stripped on
 * cross-origin hops, bounded body size (the same policy the Android edition
 * implements over HttpURLConnection).
 */
package com.imuslim.alt.desktop

import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.charset.StandardCharsets
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.ConcurrentHashMap

class AltJsEngine(
    private val capabilities: Set<String>,
    /** Called on the ENGINE thread for every NativeDOM patch JSON. */
    private val patchSink: (String) -> Unit,
    /** Called on the ENGINE thread for altHost.event(name, payloadJson). */
    private val hostEventSink: (name: String, payloadJson: String?) -> Unit,
    /** Called for every log line (engine thread or boot thread). */
    private val logSink: (String) -> Unit,
    /** Persistent JSON-file storage (deny-gated by the "storage" capability). */
    private val storage: AltJsonFileStorage = AltJsonFileStorage(),
) {

    companion object {
        /** > the QuickJS stack the C host is written for. */
        private const val ENGINE_STACK_BYTES: Long = 16L * 1024L * 1024L

        private const val DEFAULT_TIMEOUT_MS: Long = 30_000L
        private const val MAX_TIMEOUT_MS: Long = 120_000L
        private const val DEFAULT_MAX_BODY_BYTES: Long = 16L * 1024L * 1024L
        private const val MAX_BODY_HARD_LIMIT: Long = 64L * 1024L * 1024L
        private const val DEFAULT_MAX_REDIRECTS: Int = 20
        private const val MAX_REDIRECTS_HARD_LIMIT: Int = 50

        /** Platform flag for the JS side (getPlatform-equivalent). */
        val PLATFORM: String = run {
            val os = System.getProperty("os.name", "").lowercase()
            when {
                os.contains("win") -> "windows"
                os.contains("mac") || os.contains("darwin") -> "macos"
                else -> "linux"
            }
        }

        /**
         * Host glue: evaluated FIRST, before every bundle. The C host
         * (alt_desktop_jni.c) has already injected the raw globalThis.birrHost
         * object; this glue augments it in place into the friendly host
         * surface, installs the platform globals the BirrBrowserEngine bundle
         * requires (console, WHATWG-shaped global fetch over
         * birrHost.httpFetch, AbortController), and aliases the object as
         * globalThis.altHost. AltApp.mount(birrHost) therefore receives the
         * SAME contract the Android shell serves (AltQuickJsHost.HOST_GLUE_JS),
         * so the SAME engine bundle and app bundle run unmodified. No DOM, no
         * WebView, no mock APIs.
         */
        val ALT_HOST_GLUE_JS: String = """
(function () {
  'use strict';
  var raw = globalThis.birrHost;
  if (!raw) { throw new Error('birrHost: the native host object is not present'); }
  globalThis.__birrPlatform = '__ALT_PLATFORM__';

  // Friendly host surface (a new object wrapping the raw functions, exactly
  // like the Android shell's HOST_GLUE_JS — wrapping in place would recurse).
  var host = {};
  host.capabilitiesJson = raw.capabilitiesJson;
  host.capabilities = JSON.parse(raw.capabilitiesJson);
  host.isCapabilityGranted = function (name) { return raw.isCapabilityGranted(String(name)); };
  host.now = function () { return raw.now(); };
  host.log = function (message) { raw.log(String(message)); };
  host.patch = function (json) { raw.patch(String(json)); };
  host.event = function (name, payloadJson) {
    raw.event(String(name), payloadJson === undefined || payloadJson === null ? null : String(payloadJson));
  };
  host.readAsset = function (name) { return raw.readAsset(String(name)); };
  host.encodeUtf8 = function (text) { return raw.encodeUtf8(String(text)); };
  host.decodeUtf8 = function (buffer) { return raw.decodeUtf8(buffer); };
  host.storageGet = function (key) { return raw.storageGet(String(key)); };
  host.storageSet = function (key, value) { raw.storageSet(String(key), String(value)); };
  host.storageDelete = function (key) { raw.storageDelete(String(key)); };
  host.storageKeys = function (prefix) {
    var json = raw.storageKeys(prefix === undefined || prefix === null ? '' : String(prefix));
    return JSON.parse(json);
  };

  // base64 decode for byte-faithful response bodies over the JSON channel.
  var B64_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var B64_LOOKUP = {};
  (function () {
    for (var i = 0; i < B64_ALPHABET.length; i++) { B64_LOOKUP[B64_ALPHABET.charAt(i)] = i; }
    B64_LOOKUP['-'] = 62; B64_LOOKUP['_'] = 63;
  })();
  function base64Decode(text) {
    var clean = String(text).replace(/[\s=]+$/g, '');
    var out = new Uint8Array((clean.length * 3 >> 2) + 3);
    var o = 0, buffer = 0, bits = 0;
    for (var i = 0; i < clean.length; i++) {
      var v = B64_LOOKUP[clean.charAt(i)];
      if (v === undefined) throw new Error('base64: invalid character');
      buffer = (buffer << 6) | v; bits += 6;
      if (bits >= 8) { bits -= 8; out[o++] = (buffer >> bits) & 0xFF; }
    }
    return out.subarray(0, o);
  }

  // Promise<{ status, statusText, headers, body:ArrayBuffer, bodyText, finalUrl, redirected }>
  host.httpFetch = function (url, options) {
    var optsJson = '{}';
    if (options !== undefined && options !== null) { optsJson = JSON.stringify(options); }
    var promise = raw.httpFetch(String(url), optsJson);
    return promise.then(function (response) {
      var bytes = response.bodyBase64 ? base64Decode(response.bodyBase64) : new Uint8Array(0);
      var buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      var bodyText = null;
      try { bodyText = raw.decodeUtf8(buffer); } catch (e) { bodyText = null; }
      return {
        status: response.status,
        statusText: response.statusText,
        headers: response.headers,
        body: buffer,
        bodyText: bodyText,
        finalUrl: response.finalUrl,
        redirected: response.redirected === true
      };
    });
  };

  // ---- console over birrHost.log (the only diagnostic channel) ----
  function logAll(level, args) {
    var parts = [];
    for (var i = 0; i < args.length; i++) {
      var a = args[i];
      if (typeof a === 'string') { parts.push(a); continue; }
      try { parts.push(JSON.stringify(a)); } catch (e) { parts.push(String(a)); }
    }
    host.log(level + (parts.length ? ': ' + parts.join(' ') : ''));
  }
  host.timers = raw.timers; // the C-host timer wheel (globals are aliased too)

  globalThis.console = {
    log: function () { logAll('log', arguments); },
    info: function () { logAll('log', arguments); },
    warn: function () { logAll('warn', arguments); },
    error: function () { logAll('error', arguments); },
    debug: function () { logAll('debug', arguments); }
  };

  // ---- AbortController (WHATWG-shaped; the engine's fetch pipeline and its
  // per-hop timeout depend on signal.aborted + abort listeners) ----
  function AbortSignal() {
    this.aborted = false;
    this.reason = undefined;
    this._listeners = [];
  }
  AbortSignal.prototype.addEventListener = function (type, fn, options) {
    if (type !== 'abort' || typeof fn !== 'function') return;
    this._listeners.push({ fn: fn, once: options && options.once === true });
  };
  AbortSignal.prototype.removeEventListener = function (type, fn) {
    if (type !== 'abort') return;
    var out = [];
    for (var i = 0; i < this._listeners.length; i++) {
      if (this._listeners[i].fn !== fn) out.push(this._listeners[i]);
    }
    this._listeners = out;
  };
  function AbortController() { this.signal = new AbortSignal(); }
  AbortController.prototype.abort = function (reason) {
    if (this.signal.aborted) return;
    this.signal.aborted = true;
    this.signal.reason = reason === undefined ? new Error('AbortError') : reason;
    var listeners = this.signal._listeners;
    this.signal._listeners = [];
    for (var i = 0; i < listeners.length; i++) {
      try { listeners[i].fn({ type: 'abort' }); } catch (e) { host.log('abort-listener error: ' + e); }
    }
  };
  globalThis.AbortController = AbortController;

  // ---- WHATWG-shaped global fetch over birrHost.httpFetch ----
  // BirrEngine.fetchDocument calls global fetch(url, {method, headers, body,
  // redirect:'manual', signal}) and reads {status, statusText, headers,
  // body(stream), url}. Redirects stay manual (the engine drives its own
  // policy); the Kotlin transport already follows the same law.
  function headersObject(jsonHeaders) {
    var store = {};
    if (jsonHeaders) {
      for (var k in jsonHeaders) {
        if (Object.prototype.hasOwnProperty.call(jsonHeaders, k)) {
          var v = jsonHeaders[k];
          store[String(k).toLowerCase()] = (v !== null && v !== undefined && typeof v.join === 'function')
            ? v.join(', ') : String(v);
        }
      }
    }
    return {
      get: function (name) {
        var v = store[String(name).toLowerCase()];
        return v === undefined ? null : v;
      },
      has: function (name) { return store[String(name).toLowerCase()] !== undefined; },
      forEach: function (callback) {
        for (var key in store) {
          if (Object.prototype.hasOwnProperty.call(store, key)) callback(store[key], key);
        }
      }
    };
  }
  function bodyReader(bytes) {
    var consumed = false;
    return {
      getReader: function () {
        return {
          read: function () {
            if (consumed) return Promise.resolve({ done: true, value: undefined });
            consumed = true;
            return Promise.resolve({ done: false, value: bytes });
          },
          cancel: function () { consumed = true; return Promise.resolve(); }
        };
      }
    };
  }
  globalThis.fetch = function (url, options) {
    var opts = options || {};
    var init = {
      method: typeof opts.method === 'string' ? opts.method.toUpperCase() : 'GET',
      headers: {},
      bodyText: '',
      bodyBase64: ''
    };
    if (opts.headers) {
      for (var hk in opts.headers) {
        if (Object.prototype.hasOwnProperty.call(opts.headers, hk)) {
          init.headers[hk] = String(opts.headers[hk]);
        }
      }
    }
    if (opts.body !== undefined && opts.body !== null &&
        init.method !== 'GET' && init.method !== 'HEAD') {
      if (typeof opts.body === 'string') {
        init.bodyText = opts.body;
      } else if (opts.body instanceof Uint8Array) {
        init.bodyBase64 = base64Encode(opts.body);
      } else if (opts.body && opts.body.buffer instanceof ArrayBuffer) {
        init.bodyBase64 = base64Encode(new Uint8Array(
          opts.body.buffer, opts.body.byteOffset || 0, opts.body.byteLength));
      }
    }
    var signal = opts.signal;
    return new Promise(function (resolve, reject) {
      function abortedError() {
        var e = new Error('ABORTED: fetch aborted by caller signal');
        e.name = 'AbortError';
        return e;
      }
      function detach() {
        if (signal && typeof signal.removeEventListener === 'function') {
          signal.removeEventListener('abort', onAbort);
        }
      }
      function onAbort() {
        detach();
        reject(abortedError());
      }
      if (signal && signal.aborted) { reject(abortedError()); return; }
      if (signal && typeof signal.addEventListener === 'function') {
        signal.addEventListener('abort', onAbort);
      }
      var promise;
      try {
        promise = host.httpFetch(String(url), init);
      } catch (err) { detach(); reject(err); return; }
      promise.then(function (response) {
        detach();
        if (signal && signal.aborted) { reject(abortedError()); return; }
        var bytes = response.bodyBase64 ? base64Decode(response.bodyBase64) : new Uint8Array(0);
        resolve({
          status: response.status,
          statusText: response.statusText || '',
          url: response.finalUrl || String(url),
          redirected: response.redirected === true,
          headers: headersObject(response.headers),
          body: bodyReader(bytes)
        });
      }, function (err) {
        detach();
        var e = (err instanceof Error) ? err : new Error(String(err && err.message ? err.message : err));
        var msg = typeof e.message === 'string' ? e.message : '';
        if (msg.indexOf('TIMEOUT:') === 0 || msg.indexOf('ABORTED:') === 0) e.name = 'AbortError';
        reject(e);
      });
    });
  };

  // base64 encode for request bodies (POST bytes over the JSON channel).
  function base64Encode(bytes) {
    var out = '';
    var i;
    for (i = 0; i + 2 < bytes.length; i += 3) {
      var n = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
      out += B64_ALPHABET.charAt((n >> 18) & 63) + B64_ALPHABET.charAt((n >> 12) & 63) +
             B64_ALPHABET.charAt((n >> 6) & 63) + B64_ALPHABET.charAt(n & 63);
    }
    var rem = bytes.length - i;
    if (rem === 1) {
      var n1 = bytes[i] << 16;
      out += B64_ALPHABET.charAt((n1 >> 18) & 63) + B64_ALPHABET.charAt((n1 >> 12) & 63) + '==';
    } else if (rem === 2) {
      var n2 = (bytes[i] << 16) | (bytes[i + 1] << 8);
      out += B64_ALPHABET.charAt((n2 >> 18) & 63) + B64_ALPHABET.charAt((n2 >> 12) & 63) +
             B64_ALPHABET.charAt((n2 >> 6) & 63) + '=';
    }
    return out;
  }

  // Rebind globalThis.birrHost to the friendly object (the raw functions stay
  // reachable through the closures above) and expose the AltNative app
  // bundle's documented alias for the same object.
  globalThis.birrHost = host;
  globalThis.altHost = host;
})();
""".trimIndent().replace("__ALT_PLATFORM__", PLATFORM)

        /** Mount wrapper — evaluated after the two bundles, emits host events. */
        val MOUNT_SCRIPT: String = """
(function () {
  if (typeof birrHost === 'undefined') { return; }
  if (typeof AltApp === 'undefined' || typeof AltApp.mount !== 'function') {
    birrHost.event('alt.mount-failed',
      JSON.stringify({ reason: 'the app bundle did not define globalThis.AltApp.mount' }));
    return;
  }
  try {
    AltApp.mount(birrHost);
    birrHost.event('alt.mounted', '{}');
  } catch (err) {
    birrHost.event('alt.mount-failed',
      JSON.stringify({ reason: String(err && err.message ? err.message : err) }));
  }
})();
""".trimIndent()
    }

    // ---------------- native declarations (JNI: alt_desktop_jni.c) --------
    // Every native method is called on the engine thread except the
    // enqueue-only ones (nativeEnqueueEval / nativeTimerFired /
    // nativeFetchCompleted / nativeShutdown) which the C host makes
    // thread-safe by design.

    private external fun nativeOpen(memoryLimitMb: Int, capabilitiesJson: ByteArray): Boolean
    private external fun nativeLoadScript(name: ByteArray, code: ByteArray): Boolean
    private external fun nativeEnqueueEval(script: ByteArray)
    private external fun nativeTimerFired(id: Long)
    private external fun nativeFetchCompleted(id: Long, responseJson: ByteArray?, error: ByteArray?)
    private external fun nativeRunLoop()
    private external fun nativeShutdown()
    private external fun nativeClose()

    // ---------------- lifecycle ----------------

    private val engineReady = CountDownLatch(1)
    private lateinit var engineThread: Thread

    /** Non-null when the engine thread failed before runLoop() could start. */
    @Volatile
    var bootError: String? = null
        private set

    private val ioExecutor = Executors.newSingleThreadExecutor { r -> Thread(r, "AltDesktopFetchIO") }
    private val timerScheduler = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "AltDesktopTimers").apply { isDaemon = true }
    }
    private val timerFutures = ConcurrentHashMap<Long, ScheduledFuture<*>>()

    private val httpClient: HttpClient = HttpClient.newBuilder()
        .followRedirects(HttpClient.Redirect.NEVER) // redirects are driven manually below
        .connectTimeout(java.time.Duration.ofSeconds(15))
        .build()

    /**
     * Opens the QuickJS runtime, evaluates the glue + bundles in order, and
     * starts the engine loop on a dedicated 16 MB-stack thread. Blocks the
     * caller until the runtime is created and every script has been evaluated
     * (or boot failed). Every subsequent call is thread-safe and queue-only.
     */
    fun start(memoryLimitMb: Int, scripts: List<Pair<String, ByteArray>>) {
        engineThread = Thread(null, {
            val capabilitiesJson = AltJson.write(capabilities.toList()).toByteArray(StandardCharsets.UTF_8)
            if (!nativeOpen(memoryLimitMb, capabilitiesJson)) {
                bootError = "libaltquickjs-desktop could not open the QuickJS runtime (see log)"
                logSink(bootError!!)
                engineReady.countDown()
                return@Thread // nothing was created; nothing to dispose
            }
            for ((name, code) in scripts) {
                if (!nativeLoadScript(name.toByteArray(StandardCharsets.UTF_8), code)) {
                    bootError = "script evaluation failed: $name (see log)"
                    logSink(bootError!!)
                    break // stop loading further scripts; the runtime stays for a clean shutdown
                }
                logSink("engine: loaded $name")
            }
            engineReady.countDown()
            nativeRunLoop() // blocks until nativeShutdown
            nativeClose() // engine-thread disposal (timers, fetch slots, queue, runtime)
        }, "AltEngine", ENGINE_STACK_BYTES)
        engineThread.start()
        try {
            engineReady.await()
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            bootError = "interrupted while waiting for the engine to boot"
        }
    }

    /** Evaluates a script on the engine thread (FIFO queue). */
    fun evaluate(script: String) {
        nativeEnqueueEval(script.toByteArray(StandardCharsets.UTF_8))
    }

    /** Queues AltApp.mount(altHost) with honest mount-failure reporting. */
    fun enqueueMount() {
        evaluate(MOUNT_SCRIPT)
    }

    /** Queues AltApp.navigate(url) — the address-bar / external-link path. */
    fun enqueueNavigate(url: String) {
        evaluate(
            "if (typeof AltApp !== 'undefined' && typeof AltApp.navigate === 'function') { " +
                "AltApp.navigate(" + AltJson.quote(url) + "); }"
        )
    }

    /** Queues {"target","type","value"} for AltApp.onEvent — called from the EDT. */
    fun postUiEvent(target: String, type: String, value: String?) {
        val payload = AltJson.write(
            linkedMapOf(
                "target" to target,
                "type" to type,
                "value" to value,
            )
        )
        evaluate(
            "if (typeof AltApp !== 'undefined' && typeof AltApp.onEvent === 'function') { " +
                "AltApp.onEvent(" + AltJson.quote(payload) + "); }"
        )
    }

    /** Politely asks the engine loop to quit; the engine thread disposes itself. */
    fun requestShutdown() {
        try {
            nativeShutdown()
        } catch (e: Throwable) {
            logSink("engine: shutdown request failed: ${e.message}")
        }
    }

    fun joinEngine(timeoutMs: Long = 3000) {
        if (::engineThread.isInitialized) engineThread.join(timeoutMs)
    }

    fun closeExecutors() {
        ioExecutor.shutdownNow()
        timerScheduler.shutdownNow()
    }

    // ---------------- bridge methods (called by the C host, engine thread) --
    // Names/signatures MUST match the GetMethodID lookups in
    // alt_desktop_jni.c. Byte arrays are UTF-8 in both directions.

    fun altHttpFetch(id: Long, urlBytes: ByteArray, optionsBytes: ByteArray) {
        val url = String(urlBytes, StandardCharsets.UTF_8)
        val optionsJson = String(optionsBytes, StandardCharsets.UTF_8)
        ioExecutor.execute { performFetch(id, url, optionsJson) }
    }

    fun altScheduleTimer(id: Long, ms: Long, isInterval: Boolean) {
        val delay = ms.coerceAtLeast(0)
        val future: ScheduledFuture<*> = if (isInterval) {
            timerScheduler.scheduleAtFixedRate({ nativeTimerFired(id) }, delay, delay, TimeUnit.MILLISECONDS)
        } else {
            timerScheduler.schedule({ nativeTimerFired(id) }, delay, TimeUnit.MILLISECONDS)
        }
        timerFutures[id] = future
    }

    fun altCancelTimer(id: Long) {
        timerFutures.remove(id)?.cancel(false)
    }

    fun altStorageGet(keyBytes: ByteArray): ByteArray? {
        val key = String(keyBytes, StandardCharsets.UTF_8)
        if (!capabilities.contains("storage")) return denyNull("storageGet", "storage")
        return try {
            storage.get(key)?.toByteArray(StandardCharsets.UTF_8)
        } catch (e: Exception) {
            logSink("storage: get failed for ${key.take(64)}: ${e.message}")
            null
        }
    }

    fun altStorageSet(keyBytes: ByteArray, valueBytes: ByteArray) {
        if (!capabilities.contains("storage")) return denyUnit("storageSet", "storage")
        val key = String(keyBytes, StandardCharsets.UTF_8)
        val value = String(valueBytes, StandardCharsets.UTF_8)
        try {
            storage.set(key, value)
        } catch (e: Exception) {
            logSink("storage: set failed for ${key.take(64)}: ${e.message}")
        }
    }

    fun altStorageRemove(keyBytes: ByteArray) {
        if (!capabilities.contains("storage")) return denyUnit("storageRemove", "storage")
        storage.remove(String(keyBytes, StandardCharsets.UTF_8))
    }

    /** UTF-8 JSON array of keys sharing the prefix (binary order). */
    fun altStorageKeys(prefixBytes: ByteArray): ByteArray {
        if (!capabilities.contains("storage")) {
            logSink("denied by capability allowlist: storageKeys requires 'storage'")
            return "[]".toByteArray(StandardCharsets.UTF_8)
        }
        val prefix = String(prefixBytes, StandardCharsets.UTF_8)
        return try {
            AltJson.write(storage.keys(prefix)).toByteArray(StandardCharsets.UTF_8)
        } catch (e: Exception) {
            logSink("storage: keys failed: ${e.message}")
            "[]".toByteArray(StandardCharsets.UTF_8)
        }
    }

    /** Staged classpath resource as UTF-8 bytes (traversal-guarded). */
    fun altReadAsset(nameBytes: ByteArray): ByteArray? {
        val name = String(nameBytes, StandardCharsets.UTF_8)
        if (name.isEmpty() || name.contains("..") || name.startsWith("/")) return null
        return try {
            AltIntegrityGate.readClasspathResourceBytes("/$name")
        } catch (e: Exception) {
            logSink("readAsset: failed for '$name': ${e.message}")
            null
        }
    }

    fun altLog(messageBytes: ByteArray) {
        logSink(String(messageBytes, StandardCharsets.UTF_8))
    }

    /** Patch JSON from JS — the sink decides its own thread (EDT or inline). */
    fun altPatch(jsonBytes: ByteArray) {
        patchSink(String(jsonBytes, StandardCharsets.UTF_8))
    }

    fun altHostEvent(nameBytes: ByteArray, payloadBytes: ByteArray?) {
        val name = String(nameBytes, StandardCharsets.UTF_8)
        val payload = payloadBytes?.let { String(it, StandardCharsets.UTF_8) }
        hostEventSink(name, payload)
    }

    fun altCapabilityGranted(nameBytes: ByteArray): Boolean {
        val name = String(nameBytes, StandardCharsets.UTF_8)
        return capabilities.contains(name)
    }

    private fun denyNull(method: String, capability: String): ByteArray? {
        logSink("denied by capability allowlist: $method requires '$capability'")
        return null
    }

    private fun denyUnit(method: String, capability: String) {
        logSink("denied by capability allowlist: $method requires '$capability'")
    }

    // ---------------- fetch implementation (manual redirects) --------------
    // Response object (the same shape the Android bridge resolves):
    //   { status, statusText, headers: {name: [values...]}, bodyBase64,
    //     finalUrl, redirected }
    // bodyText is decoded on the JS side through altHost.decodeUtf8 so the
    // byte-exact ArrayBuffer is the single source of truth.

    private fun performFetch(id: Long, url: String, optionsJson: String) {
        val options: Map<String, Any?> = try {
            AltJson.parseObject(optionsJson)
        } catch (e: Exception) {
            reject(id, "BAD_OPTIONS", "fetch options are not valid JSON: ${e.message}")
            return
        }

        val method = (AltJson.asString(options["method"]) ?: "GET").uppercase()
        if (method != "GET" && method != "HEAD" && method != "POST") {
            reject(id, "BAD_METHOD", "method $method not allowed (GET/HEAD/POST only)")
            return
        }
        if (!capabilities.contains("network")) {
            reject(id, "PERMISSION_DENIED", "network capability not granted")
            return
        }

        val timeoutMs = AltJson.asLong(options["timeoutMs"], DEFAULT_TIMEOUT_MS).coerceIn(1, MAX_TIMEOUT_MS)
        val maxBodyBytes = AltJson.asLong(options["maxBodyBytes"], DEFAULT_MAX_BODY_BYTES)
            .coerceIn(1024L, MAX_BODY_HARD_LIMIT)
        val maxRedirects = AltJson.asInt(options["maxRedirects"], DEFAULT_MAX_REDIRECTS)
            .coerceIn(0, MAX_REDIRECTS_HARD_LIMIT)

        val bodyBytes: ByteArray? = when {
            method != "POST" -> null
            (AltJson.asString(options["bodyBase64"]) ?: "").isNotEmpty() -> try {
                Base64.getDecoder().decode(AltJson.asString(options["bodyBase64"]) ?: "")
            } catch (e: IllegalArgumentException) {
                reject(id, "BAD_OPTION", "bodyBase64 is not valid base64")
                return
            }
            else -> (AltJson.asString(options["bodyText"]) ?: "").toByteArray(StandardCharsets.UTF_8)
        }

        val headers = LinkedHashMap<String, String>()
        (AltJson.asMap(options["headers"]) ?: emptyMap()).forEach { (key, value) ->
            if (value != null) headers[key.lowercase()] = value.toString()
        }

        var currentUrl = url
        var currentMethod = method
        var currentBody = bodyBytes
        var finalUrl = url
        var wasRedirected = false
        var hops = 0

        while (true) {
            val request: HttpRequest = try {
                val builder = HttpRequest.newBuilder()
                    .uri(URI.create(currentUrl))
                    .timeout(java.time.Duration.ofMillis(timeoutMs))
                for ((key, value) in headers) builder.header(key, value)
                if (currentMethod == "POST" && currentBody != null) {
                    builder.method(currentMethod, HttpRequest.BodyPublishers.ofByteArray(currentBody))
                } else {
                    builder.method(currentMethod, HttpRequest.BodyPublishers.noBody())
                }
                builder.build()
            } catch (e: Exception) {
                reject(id, "BAD_URL", "${e.message ?: "malformed URL"}")
                return
            }

            val response: HttpResponse<java.io.InputStream> = try {
                httpClient.send(request, HttpResponse.BodyHandlers.ofInputStream())
            } catch (e: java.net.http.HttpTimeoutException) {
                reject(id, "TIMEOUT", "no response within ${timeoutMs}ms")
                return
            } catch (e: java.net.ConnectException) {
                reject(id, "NETWORK", "connection failed: ${e.message ?: "connection refused"}")
                return
            } catch (e: java.net.UnknownHostException) {
                reject(id, "NETWORK", "host could not be resolved: ${e.message ?: currentUrl.take(128)}")
                return
            } catch (e: javax.net.ssl.SSLException) {
                reject(id, "TLS", "${e.message ?: "TLS handshake failed"}")
                return
            } catch (e: java.io.IOException) {
                reject(id, "NETWORK", "${e.javaClass.simpleName}: ${e.message ?: "transport error"}")
                return
            } catch (e: IllegalArgumentException) {
                reject(id, "BAD_URL", "${e.message ?: "request could not be sent"}")
                return
            }

            val status = response.statusCode()
            val location = response.headers().firstValue("Location").orElse(null)

            if (status in 300..399 && location != null) {
                hops += 1
                if (hops > maxRedirects) {
                    response.body().use { it.readBytes() }
                    reject(id, "TOO_MANY_REDIRECTS", "more than $maxRedirects redirect hops")
                    return
                }
                val next = try {
                    URI.create(currentUrl).resolve(location).toString()
                } catch (e: Exception) {
                    reject(id, "BAD_REDIRECT", "invalid Location header: ${e.message}")
                    return
                }
                if (crossOrigin(currentUrl, next)) {
                    headers.remove("authorization")
                    headers.remove("cookie")
                }
                if (currentMethod == "POST" && status in intArrayOf(301, 302, 303)) {
                    currentMethod = "GET"
                    currentBody = null
                }
                response.body().use { it.readBytes() } // drain before reusing the connection pool
                currentUrl = next
                finalUrl = next
                wasRedirected = true
                continue
            }

            val sink = java.io.ByteArrayOutputStream()
            try {
                response.body().use { input ->
                    val chunk = ByteArray(16384)
                    var total = 0L
                    while (true) {
                        val n = input.read(chunk)
                        if (n <= 0) break
                        total += n
                        if (total > maxBodyBytes) {
                            reject(id, "BODY_TOO_LARGE", "response body exceeds $maxBodyBytes bytes")
                            return
                        }
                        sink.write(chunk, 0, n)
                    }
                }
            } catch (e: java.io.IOException) {
                reject(id, "NETWORK", "body read failed: ${e.message}")
                return
            }

            val body = sink.toByteArray()
            val headersJson = LinkedHashMap<String, Any?>()
            for ((key, values) in response.headers().map()) {
                if (values.isEmpty()) continue
                headersJson[key.lowercase()] = ArrayList(values)
            }

            val responseJson = AltJson.write(
                linkedMapOf<String, Any?>(
                    "status" to status.toDouble(),
                    "statusText" to "", // java.net.http does not expose reason phrases
                    "headers" to headersJson,
                    "bodyBase64" to Base64.getEncoder().encodeToString(body),
                    "finalUrl" to finalUrl,
                    "redirected" to wasRedirected,
                )
            )
            nativeFetchCompleted(id, responseJson.toByteArray(StandardCharsets.UTF_8), null)
            return
        }
    }

    private fun reject(id: Long, code: String, message: String) {
        val error = "$code: $message"
        nativeFetchCompleted(id, null, error.toByteArray(StandardCharsets.UTF_8))
    }

    private fun crossOrigin(from: String, to: String): Boolean = try {
        val a = URI(from)
        val b = URI(to)
        a.scheme != b.scheme || a.host != b.host || effectivePort(a) != effectivePort(b)
    } catch (e: Exception) {
        true
    }

    private fun effectivePort(uri: URI): Int =
        if (uri.port != -1) uri.port else when (uri.scheme) {
            "https" -> 443
            "http" -> 80
            else -> -1
        }
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
