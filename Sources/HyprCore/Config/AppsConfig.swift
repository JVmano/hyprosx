import Foundation

public enum AppMode: String, CaseIterable, Sendable {
    case standard, tile, float, ignore
}

public struct AppsConfig: Equatable, Sendable {
    public static let sourceLine = "source = ./apps.conf"

    private static let floatPolicy = "windowrule = float on, match:class .*"
    private static let tilePolicy = "windowrule = tile on, match:class .*, match:modal false"
    private static let modalSuffix = ", match:modal false"
    private static let workspacePrefix = "windowrule = workspace "
    private static let workspaceInfix = " silent, match:class "
    private static let modePrefixes: [(AppMode, String)] = [
        (.tile, "windowrule = tile on, match:class "),
        (.float, "windowrule = float on, match:class "),
        (.ignore, "windowrule = ignore on, match:class "),
    ]

    private static let policyRules: [WindowRule] = [floatPolicy, tilePolicy].compactMap { line in
        let value = String(line.dropFirst("windowrule = ".count))
        return WindowRuleParser.parse(keyword: "windowrule", value: value, location: SourceLocation(file: "", line: 0)).rule
    }

    /// True when `rule` is the catch-all "New windows" policy line that `render` writes.
    public static func isNewWindowsPolicy(_ rule: WindowRule) -> Bool {
        policyRules.contains { $0.matchers == rule.matchers && $0.effects == rule.effects }
    }

    public var newWindowsFloat = true
    public private(set) var modes: [String: AppMode] = [:]
    public private(set) var workspaces: [String: String] = [:]
    private var header: [String] = []
    private var unrecognized: [String] = []

    public init() {}

    public func mode(of bundleID: String) -> AppMode { modes[bundleID] ?? .standard }

    @discardableResult
    public mutating func setMode(_ mode: AppMode, for bundleID: String) -> Bool {
        guard Self.isSafeBundleID(bundleID) else { return false }
        modes[bundleID] = mode == .standard ? nil : mode
        return true
    }

    @discardableResult
    public mutating func setWorkspace(_ workspace: String?, for bundleID: String) -> Bool {
        guard Self.isSafeBundleID(bundleID), workspace.map(Self.isSafeWorkspace) ?? true else { return false }
        workspaces[bundleID] = workspace
        return true
    }

    private static func isSafeBundleID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { isNameByte($0) || $0 == UInt8(ascii: ".") }
    }

    private static func isSafeWorkspace(_ workspace: String) -> Bool {
        if workspace == "special" { return true }
        if let number = Int(workspace), number > 0, workspace.utf8.allSatisfy({ isDigit($0) }) { return true }
        for prefix in ["special:", "name:"] where workspace.hasPrefix(prefix) {
            let rest = workspace.dropFirst(prefix.count)
            return !rest.isEmpty && rest.utf8.allSatisfy(isNameByte)
        }
        return false
    }

    private static func isDigit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        isDigit(byte) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "_")
    }

    public static func parse(_ text: String) -> AppsConfig {
        var config = AppsConfig()
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        var inHeader = true
        for line in lines {
            if inHeader, line.hasPrefix("#") { config.header.append(line); continue }
            inHeader = false
            if line == floatPolicy { config.newWindowsFloat = true; continue }
            if line == tilePolicy { config.newWindowsFloat = false; continue }
            if let (mode, id) = appMode(line) { config.modes[id] = mode; continue }
            if let (workspace, id) = appWorkspace(line) { config.workspaces[id] = workspace; continue }
            config.unrecognized.append(line)
        }
        return config
    }

    public func render(names: [String: String]) -> String {
        var lines = header
        lines.append(newWindowsFloat ? Self.floatPolicy : Self.tilePolicy)
        let ids = Set(modes.keys).union(workspaces.keys).sorted {
            let (a, b) = ((names[$0] ?? $0).lowercased(), (names[$1] ?? $1).lowercased())
            return a == b ? $0 < $1 : a < b
        }
        for id in ids {
            let pattern = NSRegularExpression.escapedPattern(for: id)
            switch modes[id] {
            case .tile: lines.append("windowrule = tile on, match:class \(pattern)\(Self.modalSuffix)")
            case .float: lines.append("windowrule = float on, match:class \(pattern)")
            case .ignore: lines.append("windowrule = ignore on, match:class \(pattern)")
            case .standard, nil: break
            }
            if let workspace = workspaces[id] {
                lines.append("\(Self.workspacePrefix)\(workspace)\(Self.workspaceInfix)\(pattern)")
            }
        }
        lines += unrecognized
        return lines.joined(separator: "\n") + "\n"
    }

    private static func bundleID(fromPattern pattern: String) -> String? {
        var id = ""
        var escaped = false
        for character in pattern {
            if escaped { id.append(character); escaped = false }
            else if character == "\\" { escaped = true }
            else { id.append(character) }
        }
        guard !escaped, !id.isEmpty, !id.contains(where: { $0.isWhitespace || $0 == "," }),
              NSRegularExpression.escapedPattern(for: id) == pattern else { return nil }
        return id
    }

    private static func appMode(_ line: String) -> (AppMode, String)? {
        for (mode, prefix) in modePrefixes where line.hasPrefix(prefix) {
            var pattern = String(line.dropFirst(prefix.count))
            if mode == .tile {
                guard pattern.hasSuffix(modalSuffix) else { return nil }
                pattern.removeLast(modalSuffix.count)
            }
            return bundleID(fromPattern: pattern).map { (mode, $0) }
        }
        return nil
    }

    private static func appWorkspace(_ line: String) -> (String, String)? {
        guard line.hasPrefix(workspacePrefix),
              let range = line.range(of: workspaceInfix, range: line.index(line.startIndex, offsetBy: workspacePrefix.count)..<line.endIndex)
        else { return nil }
        let workspace = String(line[line.index(line.startIndex, offsetBy: workspacePrefix.count)..<range.lowerBound])
        guard !workspace.isEmpty, !workspace.contains(","),
              let id = bundleID(fromPattern: String(line[range.upperBound...])) else { return nil }
        return (workspace, id)
    }
}
