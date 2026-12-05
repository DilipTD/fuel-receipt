// ═══════════════════════════════════════════════════════════
// FILE: SmartAi.swift
// WHAT: Offline expert engine: ranks probable causes of fault codes from knowledge base, live
//        data and service history.
// DEBUG: Add a cause by editing the knowledge base table in this file.
// ═══════════════════════════════════════════════════════════

import Foundation

/// On-device expert engine: ranks probable root causes for fault codes using a knowledge base,
/// live data (fuel trims, voltage, coolant …), service history and the other codes present. Runs offline.
enum SmartAi {
    struct Ctx {
        let stft: Double?, ltft: Double?, coolant: Double?, volt: Double?, rpm: Double?
        let engineOn: Bool
        let fuelPct: Double?
        let odo: Double
        let overdue: String
        let codes: Set<String>
        func has(_ p: String) -> Bool { codes.contains { $0.hasPrefix(p) } }
    }
    struct C {
        let name: String, prior: Int, steps: [String], parts: String, diy: Bool, why: String
        let boost: (Ctx) -> Int
        init(_ name: String, _ prior: Int, _ steps: [String], parts: String = "", diy: Bool = true, why: String = "", boost: @escaping (Ctx) -> Int = { _ in 0 }) {
            self.name = name; self.prior = prior; self.steps = steps; self.parts = parts; self.diy = diy; self.why = why; self.boost = boost
        }
    }
    struct R {
        let urgency: Int
        let match: (String) -> Bool
        let causes: [C]
        init(_ u: Int, _ m: @escaping (String) -> Bool, _ c: [C]) { urgency = u; match = m; causes = c }
    }
    struct Cause: Identifiable { let id = UUID(); let name: String; let prob: Int; let steps: [String]; let parts: String; let diy: Bool; let rc: String; let why: String? }
    struct Report: Identifiable {
        var id: String { code }
        let code: String, desc: String, urgency: Int, causes: [Cause], repeats: Int
        var urgencyText: String { ["Info", "Fix soon", "Fix now", "Stop driving"][min(3, max(0, urgency))] }
    }

    static let VAC = "Vacuum / intake air leak"
    static let MAFD = "Dirty or faulty MAF sensor"
    static let PLUG = "Worn or fouled spark plug"
    static let COIL = "Faulty ignition coil"
    static let INJ = "Clogged or leaking injector"
    static let WIRE = "Wiring or connector fault"
    static let BATT = "Weak battery / low system voltage"

    static func num(_ code: String) -> Int { Int(code.dropFirst(), radix: 16) ?? -1 }
    static func inR(_ code: String, _ lo: Int, _ hi: Int) -> Bool { code.hasPrefix("P") && (lo...hi).contains(num(code)) }

    static let rules: [R] = makeRules()

    private static func makeRules() -> [R] {
        var r: [R] = []
        r.append(R(2, { inR($0, 0x300, 0x312) }, [
            C(PLUG, 30, ["Let the engine cool, remove the plug of the affected cylinder.", "Check electrode wear, deposits and gap (spec in the manual).", "Replace the whole set if worn – never just one."], parts: "Spark plugs", why: "Spark plug service is overdue", boost: { x in ((x.overdue.contains("spark") ? 25 : 0)) + ((x.odo > 40000 ? 8 : 0)) }),
            C(COIL, 28, ["Swap the coil with the neighbouring cylinder's coil.", "Clear codes and drive: if the misfire code moves to the other cylinder, the coil is bad.", "Replace the coil."], parts: "Ignition coil", why: "Misfire on a single cylinder points to its coil", boost: { x in (x.codes.contains(where: { $0.count == 5 && $0.hasPrefix("P030") && Array($0)[4] >= "1" && Array($0)[4] <= "9" }) ? 18 : 0) }),
            C(INJ, 14, ["Listen for the injector click with a stethoscope/screwdriver.", "Measure injector resistance and compare with the others.", "Try an injector cleaner, else clean or replace."], parts: "Injector / cleaner service", diy: false),
            C(VAC, 12, ["With the engine idling, spray carb-cleaner/soapy water around intake hoses and gaskets – listen for rpm change.", "Check the brake-booster hose and PCV hose."], parts: "Hoses, intake gasket", why: "Long-term fuel trim is high", boost: { x in ((x.ltft ?? 0.0) > 10 ? 28 : 0) }),
            C("Low or poor-quality fuel", 8, ["Refuel with good-quality fuel from a busy station.", "If the tank was below ~10 % when the code appeared, watch if it returns."], why: "Fuel level is very low", boost: { x in ((x.fuelPct ?? 100.0) < 10 ? 25 : 0) }),
            C("Low compression / valve problem", 8, ["Do a compression and leak-down test.", "Check valve clearance and timing marks."], parts: "Engine work", diy: false)
        ]))
        r.append(R(1, { $0 == "P0171" || $0 == "P0174" || $0 == "P0170" }, [
            C(VAC, 36, ["Check all intake hoses, clamps and the intake boot between the MAF and throttle body.", "Smoke-test or spray-test around the intake manifold gasket.", "Inspect PCV valve/hose and the brake-booster line."], parts: "Hose, gasket, PCV valve", why: "Positive fuel trims show extra air is entering", boost: { x in (((x.ltft ?? 0.0) > 10 ? 25 : 0)) + ((x.has("P0300") || x.has("P0301") ? 6 : 0)) }),
            C(MAFD, 20, ["Remove the MAF and spray MAF-cleaner only (no touching). Let it dry fully.", "Compare live MAF g/s at idle with the spec (roughly 2–5 g/s on a small petrol engine)."], parts: "MAF cleaner or sensor", why: "Both banks lean – a shared sensor is likely", boost: { x in (x.codes.contains("P0171") && x.codes.contains("P0174") ? 12 : 0) }),
            C("Weak fuel pump / clogged filter", 15, ["Check fuel pressure at the rail against the spec.", "Replace the fuel filter if serviceable.", "If pressure drops under load, replace the pump."], parts: "Fuel filter / pump", diy: false),
            C(INJ, 10, ["Run an injector cleaner through a full tank.", "Test the balance of injectors with a scan tool."], parts: "Injector service", diy: false),
            C("Exhaust leak before the O2 sensor", 9, ["Listen for ticking on cold start.", "Check manifold gasket and flex pipe for soot marks."], parts: "Gasket / pipe"),
            C("Faulty upstream O2 sensor", 10, ["Watch the O2 voltage in Live data – it should swing 0.1–0.9 V quickly.", "Replace if slow or stuck."], parts: "Upstream O2 sensor")
        ]))
        r.append(R(1, { $0 == "P0172" || $0 == "P0175" }, [
            C(INJ, 26, ["Check for fuel smell/black smoke.", "Test injector leak-down and pressure hold."], parts: "Injector set", diy: false),
            C(MAFD, 18, ["Clean the MAF sensor with MAF-cleaner.", "Check that the air filter is not oily."], parts: "MAF cleaner / sensor"),
            C("Clogged air filter", 16, ["Inspect and replace the air filter."], parts: "Air filter", why: "Air filter service is overdue", boost: { x in (x.overdue.contains("air filter") ? 25 : 0) }),
            C("Fuel pressure regulator / return fault", 14, ["Check fuel pressure and look for fuel in the vacuum line."], parts: "Regulator", diy: false),
            C("Coolant temperature sensor reads cold", 12, ["Compare ECT with a real temperature (infrared gun on the thermostat housing)."], parts: "ECT sensor", why: "Engine is warm but a rich mixture persists", boost: { x in ((x.coolant ?? 0.0) > 80 && (x.stft ?? 0.0) < -8 ? 8 : 0) }),
            C("Faulty upstream O2 sensor", 12, ["Check O2 sensor voltage response in Live data."], parts: "O2 sensor")
        ]))
        r.append(R(1, { $0 == "P0420" || $0 == "P0430" }, [
            C("Aged catalytic converter", 42, ["Rule out misfires and fuel-trim codes first.", "Compare upstream and downstream O2 signals – downstream should be steady.", "Replace the catalyst only after the other checks."], parts: "Catalytic converter", diy: false),
            C("Downstream O2 sensor failing", 22, ["Check its voltage and heater in Live data."], parts: "Downstream O2 sensor"),
            C("Exhaust leak near the sensors", 14, ["Listen/feel for leaks before the downstream sensor."], parts: "Gasket / pipe"),
            C("Damage from past misfires", 12, ["Check history for P030x codes."], parts: "Fix the misfire first", why: "Misfire codes are present", boost: { x in (x.has("P030") ? 30 : 0) }),
            C("Mixture running lean or rich", 10, ["Fix any P0171/P0172 first and re-test."], why: "Fuel-trim codes are present", boost: { x in (x.has("P017") ? 20 : 0) })
        ]))
        r.append(R(0, { inR($0, 0x440, 0x457) }, [
            C("Loose or worn fuel cap", 40, ["Tighten the cap until it clicks, check the seal.", "Clear the code, drive 2–3 days."], parts: "Fuel cap"),
            C("EVAP purge valve stuck", 22, ["Listen for a click with ignition on, check vacuum at the valve."], parts: "Purge valve"),
            C("Vent valve / canister fault", 14, ["Check the vent valve near the tank/canister."], parts: "Vent valve", diy: false),
            C("Cracked EVAP hose", 16, ["Inspect the rubber hoses to the canister for cracks."], parts: "EVAP hose"),
            C("Leak at the fuel tank / filler neck", 8, ["Smoke test the EVAP system."], diy: false)
        ]))
        r.append(R(1, { inR($0, 0x100, 0x104) }, [
            C(MAFD, 36, ["Clean the MAF sensor with MAF-cleaner.", "Check the live MAF value against the spec."], parts: "MAF cleaner / sensor"),
            C(VAC, 20, ["Inspect the intake hose after the MAF for cracks."], parts: "Intake hose"),
            C(WIRE, 20, ["Check the MAF connector for corrosion and the 5 V/ground feed."], parts: "Connector"),
            C("Dirty air filter", 12, ["Replace the air filter."], parts: "Air filter"),
            C("Failed MAF sensor", 12, ["Swap with a known good sensor to confirm."], parts: "MAF sensor")
        ]))
        r.append(R(1, { inR($0, 0x105, 0x109) }, [
            C("MAP sensor failure", 36, ["Compare MAP at key-on engine-off (≈ atmospheric, ~100 kPa)."], parts: "MAP sensor"),
            C("Cracked vacuum hose", 28, ["Inspect the MAP hose and fittings."], parts: "Vacuum hose"),
            C(WIRE, 22, ["Check the connector pins and the 5 V reference."], parts: "Connector"),
            C(VAC, 14, ["Check the intake manifold gasket."], parts: "Gasket")
        ]))
        r.append(R(1, { inR($0, 0x110, 0x119) || $0 == "P0128" }, [
            C("Faulty temperature sensor", 40, ["Compare the sensor reading with a real temperature.", "Check resistance against the chart for that temperature."], parts: "Temperature sensor"),
            C(WIRE, 26, ["Check the connector, look for green corrosion."], parts: "Connector"),
            C("Thermostat stuck open", 24, ["If the engine is slow to warm and the heater is weak, replace the thermostat."], parts: "Thermostat + coolant", why: "Engine is not reaching normal temperature", boost: { x in (x.engineOn && (x.coolant ?? 90.0) < 75 ? 30 : 0) }),
            C("Low coolant level", 10, ["Check the reservoir when cold and top up."], parts: "Coolant")
        ]))
        r.append(R(1, { inR($0, 0x120, 0x124) || $0 == "P2135" || $0 == "P2138" || inR($0, 0x220, 0x229) }, [
            C("Throttle / pedal sensor fault", 38, ["Compare TPS % in Live data while pressing the pedal slowly – it should be smooth."], parts: "Throttle body / pedal sensor", diy: false),
            C(WIRE, 26, ["Check the connector and the 5 V reference/ground."], parts: "Connector"),
            C("Dirty throttle body", 24, ["Clean the throttle body and relearn idle (ignition on 10 s)."], parts: "Throttle-body cleaner"),
            C("ECU relearn needed", 12, ["After cleaning, do the throttle adaptation / battery-disconnect reset."], diy: false)
        ]))
        r.append(R(1, { inR($0, 0x130, 0x167) || inR($0, 0x2270, 0x2299) }, [
            C("O2 sensor / heater failed", 46, ["Check heater resistance (typically 3–10 Ω).", "Watch voltage response in Live data.", "Replace the sensor."], parts: "O2 sensor"),
            C(WIRE, 20, ["Inspect harness near the exhaust for melted insulation."], parts: "Connector / harness"),
            C("Exhaust leak", 14, ["Listen for ticking, check gasket joints."], parts: "Gasket"),
            C("Blown fuse or relay", 10, ["Check the O2 heater fuse/relay."], parts: "Fuse"),
            C("Contaminated sensor", 10, ["Check for silicone/oil contamination; fix the cause."], parts: "Sensor", diy: false)
        ]))
        r.append(R(2, { inR($0, 0x335, 0x349) || inR($0, 0x16, 0x19) }, [
            C("Crank/cam position sensor", 36, ["Inspect the sensor and its air gap, check the signal with a scope."], parts: "Position sensor"),
            C(WIRE, 20, ["Inspect the harness and the connector for oil/corrosion."], parts: "Connector"),
            C("Stretched timing chain / reluctor wheel", 20, ["Check cam/crank correlation in the scan tool; listen for chain rattle on cold start."], parts: "Timing chain set", diy: false, why: "Cam/crank correlation code", boost: { x in (x.codes.contains(where: { (0x16...0x19).contains(num($0)) }) ? 22 : 0) }),
            C(BATT, 12, ["Check cranking voltage – should stay above 9.6 V."], parts: "Battery", why: "Low system voltage seen", boost: { x in ((x.volt ?? 13.0) < 12.0 ? 18 : 0) }),
            C("Low oil level / VVT oil pressure", 12, ["Check the dipstick and the oil grade."], parts: "Engine oil")
        ]))
        r.append(R(1, { inR($0, 0x10, 0x15) || inR($0, 0x20, 0x25) }, [
            C("VVT solenoid / actuator", 34, ["Check the solenoid resistance and its screen for sludge."], parts: "VVT solenoid"),
            C("Low or dirty engine oil", 30, ["Check the oil level and change it if overdue."], parts: "Engine oil + filter", why: "Oil service is overdue", boost: { x in (x.overdue.contains("oil") ? 25 : 0) }),
            C("Stretched timing chain", 20, ["Check the cam correlation values."], parts: "Timing chain set", diy: false),
            C("Cam position sensor", 16, ["Check the signal and connector."], parts: "Cam sensor")
        ]))
        r.append(R(1, { inR($0, 0x505, 0x507) }, [
            C("Dirty throttle body / idle valve", 36, ["Clean the throttle body and relearn idle."], parts: "Throttle-body cleaner"),
            C(VAC, 26, ["Spray-test the intake for leaks while idling."], parts: "Hose / gasket"),
            C("Electronic throttle fault", 16, ["Check the throttle adaptation values."], diy: false),
            C(BATT, 12, ["Check the charging voltage at idle."], parts: "Battery / alternator"),
            C("ECU relearn needed", 10, ["Do an idle relearn after cleaning."], diy: false)
        ]))
        r.append(R(2, { inR($0, 0x560, 0x563) || inR($0, 0x620, 0x626) }, [
            C("Alternator / regulator failing", 34, ["Measure battery voltage at idle and at 2500 rpm: should be 13.8–14.8 V.", "Check the belt and the alternator connector.", "If you fitted an LFP battery or a charge-current limiter, check that it isn't throttling the alternator."], parts: "Alternator", diy: false, why: "Charging voltage is outside the normal range", boost: { x in (x.engineOn && ((x.volt ?? 14) < 13.2 || (x.volt ?? 14) > 15.2) ? 30 : 0) }),
            C(BATT, 30, ["Load-test the battery; check resting voltage (≥12.4 V)."], parts: "Battery", why: "Resting voltage is low", boost: { x in (!x.engineOn && (x.volt ?? 13.0) < 12.3 ? 25 : 0) }),
            C("Loose or corroded terminals / earth", 22, ["Clean and tighten battery terminals and the engine-to-body earth strap."], parts: "Terminals / earth strap"),
            C(WIRE, 14, ["Check the alternator-to-battery cable and fusible link."], parts: "Cable / fuse")
        ]))
        r.append(R(2, { $0.hasPrefix("P06") && $0 != "P0627" && !inR($0, 0x691, 0x694) }, [
            C("Power or earth supply to the ECU", 38, ["Check ECU fuses, relay and earth points."], parts: "Fuse / earth"),
            C(BATT, 22, ["Check the battery voltage."], parts: "Battery", why: "Low voltage can set ECU codes", boost: { x in ((x.volt ?? 13.0) < 12.0 ? 20 : 0) }),
            C("CAN wiring problem", 18, ["Check the connectors for water ingress."], parts: "Connector"),
            C("ECU internal fault", 22, ["Only after the above: reflash or replace the ECU."], parts: "ECU", diy: false)
        ]))
        r.append(R(2, { $0.hasPrefix("U") }, [
            C(BATT, 30, ["Measure voltage with all loads on – it must stay above 11.5 V.", "Low voltage causes lost-communication codes."], parts: "Battery", why: "Low voltage seen", boost: { x in ((x.volt ?? 13.0) < 12.0 ? 25 : 0) }),
            C("Loose connector or poor earth", 30, ["Check the ECU, TCU and ABS connectors and earth straps."], parts: "Connectors"),
            C("Faulty module", 22, ["Scan the other modules to see which one is silent."], parts: "Module", diy: false),
            C("CAN bus wiring fault", 18, ["Check CAN-H/CAN-L resistance (≈ 60 Ω across the bus)."], parts: "Harness", diy: false)
        ]))
        r.append(R(2, { inR($0, 0x700, 0x7FF) || inR($0, 0x1700, 0x17FF) }, [
            C("Clutch / shift adaptation off (DCT/AMT)", 30, ["Check for judder at low speed or a slipping smell.", "A dealer clutch-adaptation (relearn) often cures it."], parts: "Adaptation / clutch pack", diy: false),
            C("Fluid low, old or wrong", 24, ["Check the level/condition per the manual."], parts: "Gearbox fluid", diy: false, why: "Service is overdue", boost: { x in (x.overdue.contains("transmission") || x.overdue.contains("gear") ? 20 : 0) }),
            C("Solenoid / valve body fault", 22, ["Read module data in a brand tool."], parts: "Valve body / mechatronic", diy: false),
            C("TCU wiring or low voltage", 14, ["Check the TCU connector and battery voltage."], parts: "Connector", why: "Low voltage seen", boost: { x in ((x.volt ?? 13.0) < 12.0 ? 15 : 0) }),
            C("Speed sensor fault", 10, ["Check input/output speed sensor signals."], parts: "Speed sensor", diy: false)
        ]))
        r.append(R(1, { inR($0, 0x500, 0x503) }, [
            C("Wheel / vehicle speed sensor", 38, ["Compare scan-tool speed with GPS speed."], parts: "Speed sensor"),
            C(WIRE, 24, ["Check the connector and harness near the wheels."], parts: "Connector"),
            C("Damaged reluctor / tone ring", 16, ["Inspect the ring for broken teeth or rust."], parts: "Hub / tone ring", diy: false),
            C("TCU / ECU input fault", 22, ["Test after fixing the above."], diy: false)
        ]))
        r.append(R(2, { $0 == "P0087" || inR($0, 0x190, 0x194) || $0 == "P0091" || $0 == "P0092" || $0 == "P0089" }, [
            C("Weak fuel pump", 36, ["Check rail pressure against the spec at idle and under load."], parts: "Fuel pump", diy: false),
            C("Clogged fuel filter", 26, ["Replace the fuel filter."], parts: "Fuel filter"),
            C("Pressure regulator / valve", 20, ["Check the regulator and return line."], parts: "Regulator", diy: false),
            C("Rail pressure sensor", 18, ["Compare the sensor reading with a mechanical gauge."], parts: "Pressure sensor")
        ]))
        r.append(R(2, { inR($0, 0x230, 0x234) && $0 != "P0234" || $0 == "P0627" }, [
            C("Blown fuse or relay", 36, ["Check the fuel pump fuse/relay first – cheapest fix."], parts: "Fuse / relay"),
            C("Failed fuel pump", 34, ["Listen for the 2 s prime on ignition; measure current."], parts: "Fuel pump", diy: false),
            C(WIRE, 30, ["Check the pump connector and earth."], parts: "Connector")
        ]))
        r.append(R(1, { inR($0, 0x400, 0x409) || inR($0, 0x2400, 0x24FF) }, [
            C("Carbon-blocked EGR valve", 44, ["Remove and clean the EGR valve and passages."], parts: "EGR cleaner / valve"),
            C("EGR sensor or position fault", 20, ["Check the sensor's live signal."], parts: "EGR valve"),
            C("Vacuum hose / pipe leak", 16, ["Inspect the EGR vacuum line and pipe joints."], parts: "Hose"),
            C(WIRE, 20, ["Check the connector."], parts: "Connector")
        ]))
        r.append(R(1, { inR($0, 0x325, 0x334) }, [
            C("Knock sensor fault", 38, ["Check the sensor torque (loose = false signal) and resistance."], parts: "Knock sensor"),
            C(WIRE, 24, ["Check the shielded harness."], parts: "Harness"),
            C("Poor fuel / detonation", 22, ["Use higher-octane fuel for a tank."], parts: "Fuel"),
            C("Carbon build-up / hot engine", 16, ["Check coolant level and temperature."], parts: "Decarb service", diy: false)
        ]))
        r.append(R(2, { inR($0, 0x480, 0x484) || inR($0, 0x691, 0x694) }, [
            C("Blown fuse or relay", 34, ["Check the radiator-fan fuse/relay."], parts: "Fuse / relay"),
            C("Fan motor failed", 30, ["Apply 12 V directly to the fan to test."], parts: "Fan motor"),
            C(WIRE, 20, ["Check the connector."], parts: "Connector"),
            C("Coolant temperature sensor", 16, ["Compare readings."], parts: "ECT sensor")
        ]))
        r.append(R(1, { $0 == "P0299" || $0 == "P0234" || $0 == "P0243" || $0 == "P0045" || $0 == "P0046" || $0 == "P0047" }, [
            C("Boost leak (hose / intercooler)", 34, ["Pressure-test the charge-air pipes and clamps."], parts: "Hose / clamp"),
            C("Wastegate / actuator fault", 30, ["Check the actuator moves freely."], parts: "Actuator", diy: false),
            C("MAP sensor fault", 14, ["Compare MAP in Live data."], parts: "MAP sensor"),
            C("Clogged air filter", 10, ["Replace the air filter."], parts: "Air filter"),
            C("Worn turbo", 12, ["Check shaft play and oil leaks."], parts: "Turbo", diy: false)
        ]))
        r.append(R(2, { $0.hasPrefix("C") }, [
            C("Wheel-speed sensor fault", 38, ["Compare all four wheel speeds in a brand scan tool."], parts: "ABS sensor"),
            C(WIRE, 22, ["Inspect the harness near the wheels."], parts: "Connector"),
            C("Damaged tone ring", 16, ["Inspect the ring."], parts: "Hub", diy: false),
            C(BATT, 10, ["Check the voltage."], parts: "Battery", why: "Low voltage seen", boost: { x in ((x.volt ?? 13.0) < 12.0 ? 18 : 0) }),
            C("ABS / ESP module", 14, ["Brand tool needed."], parts: "ABS module", diy: false)
        ]))
        r.append(R(2, { $0.hasPrefix("B") }, [
            C("Seat / airbag connector", 38, ["Safety system – have a workshop check it. (Never probe airbag circuits yourself.)"], parts: "Connector", diy: false),
            C("Clock spring / sensor", 28, ["Workshop check."], parts: "Clock spring", diy: false),
            C("Occupant / crash sensor", 20, ["Workshop check."], parts: "Sensor", diy: false),
            C("Control module", 14, ["Workshop check."], parts: "Module", diy: false)
        ]))
        return r
    }

    static let fallback: [C] = [
        C("Sensor or actuator in this system", 40, ["Look up the code for your exact make/model.", "Inspect the related connector, fuse and earth."], parts: "Depends on the code"),
        C(WIRE, 28, ["Check the wiring and connector of the related component."], parts: "Connector"),
        C(BATT, 12, ["Check the battery voltage."], parts: "Battery", boost: { x in ((x.volt ?? 13.0) < 12.0 ? 25 : 0) }),
        C("Control-unit software", 20, ["Ask the dealer about software updates."], parts: "ECU update", diy: false)
    ]

    @MainActor static func context(_ codes: Set<String>, obd: OBDManager, store: Store) -> Ctx {
        let v = obd.values
        func avg(_ a: UInt8, _ b: UInt8) -> Double? { let x = [v[a], v[b]].compactMap { $0 }; return x.isEmpty ? nil : x.reduce(0, +) / Double(x.count) }
        let over = store.dueList().filter { $0.overdue || $0.soon }.map { $0.item.name.lowercased() }.joined(separator: " ")
        return Ctx(stft: avg(0x06, 0x08), ltft: avg(0x07, 0x09), coolant: v[0x05], volt: obd.batteryV, rpm: v[0x0C], engineOn: obd.engineOn,
                   fuelPct: v[0x2F], odo: store.vehicle.odoKm, overdue: over, codes: codes)
    }

    @MainActor static func analyze(_ codesIn: [String], obd: OBDManager, store: Store) -> [Report] {
        var seen = Set<String>(); var codes: [String] = []
        for c in codesIn.map({ $0.trimmingCharacters(in: .whitespaces).uppercased() }) where c.count >= 5 && seen.insert(c).inserted { codes.append(c) }
        let ctx = context(Set(codes), obd: obd, store: store)
        var out: [Report] = []
        for code in codes {
            let rule = rules.first { $0.match(code) }
            let list = rule?.causes ?? fallback
            let repeats = store.dtcLog.filter { $0.code == code }.count
            var scored: [(C, Int, Int)] = []
            for cz in list { let b = cz.boost(ctx); scored.append((cz, cz.prior + b + (repeats >= 3 && b > 0 ? 4 : 0), b)) }
            let total = Double(max(1, scored.reduce(0) { $0 + $1.1 }))
            var letter = UnicodeScalar("A").value
            var causes: [Cause] = []
            for s in scored.sorted(by: { $0.1 > $1.1 }) {
                let p = min(99, max(1, Int(Double(s.1) / total * 100)))
                causes.append(Cause(name: s.0.name, prob: p, steps: s.0.steps, parts: s.0.parts, diy: s.0.diy,
                                    rc: "RC-\(code)-\(Character(UnicodeScalar(letter)!))", why: s.2 > 0 && !s.0.why.isEmpty ? s.0.why : nil))
                letter += 1
            }
            var urg = rule?.urgency ?? 1
            if code == "P0300" && ctx.engineOn && (ctx.rpm ?? 0) > 0 { urg = max(urg, 2) }
            out.append(Report(code: code, desc: DtcDb.describe(code), urgency: urg, causes: causes, repeats: repeats))
        }
        return out.sorted { $0.urgency > $1.urgency }
    }

    /// One cause that explains several codes at once.
    static func rootCause(_ reports: [Report]) -> String? {
        guard reports.count >= 2 else { return nil }
        var tally: [String: (Int, Int)] = [:]
        for r in reports { for c in r.causes.prefix(2) { let t = tally[c.name] ?? (0, 0); tally[c.name] = (t.0 + 1, t.1 + c.prob) } }
        guard let best = tally.filter({ $0.value.0 >= 2 }).max(by: { $0.value.1 < $1.value.1 }) else { return nil }
        return "\(best.key) – could explain \(best.value.0) of your \(reports.count) codes"
    }

    static func text(_ reports: [Report], vehicle: String) -> String {
        var s = "AI diagnosis – \(vehicle)\n"
        if let rc = rootCause(reports) { s += "Most likely common root cause: \(rc)\n" }
        for r in reports {
            s += "\n\(r.code) – \(r.desc)\nRoot-cause code RC-\(r.code) · \(r.urgencyText)\n"
            for c in r.causes.prefix(4) {
                s += "  \(c.rc)  \(c.name) (\(c.prob)%)\n"
                if let w = c.why { s += "     why: \(w)\n" }
                for (i, st) in c.steps.enumerated() { s += "     \(i + 1). \(st)\n" }
                if !c.parts.isEmpty { s += "     parts: \(c.parts) · \(c.diy ? "DIY possible" : "workshop")\n" }
            }
        }
        return s + "\nGenerated by the on-device expert engine. A guide, not a guarantee – confirm with tests before replacing parts."
    }
}
