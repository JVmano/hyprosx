import Foundation

public struct PerfApp: Codable, Equatable, Sendable {
    public var name: String
    public var averageMs: Double
    public var p95Ms: Double

    public init(name: String, averageMs: Double, p95Ms: Double) {
        self.name = name
        self.averageMs = averageMs
        self.p95Ms = p95Ms
    }
}

public struct PerfReport: Codable, Equatable, Sendable {
    public var cpuSeconds: Double
    public var residentMB: Double
    public var uptimeSeconds: Double
    public var trackedApps: Int
    public var axCalls: Int
    public var axErrors: Int
    public var slowestApps: [PerfApp]
    public var framesWritten: Int
    public var framesSkipped: Int
    public var layoutPasses: Int
    public var events: [String: Int]

    public init(cpuSeconds: Double = 0, residentMB: Double = 0, uptimeSeconds: Double = 0, trackedApps: Int = 0, axCalls: Int = 0, axErrors: Int = 0,
                slowestApps: [PerfApp] = [], framesWritten: Int = 0, framesSkipped: Int = 0, layoutPasses: Int = 0, events: [String: Int] = [:]) {
        self.cpuSeconds = cpuSeconds
        self.residentMB = residentMB
        self.uptimeSeconds = uptimeSeconds
        self.trackedApps = trackedApps
        self.axCalls = axCalls
        self.axErrors = axErrors
        self.slowestApps = slowestApps
        self.framesWritten = framesWritten
        self.framesSkipped = framesSkipped
        self.layoutPasses = layoutPasses
        self.events = events
    }

    public static let empty = PerfReport()

    public static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let rank = Int((p * Double(values.count)).rounded(.up))
        return values.sorted()[min(max(rank, 1), values.count) - 1]
    }

    public func render() -> String {
        var lines = [
            String(format: "cpu time: %.2f s", cpuSeconds),
            String(format: "resident memory: %.1f MB", residentMB),
            String(format: "uptime: %.0f s", uptimeSeconds),
            "tracked apps: \(trackedApps)",
            "ax calls: \(axCalls), errors: \(axErrors)",
        ]
        for app in slowestApps {
            lines.append(String(format: "  %@: %.2f ms average, %.2f ms p95", app.name, app.averageMs, app.p95Ms))
        }
        lines.append("frames written: \(framesWritten), skipped: \(framesSkipped)")
        lines.append("layout passes: \(layoutPasses)")
        lines.append("events:")
        for name in events.keys.sorted() { lines.append("  \(name): \(events[name] ?? 0)") }
        return lines.joined(separator: "\n")
    }
}
