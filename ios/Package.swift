// swift-tools-version: 5.9
// Tests only. This compiles the app's non-UI files (same files, not copies) so `swift test` can run them.
// To open the app itself, use ReadySet.swiftpm.
import PackageDescription

let package = Package(
    name: "ReadySetCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "ReadySetCore",
            path: "ReadySet.swiftpm",
            sources: [
                "Models",
                "Logic",
                "Alarms/AccessState.swift",
                "Alarms/AlarmSyncer.swift",
                "Alarms/ReminderPlanner.swift",
                "Alarms/WakeAlarmPlanner.swift",
                "Alarms/WakeAlarmUpdater.swift",
                "Scanning/ParserScript.swift",
                "Scanning/RecognizedSchedule.swift",
                "Scanning/ScheduleParser.swift",
                "Store/ShiftStore.swift",
            ]
        ),
        .testTarget(name: "ReadySetCoreTests", dependencies: ["ReadySetCore"], path: "Tests/ReadySetCoreTests"),
    ]
)
