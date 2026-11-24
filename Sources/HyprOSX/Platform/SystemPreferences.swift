import CoreFoundation
import Foundation
import HyprCore

enum SystemPreferences {
    static func value(_ s: SystemSetting) -> Bool? {
        (CFPreferencesCopyAppValue(s.key as CFString, s.domain as CFString) as? NSNumber)?.boolValue
    }

    static func fix(_ s: SystemSetting) {
        CFPreferencesSetAppValue(s.key as CFString, s.desired ? kCFBooleanTrue : kCFBooleanFalse, s.domain as CFString)
        CFPreferencesAppSynchronize(s.domain as CFString)
        let command: String
        switch s.restart {
        case .dock: command = "killall Dock"
        case .windowManager: command = "killall WindowManager"
        case .none, .logout: return
        }
        _ = Spawner.spawn(command, environment: Spawner.environment(base: ProcessInfo.processInfo.environment, extra: []))
    }
}
