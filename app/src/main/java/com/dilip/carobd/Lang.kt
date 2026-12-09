package com.dilip.carobd

import android.app.Activity
import android.content.res.Configuration
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.drawable.BitmapDrawable
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import java.util.Locale

/** Interface language. English is built in; Hindi covers the main labels (the rest stays English). */
object Lang {
    val options = listOf("system" to "System default", "en" to "English", "hi" to "हिन्दी (Hindi)")
    val code: String get() {
        val p = Prefs.language
        if (p != "system") return p
        return if (Locale.getDefault().language == "hi") "hi" else "en"
    }
    val locale: Locale get() = if (code == "hi") Locale("hi", "IN") else Locale.getDefault()

    fun t(s: String): String {
        if (code != "hi" || s.isEmpty()) return s
        return HI[s] ?: HI[s.trim()] ?: SPOKEN[s] ?: s
    }

    /** Spoken road alerts in Hindi (the voice reads these when the app language is Hindi). */
    private val SPOKEN = mapOf(
        "Dead end ahead" to "आगे बंद सड़क है", "Roundabout ahead, give way" to "आगे गोल चक्कर है, रास्ता दें", "Mini roundabout ahead" to "आगे छोटा गोल चक्कर है",
        "Stop sign ahead, be ready to stop" to "आगे स्टॉप साइन है, रुकने के लिए तैयार रहें", "Give way ahead" to "आगे रास्ता देना है", "Tunnel ahead, headlights on" to "आगे सुरंग है, हेडलाइट चालू करें",
        "Steep hill ahead" to "आगे तीखी ढलान है", "Water crossing ahead, slow down" to "आगे पानी का रास्ता है, धीरे चलें", "Road work ahead, slow down" to "आगे सड़क का काम है, धीरे चलें",
        "Pedestrian crossing ahead" to "आगे पैदल पार पथ है", "Rumble strips ahead, slow down" to "आगे रंबल स्ट्रिप है, धीरे चलें", "Dangerous junction ahead" to "आगे खतरनाक चौराहा है",
        "Slippery road ahead" to "आगे फिसलन भरी सड़क है", "Falling rocks area ahead" to "आगे पत्थर गिरने का क्षेत्र है", "Road narrows ahead" to "आगे सड़क संकरी है",
        "Animals on the road ahead" to "आगे सड़क पर जानवर हैं", "Waterlogging ahead" to "आगे जलभराव है", "Traffic signal ahead, be ready to stop" to "आगे ट्रैफिक सिग्नल है, रुकने के लिए तैयार रहें",
        "Speed camera ahead" to "आगे स्पीड कैमरा है", "Level crossing ahead, be ready to stop" to "आगे रेलवे क्रॉसिंग है, रुकने के लिए तैयार रहें", "Toll plaza ahead" to "आगे टोल प्लाज़ा है",
        "School zone ahead, drive carefully" to "आगे स्कूल क्षेत्र है, सावधानी से चलें", "Hospital zone ahead, keep quiet and slow" to "आगे अस्पताल क्षेत्र है, शांत और धीरे चलें",
        "Speed breaker ahead" to "आगे स्पीड ब्रेकर है", "Pothole ahead" to "आगे गड्ढा है", "Over speed limit." to "गति सीमा से ऊपर।", "Voice alerts are working" to "वॉइस अलर्ट काम कर रहे हैं",
        "Roundabout ahead" to "आगे गोल चक्कर है", "Tunnel ahead" to "आगे सुरंग है", "Stop sign ahead" to "आगे स्टॉप साइन है"
    )

    private val HI = mapOf(
        "Home" to "होम", "Drives" to "ड्राइव", "Fuel" to "ईंधन", "Nav" to "नेविगेट", "Navigate" to "नेविगेट", "More" to "और",
        "My car" to "मेरी कार", "Settings" to "सेटिंग्स", "Save settings" to "सेटिंग्स सहेजें", "Settings saved" to "सेटिंग्स सहेजी गईं",
        "Connect" to "कनेक्ट", "Connection" to "कनेक्शन", "Trips" to "यात्राएँ", "Alerts" to "अलर्ट", "Driving" to "ड्राइविंग",
        "Auto" to "ऑटो", "Data" to "डेटा", "About" to "परिचय", "Garage" to "गैराज", "Fuel log" to "ईंधन लॉग", "Maintenance" to "रखरखाव",
        "Live data" to "लाइव डेटा", "Gauges" to "गेज", "Diagnosis" to "निदान", "Diagnostics" to "निदान", "Drive mode" to "ड्राइव मोड",
        "Car health" to "कार की सेहत", "Driving style" to "ड्राइविंग शैली", "Performance" to "प्रदर्शन", "Battery" to "बैटरी",
        "HUD" to "HUD", "Parking" to "पार्किंग", "Permissions" to "अनुमतियाँ", "Privacy & legal" to "गोपनीयता और कानूनी",
        "Documents" to "दस्तावेज़", "Backup & cloud" to "बैकअप और क्लाउड", "Road assistant" to "रोड सहायक", "Tools" to "उपकरण",
        "Driving replay" to "ड्राइविंग रीप्ले", "Trip details" to "यात्रा विवरण", "Fill-up" to "फ़िल-अप", "Alert centre" to "अलर्ट केंद्र",
        "Display & units" to "डिस्प्ले और इकाइयाँ", "Corrections" to "सुधार", "Language" to "भाषा", "Theme" to "थीम", "Units" to "इकाइयाँ",
        "System" to "सिस्टम", "Light" to "लाइट", "Dark" to "डार्क", "Currency" to "मुद्रा", "Temperature" to "तापमान", "Pressure" to "दबाव",
        "Torque" to "टॉर्क", "Distance" to "दूरी", "Speed" to "गति", "Time format" to "समय प्रारूप", "Economy unit" to "माइलेज इकाई",
        "Fuel volume" to "ईंधन मात्रा", "FAQ" to "सामान्य प्रश्न", "Help & FAQ" to "मदद और सामान्य प्रश्न", "Calculator" to "कैलकुलेटर",
        "Trip cost" to "यात्रा खर्च", "Consumption" to "खपत", "Required fuel" to "ज़रूरी ईंधन", "All" to "सभी", "General" to "सामान्य",
        "Function" to "फ़ंक्शन", "Troubleshooting" to "समस्या निवारण", "Data & privacy" to "डेटा और गोपनीयता",
        "Speed correction" to "गति सुधार", "Battery voltage measurement" to "बैटरी वोल्टेज मापन",
        "Fuel efficiency correction" to "ईंधन दक्षता सुधार", "Calculate" to "गणना करें", "Result" to "परिणाम", "Total cost" to "कुल खर्च",
        "Fuel price" to "ईंधन मूल्य", "Fuel needed" to "ईंधन चाहिए", "Cancel" to "रद्द करें", "Delete" to "हटाएँ", "Save" to "सहेजें",
        "Edit" to "संपादित करें", "Add" to "जोड़ें", "Share" to "साझा करें", "Search" to "खोजें", "Events on this drive" to "इस ड्राइव की घटनाएँ",
        "Rapid acceleration" to "तेज़ त्वरण", "Rapid deceleration (hard braking)" to "तेज़ मंदन (हार्ड ब्रेकिंग)", "Sudden braking" to "अचानक ब्रेक",
        "Over speed" to "ओवर स्पीड", "Engine" to "इंजन", "Coolant" to "कूलेंट", "Distance driven" to "तय की गई दूरी",
        "Service history" to "सर्विस इतिहास", "Home Assistant" to "होम असिस्टेंट", "Custom PIDs" to "कस्टम PID", "Connecting…" to "कनेक्ट हो रहा है…",
        "Connected" to "कनेक्ट हो गया", "Disconnected" to "डिस्कनेक्ट", "Start" to "शुरू", "Stop" to "रोकें", "Reset" to "रीसेट",
        "View" to "दृश्य", "Cards" to "कार्ड", "Dials" to "डायल", "List" to "सूची", "Tiles" to "टाइल", "Words" to "शब्द",
        "normal" to "सामान्य", "a little low" to "थोड़ा कम", "a little high" to "थोड़ा ज़्यादा", "too low" to "बहुत कम", "too high" to "बहुत ज़्यादा",
        "higher than usual for your car" to "आपकी कार के लिए सामान्य से ज़्यादा", "lower than usual for your car" to "आपकी कार के लिए सामान्य से कम",
        "still warming up" to "अभी गर्म हो रहा है", "check-engine lamp is ON" to "चेक-इंजन लैंप चालू है", "fuel system fault" to "ईंधन सिस्टम में खराबी",
        "still in open loop" to "अभी ओपन लूप में", "Usual:" to "सामान्य:"
    )

    fun ttsLocale(): Locale = locale
}

/** System / light / dark appearance. Light uses a hue-preserving colour inversion on the root view. */
object Theme {
    val options = listOf("system" to "System setting", "light" to "Light mode", "dark" to "Dark mode", "ios_dark" to "iOS 27 Dark (glass)", "ios_light" to "iOS 27 Light")
    private val INV = floatArrayOf(
        0.574f, -1.430f, -0.144f, 0f, 255f,
        -0.426f, -0.430f, -0.144f, 0f, 255f,
        -0.426f, -1.430f, 0.856f, 0f, 255f,
        0f, 0f, 0f, 1f, 0f
    )
    var applied = ""

    private fun c(h: String) = android.graphics.Color.parseColor(h)

    /** Colour set for the chosen theme. The iOS light set is pre-inverted, so the light filter turns it into iOS greys and white cards. */
    fun palette() {
        when (Prefs.theme) {
            "ios_dark" -> { Ui.BG = c("#000000"); Ui.CARD = c("#1C1C1E"); Ui.STROKE = c("#2C2C2E"); Ui.ACC = c("#0A84FF"); Ui.SEL = c("#12335A")
                Ui.DIM = c("#98989F"); Ui.GOOD = c("#30D158"); Ui.WARN = c("#FF9F0A"); Ui.BAD = c("#FF453A"); Ui.CYAN = c("#64D2FF")
                Ui.VIOLET = c("#BF5AF2"); Ui.ORANGE = c("#FF9F0A"); Ui.PINK = c("#FF375F"); Ui.RAD = 20 }
            "ios_light" -> { Ui.BG = c("#0C0C11"); Ui.CARD = c("#000000"); Ui.STROKE = c("#19191E"); Ui.ACC = c("#2BA5FF"); Ui.SEL = c("#0C1C35")
                Ui.DIM = c("#707075"); Ui.GOOD = c("#008618"); Ui.WARN = c("#BC5200"); Ui.BAD = c("#FF7267"); Ui.CYAN = c("#037EB7")
                Ui.VIOLET = c("#CE71FD"); Ui.ORANGE = c("#AC4C00"); Ui.PINK = c("#FF729A"); Ui.RAD = 20 }
            else -> { Ui.BG = c("#0A0F14"); Ui.CARD = c("#131B24"); Ui.STROKE = c("#233140"); Ui.ACC = c("#2F80ED"); Ui.SEL = c("#17406E")
                Ui.DIM = c("#8E9BAA"); Ui.GOOD = c("#1FA463"); Ui.WARN = c("#FFB300"); Ui.BAD = c("#E5484D"); Ui.CYAN = c("#00D4E8")
                Ui.VIOLET = c("#8E6BFF"); Ui.ORANGE = c("#FF8A3D"); Ui.PINK = c("#FF5C93"); Ui.RAD = 12 }
        }
    }

    fun isLight(act: Activity): Boolean = when (Prefs.theme) {
        "light", "ios_light" -> true
        "system" -> (act.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) != Configuration.UI_MODE_NIGHT_YES
        else -> false
    }

    private fun paint() = Paint().apply { colorFilter = ColorMatrixColorFilter(ColorMatrix(INV)) }

    fun applyRoot(act: Activity, root: View) {
        val light = isLight(act)
        applied = Prefs.theme + Prefs.language
        if (light) root.setLayerType(View.LAYER_TYPE_HARDWARE, paint())
        else root.setLayerType(View.LAYER_TYPE_NONE, null)
        val flag = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or (if (android.os.Build.VERSION.SDK_INT >= 26) View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR else 0)
        @Suppress("DEPRECATION")
        act.window.decorView.systemUiVisibility = if (light) act.window.decorView.systemUiVisibility or flag
        else act.window.decorView.systemUiVisibility and flag.inv()
        act.window.statusBarColor = if (light) android.graphics.Color.WHITE else Ui.BG
        act.window.navigationBarColor = if (light) android.graphics.Color.WHITE else Ui.CARD
    }

    /** Maps and photos must not be inverted: apply the same (self-inverse) filter to cancel the root filter. */
    fun counter(act: Activity, v: View) {
        if (!isLight(act)) return
        if ((v is TileMapView || v is LogoView || (v is ImageView && v.drawable is BitmapDrawable)) && v.layerType != View.LAYER_TYPE_HARDWARE) {
            v.setLayerType(View.LAYER_TYPE_HARDWARE, paint())
        }
        if (v is ViewGroup) for (i in 0 until v.childCount) counter(act, v.getChildAt(i))
    }
}
