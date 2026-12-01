package com.dilip.carobd

/**
 * Built-in list of manufacturers and models for the Add vehicle wizard. The figures are typical values to
 * pre-fill the form (fuel types offered, engine size, tank litres or battery kWh); every one can be changed.
 * A make or model that is not listed is added with Manual Entry.
 */
class CatalogModel(val name: String, val fuels: List<String>, val dispL: Double, val tankL: Double, val kwh: Double)

class CatalogMake(val name: String, val vehicleClass: String, val models: List<CatalogModel>)

object VehicleCatalog {
    /** Fuel letters used in the table below. */
    private val code = mapOf(
        'P' to "Petrol", 'R' to "Premium petrol", 'D' to "Diesel", 'C' to "CNG", 'L' to "LPG", 'H' to "Hybrid (petrol)",
        'F' to "Plug-in hybrid (petrol)", 'S' to "Hybrid (diesel)", 'E' to "Electric (EV)", 'X' to "Hydrogen (fuel cell)", 'A' to "E85 flex-fuel"
    )

    // "Make[=Truck]" header, then lines  Model|fuel letters|engine L|tank L|battery kWh (last one optional).
    private const val DATA = """
Abarth
595|P|1.4|35
Acura
ILX|R|2.4|50
MDX|R|3.5|73
RDX|R|2.0|68
TLX|R|2.0|64
Alfa Romeo
Giulia|P,R|2.0|58
Giulietta|P,D|1.4|60
Stelvio|P,R|2.0|64
Alpheon
Manual Entry only|P|1.5|45
Aston Martin
DB11|R|4.0|78
DBX|R|4.0|85
Vantage|R|4.0|73
Ashok Leyland=Truck
Bada Dost|D|2.2|60
Boss|D|3.9|120
Dost|D|1.5|40
Ecomet|D|5.7|200
Partner|D|2.2|60
Audi
A3|P,R,D|1.4|50
A4|P,R,D|2.0|54
A6|P,R,D|2.0|63
Q3|P,R,D|1.4|60
Q5|P,R,D|2.0|70
Q7|P,R,D|3.0|75
Q8 e-tron|E|0|0|114
e-tron GT|E|0|0|93
Bentley
Bentayga|R|4.0|85
Continental GT|R|4.0|90
Flying Spur|R|4.0|90
BMW
3 Series|P,R,D,F|2.0|59|
5 Series|P,R,D,F|2.0|68
7 Series|R,D,F|3.0|78
X1|P,R,D|2.0|51
X3|P,R,D|2.0|65
X5|R,D,F|3.0|80
X7|R,D|3.0|80
i4|E|0|0|81
iX|E|0|0|105
iX1|E|0|0|65
Borgward
BX7|P|2.0|58
Bugatti
Chiron|R|8.0|100
Veyron|R|8.0|100
Buick
Enclave|P|3.6|74
Encore|P|1.4|53
Envision|P|2.0|60
BYD
Atto 3|E|0|0|60
Seal|E|0|0|82
Sealion 7|E|0|0|82
e6|E|0|0|71
Han|E,F|0|0|85
Cadillac
CT5|R|2.0|60
Escalade|P,D|6.2|98
XT5|P|2.0|74
Lyriq|E|0|0|102
Chery
Tiggo 7|P|1.5|51
Tiggo 8|P|1.6|56
Arrizo 5|P|1.5|45
Chevrolet
Beat|P,D,L|1.0|35
Spark|P|1.0|35
Cruze|P,D|1.4|60
Tavera|D|2.5|55
Aveo|P|1.4|45
Camaro|R|2.0|72
Malibu|P|1.5|61
Equinox|P|1.5|56
Silverado|P,D,A|5.3|98
Tahoe|P,A|5.3|91
Bolt EV|E|0|0|65
Chrysler
300|P,A|3.6|72
Pacifica|P,F|3.6|68
Citroen
C3|P,E|1.2|45|29
C3 Aircross|P,D|1.2|45
C5 Aircross|P,D|1.6|52
eC3|E|0|0|29
Basalt|P|1.2|45
Dacia
Sandero|P,L|1.0|50
Duster|P,D,L|1.3|50
Jogger|P,L,H|1.0|50
Spring|E|0|0|27
Dodge
Charger|P|3.6|70
Challenger|R|5.7|70
Durango|P|3.6|93
Eicher=Truck
Pro 2049|D|2.0|60
Pro 3015|D|3.8|120
Pro 6025|D|5.1|200
Fiat
Punto|P,D|1.2|45
Linea|P,D|1.4|45
500|P,E|1.0|35
Panda|P,C|1.2|37
Ford
Figo|P,D|1.2|40
Aspire|P,D|1.2|40
EcoSport|P,D|1.5|52
Endeavour|D|2.0|80
Fiesta|P,D|1.5|45
Focus|P,D|1.5|55
Mustang|R,A|5.0|61
Mustang Mach-E|E|0|0|91
F-150|P,D,A|3.5|98
Ranger|D,P|2.0|80
Escape|P,H,F|2.5|57
Explorer|P,H|2.3|68
Force
Gurkha|D|2.6|63
Traveller|D|2.6|70
Trax|D|2.6|60
Genesis
G70|R|2.0|60
G80|R|2.5|65
GV70|R|2.5|66
GV80|R|2.5|80
GMC
Sierra|P,D,A|5.3|98
Yukon|P,A|5.3|98
Acadia|P|2.5|73
Hindustan Motors
Ambassador|P,D|1.5|40
Honda
Amaze|P,D|1.2|35
Brio|P|1.2|35
City|P,H,D|1.5|40
Civic|P,D|1.8|47
Jazz|P|1.2|40
Elevate|P|1.5|40
WR-V|P,D|1.2|40
BR-V|P,D|1.5|42
Mobilio|P,D|1.5|42
Accord|P,H|1.5|56
CR-V|P,H,D|1.5|53
HR-V|P,H|1.5|40
Fit|P,H|1.3|40
Hyundai
Santro|P,C|1.1|35
Grand i10 Nios|P,C|1.2|37
i10|P|1.1|36
i20|P,D|1.2|37
Aura|P,C,D|1.2|37
Exter|P,C|1.2|37
Venue|P,D|1.2|45
Verna|P,D|1.5|45
Creta|P,D,E|1.5|50|51
Alcazar|P,D|1.5|50
Tucson|P,D|2.0|54
Elantra|P,D|1.5|50
Kona Electric|E|0|0|39
Ioniq 5|E|0|0|72
Ioniq 6|E|0|0|77
Nexo|X|0|0|0
Sonata|P,H|2.0|60
Santa Fe|P,D,H|2.5|67
Isuzu
D-Max|D|1.9|76
MU-X|D|1.9|80
V-Cross|D|1.9|76
Jaguar
XE|P,R,D|2.0|56
XF|P,R,D|2.0|63
F-Pace|P,R,D|2.0|66
I-Pace|E|0|0|90
Jeep
Compass|P,D|1.4|60
Meridian|D|2.0|60
Wrangler|P|2.0|81
Grand Cherokee|P,F|2.0|87
Renegade|P,D|1.4|55
Avenger|P,E|1.2|44|54
Kia
Seltos|P,D|1.5|50
Sonet|P,D|1.2|45
Carens|P,D|1.5|45
Carnival|D|2.2|72
Syros|P,D|1.0|45
Sportage|P,D,H|1.6|54
Sorento|P,D,H|2.2|67
Niro|H,F,E|1.6|42|64
EV6|E|0|0|77
EV9|E|0|0|99
Lamborghini
Huracan|R|5.2|83
Urus|R|4.0|85
Land Rover
Defender|R,D|2.0|90
Discovery|R,D|3.0|89
Discovery Sport|R,D|2.0|65
Range Rover|R,D,F|3.0|90
Range Rover Evoque|R,D|2.0|67
Range Rover Velar|R,D|2.0|65
Lexus
ES|H|2.5|50
NX|H,F|2.5|55
RX|H,P|2.5|65
LX|D,P|3.3|93
UX|H|2.0|43
Lotus
Emira|R|3.5|50
Eletre|E|0|0|112
Mahindra
Thar|D,P|2.2|57
Scorpio-N|D,P|2.2|57
Scorpio Classic|D|2.2|60
XUV700|D,P|2.2|60
XUV 3XO|P,D|1.2|42
XUV300|P,D|1.2|42
XUV400|E|0|0|39
Bolero|D|1.5|60
Bolero Neo|D|1.5|50
Marazzo|D|1.5|45
KUV100|P,D|1.2|35
TUV300|D|1.5|60
BE 6|E|0|0|59
XEV 9e|E|0|0|59
Roxx|D,P|2.2|57
Maruti Suzuki
Alto 800|P,C|0.8|35
Alto K10|P,C|1.0|27
S-Presso|P,C|1.0|27
Wagon R|P,C|1.0|32
Celerio|P,C|1.0|32
Swift|P,C|1.2|37
Dzire|P,C|1.2|37
Baleno|P,C|1.2|37
Ignis|P|1.2|32
Ertiga|P,C|1.5|45
XL6|P,C|1.5|45
Brezza|P,C|1.5|48
Fronx|P,C|1.2|37
Grand Vitara|P,C,H|1.5|45
Invicto|H|2.0|52
Jimny|P|1.5|40
Eeco|P,C|1.2|32
Ciaz|P|1.5|43
Ritz|P,D|1.2|43
Omni|P,L|0.8|36
Gypsy|P|1.3|40
Mazda
Mazda2|P|1.5|44
Mazda3|P,R|2.0|51
Mazda6|P,D|2.5|62
CX-3|P|2.0|48
CX-5|P,D|2.5|56
CX-30|P|2.0|51
MX-5|P|2.0|45
MX-30|E|0|0|35
Mercedes-Benz
A-Class|R,D|1.3|51
C-Class|R,D,F|2.0|66
E-Class|R,D,F|2.0|66
S-Class|R,D,F|3.0|76
GLA|R,D|1.3|51
GLC|R,D,F|2.0|66
GLE|R,D,F|3.0|85
GLS|R,D|3.0|90
G-Class|R,D|4.0|100
EQB|E|0|0|70
EQE|E|0|0|90
EQS|E|0|0|108
MG
Hector|P,D,H|1.5|60
Astor|P|1.5|48
Gloster|D|2.0|75
ZS EV|E|0|0|50
Comet EV|E|0|0|17
Windsor EV|E|0|0|38
Mini
Cooper|R|1.5|44
Countryman|R,D,F|2.0|51
Clubman|R|1.5|48
Cooper SE|E|0|0|33
Mitsubishi
Pajero|D|2.5|88
Pajero Sport|D|2.4|68
Outlander|P,F|2.4|60
Lancer|P|1.5|59
Eclipse Cross|P|1.5|63
ASX|P,D|2.0|63
Nissan
Magnite|P|1.0|40
Kicks|P,D|1.5|50
Micra|P,D|1.2|41
Sunny|P,D|1.5|41
Terrano|P,D|1.5|50
X-Trail|P,H|1.5|55
Juke|P|1.0|46
Qashqai|P,H|1.3|55
Leaf|E|0|0|40
Ariya|E|0|0|63
GT-R|R|3.8|74
Opel
Corsa|P,D|1.2|44
Astra|P,D|1.4|52
Mokka|P,E|1.2|44|50
Peugeot
208|P,D|1.2|44
2008|P,D|1.2|44
3008|P,D|1.6|53
5008|P,D|1.6|53
e-208|E|0|0|50
Polestar
Polestar 2|E|0|0|78
Polestar 3|E|0|0|107
Porsche
911|R|3.0|64
Cayenne|R,F|3.0|90
Macan|R,E|2.0|75|95
Panamera|R,F|3.0|75
Taycan|E|0|0|93
Ram
1500|P,A,D|5.7|98
2500|D,P|6.7|132
Renault
Kwid|P|1.0|28
Triber|P|1.0|40
Kiger|P|1.0|40
Duster|P,D|1.5|50
Captur|P,D|1.5|45
Clio|P,D|1.0|42
Megane|P,E|1.3|50|60
Zoe|E|0|0|52
Fluence|P,D|1.6|60
Rivian
R1T|E|0|0|135
R1S|E|0|0|135
Rolls-Royce
Ghost|R|6.7|82
Cullinan|R|6.7|90
Spectre|E|0|0|102
Seat
Ibiza|P,C|1.0|40
Leon|P,D,F|1.5|50
Ateca|P,D|1.5|55
Arona|P,C|1.0|40
Skoda
Rapid|P,D|1.0|55
Slavia|P|1.0|45
Kushaq|P|1.0|50
Kylaq|P|1.0|45
Octavia|P,D|2.0|50
Superb|P,D|2.0|66
Kodiaq|P,D|2.0|58
Karoq|P,D|1.5|55
Fabia|P|1.0|45
Enyaq|E|0|0|77
Subaru
Impreza|P|2.0|50
Forester|P|2.5|63
Outback|P|2.5|63
XV|P|2.0|63
BRZ|P|2.4|50
Suzuki
Swift|P,H|1.2|37
Vitara|P,H|1.4|47
Jimny|P|1.5|40
S-Cross|P,H|1.4|47
Ignis|P|1.2|32
Tata
Tiago|P,C,E|1.2|35|24
Tigor|P,C,E|1.2|35|26
Altroz|P,D,C|1.2|37
Punch|P,C,E|1.2|37|35
Nexon|P,D,C,E|1.2|44|40
Curvv|P,D,E|1.2|44|45
Harrier|D,E|2.0|50|65
Safari|D|2.0|50
Sierra|P,D|1.5|50
Hexa|D|2.2|60
Aria|D|2.2|60
Indica|P,D|1.2|37
Indigo|P,D|1.2|43
Manza|P,D|1.3|44
Bolt|P,D|1.2|37
Zest|P,D|1.2|44
Sumo|D|2.0|55
Ace|D,P,C,E|0.7|30|21
Magic|D,P,C|0.9|35
Movus|D|2.2|60
Tesla
Model 3|E|0|0|60
Model Y|E|0|0|60
Model S|E|0|0|100
Model X|E|0|0|100
Cybertruck|E|0|0|123
Toyota
Etios|P,D|1.5|45
Glanza|P,C|1.2|37
Urban Cruiser Hyryder|H,P,C|1.5|45
Innova Crysta|D,P|2.4|55
Innova Hycross|H,P|2.0|52
Fortuner|D,P|2.8|80
Hilux|D|2.4|80
Camry|H|2.5|50
Corolla Altis|P,H|1.8|50
Corolla|P,H|1.8|50
Yaris|P|1.5|42
Prius|H,F|1.8|43
Vellfire|H|2.5|65
Land Cruiser|D,P|3.3|110
Mirai|X|0|0|0
RAV4|P,H,F|2.5|55
Camry Hybrid|H|2.5|50
Urban Cruiser Taisor|P,C|1.0|37
Volkswagen
Polo|P,D|1.0|40
Vento|P,D|1.0|55
Virtus|P|1.0|45
Taigun|P|1.0|50
Tiguan|P,D|2.0|58
Golf|P,D,F|1.4|50
Passat|P,D|2.0|66
Jetta|P,D|1.4|55
Ameo|P,D|1.2|40
T-Roc|P,D|1.5|50
ID.3|E|0|0|58
ID.4|E|0|0|77
Volvo
XC40|P,D,F,E|2.0|54|78
XC60|P,D,F|2.0|71
XC90|P,D,F|2.0|71
S60|P,D,F|2.0|60
S90|P,D,F|2.0|60
V40|P,D|2.0|62
EX30|E|0|0|69
EX90|E|0|0|107
Xpeng
G6|E|0|0|87
P7|E|0|0|86
"""

    val makes: List<CatalogMake> by lazy { parse(DATA) }

    fun make(name: String): CatalogMake? = makes.firstOrNull { it.name.equals(name.trim(), true) }

    fun model(make: String, model: String): CatalogModel? = make(make)?.models?.firstOrNull { it.name.equals(model.trim(), true) }

    /** The makes whose name contains the typed text (case-insensitive). */
    fun searchMakes(q: String): List<CatalogMake> = makes.filter { it.name.contains(q.trim(), true) }

    fun searchModels(make: CatalogMake?, q: String): List<CatalogModel> =
        (make?.models ?: emptyList()).filter { it.name.contains(q.trim(), true) }

    /** Default values for a model in the chosen fuel: tank in the fuel's own unit, engine size 0 for no-engine fuels. */
    fun defaultTank(m: CatalogModel?, fuel: String): Double {
        val sp = Fuels.get(fuel)
        return when (sp.kind) {
            "ev" -> m?.kwh?.takeIf { it > 0 } ?: 50.0
            "h2" -> 5.0
            else -> if (sp.unit == "kg") 12.0 else m?.tankL?.takeIf { it > 0 } ?: 40.0
        }
    }

    fun defaultDisp(m: CatalogModel?, fuel: String): Double =
        if (Fuels.get(fuel).kind == "ev" || Fuels.get(fuel).kind == "h2") 0.0 else m?.dispL?.takeIf { it > 0 } ?: 1.2

    private fun parse(text: String): List<CatalogMake> {
        val out = ArrayList<CatalogMake>()
        var name = ""; var cls = "Car"; var models = ArrayList<CatalogModel>()
        fun flush() { if (name.isNotEmpty()) out += CatalogMake(name, cls, models) }
        for (raw in text.lines()) {
            val line = raw.trim(); if (line.isEmpty()) continue
            if (!line.contains('|')) {
                flush(); models = ArrayList()
                val p = line.split('=', limit = 2); name = p[0].trim(); cls = p.getOrNull(1)?.trim() ?: "Car"
            } else {
                val p = line.split('|')
                val fuels = p.getOrNull(1).orEmpty().split(',').mapNotNull { c -> c.trim().firstOrNull()?.let { code[it] } }
                if (p[0].startsWith("Manual Entry")) continue
                models += CatalogModel(p[0].trim(), fuels.ifEmpty { listOf("Petrol") }, p.getOrNull(2)?.trim()?.toDoubleOrNull() ?: 0.0,
                    p.getOrNull(3)?.trim()?.toDoubleOrNull() ?: 0.0, p.getOrNull(4)?.trim()?.toDoubleOrNull() ?: 0.0)
            }
        }
        flush()
        return out.sortedBy { it.name.lowercase() }
    }
}
