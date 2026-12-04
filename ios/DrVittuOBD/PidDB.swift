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
        "P0016": "Crankshaft / camshaft position correlation", "P0087": "Fuel rail pressure too low", "P0100": "Mass air flow circuit",
        "P0101": "Mass air flow out of range", "P0102": "Mass air flow signal low", "P0103": "Mass air flow signal high",
        "P0106": "MAP sensor out of range", "P0107": "MAP sensor signal low", "P0108": "MAP sensor signal high",
        "P0112": "Intake air temperature signal low", "P0113": "Intake air temperature signal high",
        "P0115": "Coolant temperature circuit", "P0117": "Coolant temperature signal low", "P0118": "Coolant temperature signal high",
        "P0119": "Coolant temperature intermittent", "P0121": "Throttle position out of range", "P0122": "Throttle position signal low",
        "P0123": "Throttle position signal high", "P0128": "Coolant below thermostat temperature", "P0130": "O2 sensor circuit (bank 1 sensor 1)",
        "P0131": "O2 sensor low voltage (bank 1 sensor 1)", "P0132": "O2 sensor high voltage (bank 1 sensor 1)", "P0133": "O2 sensor slow response (bank 1 sensor 1)",
        "P0135": "O2 sensor heater circuit (bank 1 sensor 1)", "P0141": "O2 sensor heater circuit (bank 1 sensor 2)",
        "P0171": "System too lean (bank 1)", "P0172": "System too rich (bank 1)", "P0174": "System too lean (bank 2)", "P0175": "System too rich (bank 2)",
        "P0201": "Injector circuit cylinder 1", "P0202": "Injector circuit cylinder 2", "P0203": "Injector circuit cylinder 3", "P0204": "Injector circuit cylinder 4",
        "P0217": "Engine overtemperature", "P0220": "Throttle pedal sensor B circuit", "P0230": "Fuel pump primary circuit",
        "P0300": "Random / multiple cylinder misfire", "P0301": "Cylinder 1 misfire", "P0302": "Cylinder 2 misfire", "P0303": "Cylinder 3 misfire", "P0304": "Cylinder 4 misfire",
        "P0325": "Knock sensor circuit", "P0335": "Crankshaft position sensor circuit", "P0340": "Camshaft position sensor circuit",
        "P0351": "Ignition coil A circuit", "P0352": "Ignition coil B circuit", "P0353": "Ignition coil C circuit", "P0354": "Ignition coil D circuit",
        "P0401": "EGR flow insufficient", "P0420": "Catalyst efficiency below threshold (bank 1)", "P0430": "Catalyst efficiency below threshold (bank 2)",
        "P0441": "EVAP purge flow incorrect", "P0442": "EVAP small leak", "P0446": "EVAP vent control circuit", "P0455": "EVAP large leak",
        "P0500": "Vehicle speed sensor", "P0505": "Idle control system", "P0506": "Idle speed lower than expected", "P0507": "Idle speed higher than expected",
        "P0560": "System voltage", "P0562": "System voltage low", "P0563": "System voltage high", "P0600": "Serial communication link",
        "P0606": "ECU processor fault", "P0700": "Transmission control system", "P0705": "Transmission range sensor circuit",
        "P0715": "Input / turbine speed sensor", "P0730": "Incorrect gear ratio", "P0741": "Torque converter clutch stuck off",
        "C0035": "Front left wheel speed sensor", "C0040": "Front right wheel speed sensor", "C0045": "Rear left wheel speed sensor", "C0050": "Rear right wheel speed sensor",
        "B0001": "Driver airbag circuit", "U0100": "Lost communication with the engine computer", "U0121": "Lost communication with ABS", "U0155": "Lost communication with instrument cluster",
    ]

    static func describe(_ code: String) -> String {
        if let t = text[code] { return t }
        switch code.prefix(1) {
        case "P": return "Powertrain fault – look up the code for your vehicle"
        case "C": return "Chassis fault (brakes, steering, suspension)"
        case "B": return "Body fault (airbags, comfort systems)"
        default: return "Network communication fault"
        }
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
