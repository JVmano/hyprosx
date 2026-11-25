import Foundation

public enum BindEditability: Equatable, Sendable {
    case editable
    case readOnly(String)
}

public enum BindEditError: Error, Equatable, Sendable {
    case lineChanged, fieldsNotFound, wouldNotParse, sameKeys
}

/// Rewrites only the MODS and KEY fields of one bind line, keeping every other byte of the file.
public enum BindLineEditor {
    private struct Fields {
        var keyword: String
        var mods: Range<String.Index>
        var key: Range<String.Index>
        var value: String
    }

    /// Whether the Keybinds pane may change this bind's keys, with the reason when it may not.
    public static func editability(of bind: Bind, lineText: String?) -> BindEditability {
        if bind.location.file == "hyprctl" { return .readOnly("set over hyprctl") }
        guard case .key = bind.trigger else { return .readOnly("mouse or scroll bind") }
        guard let line = lineText, !continues(line) else { return .readOnly("line continues; edit the file") }
        guard fields(line) != nil else { return .readOnly("edit the file") }
        return .editable
    }

    /// Returns `fileText` with the bind's line set to the new modifiers and key, or the reason it refuses.
    public static func rewrite(fileText: String, bind: Bind, expectedLine: String, modifiers: Modifiers,
                               keyCode: UInt16) -> Result<String, BindEditError> {
        let ranges = lineRanges(fileText)
        let number = bind.location.line
        guard number >= 1, number <= ranges.count else { return .failure(.lineChanged) }
        let range = ranges[number - 1]
        let line = String(fileText[range])
        guard line == expectedLine else { return .failure(.lineChanged) }
        if modifiers == bind.modifiers, bind.trigger == .key(keyCode) { return .failure(.sameKeys) }
        guard let f = fields(line) else { return .failure(.fieldsNotFound) }
        guard var keyText = Keysym.name(for: keyCode) else { return .failure(.wouldNotParse) }
        if keyText.count == 1 { keyText = keyText.uppercased() }
        let newLine = replacing(line, f, mods: modsText(String(line[f.mods]), old: bind.modifiers, new: modifiers), key: keyText)
        guard let reference = parse(replacing(line, f, mods: modifierText(bind.modifiers), key: String(line[f.key])), bind),
              reference.modifiers == bind.modifiers, reference.trigger == bind.trigger,
              let result = parse(replacing(line, f, mods: modifierText(modifiers), key: keyText), bind),
              fields(newLine) != nil else { return .failure(.wouldNotParse) }
        let expected = line[f.key.upperBound...].contains("$") ? reference : bind
        guard result.modifiers == modifiers, result.trigger == .key(keyCode), result.flags == bind.flags,
              result.submap == bind.submap, result.dispatcher == expected.dispatcher,
              result.arguments == expected.arguments, result.description == expected.description else {
            return .failure(.wouldNotParse)
        }
        var out = fileText
        out.replaceSubrange(range, with: newLine)
        return .success(out)
    }

    /// Modifier names in the canonical order `CTRL ALT CMD SHIFT FN`, separated by spaces.
    public static func modifierText(_ modifiers: Modifiers) -> String {
        let order: [(Modifiers, String)] = [(.control, "CTRL"), (.option, "ALT"), (.command, "CMD"), (.shift, "SHIFT"), (.function, "FN")]
        return order.filter { modifiers.contains($0.0) }.map(\.1).joined(separator: " ")
    }

    /// The text of physical line `number` (1-based), without its line ending.
    public static func physicalLine(_ fileText: String, _ number: Int) -> String? {
        let ranges = lineRanges(fileText)
        guard number >= 1, number <= ranges.count else { return nil }
        return String(fileText[ranges[number - 1]])
    }

    private static func lineRanges(_ text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start = text.startIndex
        var i = start
        while i < text.endIndex {
            let next = text.index(after: i)
            if text[i] == "\n" || text[i] == "\r\n" {
                ranges.append(start..<i)
                start = next
            }
            i = next
        }
        if start < text.endIndex { ranges.append(start..<text.endIndex) }
        return ranges
    }

    private static func continues(_ line: String) -> Bool {
        let trimmed = line.replacingOccurrences(of: "[ \\t]+$", with: "", options: .regularExpression)
        return trimmed.hasSuffix("\\") && !trimmed.hasSuffix("\\\\")
    }

    private static func fields(_ line: String) -> Fields? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        var end = line.endIndex
        var value = ""
        var i = line.startIndex
        while i < line.endIndex {
            let next = line.index(after: i)
            if line[i] == "#" {
                if next < line.endIndex, line[next] == "#" {
                    if i > eq { value.append("#") }
                    i = line.index(after: next)
                    continue
                }
                end = i
                break
            }
            if i > eq { value.append(line[i]) }
            i = next
        }
        guard end > eq,
              let c1 = line[line.index(after: eq)..<end].firstIndex(of: ","),
              let c2 = line[line.index(after: c1)..<end].firstIndex(of: ",") else { return nil }
        let keyword = line[..<eq].trimmingCharacters(in: CharacterSet.whitespaces.union(["\u{FEFF}"]))
        return Fields(keyword: keyword.split(separator: ":").last.map(String.init) ?? keyword,
                      mods: core(line, line.index(after: eq)..<c1), key: core(line, line.index(after: c1)..<c2),
                      value: value.trimmingCharacters(in: .whitespaces))
    }

    private static func core(_ line: String, _ range: Range<String.Index>) -> Range<String.Index> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, line[lower] == " " || line[lower] == "\t" { lower = line.index(after: lower) }
        while upper > lower, line[line.index(before: upper)] == " " || line[line.index(before: upper)] == "\t" {
            upper = line.index(before: upper)
        }
        return lower..<upper
    }

    private static func replacing(_ line: String, _ f: Fields, mods: String, key: String) -> String {
        String(line[..<f.mods.lowerBound]) + mods + line[f.mods.upperBound..<f.key.lowerBound] + key + line[f.key.upperBound...]
    }

    private static func parse(_ line: String, _ bind: Bind) -> Bind? {
        guard let f = fields(line) else { return nil }
        return BindParser.parse(keyword: f.keyword, value: f.value, submap: bind.submap, location: bind.location).bind
    }

    private static func modsText(_ field: String, old: Modifiers, new: Modifiers) -> String {
        let variables = field.matches(of: try! Regex("\\$[A-Za-z0-9_]+"))
        guard variables.count == 1, let variable = variables.first,
              let plain = Modifiers.parse(field.replacingCharacters(in: variable.range, with: " ")) else {
            return modifierText(new)
        }
        let stands = old.subtracting(plain)
        guard new.isSuperset(of: stands) else { return modifierText(new) }
        let rest = modifierText(new.subtracting(stands))
        return String(field[variable.range]) + (rest.isEmpty ? "" : " " + rest)
    }
}
