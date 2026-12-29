package app.laicuiba.dialog

import android.app.AlertDialog
import android.content.DialogInterface
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.text.InputType
import android.util.Base64
import android.view.ViewGroup
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import org.json.JSONArray
import org.json.JSONObject
import java.util.EnumMap
import java.util.LinkedHashMap
import java.util.concurrent.CompletableFuture
import java.util.function.Function

/**
 * Host implementation for catvod's `Runtime.dialog(options, callback)`.
 *
 * Config-panel sources (csp_ConfigCAT / csp_MyCloudCAT / ...) send their own
 * JSON panel description from `Spider.action()`. The shell must not enumerate
 * those instructions: it renders the generic protocol and hands the source's
 * answer back verbatim, so a new panel in a jar works without a shell update.
 */
object SpiderDialog {
    private data class Choice(val value: String, val label: String)

    private class Field(
        val name: String,
        val view: EditText,
        val type: String,
        val required: Boolean,
        val min: Int,
        val max: Int,
        val choices: List<Choice>,
        val multiple: Boolean,
        var enabled: Boolean = true,
        var selected: String = "",
        var checked: List<String> = emptyList(),
        // catvod's `helperText` is guidance, not a validation failure. Sharing
        // one slot with `error` meant validate() (and a patch's `errors`) wiped
        // it, and it always rendered in the error colour.
        var helper: String? = null,
    ) {
        fun value(): Any {
            if (multiple) return JSONArray(checked)
            return if (type == "select") selected else view.text.toString()
        }

        fun length(): Int = if (multiple) checked.size else view.text.toString().codePointCount(0, view.text.length)

        fun validate(): Boolean {
            val blank = if (multiple) checked.isEmpty() else view.text.toString().isBlank()
            view.error = when {
                required && blank -> "不能为空"
                min > 0 && length() in 1..<min -> if (multiple) "至少选择 $min 项" else "至少输入 $min 个字符"
                max < Int.MAX_VALUE && length() > max -> if (multiple) "最多选择 $max 项" else "最多输入 $max 个字符"
                else -> helper
            }
            return when {
                required && blank -> false
                min > 0 && length() in 1..<min -> false
                max < Int.MAX_VALUE && length() > max -> false
                else -> true
            }
        }
    }

    private class ButtonSpec(
        val id: String,
        val label: String,
        val close: Boolean,
        val fields: Set<String>,
        var enabled: Boolean = true,
        val cancel: Boolean = false,
    )

    @JvmStatic
    fun show(
        options: String,
        callback: Function<String, CompletableFuture<String>>?,
    ): CompletableFuture<String> {
        val result = CompletableFuture<String>()
        // Same as BieCuiLe SpiderDialog.showDialog: resolve through catvod
        // Runtime.activity(), which rejects a finishing/destroyed Activity.
        val activity = com.github.catvod.Runtime.activity()
        if (activity == null) {
            result.completeExceptionally(IllegalStateException("No Activity available for source dialog"))
            return result
        }
        // BieCuiLe observes the Activity lifecycle and completes the panel on
        // ON_DESTROY. Without that, a panel dismissed by the system (permission
        // dialog, rotation) leaves Dialog.show()'s worker blocked on take()
        // forever and every later action reports 「源没有响应」.
        val lifecycle = object : android.app.Application.ActivityLifecycleCallbacks {
            override fun onActivityCreated(a: android.app.Activity, b: android.os.Bundle?) = Unit
            override fun onActivityStarted(a: android.app.Activity) = Unit
            override fun onActivityResumed(a: android.app.Activity) = Unit
            override fun onActivityPaused(a: android.app.Activity) = Unit
            override fun onActivityStopped(a: android.app.Activity) = Unit
            override fun onActivitySaveInstanceState(a: android.app.Activity, b: android.os.Bundle) = Unit
            override fun onActivityDestroyed(a: android.app.Activity) {
                if (a === activity && !result.isDone) result.complete(null)
            }
        }
        activity.application.registerActivityLifecycleCallbacks(lifecycle)
        result.whenComplete { _, _ ->
            activity.application.unregisterActivityLifecycleCallbacks(lifecycle)
        }
        activity.runOnUiThread {
            if (result.isDone) return@runOnUiThread
            try {
                build(activity, JSONObject(options), callback, result)
            } catch (error: Throwable) {
                result.completeExceptionally(error)
            }
        }
        return result
    }

    private fun build(
        activity: android.app.Activity,
        json: JSONObject,
        callback: Function<String, CompletableFuture<String>>?,
        result: CompletableFuture<String>,
    ) {
        val density = activity.resources.displayMetrics.density
        fun dp(value: Int) = (value * density).toInt()

        val content = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), dp(12), dp(24), dp(4))
        }
        val messageView = TextView(activity).apply {
            textSize = 16f
            setTextColor(0xFF1C1C1E.toInt())
            visibility = if (json.optString("message").isEmpty()) android.view.View.GONE else android.view.View.VISIBLE
            text = json.optString("message")
        }
        content.addView(messageView, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        ))

        // Login panels carry a QR code or an image (catvod's Dialog protocol).
        // Rendering only text/buttons used to make B站/夸克 login look like a
        // dead action even after the host timeout was fixed.
        val qrSize = json.optInt("qrcodeSize", 220).coerceIn(1, 220)
        val qrSizePx = dp(qrSize)
        val imageHeightPx = dp(220)
        val qrView = ImageView(activity).apply { visibility = ImageView.GONE }
        content.addView(qrView, LinearLayout.LayoutParams(qrSizePx, qrSizePx).apply {
            gravity = android.view.Gravity.CENTER_HORIZONTAL
        })
        val imageView = ImageView(activity).apply {
            visibility = ImageView.GONE
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        content.addView(imageView, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, imageHeightPx,
        ))
        if (json.has("qrcode")) setQRCode(qrView, json.get("qrcode"), qrSizePx)
        if (json.has("image")) setImage(imageView, json.get("image"))

        val fields = LinkedHashMap<String, Field>()
        val buttons = LinkedHashMap<Int, ButtonSpec>()
        json.optJSONArray("inputs")?.let { inputs ->
            for (i in 0 until inputs.length()) {
                val field = inputs.getJSONObject(i)
                addField(activity, content, field, fields, callback, result) { dp(it) }
            }
        }

        val builder = AlertDialog.Builder(activity)
            .setTitle(json.optString("title"))
            .setView(ScrollView(activity).apply { addView(content) })
            .setCancelable(json.optBoolean("cancelable", true))
        readButtons(activity, json, fields, callback, buttons)
        for ((which, spec) in buttons) {
            when (which) {
                DialogInterface.BUTTON_POSITIVE -> builder.setPositiveButton(spec.label, null)
                DialogInterface.BUTTON_NEGATIVE -> builder.setNegativeButton(spec.label, null)
                DialogInterface.BUTTON_NEUTRAL -> builder.setNeutralButton(spec.label, null)
            }
        }
        val dialog = builder.create()
        dialog.setOnCancelListener { if (!result.isDone) result.complete(null) }
        dialog.setOnDismissListener { if (!result.isDone) result.complete(null) }
        dialog.show()
        for ((which, spec) in buttons) {
            val button = dialog.getButton(which) ?: continue
            button.isEnabled = spec.enabled
            button.setOnClickListener {
                if (result.isDone || !spec.enabled) return@setOnClickListener
                if (spec.cancel) {
                    result.complete(null)
                    dialog.dismiss()
                    return@setOnClickListener
                }
                if (!validate(fields, spec)) return@setOnClickListener
                val event = inputEvent(spec, fields)
                if (callback == null || spec.close) {
                    result.complete(event)
                    dialog.dismiss()
                    return@setOnClickListener
                }
                button.isEnabled = false
                val future = CompletableFuture.supplyAsync { callback.apply(event) }
                    .thenCompose { it }
                future.whenComplete { update, error ->
                    activity.runOnUiThread {
                        if (error != null) {
                            button.isEnabled = spec.enabled
                            result.completeExceptionally(error)
                            dialog.dismiss()
                            return@runOnUiThread
                        }
                        try {
                            val patch = JSONObject(update ?: "{}")
                            applyPatch(activity, patch, dialog, messageView, qrView, imageView, qrSizePx, fields, buttons)
                            // Every button follows its own state; a patch may have
                            // disabled one, and the one just clicked must come back
                            // unless the source said otherwise.
                            syncButtons(dialog, buttons)
                            if (patch.optBoolean("close", spec.close)) {
                                result.complete(inputEvent(spec, fields))
                                dialog.dismiss()
                            }
                        } catch (failure: Throwable) {
                            result.completeExceptionally(failure)
                            dialog.dismiss()
                        }
                    }
                }
            }
        }
        fields.values.firstOrNull { it.enabled }?.view?.requestFocus()
    }

    /** Renders catvod's `qrcode` option as a scannable bitmap. */
    private fun setQRCode(view: ImageView, raw: Any, sizePx: Int) {
        val value = raw as? String
            ?: throw IllegalArgumentException("Dialog qrcode must be a string")
        if (value.isBlank()) {
            view.visibility = ImageView.GONE
            return
        }
        val hints = EnumMap<EncodeHintType, Any>(EncodeHintType::class.java).apply {
            put(EncodeHintType.CHARACTER_SET, "UTF-8")
            put(EncodeHintType.MARGIN, 4)
        }
        val matrix = QRCodeWriter().encode(value, BarcodeFormat.QR_CODE, sizePx, sizePx, hints)
        val width = matrix.width
        val height = matrix.height
        val pixels = IntArray(width * height) { index ->
            if (matrix[index % width, index / width]) Color.BLACK else Color.WHITE
        }
        view.setImageBitmap(Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888))
        view.visibility = ImageView.VISIBLE
    }

    /** catvod sends images as `data:image/...;base64,...` URIs. */
    private fun setImage(view: ImageView, raw: Any) {
        val value = raw as? String
            ?: throw IllegalArgumentException("Dialog image must be a string")
        if (value.isEmpty()) {
            view.setImageDrawable(null)
            view.visibility = ImageView.GONE
            return
        }
        if (!value.startsWith("data:image/") || !value.contains(";base64,")) {
            throw IllegalArgumentException("Dialog image requires a base64 image data URI")
        }
        val encoded = value.substring(value.indexOf(";base64,") + ";base64,".length)
        val bytes = Base64.decode(encoded, Base64.DEFAULT)
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            ?: throw IllegalArgumentException("Dialog image could not be decoded")
        view.setImageBitmap(bitmap)
        view.visibility = ImageView.VISIBLE
    }

    private fun addField(
        activity: android.app.Activity,
        content: LinearLayout,
        field: JSONObject,
        fields: LinkedHashMap<String, Field>,
        callback: Function<String, CompletableFuture<String>>?,
        result: CompletableFuture<String>,
        dp: (Int) -> Int,
    ) {
        val name = field.getString("name")
        require(name.isNotBlank() && !fields.containsKey(name)) { "Dialog input names must be nonempty and unique" }
        val type = field.optString("type", "text")
        val multiple = type == "multiselect"
        val choices = if (type == "select" || multiple) {
            readChoices(field.optJSONArray("options"))
        } else emptyList()
        val view = EditText(activity).apply {
            hint = field.optString("label", name)
            isEnabled = field.optBoolean("enabled", true)
            if (type == "select" || multiple) {
                isFocusable = false
                isClickable = isEnabled
                inputType = InputType.TYPE_NULL
            } else {
                inputType = when (type) {
                    "textarea" -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
                    "phone" -> InputType.TYPE_CLASS_PHONE
                    "number" -> InputType.TYPE_CLASS_NUMBER
                    "password" -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
                    "text" -> InputType.TYPE_CLASS_TEXT
                    else -> throw IllegalArgumentException("Unsupported dialog input type: $type")
                }
                isSingleLine = type != "textarea"
            }
            if (field.has("helperText")) error = field.optString("helperText")
        }
        val input = Field(
            name = name,
            view = view,
            type = type,
            required = field.optBoolean("required", false),
            min = limit(field, if (multiple) "minItems" else "minLength", 0),
            max = limit(field, if (multiple) "maxItems" else "maxLength", Int.MAX_VALUE),
            choices = choices,
            multiple = multiple,
            enabled = field.optBoolean("enabled", true),
            helper = field.optString("helperText").takeIf { it.isNotEmpty() },
        )
        if (field.has("value")) setValue(input, field.get("value"))
        if (type == "select" || multiple) {
            view.setOnClickListener {
                if (result.isDone || !input.enabled) return@setOnClickListener
                if (multiple) showMultiChoice(activity, input) else showSingleChoice(activity, input)
            }
        }
        fields[name] = input
        val params = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        ).apply { topMargin = dp(6) }
        content.addView(view, params)
    }

    private fun readChoices(items: JSONArray?): List<Choice> {
        if (items == null || items.length() == 0) {
            throw IllegalArgumentException("Dialog choices require at least one option")
        }
        val values = HashSet<String>()
        return (0 until items.length()).map { i ->
            val option = items.getJSONObject(i)
            val value = option.getString("value")
            require(value.isNotBlank() && values.add(value)) { "Dialog option values must be nonempty and unique" }
            Choice(value, option.optString("label", value))
        }
    }

    private fun limit(field: JSONObject, key: String, fallback: Int): Int {
        if (!field.has(key)) return fallback
        val value = field.get(key)
        require(value is Number && value.toDouble() == value.toInt().toDouble() && value.toInt() >= 0) {
            "Invalid dialog input limit: $key"
        }
        return value.toInt()
    }

    private fun setValue(field: Field, value: Any) {
        if (field.multiple) {
            require(value is JSONArray) { "Dialog multiselect values must be string arrays" }
            val picked = (0 until value.length()).map { value.getString(it) }
            require(picked.all { id -> field.choices.any { it.value == id } }) { "Unknown dialog select value" }
            field.checked = picked
            field.view.setText(field.choices.filter { it.value in picked }.joinToString(", ") { it.label })
            return
        }
        require(value is String) { "Dialog input values must be strings" }
        if (field.type == "select") {
            val choice = field.choices.firstOrNull { it.value == value }
                ?: throw IllegalArgumentException("Unknown dialog select value: $value")
            field.selected = choice.value
            field.view.setText(choice.label)
        } else {
            field.view.setText(value)
        }
    }

    private fun showSingleChoice(activity: android.app.Activity, field: Field) {
        AlertDialog.Builder(activity).setTitle(field.view.hint)
            .setItems(field.choices.map { it.label }.toTypedArray()) { _, which ->
                val choice = field.choices[which]
                field.selected = choice.value
                field.view.setText(choice.label)
            }.show()
    }

    private fun showMultiChoice(activity: android.app.Activity, field: Field) {
        val labels = field.choices.map { it.label }.toTypedArray()
        val checked = BooleanArray(labels.size) { i -> field.choices[i].value in field.checked }
        AlertDialog.Builder(activity).setTitle(field.view.hint)
            .setMultiChoiceItems(labels, checked) { _, which, selected -> checked[which] = selected }
            .setPositiveButton(android.R.string.ok) { _, _ ->
                field.checked = field.choices.filterIndexed { i, _ -> checked[i] }.map { it.value }
                field.view.setText(field.choices.filter { it.value in field.checked }.joinToString(", ") { it.label })
            }
            .setNegativeButton(android.R.string.cancel, null).show()
    }

    private fun readButtons(
        activity: android.app.Activity,
        json: JSONObject,
        fields: LinkedHashMap<String, Field>,
        callback: Function<String, CompletableFuture<String>>?,
        buttons: LinkedHashMap<Int, ButtonSpec>,
    ) {
        val array = json.optJSONArray("buttons")
        if (array == null || array.length() == 0) {
            buttons[DialogInterface.BUTTON_POSITIVE] = ButtonSpec(
                "ok", activity.getString(android.R.string.ok), true, fields.keys.toSet(),
            )
            buttons[DialogInterface.BUTTON_NEGATIVE] = ButtonSpec(
                "cancel", activity.getString(android.R.string.cancel), true, emptySet(), cancel = true,
            )
            return
        }
        require(array.length() <= 3) { "Dialog requires 1 to 3 buttons" }
        val ids = HashSet<String>()
        val which = intArrayOf(
            DialogInterface.BUTTON_POSITIVE,
            DialogInterface.BUTTON_NEGATIVE,
            DialogInterface.BUTTON_NEUTRAL,
        )
        for (i in 0 until array.length()) {
            val button = array.getJSONObject(i)
            val id = button.getString("id")
            val label = button.getString("label")
            require(id.isNotBlank() && label.isNotBlank() && ids.add(id)) {
                "Dialog buttons require unique ids and nonempty labels"
            }
            val close = button.optBoolean("close", true)
            require(close || callback != null) { "Nonclosing dialog buttons require callback" }
            val validate = button.optJSONArray("validate")
            val names = if (validate == null) fields.keys.toSet() else
                (0 until validate.length()).map { validate.getString(it) }.toSet()
            require(names.all { it in fields }) { "Unknown dialog input in validate" }
            buttons[which[i]] = ButtonSpec(
                id, label, close, names,
                button.optBoolean("enabled", true),
            )
        }
    }

    private fun validate(fields: LinkedHashMap<String, Field>, button: ButtonSpec): Boolean {
        var firstInvalid: Field? = null
        for ((name, field) in fields) {
            if (!field.enabled || !button.fields.contains(name)) continue
            if (!field.validate() && firstInvalid == null) firstInvalid = field
        }
        firstInvalid?.view?.requestFocus()
        return firstInvalid == null
    }

    private fun inputEvent(button: ButtonSpec, fields: LinkedHashMap<String, Field>): String {
        val values = JSONObject()
        for ((name, field) in fields) values.put(name, field.value())
        return JSONObject().put("button", button.id).put("values", values).toString()
    }

    private fun applyPatch(
        activity: android.app.Activity,
        patch: JSONObject,
        dialog: AlertDialog,
        messageView: TextView,
        qrView: ImageView,
        imageView: ImageView,
        qrSizePx: Int,
        fields: LinkedHashMap<String, Field>,
        buttons: LinkedHashMap<Int, ButtonSpec>,
    ) {
        if (patch.has("message")) {
            val text = patch.getString("message")
            messageView.text = text
            messageView.visibility = if (text.isEmpty()) android.view.View.GONE else android.view.View.VISIBLE
        }
        if (patch.has("qrcode")) setQRCode(qrView, patch.get("qrcode"), qrSizePx)
        if (patch.has("image")) setImage(imageView, patch.get("image"))
        patch.optJSONObject("values")?.let { values ->
            for (name in values.keys()) {
                val field = fields[name] ?: throw IllegalArgumentException("Unknown dialog input: $name")
                setValue(field, values.get(name))
            }
        }
        patch.optJSONObject("errors")?.let { errors ->
            for (name in errors.keys()) {
                val field = fields[name] ?: throw IllegalArgumentException("Unknown dialog input: $name")
                field.view.error = if (errors.isNull(name)) null else errors.getString(name)
            }
        }
        patch.optJSONArray("inputs")?.let { states ->
            for (i in 0 until states.length()) {
                val state = states.getJSONObject(i)
                val field = fields[state.getString("name")]
                    ?: throw IllegalArgumentException("Unknown dialog input: ${state.getString("name")}")
                field.enabled = state.optBoolean("enabled", field.enabled)
                field.view.isEnabled = field.enabled
            }
        }
        patch.optJSONArray("buttons")?.let { states ->
            for (i in 0 until states.length()) {
                val state = states.getJSONObject(i)
                val id = state.getString("id")
                val entry = buttons.entries.firstOrNull { it.value.id == id }
                    ?: throw IllegalArgumentException("Unknown dialog button: $id")
                entry.value.enabled = state.optBoolean("enabled", entry.value.enabled)
                // Without this the button stayed visually enabled while its
                // handler silently ignored every tap (`if (!spec.enabled) return`).
                dialog.getButton(entry.key)?.isEnabled = entry.value.enabled
            }
        }
    }

    /** Makes each button's view match its own state (after a patch or a callback). */
    private fun syncButtons(dialog: AlertDialog, buttons: LinkedHashMap<Int, ButtonSpec>) {
        for ((which, spec) in buttons) dialog.getButton(which)?.isEnabled = spec.enabled
    }
}
