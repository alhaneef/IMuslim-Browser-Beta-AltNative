/**
 * AltSwingApplier.kt — the AltNative view runtime for the DESKTOP shell
 * (com.imuslim.alt.desktop).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * This class is the Swing applier for the JSON NativeDOM patch protocol used
 * by the IMuslim AltNative edition. It is an INDEPENDENT implementation
 * written for this edition — it shares the wire protocol (so the same JS-side
 * patch discipline works on Android, desktop and iOS) but shares no code with
 * any other edition's runtime. It materializes REAL Swing components from
 * ViewNode JSON; there is NO JEditorPane, NO HTMLEditorKit, NO HTML rendering
 * of any kind, and no WebView of any brand anywhere in this edition.
 *
 * Wire protocol (JSON array of patches, applied in order):
 *   { op: "setRoot",  node: ViewNode }                       — swap the whole tree
 *   { op: "setProps", path: number[], props: object }        — mutate node props
 *   { op: "replace",  path: number[], node: ViewNode }       — swap one node
 *   { op: "insert",   path: number[], node: ViewNode }       — add a node
 *   { op: "remove",   path: number[] }                       — drop a node
 *   { op: "move",     path: number[], from: number, to: number }
 * Paths address CHILDREN of the node reached by the prefix; "move"'s path
 * addresses the PARENT container directly (identical semantics to the
 * Android AltViewRuntime).
 *
 * ViewNode JSON: { type: "text"|"button"|"input"|"image"|"scroll"|"list"|"view",
 *                  props: {...}, children: [...] }
 *
 * Swing mapping (real widgets, native L&F):
 *   view / list -> JPanel with AltLinearLayout (column/row, weights, gaps)
 *   text        -> JLabel (single line) or non-editable wrapping JTextArea
 *   button      -> JButton
 *   input       -> JTextField / JPasswordField / JTextArea (multiline)
 *   image       -> JLabel + ImageIcon (data: URI or async http(s) fetch)
 *   scroll      -> JScrollPane (exactly one child, enforced honestly)
 *
 * Layout: AltLinearLayout is a small custom LayoutManager that mirrors the
 * Android-edition container semantics (direction, gap, padding, weight flex,
 * match/wrap/px sizes, container gravity) — 1 dp maps to 1 px at density 1.
 *
 * All patch application happens on the EDT in the windowed shell (the caller
 * hops through SwingUtilities.invokeLater); the headless smoke applies
 * inline, which is safe because no window exists there.
 */
package com.imuslim.alt.desktop

import java.awt.Color
import java.awt.Component
import java.awt.Container
import java.awt.Dimension
import java.awt.Font
import java.awt.Insets
import java.awt.Rectangle
import java.awt.event.FocusAdapter
import java.awt.event.FocusEvent
import java.awt.event.MouseAdapter
import java.awt.event.MouseEvent
import java.awt.image.BufferedImage
import java.util.Base64
import javax.imageio.ImageIO
import javax.swing.JButton
import javax.swing.JComponent
import javax.swing.JLabel
import javax.swing.JPanel
import javax.swing.JScrollPane
import javax.swing.JTextArea
import javax.swing.JTextField
import javax.swing.JPasswordField
import javax.swing.Scrollable
import javax.swing.SwingConstants
import javax.swing.SwingWorker
import javax.swing.border.EmptyBorder
import javax.swing.border.LineBorder
import javax.swing.event.DocumentEvent
import javax.swing.event.DocumentListener
import javax.swing.text.AbstractDocument
import javax.swing.text.DocumentFilter

/** One UI event flowing from native widgets back to the JS app. */
data class AltUiEvent(val target: String, val kind: String, val value: String?)

// ======================================================================
// Sizing model (shared by the applier and the layout manager)
// ======================================================================

/** Child sizing along one axis: explicit px, "wrap" or "match". */
class AltSizing private constructor(val px: Int, val mode: Int) {
    companion object {
        const val PX = 0
        const val WRAP = 1
        const val MATCH = 2

        fun ofPx(value: Int) = AltSizing(value, PX)
        val WRAP_SIZE = AltSizing(0, WRAP)
        val MATCH_SIZE = AltSizing(0, MATCH)

        fun parse(value: Any?): AltSizing = when (value) {
            null -> WRAP_SIZE
            "match" -> MATCH_SIZE
            "wrap" -> WRAP_SIZE
            is Number -> ofPx(value.toDouble().toInt().coerceAtLeast(0))
            else -> WRAP_SIZE
        }
    }
}

/** Per-component layout + identity state (children of containers carry it). */
class AltNodeMeta(
    val type: String,
    var width: AltSizing,
    var height: AltSizing,
    var weight: Double,
    var gapBefore: Int,
    var gravity: String?,
) {
    /** Change-event deduplication state for text-bearing widgets. */
    var lastEmitted: String? = null

    /** Placeholder state for input widgets. */
    var placeholder: String? = null
    var placeholderShowing: Boolean = false
}

// ======================================================================
// AltLinearLayout — Android-LinearLayout-like Swing layout
// ======================================================================

/**
 * Column or row container with: per-child px/wrap/match sizing, flex weights
 * (MATCH contributes weight 1.0 along the main axis), per-child gapBefore
 * spacing, container gravity on the cross axis, and wrap-capping so text
 * children never measure wider than the container.
 */
class AltLinearLayout(
    private val row: Boolean,
    private val metaOf: (Component) -> AltNodeMeta?,
) : java.awt.LayoutManager2 {

    private var horizontalGap = 0
    private var verticalGap = 0

    override fun addLayoutComponent(name: String?, comp: Component) {}
    override fun addLayoutComponent(comp: Component, constraints: Any?) {}
    override fun removeLayoutComponent(comp: Component) {}

    override fun preferredLayoutSize(parent: Container): Dimension = measure(parent, Int.MAX_VALUE)

    override fun minimumLayoutSize(parent: Container): Dimension = Dimension(0, 0)

    override fun maximumLayoutSize(parent: Container): Dimension = Dimension(Int.MAX_VALUE, Int.MAX_VALUE)

    override fun getLayoutAlignmentX(target: Container): Float = 0.5f

    override fun getLayoutAlignmentY(target: Container): Float = 0.5f

    override fun invalidateLayout(target: Container) {}

    override fun layoutContainer(parent: Container) {
        val insets = parent.insets
        val innerW = parent.width - insets.left - insets.right
        val innerH = parent.height - insets.top - insets.bottom
        if (innerW <= 0 || innerH <= 0) return
        val children = orderedChildren(parent)
        if (children.isEmpty()) return

        val mainInner = if (row) innerW else innerH
        val crossInner = if (row) innerH else innerW

        // 1. cross sizes (and capped widths for wrap text measurement)
        val cross = IntArray(children.size)
        val flexVal = DoubleArray(children.size)
        for (i in children.indices) {
            val meta = metaOf(children[i])
            val crossSizing = if (row) meta?.height ?: AltSizing.WRAP_SIZE else meta?.width ?: AltSizing.WRAP_SIZE
            cross[i] = when (crossSizing.mode) {
                AltSizing.MATCH -> crossInner
                AltSizing.PX -> crossSizing.px
                else -> crossSizing.capAt(crossInner)
            }
            if (meta != null) {
                flexVal[i] = meta.weight + if (mainSizing(meta) == AltSizing.MATCH_SIZE) 1.0 else 0.0
            }
        }

        // 2. fixed main sizes (wrap heights measured at the assigned width so
        //    wrapped JTextArea text computes its real height)
        val main = IntArray(children.size)
        var fixedTotal = 0
        var gaps = 0
        for (i in children.indices) {
            gaps += if (i > 0) children[i].let { metaOf(it)?.gapBefore ?: 0 } else 0
            val meta = metaOf(children[i])
            val sizing = meta?.let { mainSizing(it) } ?: AltSizing.WRAP_SIZE
            main[i] = when (sizing.mode) {
                AltSizing.PX -> sizing.px
                AltSizing.MATCH -> 0 // flex pass below
                else -> preferredMainAt(children[i], cross[i], mainInner)
            }
            if (flexVal[i] <= 0.0) fixedTotal += main[i]
        }

        // 3. flex distribution
        val weightSum = flexVal.sum()
        if (weightSum > 0.0) {
            val remaining = (mainInner - fixedTotal - gaps).coerceAtLeast(0)
            for (i in children.indices) {
                if (flexVal[i] > 0.0) {
                    main[i] = (remaining * (flexVal[i] / weightSum)).toInt().coerceAtLeast(0)
                }
            }
        }

        // 4. position
        var offset = 0
        for (i in children.indices) {
            val meta = metaOf(children[i])
            if (i > 0) offset += meta?.gapBefore ?: 0
            val crossOffset = when (meta?.gravity) {
                "center" -> (crossInner - cross[i]) / 2
                "centerHorizontal", "centerVertical" -> (crossInner - cross[i]) / 2
                else -> 0
            }.coerceAtLeast(0)
            val bounds = if (row) {
                Rectangle(offset, crossOffset, main[i], cross[i])
            } else {
                Rectangle(crossOffset, offset, cross[i], main[i])
            }
            children[i].bounds = bounds
            offset += main[i]
        }
    }

    private fun orderedChildren(parent: Container): List<Component> =
        (0 until parent.componentCount).map { parent.getComponent(it) }

    private fun mainSizing(meta: AltNodeMeta): AltSizing =
        if (row) meta.width else meta.height

    private fun AltSizing.capAt(value: Int): Int = if (mode == AltSizing.WRAP) {
        px.coerceAtMost(value)
    } else px

    /** Main-axis preferred size of a child, measured at the given cross size. */
    private fun preferredMainAt(child: Component, cross: Int, innerMain: Int): Int {
        if (child is JTextArea) {
            // Give the area its target width first so line wrapping yields the
            // true height instead of the pathological width-0 measurement.
            val previous = child.size
            child.setSize(cross, if (previous.height > 0) previous.height else 40)
            val height = child.preferredSize.height
            child.size = previous
            return height
        }
        var preferred = child.preferredSize
        if (row) {
            val width = preferred.width.coerceAtMost(innerMain)
            preferred = Dimension(width, preferred.height)
        }
        return if (row) preferred.width else preferred.height
    }

    /** Coarse estimate used before the first real layout pass. */
    private fun measure(parent: Container, crossCap: Int): Dimension {
        val children = orderedChildren(parent)
        var mainTotal = 0
        var gaps = 0
        var crossMax = 0
        for (i in children.indices) {
            if (i > 0) gaps += children[i].let { metaOf(it)?.gapBefore ?: 0 }
            val preferred = children[i].preferredSize
            mainTotal += if (row) preferred.width else preferred.height
            val cross = if (row) preferred.height else preferred.width
            if (cross > crossMax) crossMax = cross
        }
        val insets = parent.insets
        val main = mainTotal + gaps + (if (row) insets.left + insets.right else insets.top + insets.bottom)
        val cross = crossMax.coerceAtMost(if (crossCap == Int.MAX_VALUE) crossMax else crossCap) +
            (if (row) insets.top + insets.bottom else insets.left + insets.right)
        return if (row) Dimension(main, cross) else Dimension(cross, main)
    }
}

// ======================================================================
// Scrollable body wrapper (scroll -> JScrollPane contract)
// ======================================================================

/** Tracks the viewport width (match-width content) and scrolls vertically. */
internal class AltScrollableBody(inner: JComponent) : JPanel(java.awt.BorderLayout()), Scrollable {
    init {
        add(inner, java.awt.BorderLayout.CENTER)
        isOpaque = false
    }

    override fun getPreferredScrollableViewportSize(): Dimension = preferredSize

    override fun getScrollableUnitIncrement(visibleRect: Rectangle, orientation: Int, direction: Int): Int = 24

    override fun getScrollableBlockIncrement(visibleRect: Rectangle, orientation: Int, direction: Int): Int = 96

    override fun getScrollableTracksViewportWidth(): Boolean = true

    override fun getScrollableTracksViewportHeight(): Boolean = false
}

// ======================================================================
// The applier
// ======================================================================

class AltSwingApplier(
    private val surface: JPanel,
    private val sink: (AltUiEvent) -> Unit,
) {

    /** Layout metadata per materialized component. */
    private val metaByComponent = HashMap<Component, AltNodeMeta>()

    /** Components whose testID listeners are already wired (re-materialize safe). */
    private val wiredTargets = HashMap<Any, String>()

    // ------------------------------------------------------------------
    // Patch entry point
    // ------------------------------------------------------------------

    /** Parse and apply a JSON patch array (throws honestly on malformed input). */
    fun applyPatches(json: String) {
        val patches = AltJson.parseArray(json)
        for (raw in patches) {
            val patch = AltJson.asMap(raw)
            if (patch == null) {
                System.err.println("AltSwingApplier: patch entry is not an object — skipped")
                continue
            }
            // ENGINE-THREAD SURVIVAL LAW: a malformed or stale patch is logged
            // and skipped — it must NEVER kill the engine thread (a dead
            // thread would freeze the whole shell; the next setRoot or
            // insert re-establishes the tree).
            try {
                when (val op = AltJson.asString(patch["op"])) {
                    "setRoot" -> opSetRoot(patch)
                    "setProps" -> opSetProps(patch)
                    "replace" -> opReplace(patch)
                    "insert" -> opInsert(patch)
                    "remove" -> opRemove(patch)
                    "move" -> opMove(patch)
                    else -> System.err.println("AltSwingApplier: unknown patch op \"$op\" — skipped")
                }
            } catch (e: Exception) {
                System.err.println("AltSwingApplier: op \"${AltJson.asString(patch["op"])}\" skipped: ${e.message}")
            }
        }
        surface.revalidate()
        surface.repaint()
    }

    /** Count of live materialized components (diagnostics/tests). */
    fun materializedCount(): Int = metaByComponent.size

    // ------------------------------------------------------------------
    // Ops
    // ------------------------------------------------------------------

    private fun opSetRoot(patch: Map<String, Any?>) {
        surface.removeAll()
        unregisterTree(surface.components.firstOrNull())
        metaByComponent.clear()
        val nodeJson = AltJson.asMap(patch["node"])
            ?: throw IllegalArgumentException("AltSwingApplier: setRoot requires a node")
        val fresh = materialize(nodeJson)
        surface.add(fresh, java.awt.BorderLayout.CENTER)
        surface.revalidate()
        surface.repaint()
    }

    private fun opSetProps(patch: Map<String, Any?>) {
        val view = componentAtPath(pathOf(patch))
        val widget = view as? JComponent
            ?: throw IllegalStateException("AltSwingApplier: setProps addressed a non-widget node")
        applyProps(widget, propsOf(patch))
        widget.revalidate()
        widget.repaint()
    }

    private fun opReplace(patch: Map<String, Any?>) {
        val childPath = pathOf(patch)
        require(childPath.isNotEmpty()) { "AltSwingApplier: parent of the root is not addressable" }
        val parent = logicalContainer(containerAt(childPath.dropLast(1)))
        val index = childPath.last()
        if (index < 0 || index >= parent.componentCount) {
            // Bounds-tolerance law: the engine thread must NEVER crash on a
            // malformed/stale patch — log honestly and skip (a following
            // setRoot or insert re-establishes the tree).
            System.err.println("AltSwingApplier: replace index $index out of bounds (parent has ${parent.componentCount}) — skipped")
            return
        }
        unregisterTree(parent.getComponent(index))
        parent.remove(index)
        val fresh = materialize(AltJson.asMap(patch["node"])
            ?: throw IllegalArgumentException("AltSwingApplier: replace requires a node"))
        parent.add(fresh, index)
        parent.revalidate()
        parent.repaint()
    }

    private fun opInsert(patch: Map<String, Any?>) {
        val childPath = pathOf(patch)
        require(childPath.isNotEmpty()) { "AltSwingApplier: parent of the root is not addressable" }
        val parent = logicalContainer(containerAt(childPath.dropLast(1)))
        val index = childPath.last()
        if (index < 0 || index > parent.componentCount) {
            System.err.println("AltSwingApplier: insert index $index out of bounds — skipped"); return
        }
        val fresh = materialize(AltJson.asMap(patch["node"])
            ?: throw IllegalArgumentException("AltSwingApplier: insert requires a node"))
        parent.add(fresh, index)
        parent.revalidate()
        parent.repaint()
    }

    private fun opRemove(patch: Map<String, Any?>) {
        val childPath = pathOf(patch)
        require(childPath.isNotEmpty()) { "AltSwingApplier: parent of the root is not addressable" }
        val parent = logicalContainer(containerAt(childPath.dropLast(1)))
        val index = childPath.last()
        if (index < 0 || index >= parent.componentCount) {
            System.err.println("AltSwingApplier: remove index $index out of bounds — skipped"); return
        }
        unregisterTree(parent.getComponent(index))
        parent.remove(index)
        parent.revalidate()
        parent.repaint()
    }

    private fun opMove(patch: Map<String, Any?>) {
        val parentPath = pathOf(patch)
        val parent = containerAt(parentPath)
        val from = AltJson.asInt(patch["from"], -1)
        val to = AltJson.asInt(patch["to"], -1)
        if (from < 0 || from >= parent.componentCount) {
            System.err.println("AltSwingApplier: move: no child at $from — skipped"); return
        }
        if (to < 0 || to >= parent.componentCount) {
            System.err.println("AltSwingApplier: move: target $to out of bounds — skipped"); return
        }
        val child = parent.getComponent(from)
        parent.remove(from)
        parent.add(child, to)
        parent.revalidate()
        parent.repaint()
    }

    // ------------------------------------------------------------------
    // Path addressing (identical semantics to the Android runtime)
    // ------------------------------------------------------------------

    private fun pathOf(patch: Map<String, Any?>): List<Int> {
        val raw = AltJson.asList(patch["path"])
            ?: throw IllegalArgumentException("AltSwingApplier: patch requires a path array")
        return raw.map { AltJson.asInt(it, -1) }
    }

    private fun componentAtPath(path: List<Int>): Component {
        var node: Component = surface.components.firstOrNull()
            ?: throw IllegalStateException("AltSwingApplier: path addressed before setRoot")
        for ((depth, idx) in path.withIndex()) {
            node = node as? Container
                ?: throw IllegalStateException("AltSwingApplier: node at depth $depth is not a container")
            val children = logicalChildren(node)
            if (idx < 0 || idx >= children.size) {
                throw IllegalStateException("AltSwingApplier: child index $idx out of bounds at depth $depth")
            }
            node = children[idx]
        }
        return node
    }

    private fun containerAt(path: List<Int>): Container {
        val node = if (path.isEmpty()) {
            surface.components.firstOrNull()
                ?: throw IllegalStateException("AltSwingApplier: containerAt(root) before setRoot")
        } else {
            componentAtPath(path)
        }
        val asContainer = node as? Container
            ?: throw IllegalStateException("AltSwingApplier: expected a container at path $path")
        return logicalContainer(asContainer)
    }

    /**
     * LOGICAL children: the components a patch path addresses. A JScrollPane
     * materializes as [JViewport, scrollbars...] in raw AWT terms, but the JS
     * tree addresses the scroll's single content child — so traversal descends
     * through the AltScrollableBody. Everywhere the applier indexes children it
     * must use this accessor, never raw getComponent, or the paths diverge.
     */
    private fun logicalChildren(node: Container): List<Component> = when (node) {
        is JScrollPane -> {
            val body = node.viewport.view as? AltScrollableBody
            if (body != null) (0 until body.componentCount).map(body::getComponent) else emptyList()
        }
        else -> (0 until node.componentCount).map(node::getComponent)
    }

    /** The container a patch path should MUTATE for the resolved node. */
    private fun logicalContainer(node: Container): Container = when (node) {
        is JScrollPane -> node.viewport.view as? AltScrollableBody
            ?: throw IllegalStateException("AltSwingApplier: scroll body missing")
        else -> node
    }

    private fun propsOf(patch: Map<String, Any?>): Map<String, Any?> =
        AltJson.asMap(patch["props"]) ?: emptyMap()

    // ------------------------------------------------------------------
    // Materialization (ViewNode JSON -> real Swing components)
    // ------------------------------------------------------------------

    private fun metaOf(component: Component): AltNodeMeta? = metaByComponent[component]

    private fun unregisterTree(component: Component?) {
        if (component == null) return
        metaByComponent.remove(component)
        if (component is Container) {
            for (child in component.components) unregisterTree(child)
        }
    }

    private fun materialize(nodeJson: Map<String, Any?>): JComponent {
        val type = AltJson.asString(nodeJson["type"])
            ?: throw IllegalArgumentException("AltSwingApplier: node missing type")
        val props = AltJson.asMap(nodeJson["props"]) ?: emptyMap()
        val children = AltJson.asList(nodeJson["children"]) ?: emptyList()

        val component: JComponent = when (type) {
            "text" -> buildText(props)
            "button" -> buildButton(props)
            "input" -> buildInput(props)
            "image" -> buildImage(props)
            "scroll" -> buildScroll(children, props)
            "list", "view" -> buildContainer(children, props)
            else -> throw IllegalArgumentException("AltSwingApplier: unknown node type \"$type\"")
        }

        metaByComponent[component] = AltNodeMeta(
            type = type,
            width = AltSizing.parse(props["width"]),
            height = AltSizing.parse(props["height"]),
            weight = AltJson.asDouble(props["weight"], 0.0).coerceAtLeast(0.0),
            gapBefore = 0,
            gravity = AltJson.asString(props["gravity"]),
        )
        applyProps(component, props)
        return component
    }

    private fun buildContainer(children: List<Any?>, props: Map<String, Any?>): JPanel {
        val panel = JPanel()
        val row = (AltJson.asString(props["direction"]) ?: "column") == "row"
        panel.layout = AltLinearLayout(row, ::metaOf)
        panel.isOpaque = true
        val gap = AltJson.asDouble(props["gap"], 0.0).coerceAtLeast(0.0).toInt()
        children.forEachIndexed { index, childJson ->
            val childMeta = AltJson.asMap(childJson)
                ?: throw IllegalArgumentException("AltSwingApplier: container child is not an object")
            val child = materialize(childMeta)
            metaByComponent[child]?.gapBefore = if (index == 0) 0 else gap
            panel.add(child)
        }
        return panel
    }

    private fun buildScroll(children: List<Any?>, @Suppress("UNUSED_PARAMETER") props: Map<String, Any?>): JScrollPane {
        if (children.size != 1) {
            throw IllegalArgumentException(
                "AltSwingApplier: \"scroll\" nodes must carry exactly one child view (got ${children.size})"
            )
        }
        val child = materialize(AltJson.asMap(children[0])
            ?: throw IllegalArgumentException("AltSwingApplier: scroll child is not an object"))
        val pane = JScrollPane(AltScrollableBody(child))
        pane.border = null
        pane.verticalScrollBarPolicy = JScrollPane.VERTICAL_SCROLLBAR_AS_NEEDED
        pane.horizontalScrollBarPolicy = JScrollPane.HORIZONTAL_SCROLLBAR_NEVER
        pane.isOpaque = true
        return pane
    }

    private fun buildText(props: Map<String, Any?>): JComponent {
        val text = AltJson.asString(props["text"]) ?: ""
        val maxLines = AltJson.asInt(props["maxLines"], -1)
        val needsWrap = text.contains('\n') || (maxLines > 1) || text.length > 80
        return if (needsWrap) {
            val area = AltWrappedTextArea()
            area.text = text
            area.isEditable = false
            area.isFocusable = false
            area.lineWrap = true
            area.wrapStyleWord = true
            area.isOpaque = false
            area.disabledTextColor = area.foreground
            if (maxLines > 0) area.rows = maxLines
            area
        } else {
            val label = JLabel(text)
            label.verticalAlignment = SwingConstants.TOP
            label
        }
    }

    private fun buildButton(props: Map<String, Any?>): JButton {
        val button = JButton(AltJson.asString(props["text"]) ?: "")
        button.isFocusPainted = false
        return button
    }

    private fun buildInput(props: Map<String, Any?>): JComponent {
        val inputType = AltJson.asString(props["inputType"]) ?: "text"
        return when {
            AltJson.asBoolean(props["multiline"], false) -> AltEditableTextArea()
            inputType == "password" -> JPasswordField()
            else -> JTextField().also { field ->
                if (inputType == "number") installNumericFilter(field)
            }
        }
    }

    private fun buildImage(props: Map<String, Any?>): JLabel {
        val label = JLabel()
        label.verticalAlignment = SwingConstants.TOP
        when (val src = AltJson.asString(props["src"])) {
            null, "" -> {}
            else -> {
                if (src.startsWith("data:")) {
                    val comma = src.indexOf(',')
                    if (comma > 0) {
                        try {
                            val bytes = Base64.getDecoder().decode(src.substring(comma + 1))
                            val image = ImageIO.read(java.io.ByteArrayInputStream(bytes))
                            if (image != null) label.icon = javax.swing.ImageIcon(image)
                        } catch (e: Exception) {
                            label.text = "[image]"
                        }
                    }
                } else if (src.startsWith("http://") || src.startsWith("https://")) {
                    fetchImageAsync(label, src)
                } else {
                    label.text = "[image]"
                }
            }
        }
        return label
    }

    private fun fetchImageAsync(label: JLabel, url: String) {
        object : SwingWorker<BufferedImage?, Void>() {
            override fun doInBackground(): BufferedImage? = try {
                val connection = java.net.URI(url).toURL().openConnection()
                connection.connectTimeout = 10_000
                connection.readTimeout = 10_000
                ImageIO.read(connection.getInputStream())
            } catch (e: Exception) {
                null
            }

            override fun done() {
                val image = try { get() } catch (e: Exception) { null }
                if (image != null) label.icon = javax.swing.ImageIcon(image)
            }
        }.execute()
    }

    // ------------------------------------------------------------------
    // Props
    // ------------------------------------------------------------------

    private fun colorOf(hex: String): Color? = try {
        Color.decode(hex)
    } catch (_: Exception) {
        null
    }

    private fun applyProps(view: JComponent, props: Map<String, Any?>) {
        val meta = metaByComponent[view]

        // ---- layout size (meta is the single source of truth) ----
        if (meta != null) {
            if (props.containsKey("width")) meta.width = AltSizing.parse(props["width"])
            if (props.containsKey("height")) meta.height = AltSizing.parse(props["height"])
            if (props.containsKey("weight")) meta.weight = AltJson.asDouble(props["weight"], 0.0).coerceAtLeast(0.0)
            if (props.containsKey("gravity")) meta.gravity = AltJson.asString(props["gravity"])
        }

        // ---- container direction ----
        val layout = (view as? JPanel)?.layout as? AltLinearLayout
        if (layout != null && props.containsKey("direction")) {
            // AltLinearLayout's axis is fixed at construction; direction changes
            // are honored by rebuilding the layout manager in place.
            view.layout = AltLinearLayout(AltJson.asString(props["direction"]) == "row", ::metaOf)
        }

        // ---- spacing (padding) ----
        val padding = AltJson.asDouble(props["padding"], -1.0)
        if (padding >= 0) {
            val p = padding.toInt().coerceAtLeast(0)
            view.border = EmptyBorder(p, p, p, p)
        }

        // ---- surface: background / border ----
        val background = AltJson.asString(props["background"])
        val borderWidth = AltJson.asDouble(props["borderWidth"], -1.0)
        val borderColor = AltJson.asString(props["borderColor"])
        if (!background.isNullOrEmpty()) {
            colorOf(background)?.let { view.background = it }
            view.isOpaque = true
        }
        if (borderWidth >= 0) {
            val color = borderColor?.let { colorOf(it) } ?: view.foreground
            view.border = LineBorder(color ?: Color.GRAY, borderWidth.toInt().coerceAtLeast(1))
        }

        // ---- text-bearing widgets ----
        when (view) {
            is JTextArea -> {
                AltJson.asString(props["text"])?.let { text ->
                    if (view.text != text) view.text = text
                }
                AltJson.asString(props["color"])?.let { colorOf(it)?.let { c -> view.foreground = c } }
                applyFont(view, props)
                if (view is AltEditableTextArea) wireTextEvents(view, props, emitSubmit = false)
            }
            is JTextField -> {
                AltJson.asString(props["text"])?.let { text ->
                    if (view.text != text) view.text = text
                }
                AltJson.asString(props["color"])?.let { colorOf(it)?.let { c -> view.foreground = c } }
                applyFont(view, props)
                wireTextEvents(view, props, emitSubmit = true)
            }
            is JLabel -> {
                AltJson.asString(props["text"])?.let { text -> view.text = text }
                AltJson.asString(props["color"])?.let { colorOf(it)?.let { c -> view.foreground = c } }
                applyFont(view, props)
                when (AltJson.asString(props["textAlign"])) {
                    "center" -> view.horizontalAlignment = SwingConstants.CENTER
                    "end" -> view.horizontalAlignment = SwingConstants.RIGHT
                    "start" -> view.horizontalAlignment = SwingConstants.LEFT
                }
            }
            is JButton -> {
                AltJson.asString(props["text"])?.let { text -> view.text = text }
                AltJson.asString(props["color"])?.let { colorOf(it)?.let { c -> view.foreground = c } }
                applyFont(view, props)
            }
        }

        // ---- identity + events ----
        val target = AltJson.asString(props["testID"])
        if (!target.isNullOrEmpty()) {
            view.putClientProperty("altTestID", target)
            wireEvents(view, target)
        }
    }

    private fun applyFont(view: JComponent, props: Map<String, Any?>) {
        val fontSize = AltJson.asDouble(props["fontSize"], -1.0)
        val bold = AltJson.asString(props["fontWeight"]) == "bold"
        if (fontSize >= 0 || bold) {
            val base = view.font
            val style = if (bold) Font.BOLD else base.style
            val size = if (fontSize >= 0) fontSize.toFloat() else base.size2D
            view.font = base.deriveFont(style, size)
        }
    }

    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    private fun wireEvents(view: JComponent, target: String) {
        if (wiredTargets[view] == target) return
        wiredTargets[view] = target

        if (view is JButton) {
            view.addActionListener { sink(AltUiEvent(target, "press", null)) }
        } else if (view is JTextField) {
            view.addActionListener {
                val value = if (view is JPasswordField) String(view.password ?: CharArray(0)) else view.text
                sink(AltUiEvent(target, "submit", value))
            }
            view.addFocusListener(object : FocusAdapter() {
                override fun focusGained(e: FocusEvent?) {
                    sink(AltUiEvent(target, "focus", null))
                }

                override fun focusLost(e: FocusEvent?) {
                    sink(AltUiEvent(target, "blur", null))
                }
            })
        } else {
            // Plain components with a testID are tappable targets (text rows,
            // containers acting as list rows).
            view.addMouseListener(object : MouseAdapter() {
                override fun mousePressed(e: MouseEvent?) {
                    sink(AltUiEvent(target, "press", null))
                }
            })
        }
    }

    /** change/submit/focus/blur wiring with placeholder handling. */
    private fun wireTextEvents(view: JComponent, props: Map<String, Any?>, emitSubmit: Boolean) {
        val target = AltJson.asString(props["testID"]) ?: return
        val meta = metaByComponent[view] ?: return
        val placeholder = AltJson.asString(props["placeholder"])
        if (!placeholder.isNullOrEmpty() && meta.placeholder != placeholder) {
            meta.placeholder = placeholder
            installPlaceholder(view, meta, placeholder)
        }
        if (wiredTargets["doc:$view"] == target) return
        wiredTargets["doc:$view"] = target

        val document = when (view) {
            is JTextArea -> view.document
            is JTextField -> view.document
            else -> null
        }
        document?.addDocumentListener(object : DocumentListener {
            private fun changed() {
                val text = when (view) {
                    is JTextArea -> view.text
                    is JTextField -> view.text
                    else -> ""
                }
                if (meta.placeholderShowing) return
                if (text != meta.lastEmitted) {
                    meta.lastEmitted = text
                    sink(AltUiEvent(target, "change", text))
                }
            }

            override fun insertUpdate(e: DocumentEvent?) = changed()
            override fun removeUpdate(e: DocumentEvent?) = changed()
            override fun changedUpdate(e: DocumentEvent?) = changed()
        })

        if (emitSubmit && view is JTextField) {
            view.addActionListener { sink(AltUiEvent(target, "submit", view.text)) }
        }
        view.addFocusListener(object : FocusAdapter() {
            override fun focusGained(e: FocusEvent?) {
                sink(AltUiEvent(target, "focus", null))
            }

            override fun focusLost(e: FocusEvent?) {
                sink(AltUiEvent(target, "blur", null))
            }
        })
    }

    /**
     * Swing has no native placeholder; this installs the honest lightweight
     * pattern: the placeholder is rendered as gray text while the field is
     * empty and unfocused, change events never fire for it, and focus clears
     * it. (The JS bundle's value model stays authoritative.)
     */
    private fun installPlaceholder(view: JComponent, meta: AltNodeMeta, placeholder: String) {
        val gray = Color(0x9A, 0x93, 0x86)
        val normalForeground = view.foreground
        if (view is JTextField) {
            if (view.text.isEmpty()) {
                meta.placeholderShowing = true
                view.text = placeholder
                view.foreground = gray
            }
            view.addFocusListener(object : FocusAdapter() {
                override fun focusGained(e: FocusEvent?) {
                    if (meta.placeholderShowing) {
                        meta.placeholderShowing = false
                        view.text = ""
                        view.foreground = normalForeground
                    }
                }

                override fun focusLost(e: FocusEvent?) {
                    if (view.text.isEmpty()) {
                        meta.placeholderShowing = true
                        view.text = placeholder
                        view.foreground = gray
                    }
                }
            })
        }
    }

    private fun installNumericFilter(field: JTextField) {
        (field.document as? AbstractDocument)?.documentFilter = object : DocumentFilter() {
            override fun insertString(fb: DocumentFilter.FilterBypass, offset: Int, string: String?, attr: javax.swing.text.AttributeSet?) {
                if (string.isNullOrBlank() || string.all { it.isDigit() || it == '.' || it == '-' || it == '+' }) {
                    super.insertString(fb, offset, string, attr)
                }
            }

            override fun replace(fb: DocumentFilter.FilterBypass, offset: Int, length: Int, text: String?, attrs: javax.swing.text.AttributeSet?) {
                if (text.isNullOrBlank() || text.all { it.isDigit() || it == '.' || it == '-' || it == '+' }) {
                    super.replace(fb, offset, length, text, attrs)
                }
            }
        }
    }
}

/** Non-editable wrapping text area (long text, Arabic ayat). */
internal class AltWrappedTextArea : JTextArea() {
    init {
        isEditable = false
        lineWrap = true
        wrapStyleWord = true
    }
}

/** Editable wrapping text area (multiline input). */
internal class AltEditableTextArea : JTextArea() {
    init {
        lineWrap = true
        wrapStyleWord = true
    }
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
