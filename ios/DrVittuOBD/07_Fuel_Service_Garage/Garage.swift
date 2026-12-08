// ═══════════════════════════════════════════════════════════
// FILE: Garage.swift
// WHAT: Garage: several vehicles, each with its own drives, fill-ups and service data; vehicle
//        catalogue.
// DEBUG: Garage switches the active car; Store reloads its data. Add vehicle UI is
//        AddVehicleView.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import PhotosUI

// MARK: - Garage: several vehicles, each with its own drives, fill-ups and service data

struct GarageCar: Codable, Identifiable, Equatable {
    var id: String          // "main" = the first car (data in the Documents root)
    var name: String
    var detail: String = ""
    var photo: String? = nil
    /// VIN of this car, saved the first time it is read from the car (nil = not known yet). Optional so older garage files still load.
    var vin: String? = nil
}

/// What the app found when the connected car's VIN differs from the active vehicle's saved VIN.
struct VinMismatch: Identifiable {
    let id = UUID()            // makes it usable with SwiftUI alerts
    let found: String          // VIN just read from the car
    let saved: String          // VIN saved for the active vehicle
    let activeName: String     // name of the active vehicle
    let matchId: String?       // id of another saved vehicle with this VIN, if any
    let matchName: String?     // its name
}

enum Garage {
    static var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var activeId: String { get { UserDefaults.standard.string(forKey: "activeCar") ?? "main" } set { UserDefaults.standard.set(newValue, forKey: "activeCar") } }
    static func dir(_ id: String) -> URL {
        if id == "main" { return root }
        let d = root.appendingPathComponent("garage/\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    @MainActor static func list() -> [GarageCar] {
        if let d = try? Data(contentsOf: root.appendingPathComponent("garage.json")), let l = try? JSONDecoder().decode([GarageCar].self, from: d), !l.isEmpty { return l }
        return [GarageCar(id: "main", name: Store.shared.vehicle.name)]
    }
    /// VIN the user chose to keep using in this app run, so the question is not asked again at every reconnect.
    @MainActor static var keptVin = ""

    /// "Lock to this car": compares the VIN read from the car with the active vehicle's saved VIN.
    /// Saves it the first time; returns a mismatch when it differs (nil when equal, unknown or already answered).
    @MainActor static func vinCheck(_ raw: String) -> VinMismatch? {
        let vin = raw.trimmingCharacters(in: .whitespaces).uppercased()        // clean the text read from the car
        guard vin.count >= 11 else { return nil }                              // too short to be a real VIN: ignore
        var cars = list()                                                      // all saved cars
        guard let i = cars.firstIndex(where: { $0.id == activeId }) else { return nil }   // the active car's entry
        let saved = (cars[i].vin ?? "").uppercased()                           // its saved VIN ("" when none)
        if saved.isEmpty { cars[i].vin = vin; save(cars); return nil }         // first time: remember this VIN
        if saved == vin || vin == keptVin { return nil }                       // same car, or the user already said "keep"
        let m = cars.first { $0.id != activeId && ($0.vin ?? "").uppercased() == vin }   // another saved car with this VIN
        return VinMismatch(found: vin, saved: saved, activeName: cars[i].name, matchId: m?.id, matchName: m?.name)
    }

    /// The user picked "Switch": make the matching car active and load its drives, fuel and service data.
    @MainActor static func switchTo(_ id: String) {
        activeId = id                                  // remember the active car
        Store.shared.reloadForActiveVehicle()          // load that car's data into the app
    }

    /// The user picked "Same car – update VIN": save the new VIN on the active car.
    @MainActor static func updateVin(_ vin: String) {
        var cars = list()                                                          // all saved cars
        if let i = cars.firstIndex(where: { $0.id == activeId }) { cars[i].vin = vin; save(cars) }   // overwrite the active one
    }

    static func save(_ l: [GarageCar]) { if let d = try? JSONEncoder().encode(l) { try? d.write(to: root.appendingPathComponent("garage.json"), options: .atomic) } }
}

// MARK: - Built-in catalogue of makes and models (typical figures to pre-fill the form; every one can be changed)

struct CatalogModel: Identifiable { var id: String { name }; let name: String; let fuels: [String]; let dispL: Double; let tankL: Double; let kwh: Double }
struct CatalogMake: Identifiable { var id: String { name }; let name: String; let vclass: String; let models: [CatalogModel] }

enum VehicleCatalog {
    static let code: [Character: String] = ["P": "Petrol", "R": "Premium petrol", "D": "Diesel", "C": "CNG", "L": "LPG", "H": "Hybrid (petrol)",
        "F": "Plug-in hybrid (petrol)", "S": "Hybrid (diesel)", "E": "Electric (EV)", "X": "Hydrogen (fuel cell)", "A": "E85 flex-fuel"]
    static let makes: [CatalogMake] = parse(DATA)

    private static func parse(_ text: String) -> [CatalogMake] {
        var out: [CatalogMake] = []
        var name = "", cls = "Car", models: [CatalogModel] = []
        func flush() { if !name.isEmpty { out.append(CatalogMake(name: name, vclass: cls, models: models)) } }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if !line.contains("|") {
                flush(); models = []
                let p = line.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                name = p[0]; cls = p.count > 1 ? p[1] : "Car"
            } else {
                let p = line.split(separator: "|", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
                if p[0].hasPrefix("Manual Entry") { continue }
                let fuels = (p.count > 1 ? p[1] : "").split(separator: ",").compactMap { s in s.trimmingCharacters(in: .whitespaces).first.flatMap { code[$0] } }
                func num(_ i: Int) -> Double { p.count > i ? Double(p[i]) ?? 0 : 0 }
                models.append(CatalogModel(name: p[0], fuels: fuels.isEmpty ? ["Petrol"] : fuels, dispL: num(2), tankL: num(3), kwh: num(4)))
            }
        }
        flush()
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    static let DATA = """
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
}

struct GarageView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var obd: OBDManager
    @State private var cars = Garage.list()
    @State private var active = Garage.activeId
    @State private var adding = false
    @State private var confirmDelete: GarageCar?

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(cars) { c in
                    HStack(spacing: 12) {
                        if let p = c.photo, let img = Receipts.load(p) {
                            Image(uiImage: img).resizable().scaledToFill().frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 10))
                        } else { IconBadge(icon: vehicleIcon, color: c.id == active ? Theme.acc : Theme.dim, size: 48) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.id == active ? store.vehicle.name : c.name).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                            Text(c.detail.isEmpty ? (c.id == active ? "Active vehicle" : "Tap to switch") : c.detail).font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        if c.id == active { Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.good).font(.system(size: 22)) }
                    }
                    .padding(12).background(c.id == active ? Theme.acc.opacity(0.15) : Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onTapGesture { switchTo(c) }
                    .contextMenu { if c.id != "main" && c.id != active { Button(role: .destructive) { confirmDelete = c } label: { Label("Remove vehicle", systemImage: "trash") } } }
                }
                Button { adding = true } label: {
                    Label("Add vehicle", systemImage: "plus.circle.fill").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Text("Each vehicle keeps its own drives, fill-ups, service schedule and fault-code history. Long-press a vehicle to remove it.").font(.system(size: 11)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Garage").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) { NavigationStack { AddVehicleView { car in cars.append(car); Garage.save(cars); switchTo(car) } } }
        .confirmationDialog("Remove this vehicle and all its data?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let c = confirmDelete { cars.removeAll { $0.id == c.id }; Garage.save(cars); try? FileManager.default.removeItem(at: Garage.dir(c.id)) }; confirmDelete = nil }
        }
        .onAppear { syncActiveName() }
    }

    private func syncActiveName() {
        if let i = cars.firstIndex(where: { $0.id == active }), cars[i].name != store.vehicle.name { cars[i].name = store.vehicle.name; Garage.save(cars) }
    }

    private func switchTo(_ c: GarageCar) {
        guard c.id != active else { return }
        syncActiveName()
        if obd.connected { obd.disconnect() }
        Garage.activeId = c.id; active = c.id
        store.reloadForActiveVehicle()
    }
}

/// Add a vehicle in three steps: make, model, specification.
struct AddVehicleView: View {
    @Environment(\.dismiss) var dismiss
    let onAdd: (GarageCar) -> Void
    @State private var step = 0
    @State private var q = ""
    @State private var make: CatalogMake?
    @State private var model: CatalogModel?
    @State private var manualMake = ""
    @State private var manualModel = ""
    @State private var fuel = "Petrol"
    @State private var gtank = ""
    /// Every fuel type, not only what the catalogue lists for the model.
    private var fuelOptions: [String] {
        var o: [String] = []
        for f in (model?.fuels ?? []) + FuelType.all.map({ $0.name }) + ["Electric (EV)", "Hydrogen (fuel cell)"] where !o.contains(f) { o.append(f) }
        return o
    }
    private var chosenType: FuelType? { FuelType.all.first { $0.name == fuel } }
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var disp = "1.2"
    @State private var tank = "40"
    @State private var odo = ""
    @State private var nick = ""
    @State private var pick: PhotosPickerItem?
    @State private var photo: UIImage?

    var body: some View {
        Form {
            switch step {
            case 0:
                Section("Step 1 of 3 · Manufacturer") {
                    TextField("Search", text: $q)
                    ForEach(VehicleCatalog.makes.filter { q.isEmpty || $0.name.lowercased().contains(q.lowercased()) }) { m in
                        Button { make = m; q = ""; step = 1 } label: { HStack { Text(m.name.loc).foregroundColor(.primary); Spacer(); if m.vclass != "Car" { Text(m.vclass.loc).font(.caption).foregroundColor(.secondary) } } }
                    }
                }
                Section("Not listed") {
                    TextField("Manufacturer", text: $manualMake)
                    Button("Continue with this name") { make = CatalogMake(name: manualMake, vclass: "Car", models: []); step = 1 }.disabled(manualMake.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            case 1:
                Section(Lf("Step 2 of 3 · %@ model", "\(make?.name ?? "")")) {
                    TextField("Search", text: $q)
                    ForEach((make?.models ?? []).filter { q.isEmpty || $0.name.lowercased().contains(q.lowercased()) }) { m in
                        Button { choose(m) } label: { Text(m.name.loc).foregroundColor(.primary) }
                    }
                }
                Section("Not listed") {
                    TextField("Model", text: $manualModel)
                    Button("Continue with this name") { choose(CatalogModel(name: manualModel, fuels: ["Petrol", "Diesel", "CNG", "Hybrid (petrol)", "Electric (EV)"], dispL: 1.2, tankL: 40, kwh: 0)) }
                        .disabled(manualModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section { Button("Back") { step = 0; q = "" } }
            default:
                Section("Step 3 of 3 · Specification") {
                    Picker("Fuel", selection: $fuel) { ForEach(fuelOptions, id: \.self) { Text(LocalizedStringKey($0)).tag($0) } }
                    Stepper(Lf("Year: %@", "\(String(year))"), value: $year, in: 1980...2030)
                    if !fuel.hasPrefix("Electric") { HStack { Text("Engine (litres)"); Spacer(); TextField("1.2", text: $disp).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) } }
                    HStack { Text(fuel.hasPrefix("Electric") ? "Battery (kWh)" : "Tank (litres)"); Spacer(); TextField("40", text: $tank).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                    if let g = chosenType?.gas { HStack { Text(LocalizedStringKey(Lf("%@ tank (%@)", "\(g)", "\(g == "CNG" ? "kg" : "litres")"))); Spacer(); TextField("0", text: $gtank).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) } }
                    HStack { Text("Odometer (km)"); Spacer(); TextField("0", text: $odo).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 110) }
                    TextField("Nickname (optional)", text: $nick)
                }
                Section("Photo (optional)") {
                    if let p = photo { Image(uiImage: p).resizable().scaledToFit().frame(maxHeight: 160) }
                    PhotosPicker(selection: $pick, matching: .images) { Label("Choose a photo of the car", systemImage: "photo") }
                }
                Section {
                    Button("Add vehicle") { add() }.bold()
                    Button("Back") { step = 1 }
                }
            }
        }
        .navigationTitle("Add vehicle").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onChange(of: pick) { _, it in Task { if let d = try? await it?.loadTransferable(type: Data.self), let img = UIImage(data: d) { photo = img } } }
    }

    private func choose(_ m: CatalogModel) {
        model = m; fuel = m.fuels.first ?? "Petrol"
        disp = String(format: "%g", m.dispL > 0 ? m.dispL : 1.2)
        tank = String(format: "%g", fuel.hasPrefix("Electric") ? (m.kwh > 0 ? m.kwh : 50) : (m.tankL > 0 ? m.tankL : 40))
        q = ""; step = 2
    }

    private func add() {
        let id = String(UUID().uuidString.prefix(8))
        var v = Vehicle()
        let mk = make?.name ?? "", md = model?.name ?? ""
        v.name = nick.trimmingCharacters(in: .whitespaces).isEmpty ? "\(mk) \(md)".trimmingCharacters(in: .whitespaces) : nick
        v.fuelType = chosenType?.id ?? (fuel.contains("Diesel") ? (fuel.contains("Hybrid") ? "hybrid_diesel" : "diesel") : fuel.contains("CNG") ? "petrol_cng" : fuel.contains("LPG") ? "petrol_lpg" : fuel.contains("E85") ? "flex" : fuel.contains("Plug-in") ? "phev" : fuel.contains("Hybrid") ? "hybrid" : "petrol")
        v.gasTank = Double(gtank.replacingOccurrences(of: ",", with: ".")) ?? 0
        v.dispL = Double(disp.replacingOccurrences(of: ",", with: ".")) ?? 1.2
        v.tankL = Double(tank.replacingOccurrences(of: ",", with: ".")) ?? 40
        v.odoKm = Double(odo) ?? 0
        v.currency = Store.shared.vehicle.currency; v.fuelPrice = Store.shared.vehicle.fuelPrice; v.miles = Store.shared.vehicle.miles
        let dir = Garage.dir(id)
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: dir.appendingPathComponent("vehicle.json")) }
        let items = Maint.defaults.map { MaintItem(name: $0.0, intervalKm: $0.1, intervalDays: $0.2, lastKm: v.odoKm, lastDate: Date()) }
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: dir.appendingPathComponent("maint.json")) }
        let car = GarageCar(id: id, name: v.name, detail: "\(String(year)) · \(fuel)", photo: photo.flatMap { Receipts.save($0) })
        onAdd(car)
        dismiss()
    }
}
