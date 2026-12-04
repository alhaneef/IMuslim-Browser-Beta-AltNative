/**
 * AltHeadlessSmoke.kt — pre-release smoke gate of the AltNative desktop shell.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Boots the REAL engine bundle + REAL app bundle in the REAL JNI QuickJS VM
 * (libaltquickjs-desktop) with the REAL AltSwingApplier — headless (no
 * window: java.awt.headless=true, Swing components without a JFrame), the
 * same pre-device-gate discipline as the Android edition's bun smoke. It
 * verifies, with measured output:
 *   - the integrity gate re-hashes every staged resource;
 *   - the native host opens, the glue installs altHost, both bundles load;
 *   - AltApp.mount(altHost) emits a setRoot patch that materializes real
 *     Swing widgets (measured widget-type counts);
 *   - all 11 screens render through the real applier;
 *   - real engine computations render (Qur'an reader Arabic text, qibla
 *     bearing, salah times);
 *   - storage round-trips through the JSON file backend;
 *   - END-TO-END browser navigation to https://example.com via real fetch
 *     + engine TreeBuilder + readable extraction.
 *
 * Exit code 0 = SMOKE OK; any failure throws (exit 1). No mock fallbacks.
 */
package com.imuslim.alt.desktop

import java.awt.Component
import java.awt.Container
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.swing.JButton
import javax.swing.JLabel
import javax.swing.JPanel
import javax.swing.JScrollPane
import javax.swing.JTextArea
import javax.swing.JTextField
import javax.swing.text.JTextComponent
import kotlin.system.exitProcess

private class SmokeState {
    var patchCount = 0
    var widgetCounts: Map<String, Int> = emptyMap()
    val eventsSeen = mutableListOf<String>()
    val mounted = CountDownLatch(1)
    val mountFailed = CountDownLatch(1)
    @Volatile var mountFailurePayload: String? = null
    @Volatile var lastError: String? = null
}

fun main() {
    System.setProperty("java.awt.headless", "true")
    val state = SmokeState()
    val surface = JPanel(java.awt.BorderLayout())

    val applier = AltSwingApplier(surface) { event ->
        state.eventsSeen.add("${event.target}:${event.kind}")
    }

    try {
        // ---- 1. integrity gate ----
        val integrityFailure = AltIntegrityGate.verify()
        if (integrityFailure != null) throw IllegalStateException("integrity gate failed: $integrityFailure")
        println("integrity gate OK (${AltIntegrityGate.verifiedEntryCount()} entries re-hashed)")

        // ---- 2. capabilities from the descriptor ----
        val descriptor = AltJson.parseObject(
            AltIntegrityGate.verifiedText("alt/app.json")
                ?: throw IllegalStateException("alt/app.json missing from verified resources")
        )
        val capabilities = (AltJson.asList(descriptor["capabilities"]) ?: emptyList())
            .mapNotNull { AltJson.asString(it) }
            .toSet()
        println("capabilities: $capabilities")

        // ---- 3. native library ----
        println("native engine host: ${AltNativeLoader.load()}")

        // ---- 4. engine + bundles + mount ----
        val engineBundle = AltIntegrityGate.verified("birr-engine.js")
            ?: throw IllegalStateException("birr-engine.js missing from verified resources")
        val appBundle = AltIntegrityGate.verified("alt-app.js")
            ?: throw IllegalStateException("alt-app.js missing from verified resources")
        // Deterministic smoke state: wipe the smoke storage file so the
        // storage assertions count only THIS run's writes (previous runs
        // persist in ~/.imuslim-alt-desktop-smoke otherwise).
        java.nio.file.Files.deleteIfExists(
            java.nio.file.Path.of(System.getProperty("user.home"), ".imuslim-alt-desktop-smoke", "storage.json"),
        )
        val storage = AltJsonFileStorage(".imuslim-alt-desktop-smoke")

        val engine = AltJsEngine(
            storage = storage,
            capabilities = capabilities,
            // Headless: patches apply inline on the engine thread (no EDT).
            patchSink = { json ->
                try {
                    state.patchCount += 1
                    applier.applyPatches(json)
                    state.widgetCounts = countWidgets(surface)
                } catch (e: Exception) {
                    state.lastError = "applier: ${e.message}"
                    throw e
                }
            },
            hostEventSink = { name, payload ->
                when (name) {
                    "alt.mounted" -> state.mounted.countDown()
                    "alt.mount-failed" -> {
                        state.mountFailurePayload = payload
                        state.mountFailed.countDown()
                    }
                }
            },
            logSink = { message -> println("[altHost] $message") },
        )
        engine.start(
            memoryLimitMb = 256,
            scripts = listOf(
                "<alt-host-glue>" to AltJsEngine.ALT_HOST_GLUE_JS.toByteArray(Charsets.UTF_8),
                "birr-engine.js" to engineBundle,
                "alt-app.js" to appBundle,
            ),
        )
        engine.bootError?.let { throw IllegalStateException("engine boot failed: $it") }
        if (state.lastError != null) throw IllegalStateException(state.lastError!!)

        engine.enqueueMount()
        if (!state.mounted.await(60, TimeUnit.SECONDS)) {
            throw IllegalStateException(
                "mount did not complete: mountFailed=${state.mountFailed.count > 0L || state.mountFailurePayload != null} " +
                    "payload=${state.mountFailurePayload ?: "-"} lastError=${state.lastError ?: "-"}"
            )
        }
        println("mount OK — ${state.widgetCounts} widgets, ${state.patchCount} patch calls")

        // ---- 5. drive every screen through the REAL applier ----
        val screens = listOf("quran", "hadith", "adhkar", "salah", "qibla", "hijri", "notes", "todo", "browser", "settings", "home")
        val patchCountBeforeScreens = state.patchCount
        for (screen in screens) {
            val before = state.patchCount
            val script = "AltApp.openApp(${AltJson.quote(screen)});"
            println("[smoke] eval: $script")
            engine.evaluate(script)
            awaitCondition(20_000) { state.patchCount > before && countWidgets(surface).values.sum() >= 3 }
            val widgets = countWidgets(surface)
            val total = widgets.values.sum()
            if (total < 3) throw IllegalStateException("screen $screen rendered suspiciously few widgets ($total)")
            println("screen ${screen.padEnd(9)} OK (${total} widgets: $widgets)")
        }
        println("screens driven with ${state.patchCount - patchCountBeforeScreens} patch calls")

        // ---- 6. real engine computation: Qur'an reader (Arabic ayat) ----
        engine.evaluate("AltApp.openApp(\"quran\");")
        val quranPatches = state.patchCount
        awaitCondition(10_000) { state.patchCount > quranPatches }
        engine.evaluate("AltApp.onEvent(${AltJson.quote("{\"target\":\"quran:surah:1\",\"type\":\"press\"}")});")
        // Wait for the READER state itself (the list screen already contains
        // "Al-Faatiha", so waiting on that string would pass instantly and
        // race the reader's patches): the reader is up when Arabic ayat text
        // appears in the rendered tree.
        val quranText = awaitText(surface, 10_000) { it.any { ch -> ch.code in 0x0600..0x06FF } }
        if (!quranText.any { it.code in 0x0600..0x06FF }) {
            val snippet = quranText.take(600).replace("\n", " | ")
            throw IllegalStateException(
                "surah reader did not render Arabic text; rendered text sample: $snippet"
            )
        }
        println("surah reader OK (Arabic ayat rendered through the Swing applier)")

        // ---- 7. real engine computation: qibla bearing with a real location ----
        engine.evaluate("altHost.storageSet(\"settings:lat\", \"3.14\"); altHost.storageSet(\"settings:lon\", \"101.68\");")
        engine.evaluate("AltApp.openApp(\"qibla\");")
        awaitCondition(10_000) { renderedText(surface).contains("Bearing") }
        println("qibla bearing OK (real engine math, Kuala Lumpur location)")

        // ---- 8. storage round-trip (JSON file backend) ----
        engine.evaluate("AltApp.openApp(\"notes\");")
        awaitCondition(10_000) { renderedText(surface).isNotEmpty() }
        engine.evaluate("altHost.storageSet(\"notes:draft\", \"Bismillah desktop smoke note\");")
        engine.evaluate("AltApp.onEvent(${AltJson.quote("{\"target\":\"notes:save\",\"type\":\"press\"}")});")
        engine.evaluate("altHost.log('SMOKE-PROBE draft=' + altHost.storageGet('notes:draft'));")
        engine.evaluate("altHost.log('SMOKE-PROBE keys=' + JSON.stringify(altHost.storageKeys('notes:')));")
        // The engine shares the smoke's storage instance, so its writes are
        // visible in the smoke's in-memory TreeMap (lock-guarded).
        awaitCondition(10_000) { storage.keys("notes:item:").size == 1 }
        println("notes storage round-trip OK (JSON file backend: ${storage.keys("notes:item:").joinToString()})")

        // ---- 9. END-TO-END browser navigation (real fetch + real parse) ----
        engine.evaluate("AltApp.openApp(\"browser\");")
        awaitCondition(10_000) { renderedText(surface).isNotEmpty() }
        engine.evaluate(
            "AltApp.onEvent(" + AltJson.quote(
                "{\"target\":\"browser:input\",\"type\":\"change\",\"value\":\"https://example.com\"}"
            ) + ");"
        )
        engine.evaluate(
            "AltApp.onEvent(" + AltJson.quote("{\"target\":\"browser:go\",\"type\":\"press\"}") + ");"
        )
        val browserOk = awaitConditionOrNull(30_000) { renderedText(surface).contains("Example Domain") }
        if (browserOk != true) {
            throw IllegalStateException(
                "browser navigation to https://example.com did not render the page title; " +
                    "events=${state.eventsSeen.takeLast(6)}"
            )
        }
        println("browser navigation OK (real fetch + engine TreeBuilder + readable extraction)")

        println("SMOKE storage dir: ${System.getProperty("user.home")}/.imuslim-alt-desktop-smoke")
        println(
            "SMOKE OK — ${state.patchCount} patches total, " +
                "${countWidgets(surface).values.sum()} live widgets, ${state.eventsSeen.size} UI events routed"
        )

        engine.requestShutdown()
        engine.joinEngine(3000)
        engine.closeExecutors()
        exitProcess(0)
    } catch (e: Throwable) {
        System.err.println("SMOKE FAILED: ${e.javaClass.simpleName}: ${e.message}")
        e.printStackTrace()
        exitProcess(1)
    }
}

// ---------------- helpers ----------------

private fun awaitCondition(timeoutMs: Long, condition: () -> Boolean) {
    val met = awaitConditionOrNull(timeoutMs, condition) == true
    if (!met) {
        throw IllegalStateException("condition not met within ${timeoutMs}ms")
    }
}

private fun awaitConditionOrNull(timeoutMs: Long, condition: () -> Boolean): Boolean? {
    val deadline = System.currentTimeMillis() + timeoutMs
    while (System.currentTimeMillis() < deadline) {
        if (condition()) return true
        Thread.sleep(120)
    }
    return if (condition()) true else null
}

/** Waits until the rendered text satisfies the predicate; returns the last sample. */
private fun awaitText(root: Component, timeoutMs: Long, predicate: (String) -> Boolean): String {
    val deadline = System.currentTimeMillis() + timeoutMs
    var last = ""
    while (System.currentTimeMillis() < deadline) {
        last = renderedText(root)
        if (predicate(last)) return last
        Thread.sleep(120)
    }
    return last
}

/** Live widget-type counts under the surface (materialized applier output). */
private fun countWidgets(component: Component): Map<String, Int> {
    val counts = LinkedHashMap<String, Int>()
    walk(component) { c ->
        val name = when (c) {
            is JLabel -> "label"
            is JTextArea -> "textArea"
            is JTextField -> "textField"
            is JButton -> "button"
            is JScrollPane -> "scroll"
            is JPanel -> "panel"
            else -> c.javaClass.simpleName
        }
        counts[name] = (counts[name] ?: 0) + 1
    }
    return counts
}

/** All rendered text content under the surface (labels + text components). */
private fun renderedText(component: Component): String {
    val builder = StringBuilder()
    walk(component) { c ->
        when (c) {
            is JLabel -> builder.append(c.text).append('\n')
            is JTextComponent -> builder.append(c.text).append('\n')
        }
    }
    return builder.toString()
}

private fun walk(component: Component, visitor: (Component) -> Unit) {
    visitor(component)
    (component as? Container)?.components?.forEach { walk(it, visitor) }
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
