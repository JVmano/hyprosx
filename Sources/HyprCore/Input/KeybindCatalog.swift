import Foundation

public struct CatalogAction: Equatable, Sendable {
    public let title: String
    public let keyword: String
    public let dispatcher: String
    public let arguments: String

    public init(title: String, keyword: String = "bind", dispatcher: String, arguments: String = "") {
        self.title = title
        self.keyword = keyword
        self.dispatcher = dispatcher
        self.arguments = arguments
    }
}

public enum KeybindCatalog {
    private static let directions: [(name: String, arg: String)] = [("left", "l"), ("down", "d"), ("up", "u"), ("right", "r")]

    public static let actions: [CatalogAction] = {
        var list: [CatalogAction] = []
        for d in directions { list.append(CatalogAction(title: "Focus \(d.name)", dispatcher: "movefocus", arguments: d.arg)) }
        for d in directions { list.append(CatalogAction(title: "Move window \(d.name)", dispatcher: "movewindow", arguments: d.arg)) }
        for n in 1...10 { list.append(CatalogAction(title: "Go to workspace \(n)", dispatcher: "workspace", arguments: "\(n)")) }
        for n in 1...10 { list.append(CatalogAction(title: "Move window to workspace \(n)", dispatcher: "movetoworkspace", arguments: "\(n)")) }
        list += [
            CatalogAction(title: "Previous workspace", dispatcher: "workspace", arguments: "previous"),
            CatalogAction(title: "Next workspace", dispatcher: "workspace", arguments: "e+1"),
            CatalogAction(title: "Focus next monitor", dispatcher: "focusmonitor", arguments: "+1"),
            CatalogAction(title: "Move window to next monitor", dispatcher: "movewindow", arguments: "mon:+1"),
            CatalogAction(title: "Show or hide special workspace", dispatcher: "togglespecialworkspace", arguments: "magic"),
            CatalogAction(title: "Move window to special workspace", dispatcher: "movetoworkspace", arguments: "special:magic"),
            CatalogAction(title: "Toggle floating", dispatcher: "togglefloating"),
            CatalogAction(title: "Toggle pseudo-tiling", dispatcher: "pseudo"),
            CatalogAction(title: "Fullscreen", dispatcher: "fullscreen", arguments: "1"),
            CatalogAction(title: "Maximize", dispatcher: "fullscreen", arguments: "0"),
            CatalogAction(title: "Toggle split direction", dispatcher: "layoutmsg", arguments: "togglesplit"),
            CatalogAction(title: "Toggle monocle layout", dispatcher: "workspacelayout", arguments: "dwindle monocle"),
            CatalogAction(title: "Close window", dispatcher: "killactive"),
            CatalogAction(title: "Make window narrower", keyword: "binde", dispatcher: "resizeactive", arguments: "-50 0"),
            CatalogAction(title: "Make window wider", keyword: "binde", dispatcher: "resizeactive", arguments: "50 0"),
            CatalogAction(title: "Make window shorter", keyword: "binde", dispatcher: "resizeactive", arguments: "0 -50"),
            CatalogAction(title: "Make window taller", keyword: "binde", dispatcher: "resizeactive", arguments: "0 50"),
            CatalogAction(title: "Grow window", dispatcher: "resizeactive", arguments: "50 50"),
            CatalogAction(title: "Shrink window", dispatcher: "resizeactive", arguments: "-50 -50"),
            CatalogAction(title: "Place in left third", dispatcher: "placeactive", arguments: "33.33% 100% 0 0"),
            CatalogAction(title: "Place in center third", dispatcher: "placeactive", arguments: "33.33% 100% 33.33% 0"),
            CatalogAction(title: "Place in right third", dispatcher: "placeactive", arguments: "33.33% 100% 66.67% 0"),
            CatalogAction(title: "Place centered", dispatcher: "placeactive", arguments: "49% 100% 17% 0"),
            CatalogAction(title: "Place in left half", dispatcher: "placeactive", arguments: "50% 100% 0 0"),
            CatalogAction(title: "Place in right half", dispatcher: "placeactive", arguments: "50% 100% 50% 0"),
            CatalogAction(title: "Exit HyprOSX", dispatcher: "exit"),
        ]
        return list
    }()

    public static func matches(_ action: CatalogAction, _ bind: Bind) -> Bool {
        action.dispatcher == bind.dispatcher && collapse(action.arguments) == collapse(bind.arguments)
    }

    /// The Keybinds pane order: for each action in catalog order its matching binds, plus one entry with no bind
    /// when none of them is a key bind outside a submap; then every bind that matches no action. Binds keep their input order.
    public static func layout(_ binds: [Bind]) -> [(action: Int?, bind: Bind?)] {
        var used = Set<Int>()
        var result: [(action: Int?, bind: Bind?)] = []
        for (index, action) in actions.enumerated() {
            let matching = binds.indices.filter { !used.contains($0) && matches(action, binds[$0]) }
            used.formUnion(matching)
            result += matching.map { (index, binds[$0]) }
            let keyBound = matching.contains {
                guard case .key = binds[$0].trigger else { return false }
                return binds[$0].submap.isEmpty
            }
            if !keyBound { result.append((index, nil)) }
        }
        result += binds.indices.filter { !used.contains($0) }.map { (nil, binds[$0]) }
        return result
    }

    private static func collapse(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
