import Testing
import Foundation
@testable import HyprCore

@Suite struct KeybindCatalogTests {
    private func bind(_ dispatcher: String, _ arguments: String) -> Bind {
        Bind(modifiers: [.option], trigger: .key(0), flags: [], dispatcher: dispatcher, arguments: arguments,
             description: nil, submap: "", location: SourceLocation(file: "t", line: 1))
    }

    @Test func catalogHasNoExec() {
        #expect(KeybindCatalog.actions.allSatisfy { $0.dispatcher != "exec" })
    }

    @Test func catalogParses() {
        for action in KeybindCatalog.actions {
            #expect((try? CommandParser.parse(dispatcher: action.dispatcher, arguments: action.arguments).get()) != nil, "\(action.dispatcher) \(action.arguments)")
        }
    }

    @Test func catalogIsUnique() {
        let keys = KeybindCatalog.actions.map { "\($0.dispatcher) \($0.arguments)" }
        #expect(Set(keys).count == keys.count)
    }

    @Test func matchCollapsesSpaces() throws {
        let action = try #require(KeybindCatalog.actions.first { $0.dispatcher == "resizeactive" && $0.arguments == "50 50" })
        #expect(KeybindCatalog.matches(action, bind("resizeactive", "50  50")))
        #expect(!KeybindCatalog.matches(action, bind("resizeactive", "-50 -50")))
    }

    @Test func defaultConfigHasFourKeyBinds() throws {
        let dir = NSTemporaryDirectory() + "hyprosx-catalog-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try DefaultConfig.text.write(toFile: dir + "/hyprland.conf", atomically: true, encoding: .utf8)
        try DefaultConfig.appsText.write(toFile: dir + "/apps.conf", atomically: true, encoding: .utf8)
        let (config, diagnostics) = ConfigLoader.load(path: dir + "/hyprland.conf", environment: ["HOME": dir])
        #expect(diagnostics.isEmpty)
        let keyBinds = config.binds.filter { if case .key = $0.trigger { return true } else { return false } }
        #expect(keyBinds.count == 4)
        #expect(keyBinds.allSatisfy { $0.dispatcher == "placeactive" && $0.modifiers == [.control, .command] })
        #expect(keyBinds.map(\.arguments) == ["33.33% 100% 0 0", "33.33% 100% 33.33% 0", "33.33% 100% 66.67% 0", "49% 100% 17% 0"])
        for b in keyBinds {
            #expect(KeybindCatalog.actions.contains { KeybindCatalog.matches($0, b) }, "\(b.arguments)")
        }
    }
}
