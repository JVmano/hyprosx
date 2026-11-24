import Foundation
import HyprCore

struct AppsFile {
    let path: String

    func read() throws -> AppsConfig {
        do {
            return AppsConfig.parse(try String(contentsOfFile: path, encoding: .utf8))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return AppsConfig()
        }
    }

    func write(_ config: AppsConfig, names: [String: String]) throws {
        try Data(config.render(names: names).utf8).write(to: URL(fileURLWithPath: path).resolvingSymlinksInPath(), options: .atomic)
    }
}
