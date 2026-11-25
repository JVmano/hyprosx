import Foundation
import Testing
@testable import HyprCore

private func bind(_ line: String, file: String = "/c.conf", lineNumber: Int = 1) -> Bind {
    let eq = line.firstIndex(of: "=")!
    var value = String(line[line.index(after: eq)...])
    if let hash = value.firstIndex(of: "#") { value = String(value[..<hash]) }
    let keyword = line[..<eq].trimmingCharacters(in: .whitespaces)
    return BindParser.parse(keyword: keyword, value: value.trimmingCharacters(in: .whitespaces), submap: "",
                            location: SourceLocation(file: file, line: lineNumber)).bind!
}

private func rewrite(_ text: String, _ b: Bind, _ mods: Modifiers, _ key: String,
                     variables: [String: String] = [:]) -> Result<String, BindEditError> {
    let expected = BindLineEditor.physicalLine(text, b.location.line) ?? ""
    return BindLineEditor.rewrite(fileText: text, bind: b, expectedLine: expected, modifiers: mods,
                                  keyCode: Keysym.keyCode(for: key)!, variables: variables)
}

private func loaded(_ text: String) -> (bind: Bind, variables: [String: String]) {
    let parser = HyprlangParser(environment: [:], readFile: { _ in nil }, glob: { _ in [] })
    let parsed = parser.parse(text: text, path: "/c.conf")
    let binds = ConfigBuilder.build(parsed.entries).config.binds
    #expect(binds.count == 1)
    return (binds[0], parsed.variables)
}

private func rewriteLoaded(_ text: String, _ mods: Modifiers, _ key: String) -> Result<String, BindEditError> {
    let l = loaded(text)
    return rewrite(text, l.bind, mods, key, variables: l.variables)
}

private func checked(_ files: [String: String], file: String = "/c.conf", line: Int, _ mods: Modifiers, _ key: String)
    -> Result<BindRewrite, BindEditError> {
    let read: (String) -> String? = { files[$0] }
    let glob: (String) -> [String] = { files[$0] == nil ? [] : [$0] }
    let parsed = HyprlangParser(environment: [:], readFile: read, glob: glob).parse(path: "/c.conf")
    let location = SourceLocation(file: file, line: line)
    let b = ConfigBuilder.build(parsed.entries).config.binds.first { $0.location == location }!
    return BindLineEditor.rewrite(fileText: files[file]!, bind: b, expectedLine: BindLineEditor.physicalLine(files[file]!, line)!,
                                  modifiers: mods, keyCode: Keysym.keyCode(for: key)!, variables: parsed.variables,
                                  mainPath: "/c.conf", environment: [:], readFile: read, glob: glob)
}

@Suite struct BindLineEditorTests {
    @Test func rewritesAPlainLine() {
        let line = "bind = CTRL CMD, C, placeactive, 49% 100% 17% 0"
        #expect(rewrite(line, bind(line), [.control, .option], "k") == .success("bind = CTRL ALT, K, placeactive, 49% 100% 17% 0"))
    }

    @Test func keepsTheMainModVariable() {
        let text = "$mainMod = ALT\nbind = $mainMod SHIFT, H, movewindow, l\n"
        #expect(rewriteLoaded(text, [.option, .shift], "j") == .success("$mainMod = ALT\nbind = $mainMod SHIFT, J, movewindow, l\n"))
    }

    @Test func dropsTheVariableWhenItsModifierGoes() {
        let text = "$mainMod = ALT\nbind = $mainMod SHIFT, H, movewindow, l\n"
        #expect(rewriteLoaded(text, [.control, .shift], "j") == .success("$mainMod = ALT\nbind = CTRL SHIFT, J, movewindow, l\n"))
    }

    @Test func keepsTheTailOfTheLineByteForByte() {
        let text = "$mainMod = ALT\nbind = $mainMod, Return, exec, open -a Ghostty   # term\n"
        #expect(rewriteLoaded(text, [.option], "t") == .success("$mainMod = ALT\nbind = $mainMod, T, exec, open -a Ghostty   # term\n"))
    }

    @Test func keepsAVariableInTheAction() {
        let text = "$terminal = open -a Ghostty\nbind = ALT, Return, exec, $terminal\n"
        #expect(rewriteLoaded(text, [.option], "t") == .success("$terminal = open -a Ghostty\nbind = ALT, T, exec, $terminal\n"))
    }

    @Test func variableOverlapNeverWritesWrongKeys() {
        let text = "$mainMod = ALT SHIFT\nbind = $mainMod SHIFT, H, movewindow, l\n"
        #expect(rewriteLoaded(text, [.option, .control], "h") == .success("$mainMod = ALT SHIFT\nbind = CTRL ALT, H, movewindow, l\n"))
        let doubled = "$mainMod = ALT\nbind = $mainMod ALT, H, movewindow, l\n"
        #expect(rewriteLoaded(doubled, [.option, .shift], "h") == .success("$mainMod = ALT\nbind = $mainMod SHIFT, H, movewindow, l\n"))
        let wide = "$mainMod = ALT SHIFT\nbind = $mainMod, H, movewindow, l\n"
        #expect(rewriteLoaded(wide, [.option, .shift, .control], "h") == .success("$mainMod = ALT SHIFT\nbind = $mainMod CTRL, H, movewindow, l\n"))
    }

    @Test func redefinedVariableFallsBackToPlainNames() {
        let text = "$mainMod = ALT\nbind = $mainMod, H, movewindow, l\n$mainMod = CMD\n"
        #expect(rewriteLoaded(text, [.option, .shift], "h") == .success("$mainMod = ALT\nbind = ALT SHIFT, H, movewindow, l\n$mainMod = CMD\n"))
    }

    @Test func twoVariablesWritePlainNames() {
        let text = "$a = CTRL\n$b = ALT\nbind = $a $b, H, movewindow, l\n"
        #expect(rewriteLoaded(text, [.control, .option, .shift], "h") == .success("$a = CTRL\n$b = ALT\nbind = CTRL ALT SHIFT, H, movewindow, l\n"))
    }

    @Test func keepsAnEscapedHashInTheTail() {
        let text = "bind = CTRL, A, exec, echo ## hi # note\n"
        #expect(rewriteLoaded(text, [.command], "b") == .success("bind = CMD, B, exec, echo ## hi # note\n"))
    }

    @Test func writesAndReadsAnEmptyModsField() {
        let text = "bind = , F1, exec, x\n"
        #expect(rewriteLoaded(text, [.command], "f2") == .success("bind = CMD, f2, exec, x\n"))
        let plain = "bind = CTRL, A, exec, x\n"
        #expect(rewriteLoaded(plain, [], "a") == .success("bind = , A, exec, x\n"))
    }

    @Test func keepsADescriptionWithCommas() {
        let text = "bindd = CTRL, A, Say, hi, exec, x\n"
        #expect(rewriteLoaded(text, [.command], "b") == .success("bindd = CMD, B, Say, hi, exec, x\n"))
    }

    @Test func keepsMixedLineEndings() {
        let text = "# one\r\nbind = CTRL, A, exec, x\n# three\r\n"
        let b = bind("bind = CTRL, A, exec, x", lineNumber: 2)
        #expect(rewrite(text, b, [.command], "b") == .success("# one\r\nbind = CMD, B, exec, x\n# three\r\n"))
    }

    @Test func refusesALineWithFewerThanTwoCommas() {
        let b = Bind(modifiers: [.control], trigger: .key(0), flags: [], dispatcher: "exec", arguments: "", description: nil,
                     submap: "", location: SourceLocation(file: "/c.conf", line: 1))
        #expect(rewrite("bind = CTRL, A", b, [.command], "b") == .failure(.fieldsNotFound))
    }

    @Test func refusesAContinuedLine() {
        let text = "bind = CTRL, A, exec, echo \\\n  more\n"
        let b = loaded(text).bind
        #expect(rewrite(text, b, [.command], "b") == .failure(.fieldsNotFound))
    }

    @Test func refusesALinePastTheEnd() {
        let b = bind("bind = CTRL, A, exec, x", lineNumber: 5)
        let r = BindLineEditor.rewrite(fileText: "bind = CTRL, A, exec, x\n", bind: b, expectedLine: "bind = CTRL, A, exec, x",
                                       modifiers: [.command], keyCode: 0x0B, variables: [:])
        #expect(r == .failure(.lineChanged))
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
                                       modifiers: [.command], keyCode: 0x0B, variables: [:])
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
                                           modifiers: [.command], keyCode: 0x08, variables: [:])
        #expect(other == .failure(.lineChanged))
    }

    @Test func locationPointsAtTheDefiningLine() {
        let text = "bind = CTRL, A, exec, x\nunbind = CTRL, A\nbind = CTRL, A, exec, y\n"
        let parser = HyprlangParser(environment: [:], readFile: { _ in nil }, glob: { _ in [] })
        let config = ConfigBuilder.build(parser.parse(text: text, path: "/c.conf").entries).config
        #expect(config.binds.count == 1)
        #expect(config.binds.first?.location.line == 3)
    }

    @Test func refusesAVariableRedefinedAfterTheLine() {
        let text = "$m = ALT\nbind = $m SHIFT, H, movewindow, l\n$m = ALT SHIFT\n"
        let r = checked(["/c.conf": text], line: 2, [.control, .option, .shift], "h")
        #expect(r == .failure(.wouldNotParse))
    }

    @Test func keepsAVariableFromTheMainFileInASourcedFile() {
        let files = ["/c.conf": "$m = ALT\nsource = /keys.conf\n", "/keys.conf": "# keys\nbind = $m SHIFT, H, movewindow, l\n"]
        let r = checked(files, file: "/keys.conf", line: 2, [.control, .option], "h")
        #expect(r == .success(BindRewrite(text: "# keys\nbind = $m CTRL, H, movewindow, l\n", removedBy: nil)))
    }

    @Test func refusesAVariableTheMainFileRedefinesAfterTheSource() {
        let files = ["/c.conf": "$m = ALT\nsource = /keys.conf\n$m = ALT SHIFT\n", "/keys.conf": "bind = $m SHIFT, H, movewindow, l\n"]
        #expect(checked(files, file: "/keys.conf", line: 1, [.control, .option, .shift], "h") == .failure(.wouldNotParse))
        let other = ["/c.conf": "$m = ALT\nsource = /keys.conf\n$m = CMD\n", "/keys.conf": "bind = $m SHIFT, H, movewindow, l\n"]
        #expect(checked(other, file: "/keys.conf", line: 1, [.control, .option, .shift], "h")
            == .success(BindRewrite(text: "bind = CTRL ALT SHIFT, H, movewindow, l\n", removedBy: nil)))
    }

    @Test func namesTheLineThatRemovesTheBind() {
        let files = ["/c.conf": "bind = CTRL, A, exec, x\nsource = /keys.conf\n", "/keys.conf": "# keys\nunbind = CMD, B\n"]
        let r = checked(files, line: 1, [.command], "b")
        #expect(r == .success(BindRewrite(text: "bind = CMD, B, exec, x\nsource = /keys.conf\n",
                                          removedBy: SourceLocation(file: "/keys.conf", line: 2))))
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
