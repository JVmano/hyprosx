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

    @Test func layoutPutsCatalogFirstThenOtherBinds() {
        let other = bind("exec", "open -a Terminal")
        let close1 = bind("killactive", "")
        var close2 = bind("killactive", "")
        close2.location.line = 2
        let entries = KeybindCatalog.layout([other, close1, close2])
        #expect(entries.count == KeybindCatalog.actions.count + 2)
        let closeIndex = KeybindCatalog.actions.firstIndex { $0.dispatcher == "killactive" }!
        let closeRows = entries.filter { $0.action == closeIndex }
        #expect(closeRows.map { $0.bind?.location.line } == [1, 2])
        #expect(entries.filter { $0.action != nil && $0.bind == nil }.count == KeybindCatalog.actions.count - 1)
        #expect(entries.last?.action == nil && entries.last?.bind == other)
        #expect(entries.prefix(KeybindCatalog.actions.count + 1).allSatisfy { $0.action != nil })
    }

    @Test func layoutOffersAKeyForAnActionBoundOnlyByScroll() throws {
        var scroll = bind("workspace", "e+1")
        scroll.trigger = .scroll(.down)
        let index = try #require(KeybindCatalog.actions.firstIndex { $0.dispatcher == "workspace" && $0.arguments == "e+1" })
        let rows = KeybindCatalog.layout([scroll]).filter { $0.action == index }
        #expect(rows.count == 2)
        #expect(rows.first?.bind == scroll && rows.last?.bind == nil)
    }

    @Test func layoutOffersAKeyForAnActionBoundOnlyInASubmap() throws {
        var inSubmap = bind("killactive", "")
        inSubmap.submap = "resize"
        let index = try #require(KeybindCatalog.actions.firstIndex { $0.dispatcher == "killactive" })
        let rows = KeybindCatalog.layout([inSubmap]).filter { $0.action == index }
        #expect(rows.count == 2)
        #expect(rows.first?.bind == inSubmap && rows.last?.bind == nil)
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
