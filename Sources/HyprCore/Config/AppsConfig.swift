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

    public var newWindowsFloat = true
    public private(set) var modes: [String: AppMode] = [:]
    public private(set) var workspaces: [String: String] = [:]
    private var header: [String] = []
    private var unrecognized: [String] = []

    public init() {}

    public func mode(of bundleID: String) -> AppMode { modes[bundleID] ?? .standard }

    public mutating func setMode(_ mode: AppMode, for bundleID: String) {
        modes[bundleID] = mode == .standard ? nil : mode
    }

    public mutating func setWorkspace(_ workspace: String?, for bundleID: String) {
        workspaces[bundleID] = workspace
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
