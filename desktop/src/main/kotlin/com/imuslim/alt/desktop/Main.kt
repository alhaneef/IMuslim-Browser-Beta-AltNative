/**
 * Main.kt — entry point and native browser chrome of the IMuslim
 * Browser AltNative desktop shell (package com.imuslim.alt.desktop; Gradle mainClass com.imuslim.alt.desktop.MainKt).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Boot order (every step honest, no mock fallback, no WebView anywhere):
 *   1. INTEGRITY GATE   re-hash every staged resource against
 *                       resources/integrity-manifest.json; on ANY mismatch
 *                       show the honest failure pane and do not start.
 *   2. DESCRIPTOR       alt/app.json supplies the deny-by-default capability
 *                       allowlist ("network", "storage", "events").
 *   3. NATIVE LIB       load libaltquickjs-desktop (upstream QuickJS + this
 *                       edition's JNI host); failure is another honest
 *                       failure pane — never a substitute engine.
 *   4. VM               AltJsEngine opens QuickJS, installs the birrHost glue,
 *                       evaluates birr-engine.js then alt-app.js (the SAME
 *                       bundles the Android APK carries), and boots the app
 *                       with AltApp.mount(birrHost).
 *   5. RENDERER         patches flow to AltSwingApplier (real Swing widgets)
 *                       on the EDT; UI events flow back through
 *                       AltApp.onEvent(json).
 *   6. NAVIGATION       the address bar drives AltApp.navigate(url) — the
 *                       browser contract, not decoration.
 */
package com.imuslim.alt.desktop

import java.awt.BorderLayout
import java.awt.Color
import java.awt.Dimension
import java.awt.Font
import java.awt.event.WindowAdapter
import java.awt.event.WindowEvent
import javax.swing.BorderFactory
import javax.swing.BoxLayout
import javax.swing.JButton
import javax.swing.JComponent
import javax.swing.JFrame
import javax.swing.JLabel
import javax.swing.JPanel
import javax.swing.JScrollPane
import javax.swing.JTextArea
import javax.swing.JTextField
import javax.swing.SwingUtilities
import javax.swing.UIManager
import javax.swing.WindowConstants
import kotlin.system.exitProcess

fun main() {
    try {
        UIManager.setLookAndFeel(UIManager.getSystemLookAndFeelClassName())
    } catch (_: Exception) {
        // The default L&F is honest and native enough; never fatal.
    }
    SwingUtilities.invokeLater { AltDesktopWindow().boot() }
}

private class AltDesktopWindow {

    private lateinit var engine: AltJsEngine
    private val rendererHost: JPanel = JPanel(BorderLayout())
    private val cardPanel: JPanel = JPanel(java.awt.CardLayout())
    private val addressField: JTextField = JTextField()
    private val frame: JFrame = JFrame("IMuslim Browser — AltNative")

    private val applier: AltSwingApplier = AltSwingApplier(rendererHost) { event ->
        // Called on the EDT (the patch sink hops below); route events back to JS.
        if (mounted) engine.postUiEvent(event.target, event.kind, event.value)
    }

    @Volatile
    private var mounted = false

    fun boot() {
        frame.defaultCloseOperation = WindowConstants.DO_NOTHING_ON_CLOSE
        frame.addWindowListener(object : WindowAdapter() {
            override fun windowClosing(e: WindowEvent?) {
                if (::engine.isInitialized) {
                    engine.requestShutdown()
                    engine.joinEngine(2000)
                    engine.closeExecutors()
                }
                frame.dispose()
                exitProcess(0)
            }
        })

        // ---- browser chrome: address bar (real native Swing) ----
        val goButton = JButton("Go")
        goButton.addActionListener { navigateFromAddressBar() }
        addressField.toolTipText = "Enter an https:// address and press Enter"
        addressField.addActionListener { navigateFromAddressBar() }
        val toolbar = JPanel(BorderLayout(6, 0))
        toolbar.border = BorderFactory.createEmptyBorder(6, 8, 6, 8)
        toolbar.add(addressField, BorderLayout.CENTER)
        toolbar.add(goButton, BorderLayout.EAST)

        rendererHost.background = Color.WHITE
        cardPanel.add(rendererHost, "renderer")
        cardPanel.add(failurePane("Starting...", listOf("")), "failure")

        frame.layout = BorderLayout()
        frame.add(toolbar, BorderLayout.NORTH)
        frame.add(cardPanel, BorderLayout.CENTER)
        frame.size = Dimension(1120, 760)
        frame.setLocationRelativeTo(null)

        // ---- 1. integrity gate (staged engine bundle + real corpora) ----
        val integrityFailure = AltIntegrityGate.verify()
        if (integrityFailure != null) {
            showFailure(
                "Integrity gate failed",
                listOf(
                    "The staged runtime assets do not match integrity-manifest.json.",
                    "IMuslim Browser refuses to run on tampered or missing assets. Details:",
                    integrityFailure,
                ),
            )
            frame.isVisible = true
            return
        }
        println("[alt] integrity gate passed (${AltIntegrityGate.verifiedEntryCount()} entries re-hashed)")

        // ---- 2. bundle descriptor (deny-by-default capabilities) ----
        val descriptorJson = AltIntegrityGate.verifiedText("alt/app.json")
        if (descriptorJson == null) {
            showFailure("Bundle descriptor missing", listOf("alt/app.json is not part of the verified build."))
            frame.isVisible = true
            return
        }
        val capabilities = try {
            (AltJson.asList(AltJson.parseObject(descriptorJson)["capabilities"]) ?: emptyList())
                .mapNotNull { AltJson.asString(it) }
                .toSet()
        } catch (e: Exception) {
            showFailure("Bundle descriptor invalid", listOf("alt/app.json: ${e.message}"))
            frame.isVisible = true
            return
        }

        // ---- 3. native QuickJS library ----
        val nativePath = try {
            AltNativeLoader.load()
        } catch (e: Throwable) {
            showFailure(
                "Native engine host unavailable",
                listOf(
                    "libaltquickjs-desktop (upstream QuickJS + the AltNative JNI host) could not be loaded.",
                    "IMuslim Browser renders with Swing and scripts with QuickJS only —",
                    "there is no WebView fallback in the AltNative edition. Details:",
                    e.message ?: e.javaClass.name,
                ),
            )
            frame.isVisible = true
            return
        }
        println("[alt] native engine host: $nativePath")

        // ---- 4. bundles (engine + app) straight from the verified resources ----
        val engineBundle = AltIntegrityGate.verified("birr-engine.js")
        if (engineBundle == null) {
            showFailure("Engine bundle missing", listOf("resources/birr-engine.js is not present in this build."))
            frame.isVisible = true
            return
        }
        val appBundle = AltIntegrityGate.verified("alt-app.js")
        if (appBundle == null) {
            showFailure("App bundle missing", listOf("resources/alt-app.js is not present in this build."))
            frame.isVisible = true
            return
        }

        engine = AltJsEngine(
            capabilities = capabilities,
            patchSink = { json -> SwingUtilities.invokeLater { applier.applyPatches(json) } },
            hostEventSink = { name, payload -> onHostEvent(name, payload) },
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
        if (engine.bootError != null) {
            showFailure("Engine boot failed", listOf(engine.bootError ?: "unknown boot error"))
            frame.isVisible = true
            return
        }

        showRendererCard()
        frame.isVisible = true

        // ---- 5. mount ----
        engine.enqueueMount()
    }

    // ---- renderer card / honest failure panes ----

    private fun showRendererCard() {
        (cardPanel.layout as java.awt.CardLayout).show(cardPanel, "renderer")
    }

    private fun failurePane(title: String, lines: List<String>): JComponent {
        val pane = JPanel()
        pane.layout = BoxLayout(pane, BoxLayout.Y_AXIS)
        pane.background = Color.WHITE
        pane.border = BorderFactory.createEmptyBorder(24, 24, 24, 24)

        val title1 = JLabel(title)
        title1.font = Font(Font.DIALOG, Font.BOLD, 20)
        title1.alignmentX = JComponent.LEFT_ALIGNMENT
        pane.add(title1)
        pane.add(javax.swing.Box.createVerticalStrut(12))
        for (line in lines) {
            val label = JTextArea(line)
            label.isEditable = false
            label.isFocusable = false
            label.lineWrap = true
            label.wrapStyleWord = true
            label.isOpaque = false
            label.font = Font(Font.DIALOG, Font.PLAIN, 13)
            label.alignmentX = JComponent.LEFT_ALIGNMENT
            pane.add(label)
        }
        return pane
    }

    private fun showFailure(title: String, lines: List<String>) {
        val pane = JScrollPane(failurePane(title, lines))
        cardPanel.add(pane, "failure")
        (cardPanel.layout as java.awt.CardLayout).show(cardPanel, "failure")
        frame.title = "IMuslim Browser — AltNative ($title)"
        addressField.isEnabled = false
    }

    // ---- navigation + host events ----

    private fun navigateFromAddressBar() {
        if (!::engine.isInitialized || !mounted) return
        var url = addressField.text.trim()
        if (url.isEmpty()) return
        if (!url.startsWith("http://") && !url.startsWith("https://")) {
            url = "https://$url"
        }
        println("[alt] navigate: $url")
        engine.enqueueNavigate(url)
    }

    private fun onHostEvent(name: String, payloadJson: String?) {
        when (name) {
            "alt.mounted" -> {
                mounted = true
                showRendererCard()
                frame.title = "IMuslim Browser — AltNative"
                println("[alt] app mounted (AltApp.mount(birrHost))")
            }
            "alt.mount-failed" -> {
                val reason = payloadJson ?: "{}"
                showFailure(
                    "App bundle failed to mount",
                    listOf(
                        "AltApp.mount(birrHost) did not complete. Payload:",
                        reason,
                        "Failures are reported honestly here and never masked with substitute UI.",
                    ),
                )
            }
            else -> println("[alt] host event: $name ${payloadJson ?: ""}")
        }
    }
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
