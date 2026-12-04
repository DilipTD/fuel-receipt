# Dr. Vittu OBDII Pro – iPhone app (SwiftUI)

## Open it in Xcode (3 steps)
1. In Terminal: `cd ios && ./setup.command` (downloads XcodeGen itself – no Homebrew needed – creates `DrVittuOBD.xcodeproj` and opens it).
2. In Xcode: click the project › *Signing & Capabilities* › choose your **Team** (a free Apple ID works) and, if asked, change the Bundle Identifier to something unique.
3. Plug in the iPhone, select it as the run target, press ▶. (First run: iPhone Settings › General › VPN & Device Management › trust your developer certificate.)

## What is in it
Home (status, fuel / range / battery, speed + rpm gauges, quick actions) · Live data · automatic drive recording with map route coloured by speed, details, speed chart and CSV export · Fuel log with economy · Diagnose (read / clear fault codes, VIN) · Car health score and shareable report · Settings (vehicle, units, WiFi adapter, speed alert).

## Adapters
iPhones can only talk to **Bluetooth LE** or **WiFi** ELM327 adapters (e.g. vLinker BLE, Veepeak OBDCheck BLE+, OBDLink CX, or a WiFi ELM327 at 192.168.0.10:35000). Classic Bluetooth ELM327 clones – the ones that work with the Android app – cannot be used on iOS.

## Not in this first version (Android only for now)
Road speed-limit assistant, ADAS, hazard reports, MQTT cloud dashboard, service reminders, PDF reports.
