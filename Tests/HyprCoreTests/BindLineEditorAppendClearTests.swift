import Foundation
import Testing
@testable import HyprCore

private func append(_ text: String, keyword: String = "bind", _ mods: Modifiers = [.option], _ key: String = "h",
                    _ dispatcher: String = "movefocus", _ arguments: String = "l") -> Result<String, BindEditError> {
    let files = ["/c.conf": text]
    return BindLineEditor.append(fileText: text, keyword: keyword, modifiers: mods, keyCode: Keysym.keyCode(for: key)!,
                                 dispatcher: dispatcher, arguments: arguments, variables: [:], mainPath: "/c.conf",
                                 environment: [:], readFile: { files[$0] }, glob: { files[$0] == nil ? [] : [$0] })
}

private func clear(_ text: String, line: Int, expected: String? = nil) -> Result<String, BindEditError> {
    let location = SourceLocation(file: "/c.conf", line: line)
    let b = Bind(modifiers: [.option], trigger: .key(Keysym.keyCode(for: "h")!), flags: [], dispatcher: "movefocus", arguments: "l",
                 description: nil, submap: "", location: location)
    return BindLineEditor.clear(fileText: text, bind: b, expectedLine: expected ?? BindLineEditor.physicalLine(text, line) ?? "")
}

@Suite struct BindLineEditorAppendClearTests {
    @Test func appendAddsOneLine() {
        #expect(append("$mainMod = ALT\n") == .success("$mainMod = ALT\nbind = ALT, H, movefocus, l\n"))
    }

    @Test func appendAddsNewlineWhenMissing() {
        #expect(append("general {\n}") == .success("general {\n}\nbind = ALT, H, movefocus, l\n"))
    }

    @Test func appendKeepsCRLF() {
        #expect(append("a = 1\r\n") == .success("a = 1\r\nbind = ALT, H, movefocus, l\r\n"))
    }

    @Test func appendBindeKeepsKeyword() {
        #expect(append("a = 1\n", keyword: "binde", [.option], "h", "resizeactive", "-50 0") == .success("a = 1\nbinde = ALT, H, resizeactive, -50 0\n"))
    }

    @Test func appendRefusesExec() {
        #expect(append("a = 1\n", [.option], "h", "exec", "open -a Ghostty") == .failure(.execRefused))
    }

    @Test func appendRefusesAKeywordThatIsNotABindKeyword() {
        #expect(append("a = 1\n", keyword: "bind = ALT, J, exec, open -a Terminal\nbind") == .failure(.wouldNotParse))
        #expect(append("a = 1\n", keyword: "general") == .failure(.wouldNotParse))
        #expect(append("a = 1\n", keyword: "bindE") == .failure(.wouldNotParse))
    }

    @Test func appendRefusesNewlinesInTheActionFields() {
        #expect(append("a = 1\n", [.option], "h", "movefocus\nbind = ALT, J, exec, x", "l") == .failure(.wouldNotParse))
        #expect(append("a = 1\n", [.option], "h", "movefocus", "l\nbind = ALT, J, exec, x") == .failure(.wouldNotParse))
    }

    @Test func appendRefusesOpenSubmap() {
        #expect(append("submap = resize\n") == .failure(.inSubmap))
    }

    @Test func appendEmptyArguments() {
        #expect(append("a = 1\n", [.option], "h", "togglefloating", "") == .success("a = 1\nbind = ALT, H, togglefloating,\n"))
    }

    @Test func appendRefusesAFileEndingInAContinuedLine() {
        #expect(append("a = 1 \\\n") == .failure(.wouldNotParse))
    }

    @Test func appendToEmptyFile() {
        #expect(append("") == .success("bind = ALT, H, movefocus, l\n"))
    }

    @Test func clearRemovesLine() {
        let text = "a = 1\nbind = ALT, H, movefocus, l\nb = 2\n"
        #expect(clear(text, line: 2) == .success("a = 1\nb = 2\n"))
    }

    @Test func clearLastLineWithoutNewline() {
        #expect(clear("a = 1\nbind = ALT, H, movefocus, l", line: 2) == .success("a = 1\n"))
    }

    @Test func clearRemovesACRLFLineWithItsEnding() {
        #expect(clear("a = 1\r\nbind = ALT, H, movefocus, l\r\nb = 2\r\n", line: 2) == .success("a = 1\r\nb = 2\r\n"))
    }

    @Test func clearRefusesChangedLine() {
        #expect(clear("a = 1\nbind = ALT, H, movefocus, l\n", line: 2, expected: "bind = ALT, J, movefocus, l") == .failure(.lineChanged))
    }

    @Test func clearRefusesContinuedLine() {
        #expect(clear("bind = ALT, H, movefocus, \\\nl\n", line: 1) == .failure(.fieldsNotFound))
    }
}
