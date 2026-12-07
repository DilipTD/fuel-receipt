package com.dilip.carobd

import org.json.JSONObject

/**
 * Fuel properties used for consumption and CO2. density = grams per sale unit (litre, or kg for gases and hydrogen).
 * kind: petrol, diesel, gas (CNG/LPG/LNG/methane), hybrid (engine plus battery), ev (battery only), h2 (hydrogen fuel cell).
 */
class FuelSpec(
    val name: String,
    val afr: Double,
    val density: Double,
    val co2PerUnit: Double,
    val lambda: Double,
    val unit: String,
    val kind: String = "petrol",
    val note: String = ""
) {
    /** Lean-burn compression-ignition fuels (diesel, biodiesel) run with excess air. */
    val diesel: Boolean get() = lambda > 1.2
}

object Fuels {
    val all = listOf(
        FuelSpec("Petrol", 14.7, 745.0, 2.31, 1.0, "L", "petrol", "Regular petrol / gasoline"),
        FuelSpec("Premium petrol", 14.7, 755.0, 2.35, 1.0, "L", "petrol", "High-octane petrol"),
        FuelSpec("E10 petrol", 14.1, 748.0, 2.26, 1.0, "L", "petrol", "Petrol with up to 10 % ethanol"),
        FuelSpec("E20 petrol", 14.0, 755.0, 2.20, 1.0, "L", "petrol", "Petrol with up to 20 % ethanol"),
        FuelSpec("E85 flex-fuel", 9.8, 785.0, 1.65, 1.0, "L", "petrol", "85 % ethanol, flex-fuel engines only"),
        FuelSpec("Ethanol (E100)", 9.0, 789.0, 1.51, 1.0, "L", "petrol", "Pure ethanol engines"),
        FuelSpec("Methanol (M100)", 6.4, 792.0, 1.09, 1.0, "L", "petrol", "Pure methanol engines"),
        FuelSpec("Diesel", 14.5, 832.0, 2.68, 1.8, "L", "diesel", "Regular diesel"),
        FuelSpec("Premium diesel", 14.5, 835.0, 2.68, 1.8, "L", "diesel", "High-cetane diesel"),
        FuelSpec("Biodiesel B20", 14.3, 840.0, 2.58, 1.8, "L", "diesel", "20 % biodiesel blend"),
        FuelSpec("Biodiesel B100", 12.5, 880.0, 2.45, 1.8, "L", "diesel", "Pure biodiesel"),
        FuelSpec("CNG", 17.2, 1000.0, 2.75, 1.0, "kg", "gas", "Compressed natural gas"),
        FuelSpec("Methane / biogas", 17.2, 1000.0, 2.75, 1.0, "kg", "gas", "Biomethane or methane gas"),
        FuelSpec("LNG", 16.9, 1000.0, 2.75, 1.0, "kg", "gas", "Liquefied natural gas"),
        FuelSpec("LPG", 15.5, 540.0, 1.51, 1.0, "L", "gas", "Autogas / propane-butane"),
        FuelSpec("Hybrid (petrol)", 14.7, 745.0, 2.31, 1.0, "L", "hybrid", "Petrol engine with a battery"),
        FuelSpec("Plug-in hybrid (petrol)", 14.7, 745.0, 2.31, 1.0, "L", "hybrid", "Petrol engine with a chargeable battery"),
        FuelSpec("Hybrid (diesel)", 14.5, 832.0, 2.68, 1.8, "L", "hybrid", "Diesel engine with a battery"),
        FuelSpec("Electric (EV)", 0.0, 0.0, 0.71, 1.0, "kWh", "ev", "Battery electric"),
        FuelSpec("Petrol + CNG (bi-fuel)", 14.7, 745.0, 2.31, 1.0, "L", "dual", "Petrol engine with a second CNG tank; fill each tank separately"),
        FuelSpec("Petrol + LPG (bi-fuel)", 14.7, 745.0, 2.31, 1.0, "L", "dual", "Petrol engine with a second LPG tank; fill each tank separately"),
        FuelSpec("Diesel + CNG (dual fuel)", 14.5, 832.0, 2.68, 1.8, "L", "dual", "Diesel engine that also runs on CNG; fill each tank separately"),
        FuelSpec("Hydrogen (fuel cell)", 0.0, 0.0, 0.0, 1.0, "kg", "h2", "Hydrogen fuel-cell electric")
    )

    /** Second (gas) tank of a bi-fuel car, or null for single-fuel cars. */
    fun gasOf(n: String): FuelSpec? = when (n) {
        "Petrol + CNG (bi-fuel)", "Diesel + CNG (dual fuel)" -> all.first { it.name == "CNG" }
        "Petrol + LPG (bi-fuel)" -> all.first { it.name == "LPG" }
        else -> null
    }

    fun get(n: String) = all.firstOrNull { it.name == n } ?: all[0]

    /** Fuel names an ECU reports through the standard "fuel type" data (PID 51), mapped onto this list. */
    fun fromObd(code: Int): String? = when (code) {
        1, 9 -> "Petrol"; 2, 10 -> "Methanol (M100)"; 3, 11 -> "Ethanol (E100)"; 4, 23 -> "Diesel"
        5, 7, 12, 14 -> "LPG"; 6, 13 -> "CNG"; 8, 15 -> "Electric (EV)"
        17, 18, 20, 21, 22 -> "Hybrid (petrol)"; 19 -> "Hybrid (diesel)"; 16 -> "Plug-in hybrid (petrol)"
        else -> null
    }

    /**
     * Fuel types usually offered for a make, most common first. Matches on the make the user typed
     * (any case, partial words allowed); an unknown make gives an empty list.
     */
    fun suggestFor(make: String): List<String> {
        val m = make.trim().lowercase()
        if (m.length < 2) return emptyList()
        val table = listOf(
            listOf("tesla", "rivian", "lucid", "polestar", "nio", "xpeng", "ola", "ather") to listOf("Electric (EV)"),
            listOf("byd") to listOf("Electric (EV)", "Plug-in hybrid (petrol)"),
            listOf("toyota", "lexus") to listOf("Hybrid (petrol)", "Petrol", "Diesel", "Plug-in hybrid (petrol)", "Hydrogen (fuel cell)", "Electric (EV)"),
            listOf("honda", "acura") to listOf("Petrol", "Hybrid (petrol)", "Premium petrol", "Electric (EV)"),
            listOf("hyundai", "genesis") to listOf("Petrol", "Diesel", "Hybrid (petrol)", "CNG", "Electric (EV)", "Hydrogen (fuel cell)"),
            listOf("kia") to listOf("Petrol", "Diesel", "Hybrid (petrol)", "Plug-in hybrid (petrol)", "Electric (EV)"),
            listOf("maruti", "suzuki") to listOf("Petrol", "CNG", "Hybrid (petrol)", "E20 petrol"),
            listOf("tata") to listOf("Petrol", "Diesel", "CNG", "Electric (EV)"),
            listOf("mahindra") to listOf("Diesel", "Petrol", "Electric (EV)"),
            listOf("ford") to listOf("Petrol", "Diesel", "E85 flex-fuel", "Hybrid (petrol)", "Electric (EV)"),
            listOf("chevrolet", "chevy", "gmc", "buick", "cadillac", "ram", "jeep", "dodge", "chrysler") to
                listOf("Petrol", "E85 flex-fuel", "Diesel", "Electric (EV)"),
            listOf("volkswagen", "vw", "skoda", "seat", "cupra", "audi", "porsche") to
                listOf("Petrol", "Diesel", "Premium petrol", "CNG", "Plug-in hybrid (petrol)", "Electric (EV)"),
            listOf("bmw", "mini", "mercedes", "benz", "volvo", "land rover", "jaguar") to
                listOf("Premium petrol", "Diesel", "Plug-in hybrid (petrol)", "Hybrid (diesel)", "Electric (EV)"),
            listOf("renault", "nissan", "peugeot", "citroen", "opel", "vauxhall", "fiat") to
                listOf("Petrol", "Diesel", "LPG", "E85 flex-fuel", "Hybrid (petrol)", "Electric (EV)"),
            listOf("dacia") to listOf("Petrol", "LPG", "Diesel", "Electric (EV)"),
            listOf("mg", "morris garages", "jsw") to listOf("Petrol", "Hybrid (petrol)", "Plug-in hybrid (petrol)", "Electric (EV)"),
            listOf("isuzu", "ashok", "eicher", "scania", "iveco", "man", "daf", "force", "bharat") to
                listOf("Diesel", "Biodiesel B20", "CNG", "LNG", "Premium diesel"),
            listOf("mazda", "subaru", "mitsubishi") to listOf("Petrol", "Premium petrol", "Diesel", "Hybrid (petrol)")
        )
        for ((keys, fuels) in table)
            if (keys.any { k -> m == k || m.startsWith("$k ") || m.contains(k) && k.length >= 4 }) return fuels
        return emptyList()
    }
}

class Vehicle(var id: Long = 0) {
    var name = "My car"
    var make = ""
    var model = ""
    var year = 0
    var fuel = "Petrol"
    var dispL = 1.2
    var tankL = 40.0
    var ve = 0.85
    var fuelPrice = 100.0
    var fuelCorr = 1.0
    /** Manufacturer / owner rated economy in km per fuel unit (km/L); trips, range, eco score and the fuel log are compared with it. 0 = off. */
    var ratedKmpl = 17.0
    var odoKm = 0.0
    var speedLimit = 90
    var rpmLimit = 4500
    var vin = ""
    var regNo = ""
    var insurer = ""
    var policyNo = ""
    var policyExpiry = 0L
    /** Gas tank size (kg of CNG or litres of LPG) and its price per unit; only used by bi-fuel cars. */
    var gasTank = 0.0
    var gasPrice = 0.0

    val spec: FuelSpec get() = Fuels.get(fuel)
    /** No combustion engine: battery electric or hydrogen fuel cell. */
    val gasSpec: FuelSpec? get() = Fuels.gasOf(fuel)
    val isDual: Boolean get() = gasSpec != null
    val isEv: Boolean get() = spec.kind == "ev" || spec.kind == "h2"
    val isHybrid: Boolean get() = spec.kind == "hybrid"
    val isGas: Boolean get() = spec.kind == "gas"
    val isDiesel: Boolean get() = spec.diesel
    val title: String get() = listOf(name, listOf(make, model).filter { it.isNotBlank() }.joinToString(" "))
        .filter { it.isNotBlank() }.distinct().joinToString(" · ")

    fun toJson(): String = JSONObject().apply {
        put("name", name); put("make", make); put("model", model); put("year", year); put("fuel", fuel)
        put("disp", dispL); put("tank", tankL); put("ve", ve); put("price", fuelPrice); put("corr", fuelCorr); put("rated", ratedKmpl)
        put("odo", odoKm); put("spd", speedLimit); put("rpm", rpmLimit); put("vin", vin)
        put("reg", regNo); put("ins", insurer); put("pol", policyNo); put("polExp", policyExpiry); put("gasTank", gasTank); put("gasPrice", gasPrice)
    }.toString()

    companion object {
        fun fromJson(id: Long, s: String): Vehicle {
            val o = try { JSONObject(s) } catch (_: Exception) { JSONObject() }
            return Vehicle(id).apply {
                name = o.optString("name", name); make = o.optString("make"); model = o.optString("model")
                year = o.optInt("year"); fuel = o.optString("fuel", fuel); dispL = o.optDouble("disp", dispL)
                tankL = o.optDouble("tank", tankL); ve = o.optDouble("ve", ve); fuelPrice = o.optDouble("price", fuelPrice)
                fuelCorr = o.optDouble("corr", 1.0); ratedKmpl = o.optDouble("rated", 17.0); odoKm = o.optDouble("odo", 0.0)
                speedLimit = o.optInt("spd", 90); rpmLimit = o.optInt("rpm", 4500); vin = o.optString("vin")
                regNo = o.optString("reg"); insurer = o.optString("ins"); policyNo = o.optString("pol"); policyExpiry = o.optLong("polExp"); gasTank = o.optDouble("gasTank", 0.0); gasPrice = o.optDouble("gasPrice", 0.0)
            }
        }
    }
}
