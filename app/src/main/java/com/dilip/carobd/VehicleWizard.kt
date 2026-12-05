package com.dilip.carobd

import android.app.AlertDialog
import android.app.Dialog
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.text.Editable
import android.text.SpannableString
import android.text.Spanned
import android.text.TextWatcher
import android.text.style.ForegroundColorSpan
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/** Finds a reference picture of a car (Wikipedia's article image) and keeps a copy for the vehicle. */
object RefImage {
    /** Downloads a URL; replaced in tests. */
    var http: (String) -> ByteArray? = { u ->
        try {
            val c = URL(u).openConnection() as HttpURLConnection
            c.connectTimeout = 8000; c.readTimeout = 10000
            c.setRequestProperty("User-Agent", "CarOBDPro/${AppInfo.VERSION} (Android; personal OBD app)")
            val ok = c.responseCode == 200
            val b = if (ok) c.inputStream.use { it.readBytes() } else null
            c.disconnect(); b
        } catch (_: Exception) { null }
    }

    fun file(ctx: Context, vehicleId: Long) = File(ctx.filesDir, "vehicle_ref_$vehicleId.jpg")

    fun webSearchUrl(make: String, model: String) =
        "https://www.google.com/search?tbm=isch&q=" + URLEncoder.encode("$make $model car".trim(), "UTF-8")

    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

    private fun thumb(title: String): String? {
        val body = http("https://en.wikipedia.org/api/rest_v1/page/summary/" + enc(title.replace(' ', '_')))?.toString(Charsets.UTF_8) ?: return null
        return try {
            val o = JSONObject(body)
            if (o.optString("type") == "disambiguation") null else o.optJSONObject("thumbnail")?.optString("source")?.takeIf { it.startsWith("http") }
        } catch (_: Exception) { null }
    }

    /** Blocking: call off the main thread. Returns the picture, or null when none was found. */
    fun find(make: String, model: String): Bitmap? {
        val name = "$make $model".trim()
        if (name.isEmpty()) return null
        val titles = ArrayList<String>()
        titles += name
        val q = http("https://en.wikipedia.org/w/api.php?action=query&list=search&srlimit=3&format=json&srsearch=" + enc("$name car"))?.toString(Charsets.UTF_8)
        try {
            val arr = JSONObject(q ?: "{}").optJSONObject("query")?.optJSONArray("search")
            if (arr != null) for (i in 0 until arr.length()) titles += arr.getJSONObject(i).optString("title")
        } catch (_: Exception) {}
        for (t in titles.filter { it.isNotBlank() }.distinct()) {
            val u = thumb(t) ?: continue
            val bytes = http(u) ?: continue
            val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            if (bmp != null) return bmp
        }
        return null
    }

    fun save(ctx: Context, vehicleId: Long, bmp: Bitmap) {
        try { file(ctx, vehicleId).outputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 88, it) } } catch (_: Exception) {}
    }

    /** The kept picture, shrunk to about [maxSide] pixels so a list of vehicles stays light. */
    fun load(ctx: Context, vehicleId: Long, maxSide: Int = 480): Bitmap? = try {
        file(ctx, vehicleId).takeIf { it.exists() }?.let { f ->
            val b = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(f.path, b)
            var s = 1
            while (maxOf(b.outWidth, b.outHeight) / (s * 2) >= maxSide) s *= 2
            BitmapFactory.decodeFile(f.path, BitmapFactory.Options().apply { inSampleSize = s })
        }
    } catch (_: Exception) { null }
}

/**
 * Add vehicle in three steps: 1 manufacturer, 2 model, 3 specification (fuel type, year, engine, tank) with a
 * reference picture. A make or model that is not listed is entered by hand.
 */
class VehicleWizard(private val page: Page, private val onDone: () -> Unit) {
    private val a = page.a
    private val ui = page.ui
    private val dlg = Dialog(a, android.R.style.Theme_Material_NoActionBar)
    private val root = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Ui.BG) }

    /** The wizard window, for tests. */
    val decor: View? get() = dlg.window?.decorView

    var step = 1; private set
    var make = ""; private set
    var model = ""; private set
    var fuel = "Petrol"; private set
    private var makeCatalog: CatalogMake? = null
    private var modelCatalog: CatalogModel? = null
    private var picture: Bitmap? = null
    private var pictureKey = ""
    private var nameE: EditText? = null
    private var yearE: EditText? = null
    private var dispE: EditText? = null
    private var tankE: EditText? = null
    private var gasE: EditText? = null
    private lateinit var nextBtn: android.widget.Button
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())

    fun show() {
        dlg.setContentView(root, ViewGroup.LayoutParams(Ui.MATCH, Ui.MATCH))
        dlg.window?.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(Ui.BG))
        dlg.setOnKeyListener { _, k, e ->
            if (k == android.view.KeyEvent.KEYCODE_BACK && e.action == android.view.KeyEvent.ACTION_UP) { back(); true } else false
        }
        dlg.show()
        render()
    }

    fun back() { if (step > 1) { step--; render() } else dlg.dismiss() }

    // ---------- shared chrome ----------
    private fun title(plain: String, accent: String): TextView {
        val s = SpannableString("$plain\n$accent")
        s.setSpan(ForegroundColorSpan(Ui.CYAN), plain.length + 1, s.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        return ui.tv("", 26f, Ui.WHITE, true).apply { text = s }
    }

    private fun dots(): LinearLayout = LinearLayout(a).apply {
        for (i in 1..3) addView(View(a).apply {
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(if (i == step) Ui.ACC else Ui.STROKE) }
        }, LinearLayout.LayoutParams(ui.dp(8), ui.dp(8)).apply { rightMargin = ui.dp(6) })
    }

    private fun searchBox(hint: String, onText: (String) -> Unit): EditText = ui.edit(hint, "").apply {
        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) { onText(s?.toString().orEmpty()) }
            override fun afterTextChanged(s: Editable?) {}
        })
        tag = "search"
    }

    private fun render() {
        root.removeAllViews()
        val top = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(ui.dp(18), ui.dp(24), ui.dp(18), ui.dp(6)) }
        top.addView(ui.iconView(Ic.BACK, Ui.WHITE, 22).apply {
            scaleType = ImageView.ScaleType.CENTER
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Ui.SEL) }
            contentDescription = "Back"
            setOnClickListener { back() }
        }, LinearLayout.LayoutParams(ui.dp(44), ui.dp(44)))
        top.addView(dots(), ui.lp(14))
        top.addView(when (step) {
            1 -> title("Please select the", "manufacturer")
            2 -> title("Please select", "the model")
            else -> title("Please select the", "fuel type")
        }, ui.lp(8))
        root.addView(top)
        val body = FrameLayout(a)
        root.addView(body, LinearLayout.LayoutParams(Ui.MATCH, 0, 1f))
        val foot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(ui.dp(18), ui.dp(4), ui.dp(18), ui.dp(16)) }
        if (step < 3) foot.addView(ui.hint("If your manufacturer or model is not on the list, use Manual Entry. There are no restrictions on app use.", 11.5f))
        nextBtn = ui.btn(if (step == 3) "Register" else "Next", if (step == 3) Ui.GOOD else Ui.ACC) { advance() }
        foot.addView(nextBtn, ui.lp(8))
        root.addView(foot)
        when (step) { 1 -> stepMake(body); 2 -> stepModel(body); else -> stepSpec(body) }
        refreshNext()
    }

    private fun refreshNext() {
        val ok = when (step) { 1 -> make.isNotBlank(); 2 -> model.isNotBlank(); else -> true }
        nextBtn.isEnabled = ok; nextBtn.alpha = if (ok) 1f else 0.45f
    }

    private fun advance() {
        when (step) {
            1 -> if (make.isNotBlank()) { step = 2; render() }
            2 -> if (model.isNotBlank()) { enterSpec(); step = 3; render() }
            else -> register()
        }
    }

    private fun ask(title: String, hint: String, onOk: (String) -> Unit) {
        val e = ui.edit(hint, "")
        AlertDialog.Builder(a, android.R.style.Theme_Material_Dialog_Alert).setTitle(title)
            .setView(LinearLayout(a).apply { setPadding(ui.dp(18), ui.dp(8), ui.dp(18), 0); addView(e, LinearLayout.LayoutParams(Ui.MATCH, Ui.WRAP)) })
            .setPositiveButton("OK") { _, _ -> e.text.toString().trim().takeIf { it.isNotEmpty() }?.let(onOk) }
            .setNegativeButton("Cancel", null).show()
    }

    // ---------- step 1: manufacturer ----------
    private fun monogram(name: String, selected: Boolean, plus: Boolean = false): TextView {
        val hue = ((name.hashCode() and 0x7fffffff) % 360).toFloat()
        val col = Color.HSVToColor(floatArrayOf(hue, 0.45f, 0.75f))
        return ui.tv(if (plus) "+" else name.take(2).uppercase().replaceFirstChar { it.uppercase() }, if (plus) 28f else 20f, Ui.WHITE, true).apply {
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(if (plus) Color.TRANSPARENT else Color.argb(70, Color.red(col), Color.green(col), Color.blue(col)))
                setStroke(ui.dp(if (selected) 3 else 1), if (selected) Ui.GOOD else Ui.VIOLET)
            }
        }
    }

    private fun stepMake(body: FrameLayout) {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(ui.dp(18), ui.dp(6), ui.dp(18), ui.dp(6)) }
        val grid = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        fun fill(q: String) {
            grid.removeAllViews()
            val cells = ArrayList<View>()
            cells += cell("Manual Entry", true) { ask("Manufacturer", "e.g. Maruti Suzuki") { m -> pickMake(m, null) } }
            for (m in VehicleCatalog.searchMakes(q)) cells += cell(m.name, false) { pickMake(m.name, m) }
            for (chunk in cells.chunked(4)) {
                val r = LinearLayout(a)
                for (c in chunk) r.addView(c, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                repeat(4 - chunk.size) { r.addView(View(a), LinearLayout.LayoutParams(0, 1, 1f)) }
                grid.addView(r, ui.lp(14))
            }
        }
        refillMake = { fill(it) }
        col.addView(searchBox("Search manufacturer") { fill(it) })
        col.addView(ui.scroll(grid), LinearLayout.LayoutParams(Ui.MATCH, 0, 1f).apply { topMargin = ui.dp(8) })
        body.addView(col, FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        fill("")
    }

    private var refillMake: (String) -> Unit = {}

    private fun cell(name: String, plus: Boolean, onClick: () -> Unit): View = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
        tag = "make:$name"
        addView(monogram(name, !plus && name == make, plus), LinearLayout.LayoutParams(ui.dp(64), ui.dp(64)))
        addView(ui.tv(name, 12.5f, Ui.WHITE).apply { gravity = Gravity.CENTER }, LinearLayout.LayoutParams(Ui.MATCH, Ui.WRAP).apply { topMargin = ui.dp(6) })
        setOnClickListener { onClick() }
    }

    private fun pickMake(name: String, cat: CatalogMake?) {
        if (name != make) { model = ""; modelCatalog = null }
        make = name; makeCatalog = cat ?: VehicleCatalog.make(name)
        refillMake("")
        step = 2; render()
    }

    // ---------- step 2: model ----------
    private fun stepModel(body: FrameLayout) {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(ui.dp(18), ui.dp(6), ui.dp(18), ui.dp(6)) }
        col.addView(ui.tv(make, 13f, Ui.DIM))
        val list = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        fun fill(q: String) {
            list.removeAllViews()
            fun row(text: String, sel: Boolean, tagS: String, click: () -> Unit) = ui.tv(text, 16f, if (sel) Ui.GOOD else Ui.WHITE, sel).apply {
                tag = tagS
                setPadding(ui.dp(4), ui.dp(14), ui.dp(4), ui.dp(14)); setOnClickListener { click() }
            }
            list.addView(row("Manual Entry", false, "model:manual") { ask("Model", "e.g. Swift") { m -> pickModel(m, null) } })
            for (m in VehicleCatalog.searchModels(makeCatalog, q))
                list.addView(row(m.name, m.name == model, "model:${m.name}") { pickModel(m.name, m) })
        }
        col.addView(searchBox("Search model") { fill(it) }, ui.lp(6))
        col.addView(ui.scroll(list), LinearLayout.LayoutParams(Ui.MATCH, 0, 1f).apply { topMargin = ui.dp(4) })
        body.addView(col, FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        fill("")
    }

    private fun pickModel(name: String, cat: CatalogModel?) {
        model = name; modelCatalog = cat ?: VehicleCatalog.model(make, name)
        enterSpec(); step = 3; render()
    }

    /** Pre-selects the first fuel the model is offered with. */
    private fun enterSpec() {
        val offered = suggested()
        if (fuel !in offered || pictureKey != "$make|$model") fuel = offered.firstOrNull() ?: fuel
        if (pictureKey != "$make|$model") { picture = null; ownPhoto = false; pictureFailed = false; pictureKey = "$make|$model" }
    }

    private fun suggested(): List<String> =
        (modelCatalog?.fuels ?: emptyList<String>()).ifEmpty { Fuels.suggestFor(make) }

    // ---------- step 3: specification ----------
    private var specBox: LinearLayout? = null
    private var imageHolder: LinearLayout? = null

    private fun stepSpec(body: FrameLayout) {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(ui.dp(18), ui.dp(6), ui.dp(18), ui.dp(6)) }
        col.addView(ui.tv("$make $model", 15f, Ui.WHITE, true))
        val holder = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        imageHolder = holder
        col.addView(holder, ui.lp(8))
        val fuels = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        col.addView(fuels, ui.lp(8))
        val fields = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        col.addView(fields, ui.lp(8))
        specBox = fields
        body.addView(ui.scroll(col), FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        drawImage()
        drawFuels(fuels)
        drawFields(fields)
        if (picture == null && !pictureFailed && !searching) findPicture()
    }

    private var searching = false
    private var pictureFailed = false
    private var ownPhoto = false

    private fun ownPhotoButton(): View = ui.btn(if (ownPhoto) "Change my photo" else "Add my own photo", Ui.CARD) {
        VehiclePhoto.choose(a) { bmp ->
            if (bmp != null) { picture = bmp; ownPhoto = true; pictureFailed = false; searching = false; if (step == 3) drawImage() }
        }
    }.apply { tag = "ownphoto" }

    private fun drawImage() {
        val h = imageHolder ?: return
        h.removeAllViews()
        val pic = picture
        if (pic != null) {
            h.addView(ImageView(a).apply {
                setImageBitmap(pic); scaleType = ImageView.ScaleType.CENTER_CROP; tag = "refimage"
                background = ui.rounded(Ui.CARD, 14); clipToOutline = true
            }, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(170)))
            h.addView(ui.tv(if (ownPhoto) "Your photo of this vehicle." else "Reference picture from Wikipedia. Shown for orientation only; your car may differ.", 11f, Ui.DIM), ui.lp(4))
            h.addView(ownPhotoButton(), ui.lp(4))
        } else {
            h.addView(ui.tv(if (searching) "Finding a reference picture…" else if (pictureFailed) "No reference picture found." else "", 12.5f, Ui.DIM).apply { tag = "refstatus" })
            if (!searching) h.addView(ui.btn("Find reference image", Ui.CARD) { pictureFailed = false; findPicture() }, ui.lp(4))
            if (pictureFailed) h.addView(ui.btn("Search the web", Ui.CARD) {
                try { a.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(RefImage.webSearchUrl(make, model)))) } catch (_: Exception) {}
            }, ui.lp(4))
            h.addView(ownPhotoButton(), ui.lp(4))
        }
    }

    private fun findPicture() {
        if (searching) return
        searching = true; drawImage()
        val key = pictureKey; val mk = make; val md = model
        Thread {
            val bmp = try { RefImage.find(mk, md) } catch (_: Exception) { null }
            handler.post {
                searching = false
                if (key == pictureKey && dlg.isShowing && !ownPhoto) { picture = bmp; pictureFailed = bmp == null; if (step == 3) drawImage() }
            }
        }.start()
    }

    private fun drawFuels(box: LinearLayout) {
        box.removeAllViews()
        val offered = suggested()
        val order = offered + Fuels.all.map { it.name }.filter { it !in offered }
        for (n in order) {
            val sel = n == fuel
            box.addView(LinearLayout(a).apply {
                tag = "fuel:$n"; gravity = Gravity.CENTER_VERTICAL
                setPadding(ui.dp(4), ui.dp(13), ui.dp(4), ui.dp(13))
                addView(ui.tv(n, 16f, if (sel) Ui.CYAN else Ui.WHITE, sel), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                if (n in offered) addView(ui.tv("offered", 11f, Ui.DIM).apply { setPadding(0, 0, ui.dp(10), 0) })
                if (sel) addView(ui.iconView(Ic.CHECK, Ui.CYAN, 20))
                setOnClickListener { fuel = n; drawFuels(box); specBox?.let { drawFields(it) } }
            })
        }
    }

    private fun drawFields(box: LinearLayout) {
        val sp = Fuels.get(fuel); val noEngine = sp.kind == "ev" || sp.kind == "h2"
        val keepName = nameE?.text?.toString(); val keepYear = yearE?.text?.toString()
        box.removeAllViews()
        nameE = ui.edit("$make $model", keepName ?: "").also { box.addView(ui.labeled("Vehicle name (optional)", it), ui.lp(6)) }
        yearE = ui.edit("2022", keepYear ?: "", true).also { box.addView(ui.labeled("Year", it), ui.lp(6)) }
        dispE = null
        if (!noEngine) dispE = ui.edit("litres", "%.1f".format(java.util.Locale.US, VehicleCatalog.defaultDisp(modelCatalog, fuel))).also { box.addView(ui.labeled("Engine displacement (L)", it), ui.lp(6)) }
        val tankLabel = when (sp.kind) { "ev" -> "Battery capacity (kWh)"; "h2" -> "Hydrogen tank capacity (kg)"; else -> "Tank capacity (${sp.unit})" }
        tankE = ui.edit(sp.unit, "%.1f".format(java.util.Locale.US, VehicleCatalog.defaultTank(modelCatalog, fuel))).also { box.addView(ui.labeled(tankLabel, it), ui.lp(6)) }
        gasE = null
        Fuels.gasOf(fuel)?.let { g ->
            gasE = ui.edit(g.unit, "%.1f".format(java.util.Locale.US, if (g.unit == "kg") 12.0 else 40.0)).also { box.addView(ui.labeled("${g.name} tank (${g.unit})", it), ui.lp(6)) }
        }
        box.addView(ui.hint("Typical values for this model. Change them if your car differs; everything can be edited later in Garage.", 11.5f), ui.lp(6))
    }

    private fun register() {
        val v = Vehicle()
        v.make = make; v.model = model
        v.name = nameE?.text?.toString()?.trim().orEmpty().ifBlank { "$make $model" }
        v.year = yearE?.text?.toString()?.trim()?.toIntOrNull() ?: 0
        v.fuel = fuel
        val sp = Fuels.get(fuel)
        dispE?.num()?.let { v.dispL = it }
        tankE?.num()?.let { v.tankL = it }
        if (Fuels.gasOf(fuel) != null) gasE?.num()?.let { v.gasTank = it }
        if (sp.diesel) { v.ve = 0.9; v.rpmLimit = 4500 } else v.rpmLimit = 6000
        Db.saveVehicle(v)
        Prefs.setVehicleClass(v.id, makeCatalog?.vehicleClass ?: "Car")
        picture?.let { RefImage.save(a, v.id, it) }
        RoadAssist.reloadUserData()
        Maint.loadDefaults(v)
        Prefs.activeVehicle = v.id
        ObdManager.reloadVehicle()
        dlg.dismiss()
        onDone()
    }
}
