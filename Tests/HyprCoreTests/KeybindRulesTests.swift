import Foundation
import Testing
@testable import HyprCore

private func makeBind(_ mods: Modifiers, _ key: String, flags: BindFlags = [], submap: String = "", line: Int = 1) -> Bind {
    Bind(modifiers: mods, trigger: .key(Keysym.keyCode(for: key)!), flags: flags, dispatcher: "exec", arguments: "",
         description: nil, submap: submap, location: SourceLocation(file: "/c.conf", line: line))
}

private func code(_ name: String) -> UInt16 { Keysym.keyCode(for: name)! }

@Suite struct KeybindRulesTests {
    @Test func pressAndReleaseAreNotAConflict() {
        let edited = makeBind([.command], "a", line: 1)
        let release = makeBind([.command], "h", flags: .release, line: 2)
        #expect(KeybindRules.conflicts(for: edited, modifiers: [.command], keyCode: code("h"), in: [edited, release]).isEmpty)
    }

    @Test func sameSubmapSameKeysIsAConflict() {
        let edited = makeBind([.command], "a", line: 1)
        let other = makeBind([.command], "h", line: 2)
        #expect(KeybindRules.conflicts(for: edited, modifiers: [.command], keyCode: code("h"), in: [edited, other]) == [other])
    }

    @Test func releaseBindConflictsWithReleaseBind() {
        let edited = makeBind([.command], "a", flags: .release, line: 1)
        let other = makeBind([.command], "h", flags: [.release, .repeating], line: 2)
        #expect(KeybindRules.conflicts(for: edited, modifiers: [.command], keyCode: code("h"), in: [edited, other]) == [other])
    }

    @Test func otherSubmapIsNotAConflict() {
        let edited = makeBind([.command], "a", line: 1)
        let other = makeBind([.command], "h", submap: "resize", line: 2)
        #expect(KeybindRules.conflicts(for: edited, modifiers: [.command], keyCode: code("h"), in: [edited, other]).isEmpty)
    }

    @Test func otherModifiersIsNotAConflict() {
        let edited = makeBind([.command], "a", line: 1)
        let other = makeBind([.command, .shift], "h", line: 2)
        #expect(KeybindRules.conflicts(for: edited, modifiers: [.command], keyCode: code("h"), in: [edited, other]).isEmpty)
    }

    @Test func theBindItselfIsNotAConflict() {
        let edited = makeBind([.command], "h", line: 1)
        #expect(KeybindRules.conflicts(for: edited, modifiers: [.command], keyCode: code("h"), in: [edited]).isEmpty)
    }

    @Test func bareLetterIsRefused() {
        #expect(!KeybindRules.isAllowed(modifiers: [], keyCode: code("h")))
    }

    @Test func bareF5IsAllowed() {
        #expect(KeybindRules.isAllowed(modifiers: [], keyCode: code("f5")))
        #expect(KeybindRules.isAllowed(modifiers: [], keyCode: code("f20")))
    }

    @Test func bareArrowIsAllowed() {
        #expect(KeybindRules.isAllowed(modifiers: [], keyCode: code("left")))
    }

    @Test func bareNavigationAndEditingKeysAreAllowed() {
        for name in ["home", "end", "page_up", "page_down", "return", "tab", "space", "delete"] {
            #expect(KeybindRules.isAllowed(modifiers: [], keyCode: code(name)), "\(name)")
        }
    }

    @Test func bareBackspaceAndEscapeAreRefused() {
        #expect(!KeybindRules.isAllowed(modifiers: [], keyCode: code("backspace")))
        #expect(!KeybindRules.isAllowed(modifiers: [], keyCode: code("escape")))
    }

    @Test func anyKeyWithAModifierIsAllowed() {
        #expect(KeybindRules.isAllowed(modifiers: [.command], keyCode: code("h")))
        #expect(KeybindRules.isAllowed(modifiers: [.shift], keyCode: code("escape")))
    }

    @Test func modifierOnlyIsRefused() {
        for modifierKey: UInt16 in [0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F] {
            #expect(!KeybindRules.isAllowed(modifiers: [.command], keyCode: modifierKey), "\(modifierKey)")
            #expect(!KeybindRules.isAllowed(modifiers: [], keyCode: modifierKey), "\(modifierKey)")
        }
    }

    @Test func functionModifierOnAKeyIsRefused() {
        #expect(!KeybindRules.isAllowed(modifiers: [.function], keyCode: code("h")))
    }

    @Test func cmdTabIsASystemShortcut() {
        #expect(KeybindRules.systemShortcut(modifiers: [.command], keyCode: code("tab")) == "macOS uses Cmd+Tab to switch apps")
    }

    @Test func eachListedSystemShortcutIsNamed() {
        #expect(KeybindRules.systemShortcut(modifiers: [.command], keyCode: code("space")) != nil)
        #expect(KeybindRules.systemShortcut(modifiers: [.control, .command], keyCode: code("q")) != nil)
        #expect(KeybindRules.systemShortcut(modifiers: [.control, .command], keyCode: code("f")) != nil)
        for digit in ["3", "4", "5"] {
            #expect(KeybindRules.systemShortcut(modifiers: [.command, .shift], keyCode: code(digit)) != nil, "\(digit)")
        }
    }

    @Test func otherCombinationsAreNotSystemShortcuts() {
        #expect(KeybindRules.systemShortcut(modifiers: [.command, .option], keyCode: code("tab")) == nil)
        #expect(KeybindRules.systemShortcut(modifiers: [.command], keyCode: code("q")) == nil)
        #expect(KeybindRules.systemShortcut(modifiers: [.command, .shift], keyCode: code("6")) == nil)
    }

    @Test func displayKeysOrder() {
        #expect(KeybindRules.displayKeys(modifiers: [.control, .option], trigger: .key(code("h"))) == ["⌃", "⌥", "H"])
        #expect(KeybindRules.displayKeys(modifiers: [.function, .shift, .command, .option, .control], trigger: .key(code("h")))
                == ["⌃", "⌥", "⌘", "⇧", "fn", "H"])
    }

    @Test func displayKeysLabelsTheKey() {
        func label(_ name: String) -> [String] { KeybindRules.displayKeys(modifiers: [], trigger: .key(code(name))) }
        #expect(label("5") == ["5"])
        #expect(label("f5") == ["F5"])
        #expect(label("f20") == ["F20"])
        #expect(label("left") == ["←"])
        #expect(label("right") == ["→"])
        #expect(label("up") == ["↑"])
        #expect(label("down") == ["↓"])
        #expect(label("return") == ["Return"])
        #expect(label("space") == ["Space"])
        #expect(label("tab") == ["Tab"])
        #expect(label("minus") == ["Minus"])
        #expect(label("page_up") == ["Page Up"])
        #expect(label("delete") == ["Delete"])
    }

    @Test func displayKeysLabelsMouseScrollAndCatchall() {
        #expect(KeybindRules.displayKeys(modifiers: [.command], trigger: .mouse(272)) == ["⌘", "mouse 272"])
        #expect(KeybindRules.displayKeys(modifiers: [], trigger: .scroll(.up)) == ["scroll up"])
        #expect(KeybindRules.displayKeys(modifiers: [], trigger: .catchall) == ["any key"])
    }
}
