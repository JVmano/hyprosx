import Testing
@testable import HyprCore

@Suite struct SystemCheckTests {
    private static let table: [(String, String, String, Bool, Bool, SystemRestart)] = [
        ("stageManager", "com.apple.WindowManager", "GloballyEnabled", false, false, .windowManager),
        ("edgeTiling", "com.apple.WindowManager", "EnableTilingByEdgeDrag", false, true, .windowManager),
        ("topEdgeTiling", "com.apple.WindowManager", "EnableTopTilingByEdgeDrag", false, true, .windowManager),
        ("optionTiling", "com.apple.WindowManager", "EnableTilingOptionAccelerator", false, true, .windowManager),
        ("clickWallpaper", "com.apple.WindowManager", "EnableStandardClickToShowDesktop", false, true, .windowManager),
        ("mruSpaces", "com.apple.dock", "mru-spaces", false, true, .dock),
        ("separateSpaces", "com.apple.spaces", "spans-displays", false, false, .logout),
    ]

    @Test func everyRowMatchesTheSpecTable() {
        let rows = SystemCheck.settings
        #expect(rows.map(\.id) == Self.table.map(\.0))
        for (row, expected) in zip(rows, Self.table) {
            #expect(row.domain == expected.1)
            #expect(row.key == expected.2)
            #expect(row.desired == expected.3)
            #expect(row.defaultValue == expected.4)
            #expect(row.restart == expected.5)
        }
    }

    @Test func aMissingValueUsesTheDefault() {
        let byID = Dictionary(uniqueKeysWithValues: SystemCheck.settings.map { ($0.id, $0) })
        #expect(byID["edgeTiling"]!.isOK(nil) == false)
        #expect(byID["stageManager"]!.isOK(nil) == true)
        #expect(byID["edgeTiling"]!.isOK(false) == true)
        #expect(byID["edgeTiling"]!.isOK(true) == false)
    }

    @Test func separateSpacesWantsSpansDisplaysOff() {
        let row = SystemCheck.settings.first { $0.id == "separateSpaces" }!
        #expect(row.desired == false)
        #expect(row.isOK(nil) == true)
        #expect(row.isOK(false) == true)
        #expect(row.isOK(true) == false)
    }
}
