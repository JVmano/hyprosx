import Foundation

public enum SystemRestart: Sendable { case none, dock, windowManager, logout }

public struct SystemSetting: Identifiable, Sendable {
    public var id: String
    public var title: String
    public var domain: String
    public var key: String
    public var desired: Bool
    public var defaultValue: Bool
    public var restart: SystemRestart

    public func isOK(_ value: Bool?) -> Bool { (value ?? defaultValue) == desired }
}

public enum SystemCheck {
    private static let windowManager = "com.apple.WindowManager"

    public static let settings: [SystemSetting] = [
        SystemSetting(id: "stageManager", title: "Stage Manager", domain: windowManager, key: "GloballyEnabled",
                      desired: false, defaultValue: false, restart: .windowManager),
        SystemSetting(id: "edgeTiling", title: "Tile by dragging to screen edges", domain: windowManager, key: "EnableTilingByEdgeDrag",
                      desired: false, defaultValue: true, restart: .windowManager),
        SystemSetting(id: "topEdgeTiling", title: "Fill the screen by dragging to the menu bar", domain: windowManager, key: "EnableTopTilingByEdgeDrag",
                      desired: false, defaultValue: true, restart: .windowManager),
        SystemSetting(id: "optionTiling", title: "Tile by holding Option while dragging", domain: windowManager, key: "EnableTilingOptionAccelerator",
                      desired: false, defaultValue: true, restart: .windowManager),
        SystemSetting(id: "clickWallpaper", title: "Click wallpaper to reveal desktop", domain: windowManager, key: "EnableStandardClickToShowDesktop",
                      desired: false, defaultValue: true, restart: .windowManager),
        SystemSetting(id: "mruSpaces", title: "Automatically rearrange Spaces", domain: "com.apple.dock", key: "mru-spaces",
                      desired: false, defaultValue: true, restart: .dock),
        SystemSetting(id: "separateSpaces", title: "Displays have separate Spaces", domain: "com.apple.spaces", key: "spans-displays",
                      desired: false, defaultValue: false, restart: .logout),
    ]
}
