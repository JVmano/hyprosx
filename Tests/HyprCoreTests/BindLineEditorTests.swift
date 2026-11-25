import Foundation
import Testing
@testable import HyprCore

private func bind(_ line: String, vars: [String: String] = [:], file: String = "/c.conf", lineNumber: Int = 1) -> Bind {
    let eq = line.firstIndex(of: "=")!
    var value = String(line[line.index(after: eq)...])
    if let hash = value.firstIndex(of: "#") { value = String(value[..<hash]) }
    for (k, v) in vars { value = value.replacingOccurrences(of: "$" + k, with: v) }
    let keyword = line[..<eq].trimmingCharacters(in: .whitespaces)
    return BindParser.parse(keyword: keyword, value: value.trimmingCharacters(in: .whitespaces), submap: "",
                            location: SourceLocation(file: file, line: lineNumber)).bind!
}

private func rewrite(_ text: String, _ b: Bind, _ mods: Modifiers, _ key: String) -> Result<String, BindEditError> {
    let expected = BindLineEditor.physicalLine(text, b.location.line) ?? ""
    return BindLineEditor.rewrite(fileText: text, bind: b, expectedLine: expected, modifiers: mods, keyCode: Keysym.keyCode(for: key)!)
}

@Suite struct BindLineEditorTests {
    @Test func rewritesAPlainLine() {
        let line = "bind = CTRL CMD, C, placeactive, 49% 100% 17% 0"
        #expect(rewrite(line, bind(line), [.control, .option], "k") == .success("bind = CTRL ALT, K, placeactive, 49% 100% 17% 0"))
    }

    @Test func keepsTheMainModVariable() {
        let line = "bind = $mainMod SHIFT, H, movewindow, l"
        let b = bind(line, vars: ["mainMod": "ALT"])
        #expect(rewrite(line, b, [.option, .shift], "j") == .success("bind = $mainMod SHIFT, J, movewindow, l"))
    }

    @Test func dropsTheVariableWhenItsModifierGoes() {
        let line = "bind = $mainMod SHIFT, H, movewindow, l"
        let b = bind(line, vars: ["mainMod": "ALT"])
        #expect(rewrite(line, b, [.control, .shift], "j") == .success("bind = CTRL SHIFT, J, movewindow, l"))
    }

    @Test func keepsTheTailOfTheLineByteForByte() {
        let line = "bind = $mainMod, Return, exec, open -a Ghostty   # term"
        let b = bind(line, vars: ["mainMod": "ALT"])
        #expect(rewrite(line, b, [.option], "t") == .success("bind = $mainMod, T, exec, open -a Ghostty   # term"))
    }

    @Test func keepsAVariableInTheAction() {
        let line = "bind = ALT, Return, exec, $terminal"
        let b = bind(line, vars: ["terminal": "open -a Ghostty"])
        #expect(rewrite(line, b, [.option], "t") == .success("bind = ALT, T, exec, $terminal"))
    }

    @Test func rewritesABindeLine() {
        let line = "binde = ALT, equal, resizeactive, 50 0"
        #expect(rewrite(line, bind(line), [.control], "minus") == .success("binde = CTRL, minus, resizeactive, 50 0"))
    }

    @Test func keepsTheDescriptionField() {
        let line = "bindd = CTRL, A, Say hi, exec, x"
        #expect(rewrite(line, bind(line), [.command], "b") == .success("bindd = CMD, B, Say hi, exec, x"))
    }

    @Test func rewritesWithTabsAndNoSpaces() {
        let line = "bind=CTRL,C,exec,x"
        #expect(rewrite(line, bind(line), [.command], "d") == .success("bind=CMD,D,exec,x"))
        let tabbed = "bind\t=\tCTRL\t,\tC\t,\texec, x"
        #expect(rewrite(tabbed, bind(tabbed), [.command], "d") == .success("bind\t=\tCMD\t,\tD\t,\texec, x"))
    }

    @Test func keepsCRLF() {
        let text = "# top\r\nbind = CTRL, A, exec, x\r\nbind = CTRL, B, exec, y\r\n"
        let b = bind("bind = CTRL, B, exec, y", lineNumber: 3)
        #expect(rewrite(text, b, [.command], "c") == .success("# top\r\nbind = CTRL, A, exec, x\r\nbind = CMD, C, exec, y\r\n"))
    }

    @Test func refusesAChangedLine() {
        let line = "bind = CTRL, A, exec, x"
        let r = BindLineEditor.rewrite(fileText: line, bind: bind(line), expectedLine: "bind = CTRL, A, exec, z",
                                       modifiers: [.command], keyCode: 0x0B)
        #expect(r == .failure(.lineChanged))
    }

    @Test func refusesTheSameKeys() {
        let line = "bind = CTRL, A, exec, x"
        #expect(rewrite(line, bind(line), [.control], "a") == .failure(.sameKeys))
    }

    @Test func refusesALineWhoseFieldsAreInAComment() {
        let line = "bind = CTRL # A, exec, x"
        let b = Bind(modifiers: [.control], trigger: .key(0), flags: [], dispatcher: "exec", arguments: "x", description: nil,
                     submap: "", location: SourceLocation(file: "/c.conf", line: 1))
        #expect(rewrite(line, b, [.command], "b") == .failure(.fieldsNotFound))
    }

    @Test func editsALineInASourcedFile() {
        let main = "source = /keys.conf\nbind = CTRL, A, exec, x\n"
        let sourced = "# keys\nbind = CTRL, B, exec, y\n"
        let b = bind("bind = CTRL, B, exec, y", file: "/keys.conf", lineNumber: 2)
        #expect(rewrite(sourced, b, [.command], "c") == .success("# keys\nbind = CMD, C, exec, y\n"))
        let other = BindLineEditor.rewrite(fileText: main, bind: b, expectedLine: "bind = CTRL, B, exec, y",
                                           modifiers: [.command], keyCode: 0x08)
        #expect(other == .failure(.lineChanged))
    }

    @Test func locationPointsAtTheDefiningLine() {
        let text = "bind = CTRL, A, exec, x\nunbind = CTRL, A\nbind = CTRL, A, exec, y\n"
        let parser = HyprlangParser(environment: [:], readFile: { _ in nil }, glob: { _ in [] })
        let config = ConfigBuilder.build(parser.parse(text: text, path: "/c.conf").entries).config
        #expect(config.binds.count == 1)
        #expect(config.binds.first?.location.line == 3)
    }

    @Test func modifierTextIsCanonical() {
        #expect(BindLineEditor.modifierText([.function, .shift, .command, .option, .control]) == "CTRL ALT CMD SHIFT FN")
        #expect(BindLineEditor.modifierText([]) == "")
    }

    @Test func editabilityReasons() {
        let line = "bind = CTRL, A, exec, x"
        var b = bind(line)
        #expect(BindLineEditor.editability(of: b, lineText: line) == .editable)
        #expect(BindLineEditor.editability(of: b, lineText: "bind = CTRL, A, exec, \\") == .readOnly("line continues; edit the file"))
        #expect(BindLineEditor.editability(of: b, lineText: nil) == .readOnly("line continues; edit the file"))
        #expect(BindLineEditor.editability(of: b, lineText: "bind = CTRL # A, exec, x") == .readOnly("edit the file"))
        b.trigger = .mouse(272)
        #expect(BindLineEditor.editability(of: b, lineText: line) == .readOnly("mouse or scroll bind"))
        b.location = SourceLocation(file: "hyprctl", line: 0)
        #expect(BindLineEditor.editability(of: b, lineText: nil) == .readOnly("set over hyprctl"))
    }
}
