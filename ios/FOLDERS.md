# Source folders (DrVittuOBD)

The Swift files are grouped by feature. In Xcode each folder is a group of the same name.
Localisation (`*.lproj`), `Assets.xcassets` and `Info.plist` stay in the DrVittuOBD root.

## 01_App_Core
App entry, first-launch setup, colours/theme and the core data models.

- `DrVittuOBDApp.swift`
- `SetupView.swift`
- `Theme.swift`
- `Models.swift`

## 02_Connection_OBD
Adapter links (Bluetooth LE, WiFi, MFi), ELM327 commands, the OBD engine that polls the car, and PID/fault-code databases.

- `OBDManager.swift`
- `ELM327.swift`
- `Transport.swift`
- `ClassicBT.swift`
- `PidDB.swift`

## 03_Home_Tools
Home screen, vehicle card, More tab with Settings, and the Tools pages (terminal, performance, G meter).

- `HomeView.swift`
- `CarHero.swift`
- `MoreView.swift`
- `Tools.swift`

## 04_Live_Data
Live data page, live reading analysis and the full-screen drive dashboard.

- `LiveView.swift`
- `LiveSpec.swift`
- `DriveModeView.swift`

## 05_Drives_Trips
Trip recording, GPS, the Drives list, trip details, analysis, map, tools, reports and the trip Excel export.

- `Recorder.swift`
- `Location.swift`
- `TripsView.swift`
- `TripList.swift`
- `TripTools.swift`
- `TripAnalysis.swift`
- `TripExtras.swift`
- `TripReport.swift`

## 06_Diagnostics_Health
Fault codes, guided diagnostic tests, the offline expert engine, Battery AI and the car health score.

- `DiagView.swift`
- `DiagSuite.swift`
- `CodeDetailView.swift`
- `SmartAi.swift`
- `BatteryAi.swift`
- `CarHealth.swift`

## 07_Fuel_Service_Garage
Fuel log and import, service reminders, vehicle documents and the Garage (several vehicles).

- `FuelView.swift`
- `FuelImport.swift`
- `MaintView.swift`
- `Docs.swift`
- `Garage.swift`

## 08_Road_Assist
Speed-limit assistant, road page, camera sign reading, sign classifier and the drive log.

- `RoadAssist.swift`
- `RoadView.swift`
- `DriveVision.swift`
- `SignClassifier.swift`
- `Extras.swift`

## 09_Driving_Style_Stats
Driving style score and charts, and the statistics hub.

- `DrivingStyle.swift`
- `StatsMore.swift`

## 10_Backup_Cloud
Backup and restore, data export, Android backup import and the MQTT / Home Assistant bridge.

- `Backup.swift`
- `ExportData.swift`
- `AndroidImport.swift`
- `Mqtt.swift`

## 11_Alerts_Voice
Alert log, notifications and emission readiness, and hands-free voice commands.

- `Alerts.swift`
- `VoiceCmd.swift`


## Screen layout files (`*UI.swift`)
Every page keeps its data and logic in `Name.swift`; the part that only controls how it LOOKS (stacks, spacing, colours, fonts, icons, texts) is in `NameUI.swift` in the same folder, as an `extension` of the same view. Edit the `...UI.swift` file to restyle a page; each view has a `// MARK:` heading and every layout part has a comment. After adding new files, register them with `python3 addui.py` (see below) or run `setup.command`.
