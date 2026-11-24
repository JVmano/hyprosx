import Foundation
import Testing
@testable import HyprCore

private let sample = PerfReport(
    cpuSeconds: 1.334, residentMB: 34.64, uptimeSeconds: 271.4, trackedApps: 3, axCalls: 865, axErrors: 2,
    slowestApps: [PerfApp(name: "Finder", averageMs: 7.714, p95Ms: 12.5), PerfApp(name: "Zen", averageMs: 3, p95Ms: 4.25)],
    framesWritten: 120, framesSkipped: 45, layoutPasses: 77,
    events: ["windowFrameChanged": 9, "windowAppeared": 2]
)

@Suite struct PerfReportTests {
    @Test func percentileUsesNearestRank() {
        #expect(PerfReport.percentile((1 ... 20).map(Double.init), 0.95) == 19)
        #expect(PerfReport.percentile([], 0.95) == 0)
        #expect(PerfReport.percentile([5], 0.95) == 5)
        #expect(PerfReport.percentile([3, 1, 2], 1.0) == 3)
    }

    @Test func renderListsEveryField() {
        let expected = """
        cpu time: 1.33 s
        resident memory: 34.6 MB
        uptime: 271 s
        tracked apps: 3
        ax calls: 865, errors: 2
          Finder: 7.71 ms average, 12.50 ms p95
          Zen: 3.00 ms average, 4.25 ms p95
        frames written: 120, skipped: 45
        layout passes: 77
        events:
          windowAppeared: 2
          windowFrameChanged: 9
        """
        #expect(sample.render() == expected)
    }

    @Test func worldCountsEventsAndLayoutPasses() {
        let w = world()
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.handle(.windowAppeared(snap(2, pid: 200)))
        #expect(w.eventCounts["windowAppeared"] == 2)
        #expect(w.layoutPasses > 0)
    }

    @Test func perfJsonUsesTheFieldNames() throws {
        let w = world()
        let reply = IPCResponder.handle("j/perf", world: w, version: "0.1.0", configErrors: [], perfReport: { sample })
        let object = try #require(jsonObject(reply.text) as? [String: Any])
        #expect(object["framesSkipped"] as? Int == 45)
        #expect(object["layoutPasses"] as? Int == 77)
        #expect((object["slowestApps"] as? [[String: Any]])?.first?["p95Ms"] as? Double == 12.5)
        #expect(try JSONDecoder().decode(PerfReport.self, from: Data(reply.text.utf8)) == sample)
        let plain = IPCResponder.handle("/perf", world: w, version: "0.1.0", configErrors: [], perfReport: { sample })
        #expect(plain.text == sample.render())
    }
}
