import Foundation
import Testing
@testable import HyprCore

private let ownerFile = """
# App rules (HyprOSX Settings will write this file). Float by default, tile the apps AeroSpace tiled.
windowrule = float on, match:class .*
windowrule = tile on, match:class com\\.mitchellh\\.ghostty, match:modal false
windowrule = tile on, match:class app\\.zen-browser\\.zen, match:modal false
windowrule = tile on, match:class com\\.tinyspeck\\.slackmacgap, match:modal false
windowrule = tile on, match:class net\\.kovidgoyal\\.kitty, match:modal false
windowrule = float on, match:class com\\.apple\\.calculator
windowrule = float on, match:class com\\.apple\\.systempreferences
windowrule = float on, match:class com\\.runningwithcrayons\\.Alfred

"""

@Suite struct AppsConfigTests {
    @Test func parsesTheOwnerFile() {
        let c = AppsConfig.parse(ownerFile)
        #expect(c.newWindowsFloat)
        #expect(c.mode(of: "com.mitchellh.ghostty") == .tile)
        #expect(c.mode(of: "app.zen-browser.zen") == .tile)
        #expect(c.mode(of: "com.apple.calculator") == .float)
        #expect(c.mode(of: "com.unknown") == .standard)
        #expect(c.modes.count == 7)
    }

    @Test func rendersSortedByAppName() {
        let names = ["com.mitchellh.ghostty": "Ghostty", "app.zen-browser.zen": "Zen", "com.tinyspeck.slackmacgap": "Slack",
                     "net.kovidgoyal.kitty": "kitty", "com.apple.calculator": "Calculator",
                     "com.apple.systempreferences": "System Settings", "com.runningwithcrayons.Alfred": "Alfred"]
        let x = AppsConfig.parse(ownerFile).render(names: names)
        let lines = x.split(separator: "\n").map(String.init)
        #expect(lines[0].hasPrefix("# App rules"))
        let order = ["Alfred", "Calculator", "Ghostty", "kitty", "Slack", "System Settings", "Zen"]
        let managed = lines.dropFirst(2).compactMap { line in names.first { line.contains("class " + NSRegularExpression.escapedPattern(for: $0.key)) }?.value }
        #expect(managed == order)
        #expect(AppsConfig.parse(x).render(names: names) == x)
    }

    @Test func setModeWritesTheSpecShapes() {
        var c = AppsConfig.parse("")
        c.newWindowsFloat = false
        c.setMode(.tile, for: "com.mitchellh.ghostty")
        c.setMode(.ignore, for: "com.raycast.macos")
        c.setWorkspace("2", for: "com.tinyspeck.slackmacgap")
        #expect(c.render(names: [:]) == """
        windowrule = tile on, match:class .*, match:modal false
        windowrule = tile on, match:class com\\.mitchellh\\.ghostty, match:modal false
        windowrule = ignore on, match:class com\\.raycast\\.macos
        windowrule = workspace 2 silent, match:class com\\.tinyspeck\\.slackmacgap

        """)
    }

    @Test func standardWithoutWorkspaceRemovesTheApp() {
        var c = AppsConfig.parse("")
        c.setMode(.float, for: "com.foo.bar")
        c.setMode(.standard, for: "com.foo.bar")
        #expect(c.modes.isEmpty)
        #expect(!c.render(names: [:]).contains("com\\.foo"))
        c.setMode(.float, for: "com.foo.bar")
        c.setWorkspace("3", for: "com.foo.bar")
        c.setMode(.standard, for: "com.foo.bar")
        #expect(c.render(names: [:]).contains("workspace 3 silent"))
        c.setWorkspace(nil, for: "com.foo.bar")
        #expect(!c.render(names: [:]).contains("com\\.foo"))
    }

    @Test func unknownLinesSurviveARewrite() {
        var c = AppsConfig.parse("""
        windowrule = float on, match:class .*
        windowrule = float on, match:title ^Picture in Picture$
        # keep me
        windowrule = float on, match:class com\\.a\\.b

        """)
        c.setMode(.tile, for: "com.c.d")
        let out = c.render(names: [:])
        #expect(out.contains("windowrule = float on, match:title ^Picture in Picture$\n"))
        #expect(out.contains("# keep me\n"))
        #expect(c.mode(of: "com.a.b") == .float)
    }

    @Test func bundleIDsWithRegexCharactersRoundTrip() {
        var c = AppsConfig.parse("")
        c.setMode(.float, for: "com.foo.bar-baz_1")
        let out = c.render(names: [:])
        #expect(out.contains("match:class com\\.foo\\.bar-baz_1\n"))
        #expect(AppsConfig.parse(out).mode(of: "com.foo.bar-baz_1") == .float)
    }

    @Test func linesWithExtraClausesStayUnrecognized() {
        let float = "windowrule = float on, match:class com\\.a\\.b, match:title foo"
        let tile = "windowrule = tile on, match:class com\\.a\\.b, match:title foo, match:modal false"
        let c = AppsConfig.parse(float + "\n" + tile + "\n")
        #expect(c.modes.isEmpty)
        let out = c.render(names: [:])
        #expect(out.contains(float + "\n"))
        #expect(out.contains(tile + "\n"))
    }

    @Test func parsesAWorkspaceLine() {
        let x = "windowrule = float on, match:class .*\nwindowrule = workspace 2 silent, match:class com\\.a\\.b\n"
        let c = AppsConfig.parse(x)
        #expect(c.workspaces["com.a.b"] == "2")
        #expect(c.render(names: [:]) == x)
    }

    @Test func theRenderedFileLoadsWithoutDiagnostics() {
        var c = AppsConfig.parse(ownerFile)
        c.setMode(.ignore, for: "com.raycast.macos")
        c.setWorkspace("2", for: "com.tinyspeck.slackmacgap")
        let parser = HyprlangParser(environment: [:], readFile: { _ in nil }, glob: { _ in [] })
        let parsed = parser.parse(text: c.render(names: [:]), path: "/apps.conf")
        #expect(parsed.diagnostics.isEmpty)
        #expect(ConfigBuilder.build(parsed.entries).diagnostics.isEmpty)
    }

    @Test func unsafeBundleIDsAreRefused() {
        var c = AppsConfig.parse(ownerFile)
        let before = c.render(names: [:])
        for id in ["com.x\nexec = open -a Calculator", "com x", "com.x,y", "", "com.x\r", "com.é"] {
            let mode = c.setMode(.ignore, for: id), workspace = c.setWorkspace("2", for: id)
            #expect(!mode && !workspace)
        }
        #expect(c == AppsConfig.parse(ownerFile))
        #expect(c.render(names: [:]) == before)
    }

    @Test func unsafeWorkspacesAreRefused() {
        var c = AppsConfig.parse(ownerFile)
        let before = c.render(names: [:])
        for workspace in ["2\nexec = x", "2,3", "0", "-1", "", "special:", "name:a b", "name:", "2 silent", "foo", "１"] {
            let accepted = c.setWorkspace(workspace, for: "com.foo.bar")
            #expect(!accepted)
        }
        #expect(c.render(names: [:]) == before)
    }

    @Test func safeIDsAndWorkspacesStillWork() {
        var c = AppsConfig.parse("")
        let tiled = c.setMode(.tile, for: "com.foo.bar-baz_1")
        #expect(tiled)
        for workspace in ["1", "10", "special", "special:term", "name:Mail_2", nil, "name:web-1"] as [String?] {
            let accepted = c.setWorkspace(workspace, for: "com.foo.bar-baz_1")
            #expect(accepted)
        }
        let again = AppsConfig.parse(c.render(names: [:]))
        #expect(again.mode(of: "com.foo.bar-baz_1") == .tile)
        #expect(again.workspaces["com.foo.bar-baz_1"] == "name:web-1")
    }

    @Test func theTilePolicyLeavesDialogsFloating() {
        var c = AppsConfig.parse("")
        c.newWindowsFloat = false
        let w = world(c.render(names: [:]))
        _ = w.handle(.windowAppeared(snap(1, kind: .dialog)))
        _ = w.handle(.windowAppeared(snap(2)))
        #expect(w.windows[1]?.isFloating == true)
        #expect(w.windows[2]?.isFloating == false)
    }
}
