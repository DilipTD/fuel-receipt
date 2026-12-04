import Foundation

struct PidInfo {
    let id: UInt8
    let name: String
    let unit: String
    let icon: String
    let decimals: Int
    let decode: ([UInt8]) -> Double?
}

enum Pids {
    private static func a(_ b: [UInt8]) -> Double? { b.first.map(Double.init) }
    private static func ab(_ b: [UInt8]) -> Double? { b.count >= 2 ? Double(Int(b[0]) * 256 + Int(b[1])) : nil }

    static let all: [PidInfo] = [
        PidInfo(id: 0x0D, name: "Vehicle speed", unit: "km/h", icon: "speedometer", decimals: 0) { a($0) },
        PidInfo(id: 0x0C, name: "Engine speed", unit: "rpm", icon: "gauge.with.dots.needle.67percent", decimals: 0) { ab($0).map { $0 / 4 } },
        PidInfo(id: 0x05, name: "Coolant temperature", unit: "°C", icon: "thermometer.medium", decimals: 0) { a($0).map { $0 - 40 } },
        PidInfo(id: 0x04, name: "Engine load", unit: "%", icon: "gearshape.2", decimals: 0) { a($0).map { $0 * 100 / 255 } },
        PidInfo(id: 0x11, name: "Throttle position", unit: "%", icon: "arrow.up.forward.circle", decimals: 0) { a($0).map { $0 * 100 / 255 } },
        PidInfo(id: 0x2F, name: "Fuel level", unit: "%", icon: "fuelpump", decimals: 0) { a($0).map { $0 * 100 / 255 } },
        PidInfo(id: 0x42, name: "Control module voltage", unit: "V", icon: "bolt.car", decimals: 1) { ab($0).map { $0 / 1000 } },
        PidInfo(id: 0x10, name: "Air flow (MAF)", unit: "g/s", icon: "wind", decimals: 1) { ab($0).map { $0 / 100 } },
        PidInfo(id: 0x0B, name: "Intake pressure", unit: "kPa", icon: "arrow.down.to.line", decimals: 0) { a($0) },
        PidInfo(id: 0x0F, name: "Intake air temperature", unit: "°C", icon: "thermometer.snowflake", decimals: 0) { a($0).map { $0 - 40 } },
        PidInfo(id: 0x06, name: "Short fuel trim", unit: "%", icon: "slider.horizontal.3", decimals: 1) { a($0).map { ($0 - 128) * 100 / 128 } },
        PidInfo(id: 0x07, name: "Long fuel trim", unit: "%", icon: "slider.horizontal.below.rectangle", decimals: 1) { a($0).map { ($0 - 128) * 100 / 128 } },
        PidInfo(id: 0x0E, name: "Ignition advance", unit: "°", icon: "bolt", decimals: 1) { a($0).map { $0 / 2 - 64 } },
        PidInfo(id: 0x5C, name: "Oil temperature", unit: "°C", icon: "drop.degreesign", decimals: 0) { a($0).map { $0 - 40 } },
        PidInfo(id: 0x46, name: "Ambient temperature", unit: "°C", icon: "cloud.sun", decimals: 0) { a($0).map { $0 - 40 } },
        PidInfo(id: 0x3C, name: "Catalyst temperature", unit: "°C", icon: "thermometer.high", decimals: 0) { ab($0).map { $0 / 10 - 40 } },
        PidInfo(id: 0x14, name: "O2 sensor B1S1", unit: "V", icon: "waveform.path", decimals: 2) { a($0).map { $0 / 200 } },
        PidInfo(id: 0x33, name: "Barometric pressure", unit: "kPa", icon: "gauge", decimals: 0) { a($0) },
    ]

    static let byId: [UInt8: PidInfo] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func decode(_ pid: UInt8, _ b: [UInt8]) -> Double? { byId[pid]?.decode(b) }
}

enum DtcDb {
    static let text: [String: String] = [
        "B0001": "Driver airbag circuit",
        "B1000": "ECU malfunction (body)",
        "C0035": "Left front wheel speed sensor circuit",
        "C0040": "Right front wheel speed sensor circuit",
        "C0045": "Left rear wheel speed sensor circuit",
        "C0050": "Right rear wheel speed sensor circuit",
        "P0010": "Intake camshaft actuator circuit (Bank 1)",
        "P0011": "Intake camshaft timing over-advanced (Bank 1)",
        "P0012": "Intake camshaft timing over-retarded (Bank 1)",
        "P0013": "Exhaust camshaft actuator circuit (Bank 1)",
        "P0014": "Exhaust camshaft timing over-advanced (Bank 1)",
        "P0016": "Crankshaft/camshaft position correlation (Bank 1 Sensor A)",
        "P0017": "Crankshaft/camshaft position correlation (Bank 1 Sensor B)",
        "P0030": "O2 sensor heater control circuit (B1S1)",
        "P0036": "O2 sensor heater control circuit (B1S2)",
        "P0068": "MAP/MAF – throttle position correlation",
        "P0087": "Fuel rail/system pressure too low",
        "P0088": "Fuel rail/system pressure too high",
        "P0100": "Mass air flow circuit malfunction",
        "P0101": "Mass air flow circuit range/performance",
        "P0102": "Mass air flow circuit low input",
        "P0103": "Mass air flow circuit high input",
        "P0105": "MAP/barometric pressure circuit malfunction",
        "P0106": "MAP/barometric pressure circuit range/performance",
        "P0107": "MAP/barometric pressure circuit low input",
        "P0108": "MAP/barometric pressure circuit high input",
        "P0110": "Intake air temperature circuit malfunction",
        "P0112": "Intake air temperature circuit low input",
        "P0113": "Intake air temperature circuit high input",
        "P0115": "Engine coolant temperature circuit malfunction",
        "P0116": "Engine coolant temperature circuit range/performance",
        "P0117": "Engine coolant temperature circuit low input",
        "P0118": "Engine coolant temperature circuit high input",
        "P0119": "Coolant temperature intermittent",
        "P0120": "Throttle/pedal position sensor A circuit malfunction",
        "P0121": "Throttle/pedal position sensor A range/performance",
        "P0122": "Throttle/pedal position sensor A circuit low",
        "P0123": "Throttle/pedal position sensor A circuit high",
        "P0125": "Insufficient coolant temperature for closed-loop fuel control",
        "P0128": "Coolant thermostat (coolant temp below regulating temperature)",
        "P0130": "O2 sensor circuit malfunction (B1S1)",
        "P0131": "O2 sensor circuit low voltage (B1S1)",
        "P0132": "O2 sensor circuit high voltage (B1S1)",
        "P0133": "O2 sensor circuit slow response (B1S1)",
        "P0134": "O2 sensor circuit no activity detected (B1S1)",
        "P0135": "O2 sensor heater circuit malfunction (B1S1)",
        "P0136": "O2 sensor circuit malfunction (B1S2)",
        "P0137": "O2 sensor circuit low voltage (B1S2)",
        "P0138": "O2 sensor circuit high voltage (B1S2)",
        "P0140": "O2 sensor circuit no activity detected (B1S2)",
        "P0141": "O2 sensor heater circuit malfunction (B1S2)",
        "P0171": "System too lean (Bank 1)",
        "P0172": "System too rich (Bank 1)",
        "P0174": "System too lean (bank 2)",
        "P0175": "System too rich (bank 2)",
        "P0190": "Fuel rail pressure sensor circuit malfunction",
        "P0191": "Fuel rail pressure sensor range/performance",
        "P0201": "Injector circuit malfunction – cylinder 1",
        "P0202": "Injector circuit malfunction – cylinder 2",
        "P0203": "Injector circuit malfunction – cylinder 3",
        "P0204": "Injector circuit cylinder 4",
        "P0217": "Engine over-temperature condition",
        "P0219": "Engine over-speed condition",
        "P0220": "Throttle pedal sensor B circuit",
        "P0221": "Throttle/pedal position sensor B range/performance",
        "P0222": "Throttle/pedal position sensor B circuit low",
        "P0223": "Throttle/pedal position sensor B circuit high",
        "P0230": "Fuel pump primary circuit malfunction",
        "P0234": "Turbocharger overboost condition",
        "P0236": "Turbo boost sensor A range/performance",
        "P0237": "Turbo boost sensor A circuit low",
        "P0238": "Turbo boost sensor A circuit high",
        "P0243": "Turbo wastegate solenoid A malfunction",
        "P0245": "Turbo wastegate solenoid A low",
        "P0246": "Turbo wastegate solenoid A high",
        "P0261": "Cylinder 1 injector circuit low",
        "P0262": "Cylinder 1 injector circuit high",
        "P0264": "Cylinder 2 injector circuit low",
        "P0265": "Cylinder 2 injector circuit high",
        "P0267": "Cylinder 3 injector circuit low",
        "P0268": "Cylinder 3 injector circuit high",
        "P0299": "Turbocharger underboost condition",
        "P0300": "Random/multiple cylinder misfire detected",
        "P0301": "Cylinder 1 misfire detected",
        "P0302": "Cylinder 2 misfire detected",
        "P0303": "Cylinder 3 misfire detected",
        "P0304": "Cylinder 4 misfire",
        "P0313": "Misfire detected with low fuel",
        "P0325": "Knock sensor 1 circuit malfunction",
        "P0326": "Knock sensor 1 circuit range/performance",
        "P0327": "Knock sensor 1 circuit low input",
        "P0328": "Knock sensor 1 circuit high input",
        "P0335": "Crankshaft position sensor A circuit malfunction",
        "P0336": "Crankshaft position sensor A range/performance",
        "P0340": "Camshaft position sensor A circuit malfunction (Bank 1)",
        "P0341": "Camshaft position sensor A range/performance (Bank 1)",
        "P0351": "Ignition coil A primary/secondary circuit",
        "P0352": "Ignition coil B primary/secondary circuit",
        "P0353": "Ignition coil C primary/secondary circuit",
        "P0354": "Ignition coil D circuit",
        "P0400": "EGR flow malfunction",
        "P0401": "EGR flow insufficient",
        "P0420": "Catalyst system efficiency below threshold (Bank 1)",
        "P0421": "Warm-up catalyst efficiency below threshold (Bank 1)",
        "P0430": "Catalyst efficiency below threshold (bank 2)",
        "P0440": "Evaporative emission system malfunction",
        "P0441": "Evaporative emission system incorrect purge flow",
        "P0442": "Evaporative emission system leak detected (small)",
        "P0443": "Evaporative emission purge control valve circuit",
        "P0444": "Evaporative emission purge valve circuit open",
        "P0445": "Evaporative emission purge valve circuit shorted",
        "P0446": "EVAP vent control circuit",
        "P0455": "Evaporative emission system leak detected (large)",
        "P0456": "Evaporative emission system leak detected (very small)",
        "P0460": "Fuel level sensor circuit malfunction",
        "P0461": "Fuel level sensor circuit range/performance",
        "P0462": "Fuel level sensor circuit low input",
        "P0463": "Fuel level sensor circuit high input",
        "P0480": "Cooling fan 1 control circuit malfunction",
        "P0481": "Cooling fan 2 control circuit malfunction",
        "P0500": "Vehicle speed sensor malfunction",
        "P0501": "Vehicle speed sensor range/performance",
        "P0505": "Idle control system malfunction",
        "P0506": "Idle control system RPM lower than expected",
        "P0507": "Idle control system RPM higher than expected",
        "P0520": "Engine oil pressure sensor/switch circuit",
        "P0524": "Engine oil pressure too low",
        "P0530": "A/C refrigerant pressure sensor circuit",
        "P0560": "System voltage malfunction",
        "P0562": "System voltage low",
        "P0563": "System voltage high",
        "P0571": "Brake switch A circuit malfunction",
        "P0599": "Thermostat heater control circuit high",
        "P0600": "Serial communication link malfunction",
        "P0601": "Internal control module memory checksum error",
        "P0602": "Control module programming error",
        "P0603": "Internal control module keep-alive memory (KAM) error",
        "P0604": "Internal control module RAM error",
        "P0605": "Internal control module ROM error",
        "P0606": "ECM/PCM processor fault",
        "P0607": "Control module performance",
        "P0627": "Fuel pump control circuit open",
        "P0638": "Throttle actuator control range/performance (Bank 1)",
        "P0641": "Sensor reference voltage A circuit open",
        "P0650": "Malfunction indicator lamp (MIL) control circuit",
        "P0685": "ECM/PCM power relay control circuit open",
        "P0700": "Transmission control system malfunction (TCU requests MIL)",
        "P0701": "Transmission control system range/performance",
        "P0702": "Transmission control system electrical",
        "P0705": "Transmission range sensor (PRNDL) circuit malfunction",
        "P0706": "Transmission range sensor circuit range/performance",
        "P0710": "Transmission fluid temperature sensor circuit",
        "P0711": "Transmission fluid temperature sensor range/performance",
        "P0715": "Input/turbine speed sensor A circuit",
        "P0716": "Input/turbine speed sensor A range/performance",
        "P0717": "Input/turbine speed sensor A no signal",
        "P0720": "Output speed sensor circuit malfunction",
        "P0721": "Output speed sensor range/performance",
        "P0722": "Output speed sensor no signal",
        "P0729": "Gear 6 incorrect ratio",
        "P0730": "Incorrect gear ratio",
        "P0731": "Gear 1 incorrect ratio",
        "P0732": "Gear 2 incorrect ratio",
        "P0733": "Gear 3 incorrect ratio",
        "P0734": "Gear 4 incorrect ratio",
        "P0735": "Gear 5 incorrect ratio",
        "P0736": "Reverse incorrect ratio",
        "P0740": "Torque converter / clutch circuit malfunction",
        "P0741": "Torque converter clutch stuck off",
        "P0750": "Shift solenoid A malfunction",
        "P0755": "Shift solenoid B malfunction",
        "P0760": "Shift solenoid C malfunction",
        "P0765": "Shift solenoid D malfunction",
        "P0770": "Shift solenoid E malfunction",
        "P0776": "Pressure control solenoid B performance / stuck off",
        "P0777": "Pressure control solenoid B stuck on",
        "P0780": "Shift malfunction",
        "P0795": "Pressure control solenoid C malfunction",
        "P0805": "Clutch position sensor circuit",
        "P0806": "Clutch position sensor circuit range/performance",
        "P0810": "Clutch position control error",
        "P0811": "Excessive clutch slippage",
        "P0815": "Upshift switch circuit",
        "P0816": "Downshift switch circuit",
        "P0868": "Transmission fluid pressure low",
        "P0869": "Transmission fluid pressure high",
        "P0882": "TCM power input signal low",
        "P0883": "TCM power input signal high",
        "P0897": "Transmission fluid deteriorated",
        "P0900": "Clutch actuator circuit / open",
        "P0901": "Clutch actuator circuit range/performance",
        "P0902": "Clutch actuator circuit low",
        "P0903": "Clutch actuator circuit high",
        "P0904": "Transmission gate select position circuit",
        "P0914": "Gear shift position circuit",
        "P0915": "Gear shift position circuit range/performance",
        "P0919": "Gear shift position control error",
        "P0920": "Gear shift forward actuator circuit",
        "P0930": "Gear shift lock solenoid circuit",
        "P0960": "Pressure control solenoid A control circuit open",
        "P0962": "Pressure control solenoid A control circuit low",
        "P0963": "Pressure control solenoid A control circuit high",
        "P0966": "Pressure control solenoid B control circuit low",
        "P0967": "Pressure control solenoid B control circuit high",
        "P2096": "Post-catalyst fuel trim system too lean (Bank 1)",
        "P2097": "Post-catalyst fuel trim system too rich (Bank 1)",
        "P2101": "Throttle actuator control motor circuit range/performance",
        "P2106": "Throttle actuator control system – forced limited power",
        "P2111": "Throttle actuator control system stuck open",
        "P2112": "Throttle actuator control system stuck closed",
        "P2122": "Pedal position sensor D circuit low",
        "P2127": "Pedal position sensor E circuit low",
        "P2135": "Throttle/pedal position sensor A/B voltage correlation",
        "P2138": "Pedal position sensor D/E voltage correlation",
        "P2176": "Throttle actuator control system – idle position not learned",
        "P2187": "System too lean at idle (Bank 1)",
        "P2188": "System too rich at idle (Bank 1)",
        "P2195": "O2 sensor signal stuck lean (B1S1)",
        "P2196": "O2 sensor signal stuck rich (B1S1)",
        "P2261": "Turbo bypass valve mechanical",
        "P2263": "Turbo boost system performance",
        "P2270": "O2 sensor signal stuck lean (B1S2)",
        "P2271": "O2 sensor signal stuck rich (B1S2)",
        "P2279": "Intake air system leak",
        "P2300": "Ignition coil A primary control circuit low",
        "P2302": "Ignition coil B primary control circuit low",
        "P2304": "Ignition coil C primary control circuit low",
        "P2700": "Transmission friction element A apply time range/performance",
        "P2701": "Transmission friction element B apply time range/performance",
        "P2711": "Unexpected mechanical gear disengagement",
        "P2714": "Pressure control solenoid D performance / stuck off",
        "P2723": "Pressure control solenoid E performance / stuck off",
        "P2769": "Torque converter clutch circuit low",
        "P2783": "Torque converter temperature too high",
        "P2787": "Clutch temperature too high",
        "P2788": "Auto shift manual adaptive learning at limit",
        "P2789": "Clutch adaptive learning at limit",
        "P2790": "Clutch pressure engagement adaptive learning at limit",
        "P2793": "Gear shift direction circuit",
        "U0001": "High speed CAN communication bus",
        "U0073": "Control module communication bus A off",
        "U0100": "Lost communication with ECM/PCM",
        "U0101": "Lost communication with TCM (transmission)",
        "U0121": "Lost communication with ABS control module",
        "U0122": "Lost communication with vehicle dynamics (ESP) module",
        "U0126": "Lost communication with steering angle sensor",
        "U0140": "Lost communication with body control module (BCM)",
        "U0151": "Lost communication with airbag (SRS) module",
        "U0155": "Lost communication with instrument cluster",
        "U0164": "Lost communication with HVAC module",
        "U0401": "Invalid data received from ECM/PCM",
        "U0402": "Invalid data received from TCM",
        "U0415": "Invalid data received from ABS module"
    ]

    static let hints: [String: String] = [
        "P0171": "Lean: check for vacuum/boost leaks, PCV hose, weak fuel pump, dirty injectors, MAP/MAF sensor.",
        "P0172": "Rich: check leaking injector, high fuel pressure, purge valve stuck open, faulty O2 sensor.",
        "P0300": "Random misfire: check plugs, coils, fuel quality, vacuum leaks, low fuel pressure.",
        "P0420": "Catalyst efficiency low: check for exhaust leaks and rear O2 sensor before replacing catalyst.",
        "P0128": "Coolant warms up too slowly: thermostat stuck open is the usual cause.",
        "P0562": "Low system voltage: check battery, alternator, belt and ground connections.",
        "P0563": "High system voltage: check alternator regulator and battery connections.",
        "P0700": "TCU has stored its own codes — run 'Deep scan (UDS)' to read the gearbox codes.",
        "P0234": "Overboost: check wastegate actuator/solenoid and boost hoses.",
        "P0299": "Underboost: check intercooler hoses for leaks, wastegate stuck open, turbo.",
        "P0016": "Cam/crank correlation: timing chain stretch, VVT solenoid or oil level/quality.",
        "P0011": "Intake cam over-advanced: check oil level, VVT solenoid and its filter screen.",
        "P0441": "Evap purge flow: check purge solenoid and hoses.",
        "P0455": "Large evap leak: check fuel cap seal first.",
        "P0456": "Small evap leak: check fuel cap and evap hoses.",
        "P0335": "No crank signal: check crank sensor, wiring and reluctor ring.",
        "P0101": "Air-flow range: check air-filter, intake leaks and MAF/MAP sensor.",
        "P0130": "O2 sensor circuit: check sensor heater fuse, wiring and the sensor."
    ]

    static func describe(_ code: String) -> String { text[code] ?? category(code) }

    /// Likely-cause hint for a code.
    static func hint(_ code: String) -> String? {
        if let h = hints[code] { return h }
        if code.hasPrefix("P030") { return "Check spark plug, ignition coil and injector of that cylinder; swap coil to see if the misfire follows." }
        if ["P07", "P08", "P09", "P17"].contains(where: code.hasPrefix) { return "Transmission fault. Check gearbox fluid level & condition, clutch/shift adaptation (relearn at the dealer), and TCU connectors." }
        if code.hasPrefix("U") { return "CAN communication fault. Check battery voltage, ground straps and module connectors." }
        return nil
    }

    static func category(_ code: String) -> String {
        guard code.count >= 5 else { return "Unknown" }
        let c = Array(code); let generic = c[1] == "0" || c[1] == "2"; let n = String(c[1...2])
        var base: String
        switch c[0] {
        case "P":
            switch n {
            case "00", "01", "02", "21", "22": base = "Fuel & air metering"
            case "03", "23": base = "Ignition system / misfire"
            case "04", "24": base = "Auxiliary emission controls"
            case "05", "25": base = "Vehicle speed, idle control & auxiliary inputs"
            case "06", "26": base = "ECU / output circuits"
            case "07", "08", "09", "27", "28": base = "Transmission"
            case "0A": base = "Hybrid propulsion"
            case "16": base = "Manufacturer: ECU / output circuits"
            case "17", "18", "19": base = "Manufacturer: transmission"
            default: base = n.hasPrefix("1") ? "Manufacturer-specific powertrain" : n.hasPrefix("3") ? "Powertrain (reserved / manufacturer)" : "Powertrain"
            }
        case "C": base = "Chassis (ABS / ESP / steering)"
        case "B": base = "Body (airbag, BCM, comfort)"
        case "U": base = "Network / CAN communication"
        default: return "Unknown"
        }
        return generic ? base : base + " (manufacturer-specific – check the service manual)"
    }

    /// 2 = stop soon, 1 = fix soon, 0 = monitor.
    static func severity(_ code: String) -> Int {
        if ["P0217", "P0218", "P0219", "P0300", "P0335", "P0524", "P0520", "P0087", "P0234"].contains(code) || code.hasPrefix("P030") || code.hasPrefix("B00") || code.hasPrefix("C") { return 2 }
        if code.hasPrefix("P04") || code.hasPrefix("P0128") || code.hasPrefix("P01") && code.hasSuffix("5") { return 0 }
        return 1
    }
}

/// Instantaneous fuel use from the air flow the car reports (petrol AFR 14.7, diesel 14.5).
enum FuelMath {
    static func rateLph(_ v: [UInt8: Double], _ veh: Vehicle) -> Double? {
        let afr = veh.diesel ? 14.5 : 14.7
        let dens = veh.diesel ? 832.0 : 740.0
        if let maf = v[0x10], maf > 0 { return maf * 3600 / (afr * dens) }
        // speed-density estimate when the car has no MAF: air = MAP * displacement * rpm / (2 R T) * VE
        if let map = v[0x0B], let rpm = v[0x0C], let iat = v[0x0F], rpm > 300 {
            let air = (map * 1000 * (veh.dispL / 1000) * (rpm / 120) * 0.85) / (287 * (iat + 273.15)) * 1000
            return air * 3600 / (afr * dens)
        }
        return nil
    }
}

struct Finding: Identifiable {
    let id = UUID()
    let level: Int   // 0 ok, 1 attention, 2 problem
    let title: String
    let detail: String
}

enum Health {
    static func analyze(_ v: [UInt8: Double], engineOn: Bool) -> [Finding] {
        var f: [Finding] = []
        if let t = v[0x05] {
            if t >= 115 { f.append(Finding(level: 2, title: "Engine overheating (\(Int(t)) °C)", detail: "Stop safely and let it cool. Check coolant level and the radiator fan.")) }
            else if t >= 106 { f.append(Finding(level: 1, title: "Coolant hot (\(Int(t)) °C)", detail: "Higher than normal – watch the temperature and check the coolant level.")) }
            else if engineOn && t < 60 { f.append(Finding(level: 0, title: "Engine still warming up (\(Int(t)) °C)", detail: "Readings improve once the engine is warm.")) }
            else { f.append(Finding(level: 0, title: "Coolant temperature normal (\(Int(t)) °C)", detail: "")) }
        }
        if let b = v[0x42] {
            if engineOn && (v[0x0C] ?? 0) > 1000 && b < 13.2 { f.append(Finding(level: 2, title: "Charging weak (\(String(format: "%.1f", b)) V)", detail: "The alternator is not holding 13.2 V while running. Test the alternator, belt and battery.")) }
            else if engineOn && b > 15.0 { f.append(Finding(level: 2, title: "Charging voltage too high (\(String(format: "%.1f", b)) V)", detail: "Possible regulator fault – can damage the battery.")) }
            else if !engineOn && b < 12.0 { f.append(Finding(level: 1, title: "Battery low (\(String(format: "%.1f", b)) V)", detail: "Resting voltage below 12.0 V – charge or replace the battery.")) }
            else { f.append(Finding(level: 0, title: "Battery voltage OK (\(String(format: "%.1f", b)) V)", detail: "")) }
        }
        for (id, name) in [(UInt8(0x06), "Short"), (UInt8(0x07), "Long")] {
            if let x = v[id] {
                if abs(x) > 15 { f.append(Finding(level: 1, title: "\(name)-term fuel trim \(String(format: "%+.0f", x)) %", detail: x > 0 ? "Running lean: check for air leaks, a dirty MAF sensor or low fuel pressure." : "Running rich: check injectors, air filter and O2 sensors.")) }
                else { f.append(Finding(level: 0, title: "\(name)-term fuel trim normal (\(String(format: "%+.0f", x)) %)", detail: "")) }
            }
        }
        if let l = v[0x2F] {
            if l < 10 { f.append(Finding(level: 1, title: "Fuel low (\(Int(l)) %)", detail: "Refuel soon.")) }
        }
        if f.isEmpty { f.append(Finding(level: 0, title: "No live data yet", detail: "Connect the adapter and switch the ignition on.")) }
        return f
    }

    static func score(_ list: [Finding]) -> Int {
        max(0, 100 - list.reduce(0) { $0 + ($1.level == 2 ? 30 : $1.level == 1 ? 12 : 0) })
    }
}
