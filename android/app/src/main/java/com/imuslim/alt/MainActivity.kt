/**
 * MainActivity.kt — the IMuslim Browser AltNative shell.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Boot sequence — each step fails fast and honestly (no mock fallback, no
 * WebView, ever):
 *
 *   1. INTEGRITY GATE   every staged asset is re-hashed and compared against
 *                       assets/integrity-manifest.json; any mismatch shows the
 *                       honest failure screen and the app does not start.
 *   2. DESCRIPTOR       assets/alt/app.json supplies the deny-by-default
 *                       capability allowlist ("network", "storage", "events").
 *   3. RENDERER         AltViewRuntime materializes REAL Android views inside
 *                       a FrameLayout from JSON patches. No android.webkit
 *                       class is referenced anywhere in this edition.
 *   4. VM               AltQuickJsHost opens QuickJS (libaltquickjs.so —
 *                       vendored upstream C through alt_jni.c), installs the
 *                       altHost glue, then evaluates:
 *                         assets/birr-engine.js  (BirrBrowserEngine bundle)
 *                         assets/alt-app.js      (AltNative app bundle)
 *                       and boots the app with AltApp.mount(altHost).
 *   5. EVENTS           native UI events flow back through AltApp.onEvent(json),
 *                       gated on the "events" capability.
 *   6. NAVIGATION       ACTION_VIEW http/https intents from other apps are
 *                       forwarded to AltApp.navigate(url) — the browser
 *                       contract, not decoration.
 */

package com.imuslim.alt

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.imuslim.alt.engine.AltQuickJsHost
import com.imuslim.alt.integrity.AltIntegrityGate
import com.imuslim.alt.runtime.AltUiEvent
import com.imuslim.alt.runtime.AltViewRuntime
import org.json.JSONObject

class MainActivity : Activity() {

    private var runtime: AltViewRuntime? = null
    private var host: AltQuickJsHost? = null
    private var capabilities: Set<String> = emptySet()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val surface = FrameLayout(this)
        setContentView(surface)

        // 1. Integrity gate — refuse to start on any staged-asset mismatch.
        val integrityFailure = AltIntegrityGate.verify(assets)
        if (integrityFailure != null) {
            showFailureScreen(integrityFailure)
            return
        }

        // 2. Bundle descriptor — deny-by-default capability allowlist.
        val descriptor: JSONObject = try {
            JSONObject(loadAsset("alt/app.json"))
        } catch (e: Exception) {
            showFailureScreen("Missing or invalid bundle descriptor assets/alt/app.json: ${e.message}")
            return
        }
        capabilities = readCapabilities(descriptor)

        // 3. Native renderer (real Android views only).
        runtime = AltViewRuntime(this, surface) { event -> dispatchUiEvent(event) }

        // 4. QuickJS VM host + engine bundle + app bundle + AltApp.mount.
        val altHost = AltQuickJsHost(
            context = this,
            capabilities = capabilities,
            onPatch = { json -> runtime?.applyPatches(json) },
            onHostEvent = { _, _ ->
                // Host->shell events surface here for diagnostics; the app
                // bundle's own channel is AltApp.onEvent, by contract.
            },
            onEngineError = { message -> showFailureScreen(message) },
        )
        host = altHost

        val engineBundle = try {
            loadAsset("birr-engine.js")
        } catch (e: Exception) {
            showFailureScreen("Engine bundle missing (assets/birr-engine.js): ${e.message}")
            return
        }
        altHost.evaluate(engineBundle, "<birr-engine>")

        val appBundle = try {
            loadAsset("alt-app.js")
        } catch (e: Exception) {
            showFailureScreen("Application bundle missing (assets/alt-app.js): ${e.message}")
            return
        }
        altHost.evaluate(appBundle, "<alt-app>")

        altHost.evaluate(
            "if (typeof AltApp === 'undefined') { " +
                "throw new Error('alt-app.js must define globalThis.AltApp " +
                "(AltApp.mount/onEvent/navigate/openApp contract — see android/README.md)'); " +
                "} AltApp.mount(altHost);",
            "<alt-app-mount>",
        )

        // 6. A real browser honors http/https ACTION_VIEW intents from other apps.
        forwardViewIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        forwardViewIntent(intent)
    }

    /**
     * Forwards an http/https ACTION_VIEW target to AltApp.navigate(url).
     * Non-http schemes are ignored — the engine transport is http/https only.
     */
    private fun forwardViewIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val uri: Uri = intent.data ?: return
        val scheme = uri.scheme ?: return
        if (scheme != "http" && scheme != "https") return
        val url = uri.toString()
        host?.evaluate(
            "if (typeof AltApp !== 'undefined' && AltApp.navigate) { AltApp.navigate(" +
                JSONObject.quote(url) + "); }",
            "<alt-navigate>",
        )
    }

    override fun onDestroy() {
        host?.destroy()
        host = null
        runtime = null
        super.onDestroy()
    }

    // ---------------- descriptor ----------------

    private fun readCapabilities(descriptor: JSONObject): Set<String> {
        val declared = LinkedHashSet<String>()
        val caps = descriptor.optJSONArray("capabilities") ?: return declared
        for (i in 0 until caps.length()) {
            val name = caps.optString(i)
            if (name.isNotEmpty()) declared.add(name)
        }
        return declared
    }

    // ---------------- UI event flow (capability-gated) ----------------

    /**
     * Native UI event -> JS. Gated on the "events" capability declared in
     * assets/alt/app.json (deny-by-default); payloads are JSON-quoted strings
     * so no value can break out of the channel.
     */
    private fun dispatchUiEvent(event: AltUiEvent) {
        val currentHost = host ?: return
        if (!capabilities.contains("events")) return
        val payload = JSONObject()
            .put("target", event.target)
            .put("type", event.kind)
            .put("value", event.value ?: JSONObject.NULL)
        currentHost.evaluate(
            "if (typeof AltApp !== 'undefined' && AltApp.onEvent) { AltApp.onEvent(" +
                JSONObject.quote(payload.toString()) + "); }",
            "<alt-ui-event>",
        )
    }

    // ---------------- honest failure screen (native views only) ----------------

    private fun showFailureScreen(message: String) {
        Log.e("AltShell", message)
        val screen = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#12402F"))
            setPadding(dp(24), dp(24), dp(24), dp(24))
        }
        val title = TextView(this).apply {
            text = "IMuslim Browser — AltNative"
            textSize = 20f
            setTextColor(Color.parseColor("#F4EFE6"))
        }
        val body = TextView(this).apply {
            text = "The shell refused to start (integrity/contract failure).\n\n$message"
            textSize = 15f
            setTextColor(Color.parseColor("#E9E2D4"))
        }
        screen.addView(title)
        screen.addView(
            ScrollView(this).apply { addView(body) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
        )
        val root = findViewById<ViewGroup>(android.R.id.content)
        root.removeAllViews()
        root.addView(
            screen,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    // ---------------- assets ----------------

    private fun loadAsset(path: String): String =
        assets.open(path).bufferedReader(Charsets.UTF_8).use { it.readText() }
}
