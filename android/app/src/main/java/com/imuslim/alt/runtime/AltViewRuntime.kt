/**
 * AltViewRuntime.kt — the AltNative view runtime (com.imuslim.alt).
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * This class is the Kotlin applier for the JSON NativeDOM patch protocol used
 * by the IMuslim AltNative edition. It is an INDEPENDENT implementation
 * written for this edition — it shares the wire protocol (so the same JS-side
 * patch discipline works) but shares no code with any other edition's runtime.
 * It materializes REAL Android views from ViewNode JSON; no WebView, no
 * android.webkit, no HTML rendering surface exists anywhere in this edition.
 *
 * Wire protocol (JSON array of patches, applied in order):
 *   { op: "setRoot",  node: ViewNode }                       — swap the whole tree
 *   { op: "setProps", path: number[], props: object }        — mutate node props
 *   { op: "replace",  path: number[], node: ViewNode }       — swap one node
 *   { op: "insert",   path: number[], node: ViewNode }       — add a node
 *   { op: "remove",   path: number[] }                       — drop a node
 *   { op: "move",     path: number[], from: number, to: number }
 * Paths address CHILDREN of the node reached by the prefix; "move"'s path
 * addresses the PARENT container directly.
 *
 * ViewNode JSON: { type: "text"|"button"|"input"|"image"|"scroll"|"list"|"view",
 *                  props: {...}, children: [...] }
 *
 * Container model: "list"/"view" materialize vertical LinearLayouts
 * ("direction": "row" makes them horizontal); "scroll" is a ScrollView whose
 * JSON must carry exactly ONE child (a "view") — the applier enforces this
 * honestly rather than silently overlapping children (ScrollView is a
 * FrameLayout subclass). "gap" is implemented with per-child margins computed
 * at materialization time, so no divider shim is involved.
 *
 * STATUS (Amanah/honesty): compiled through the gradle build in this repo;
 * runtime behavior on real hardware must be confirmed on a device before any
 * on-device claim is made (see FEATURES.md).
 */

package com.imuslim.alt.runtime

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject

/** One UI event flowing from native views back to the JS app. */
data class AltUiEvent(val target: String, val kind: String, val value: String?)

class AltViewRuntime(
    private val context: Context,
    private val surface: ViewGroup,
    private val sink: (AltUiEvent) -> Unit,
) {

    /** Views whose testID already has listeners wired (re-materialization safe). */
    private val wiredTargets = HashMap<View, String>()

    /** Children requesting a LinearLayout "weight" from their JSON props. */
    private val layoutWeights = HashMap<View, Double>()

    // ------------------------------------------------------------------
    // Patch entry point
    // ------------------------------------------------------------------

    /** Parse and apply a JSON patch array (throws honestly on malformed input). */
    fun applyPatches(json: String) {
        val patches = JSONArray(json)
        for (i in 0 until patches.length()) {
            when (val op = patches.getJSONObject(i).optString("op")) {
                "setRoot" -> opSetRoot(patches.getJSONObject(i))
                "setProps" -> opSetProps(patches.getJSONObject(i))
                "replace" -> opReplace(patches.getJSONObject(i))
                "insert" -> opInsert(patches.getJSONObject(i))
                "remove" -> opRemove(patches.getJSONObject(i))
                "move" -> opMove(patches.getJSONObject(i))
                else -> throw IllegalArgumentException("AltViewRuntime: unknown patch op \"$op\"")
            }
        }
    }

    // ------------------------------------------------------------------
    // Ops
    // ------------------------------------------------------------------

    private fun opSetRoot(patch: JSONObject) {
        surface.removeAllViews()
        val fresh = materialize(patch.getJSONObject("node"))
        surface.addView(
            fresh,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
    }

    private fun opSetProps(patch: JSONObject) {
        val view = viewAtPath(patch.getJSONArray("path"))
        applyProps(view, patch.getJSONObject("props"))
    }

    private fun opReplace(patch: JSONObject) {
        val childPath = patch.getJSONArray("path")
        val parent = containerAtParentOf(childPath)
        val index = childPath.getInt(childPath.length() - 1)
        val fresh = materialize(patch.getJSONObject("node"))
        parent.removeViewAt(index)
        parent.addView(fresh, index)
    }

    private fun opInsert(patch: JSONObject) {
        val childPath = patch.getJSONArray("path")
        val parent = containerAtParentOf(childPath)
        val index = childPath.getInt(childPath.length() - 1)
        parent.addView(materialize(patch.getJSONObject("node")), index)
    }

    private fun opRemove(patch: JSONObject) {
        val childPath = patch.getJSONArray("path")
        containerAtParentOf(childPath).removeViewAt(childPath.getInt(childPath.length() - 1))
    }

    private fun opMove(patch: JSONObject) {
        val parent = containerAt(patch.getJSONArray("path"))
        val from = patch.getInt("from")
        val to = patch.getInt("to")
        val child = parent.getChildAt(from) ?: throw IllegalStateException("AltViewRuntime: move: no child at $from")
        parent.removeViewAt(from)
        parent.addView(child, to)
    }

    // ------------------------------------------------------------------
    // Path addressing
    // ------------------------------------------------------------------

    private fun viewAtPath(path: JSONArray): View {
        var node: View = surface.getChildAt(0)
            ?: throw IllegalStateException("AltViewRuntime: path addressed before setRoot")
        for (depth in 0 until path.length()) {
            val idx = path.getInt(depth)
            val parent = node as? ViewGroup
                ?: throw IllegalStateException("AltViewRuntime: node at depth $depth is not a container")
            if (idx < 0 || idx >= parent.childCount) {
                throw IllegalStateException("AltViewRuntime: child index $idx out of bounds at depth $depth")
            }
            node = parent.getChildAt(idx)
        }
        return node
    }

    private fun containerAtParentOf(childPath: JSONArray): ViewGroup {
        if (childPath.length() == 0) {
            throw IllegalStateException("AltViewRuntime: parent of the root is not addressable")
        }
        val parentPath = JSONArray()
        for (i in 0 until childPath.length() - 1) parentPath.put(childPath.get(i))
        return containerAt(parentPath)
    }

    private fun containerAt(path: JSONArray): ViewGroup {
        val view = if (path.length() == 0) {
            surface.getChildAt(0)
                ?: throw IllegalStateException("AltViewRuntime: containerAt(root) before setRoot")
        } else {
            viewAtPath(path)
        }
        return view as? ViewGroup
            ?: throw IllegalStateException("AltViewRuntime: expected a container at path $path")
    }

    // ------------------------------------------------------------------
    // Materialization (ViewNode JSON -> real Android views)
    // ------------------------------------------------------------------

    private fun materialize(nodeJson: JSONObject): View {
        val type = nodeJson.optString("type")
        val props = nodeJson.optJSONObject("props") ?: JSONObject()
        val children = nodeJson.optJSONArray("children")

        val view: View = when (type) {
            "text" -> TextView(context)
            "button" -> Button(context)
            "input" -> EditText(context)
            "image" -> ImageView(context)
            "scroll" -> ScrollView(context)
            "list", "view" -> LinearLayout(context)
            else -> throw IllegalArgumentException("AltViewRuntime: unknown node type \"$type\"")
        }

        if (view is ScrollView) {
            val childCount = children?.length() ?: 0
            if (childCount != 1) {
                throw IllegalArgumentException(
                    "AltViewRuntime: \"scroll\" nodes must carry exactly one child view (got $childCount)"
                )
            }
        }

        applyProps(view, props)

        if (view is ViewGroup && children != null) {
            val gap = props.optDouble("gap", -1.0).coerceAtLeast(0.0)
            val horizontal = view is LinearLayout && view.orientation == LinearLayout.HORIZONTAL
            for (i in 0 until children.length()) {
                val child = materialize(children.getJSONObject(i))
                attachChild(view, child, if (i == 0) 0.0 else gap, horizontal)
            }
        }
        return view
    }

    /**
     * Attach a child with layout params matching its parent class. Container
     * "gap" becomes a margin on the child (skipped for the first child, whose
     * gap contribution is zero by construction in materialize()).
     */
    private fun attachChild(parent: ViewGroup, child: View, gapDp: Double, horizontalParent: Boolean) {
        val base = child.layoutParams
        val width = base?.width ?: ViewGroup.LayoutParams.WRAP_CONTENT
        val height = base?.height ?: ViewGroup.LayoutParams.WRAP_CONTENT
        val weight = if (parent is LinearLayout) layoutWeights[child] else null
        val params: ViewGroup.MarginLayoutParams = when {
            parent is LinearLayout && weight != null ->
                LinearLayout.LayoutParams(width, height, weight.toFloat())
            parent is LinearLayout -> LinearLayout.LayoutParams(width, height)
            parent is FrameLayout -> FrameLayout.LayoutParams(width, height)
            else -> ViewGroup.MarginLayoutParams(width, height)
        }
        if (gapDp > 0.0) {
            val margin = dp(gapDp)
            if (horizontalParent) params.leftMargin = margin else params.topMargin = margin
        }
        parent.addView(child, params)
    }

    // ------------------------------------------------------------------
    // Props
    // ------------------------------------------------------------------

    private fun dp(value: Number): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        context.resources.displayMetrics,
    ).toInt()

    private fun colorOf(hex: String): Int = try {
        Color.parseColor(hex)
    } catch (_: IllegalArgumentException) {
        Color.TRANSPARENT
    }

    private fun parseSize(props: JSONObject, key: String): Int? = when (val v = props.opt(key)) {
        null -> null
        "match" -> ViewGroup.LayoutParams.MATCH_PARENT
        "wrap" -> ViewGroup.LayoutParams.WRAP_CONTENT
        is Number -> dp(v)
        else -> null
    }

    private fun applyProps(view: View, props: JSONObject) {
        // ---- layout size ----
        val width = parseSize(props, "width")
        val height = parseSize(props, "height")
        if (view.layoutParams == null) {
            view.layoutParams = ViewGroup.LayoutParams(
                width ?: ViewGroup.LayoutParams.WRAP_CONTENT,
                height ?: ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        } else {
            width?.let { view.layoutParams.width = it }
            height?.let { view.layoutParams.height = it }
        }

        // ---- containers ----
        if (view is LinearLayout) {
            view.orientation =
                if (props.optString("direction", "column") == "row") LinearLayout.HORIZONTAL
                else LinearLayout.VERTICAL
            if (props.has("gravity")) {
                view.gravity = gravityOf(props.optString("gravity"))
            }
        }

        // ---- spacing ----
        props.optDouble("padding", -1.0).takeIf { it >= 0 }?.let { pad ->
            val p = dp(pad)
            view.setPadding(p, p, p, p)
        }

        // ---- surface: background / border / corners / elevation / opacity ----
        val background = props.optString("background", "")
        val borderWidth = props.optDouble("borderWidth", -1.0)
        val borderColor = props.optString("borderColor", "")
        val cornerRadius = props.optDouble("cornerRadius", -1.0)
        if (background.isNotEmpty() || borderWidth >= 0 || cornerRadius >= 0) {
            val drawable = GradientDrawable()
            if (background.isNotEmpty()) drawable.setColor(colorOf(background))
            if (cornerRadius >= 0) drawable.cornerRadius = dp(cornerRadius).toFloat()
            if (borderWidth >= 0) {
                drawable.setStroke(
                    dp(borderWidth),
                    if (borderColor.isNotEmpty()) colorOf(borderColor) else Color.TRANSPARENT,
                )
            }
            view.background = drawable
        }
        props.optDouble("elevation", -1.0).takeIf { it >= 0 }?.let { view.elevation = dp(it).toFloat() }
        props.optDouble("opacity", 1.0).takeIf { it < 1.0 }?.let { view.alpha = it.toFloat() }
        props.optDouble("weight", -1.0).takeIf { it >= 0 }?.let { layoutWeights[view] = it }

        // ---- text-bearing views ----
        if (view is TextView) {
            props.optString("text").takeIf { it.isNotEmpty() }?.let { text ->
                // Idempotence guard: re-applying identical text must not reset
                // an EditText's cursor position mid-typing.
                if (view.text?.toString() != text) view.text = text
            }
            props.optString("placeholder").takeIf { it.isNotEmpty() }?.let { view.hint = it }
            props.optDouble("fontSize", -1.0).takeIf { it >= 0 }?.let { view.textSize = it.toFloat() }
            props.optString("color").takeIf { it.isNotEmpty() }?.let { view.setTextColor(colorOf(it)) }
            if (props.optString("fontWeight") == "bold") {
                view.setTypeface(view.typeface, Typeface.BOLD)
            }
            if (props.has("textAlign") && !props.has("gravity")) {
                when (props.optString("textAlign")) {
                    "center" -> view.gravity = Gravity.CENTER_HORIZONTAL
                    "end" -> view.gravity = Gravity.END
                    else -> view.gravity = Gravity.START
                }
            }
            props.optDouble("maxLines", -1.0).takeIf { it >= 0 }?.let { view.maxLines = it.toInt() }
            if (props.optBoolean("selectable", false)) {
                view.setTextIsSelectable(true)
            }
        }

        // ---- inputs ----
        if (view is EditText) {
            when (props.optString("inputType", "text")) {
                "number" -> view.inputType = InputType.TYPE_CLASS_NUMBER
                "email" -> view.inputType = InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
                "password" -> view.inputType =
                    InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
                "phone" -> view.inputType = InputType.TYPE_CLASS_PHONE
            }
            if (props.optBoolean("multiline", false)) {
                view.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
            }
            if (props.optBoolean("singleLine", false)) {
                view.isSingleLine = true
            }
        }

        // ---- images ----
        if (view is ImageView) {
            props.optString("src").takeIf { it.isNotEmpty() }?.let { src ->
                val resId = context.resources.getIdentifier(src, "drawable", context.packageName)
                if (resId != 0) view.setImageResource(resId)
            }
            view.scaleType =
                if (props.optString("contentMode") == "fill") ImageView.ScaleType.CENTER_CROP
                else ImageView.ScaleType.FIT_CENTER
        }

        // ---- identity + events ----
        val target = props.optString("testID", "")
        if (target.isNotEmpty()) {
            view.contentDescription = target
            view.tag = target
            wireEvents(view, target)
        }
    }

    private fun gravityOf(name: String): Int = when (name) {
        "center" -> Gravity.CENTER
        "centerHorizontal" -> Gravity.CENTER_HORIZONTAL
        "centerVertical" -> Gravity.CENTER_VERTICAL
        "start" -> Gravity.START
        "end" -> Gravity.END
        else -> Gravity.NO_GRAVITY
    }

    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    private fun wireEvents(view: View, target: String) {
        if (wiredTargets[view] == target) return
        wiredTargets[view] = target

        if (view is Button) {
            view.setOnClickListener { sink(AltUiEvent(target, "press", null)) }
            view.setOnLongClickListener {
                sink(AltUiEvent(target, "longPress", null))
                true
            }
        } else if (view is EditText) {
            var lastEmitted: String? = null
            view.addTextChangedListener(object : android.text.TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun afterTextChanged(s: android.text.Editable?) {
                    val text = s?.toString()
                    if (text != lastEmitted) {
                        lastEmitted = text
                        sink(AltUiEvent(target, "change", text))
                    }
                }
            })
            view.setOnFocusChangeListener { _, hasFocus ->
                sink(AltUiEvent(target, if (hasFocus) "focus" else "blur", null))
            }
            view.setOnEditorActionListener { _, _, _ ->
                sink(AltUiEvent(target, "submit", view.text?.toString()))
                false
            }
        } else if (view is TextView) {
            // Plain text rows are tappable targets (list rows without button chrome).
            view.isClickable = true
            view.isFocusable = true
            view.setOnClickListener { sink(AltUiEvent(target, "press", null)) }
        }
    }
}
