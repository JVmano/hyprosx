import Foundation

public enum BindEditability: Equatable, Sendable {
    case editable
    case readOnly(String)
}

public enum BindEditError: Error, Equatable, Sendable {
    case lineChanged, fieldsNotFound, wouldNotParse, sameKeys, execRefused, inSubmap
}

public struct BindRewrite: Equatable, Sendable {
    public var text: String
    public var removedBy: SourceLocation?
    public init(text: String, removedBy: SourceLocation?) { self.text = text; self.removedBy = removedBy }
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
    /// `variables` is the config's variable table (names without `$`), used to keep a `$name` and to verify the result.
    public static func rewrite(fileText: String, bind: Bind, expectedLine: String, modifiers: Modifiers, keyCode: UInt16,
                               variables: [String: String]) -> Result<String, BindEditError> {
        let ranges = lineRanges(fileText)
        let number = bind.location.line
        guard number >= 1, number <= ranges.count else { return .failure(.lineChanged) }
        let range = ranges[number - 1]
        let line = String(fileText[range])
        guard line == expectedLine else { return .failure(.lineChanged) }
        if modifiers == bind.modifiers, bind.trigger == .key(keyCode) { return .failure(.sameKeys) }
        guard !continues(line), let f = fields(line) else { return .failure(.fieldsNotFound) }
        guard var keyText = Keysym.name(for: keyCode) else { return .failure(.wouldNotParse) }
        if keyText.count == 1 { keyText = keyText.uppercased() }
        let mods = modsText(String(line[f.mods]), old: bind.modifiers, new: modifiers, variables: variables)
        let newLine = replacing(line, f, mods: mods, key: keyText)
        guard let written = fields(newLine),
              let result = BindParser.parse(keyword: written.keyword, value: HyprlangParser.expand(written.value, variables: variables).0,
                                            submap: bind.submap, location: bind.location).bind,
              result.modifiers == modifiers, result.trigger == .key(keyCode), result.flags == bind.flags,
              result.submap == bind.submap, result.dispatcher == bind.dispatcher,
              result.arguments == bind.arguments, result.description == bind.description else {
            return .failure(.wouldNotParse)
        }
        var out = fileText
        out.replaceSubrange(range, with: newLine)
        return .success(out)
    }

    /// `rewrite`, then one full test load of the config from `mainPath` with the new text in place of the bind's file.
    /// Refuses with `.wouldNotParse` unless the bind's line loads to the new keys with the same action, flags, description and submap.
    /// `removedBy` is the later `unbind` line that removes the bind, when the test load finds one.
    public static func rewrite(fileText: String, bind: Bind, expectedLine: String, modifiers: Modifiers, keyCode: UInt16,
                               variables: [String: String], mainPath: String, environment: [String: String],
                               readFile: @escaping (String) -> String?, glob: @escaping (String) -> [String]) -> Result<BindRewrite, BindEditError> {
        let text: String
        switch rewrite(fileText: fileText, bind: bind, expectedLine: expectedLine, modifiers: modifiers, keyCode: keyCode, variables: variables) {
        case .failure(let error): return .failure(error)
        case .success(let value): text = value
        }
        let file = bind.location.file
        let entries = HyprlangParser(environment: environment, readFile: { $0 == file ? text : readFile($0) }, glob: glob)
            .parse(path: mainPath).entries
        let hits = entries.indices.filter { entries[$0].location == bind.location }
        let loadsRight = !hits.isEmpty && hits.allSatisfy { index in
            let keyword = entries[index].key.split(separator: ":").last.map(String.init) ?? entries[index].key
            guard let r = BindParser.parse(keyword: keyword, value: entries[index].value, submap: bind.submap, location: bind.location).bind
            else { return false }
            return r.modifiers == modifiers && r.trigger == .key(keyCode) && r.flags == bind.flags && r.dispatcher == bind.dispatcher
                && r.arguments == bind.arguments && r.description == bind.description
        }
        guard loadsRight else { return .failure(.wouldNotParse) }
        let binds = ConfigBuilder.build(entries).config.binds
        if binds.contains(where: { $0.location == bind.location && $0.modifiers == modifiers && $0.trigger == .key(keyCode) }) {
            return .success(BindRewrite(text: text, removedBy: nil))
        }
        let removedBy = entries[hits[0]...].first { entry in
            guard entry.key.split(separator: ":").last == "unbind", let (mods, trigger) = BindParser.parseUnbind(entry.value) else { return false }
            return mods == modifiers && trigger == .key(keyCode)
        }?.location
        return .success(BindRewrite(text: text, removedBy: removedBy))
    }

    /// Returns `fileText` with one new bind line at the end, in the file's own line ending, or the reason it refuses.
    /// Refuses a keyword that is not `bind` plus lowercase flag letters, and `exec` and `execr`. A test load of the config from `mainPath`, with `fileText` standing in for that file,
    /// must put the new line in the global submap with the given keys and action; a later open `submap` gives `.inSubmap`.
    /// `variables` is not read: the test load expands the file's own variables.
    public static func append(fileText: String, keyword: String, modifiers: Modifiers, keyCode: UInt16, dispatcher: String,
                              arguments: String, variables: [String: String], mainPath: String, environment: [String: String],
                              readFile: @escaping (String) -> String?, glob: @escaping (String) -> [String]) -> Result<String, BindEditError> {
        guard keyword.hasPrefix("bind"), keyword.dropFirst(4).allSatisfy({ $0.isASCII && $0.isLowercase }) else {
            return .failure(.wouldNotParse)
        }
        guard !["exec", "execr"].contains(dispatcher.lowercased()) else { return .failure(.execRefused) }
        guard var keyText = Keysym.name(for: keyCode) else { return .failure(.wouldNotParse) }
        if keyText.count == 1 { keyText = keyText.uppercased() }
        let ending = fileText.first { $0 == "\n" || $0 == "\r\n" } == "\r\n" ? "\r\n" : "\n"
        var text = fileText
        if let last = text.last, last != "\n", last != "\r\n" { text += ending }
        text += "\(keyword) = \(modifierText(modifiers)), \(keyText), \(dispatcher),\(arguments.isEmpty ? "" : " " + arguments)" + ending
        let location = SourceLocation(file: mainPath, line: lineRanges(text).count)
        let entries = HyprlangParser(environment: environment, readFile: { $0 == mainPath ? text : readFile($0) }, glob: glob)
            .parse(path: mainPath).entries
        guard let bind = ConfigBuilder.build(entries).config.binds.first(where: { $0.location == location }) else {
            return .failure(.wouldNotParse)
        }
        guard bind.submap.isEmpty else { return .failure(.inSubmap) }
        guard bind.modifiers == modifiers, bind.trigger == .key(keyCode), bind.dispatcher == dispatcher,
              bind.arguments == arguments else { return .failure(.wouldNotParse) }
        return .success(text)
    }

    /// Returns `fileText` without the bind's line and that line's own ending, or the reason it refuses.
    /// A last line with no ending leaves the previous line's ending in place.
    public static func clear(fileText: String, bind: Bind, expectedLine: String) -> Result<String, BindEditError> {
        let ranges = lineRanges(fileText)
        let number = bind.location.line
        guard number >= 1, number <= ranges.count else { return .failure(.lineChanged) }
        let range = ranges[number - 1]
        let line = String(fileText[range])
        guard line == expectedLine else { return .failure(.lineChanged) }
        guard !continues(line), fields(line) != nil, number == 1 || !continues(String(fileText[ranges[number - 2]])) else {
            return .failure(.fieldsNotFound)
        }
        let end = range.upperBound < fileText.endIndex ? fileText.index(after: range.upperBound) : range.upperBound
        var out = fileText
        out.removeSubrange(range.lowerBound..<end)
        return .success(out)
    }

    /// Modifier names in the canonical order `CTRL ALT CMD SHIFT FN`, separated by spaces.
    public static func modifierText(_ modifiers: Modifiers) -> String {
        let order: [(Modifiers, String)] = [(.control, "CTRL"), (.option, "ALT"), (.command, "CMD"), (.shift, "SHIFT"), (.function, "FN")]
        return order.filter { modifiers.contains($0.0) }.map(\.1).joined(separator: " ")
    }

    /// The text of physical line `number` (1-based), without its line ending.
    public static func physicalLine(_ fileText: String, _ number: Int) -> String? {
        let lines = physicalLines(fileText)
        guard number >= 1, number <= lines.count else { return nil }
        return lines[number - 1]
    }

    /// Every physical line of `fileText`, without line endings, split the same way as `physicalLine`.
    public static func physicalLines(_ fileText: String) -> [String] {
        lineRanges(fileText).map { String(fileText[$0]) }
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

    private static let variableToken = try! Regex("\\$[A-Za-z0-9_]+")

    private static func modsText(_ field: String, old: Modifiers, new: Modifiers, variables: [String: String]) -> String {
        let tokens = field.matches(of: variableToken)
        guard tokens.count == 1, let token = tokens.first,
              let value = variables[String(field[token.range].dropFirst())],
              let stands = Modifiers.parse(value),
              Modifiers.parse(HyprlangParser.expand(field, variables: variables).0) == old,
              new.isSuperset(of: stands) else {
            return modifierText(new)
        }
        let rest = modifierText(new.subtracting(stands))
        return String(field[token.range]) + (rest.isEmpty ? "" : " " + rest)
    }
}
