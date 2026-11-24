import Testing
@testable import HyprCore

private func appsConfig(_ apps: String, _ main: String = "") -> Config {
    let parser = HyprlangParser(environment: [:], readFile: { _ in nil }, glob: { _ in [] })
    let base = "general {\n gaps_in = 0\n gaps_out = 0\n border_size = 0\n}\n" + main
    let entries = parser.parse(text: base, path: "/t.conf").entries + parser.parse(text: apps, path: "/x/apps.conf").entries
    return ConfigBuilder.build(entries).config
}

private func appsWorld(_ apps: String = "", _ main: String = "", monitors: [MonitorInfo] = [laptop]) -> World {
    let w = World(config: appsConfig(apps, main))
    _ = w.handle(.monitorsChanged(monitors))
    return w
}

private let floatGhostty = "windowrule = float on, match:class com\\.mitchellh\\.ghostty"
private let tileGhostty = "windowrule = tile on, match:class com\\.mitchellh\\.ghostty"
private let ignoreGhostty = "windowrule = ignore on, match:class com\\.mitchellh\\.ghostty"

private func restores(_ effects: [Effect]) -> [WindowID: Rect] {
    var out: [WindowID: Rect] = [:]
    for case .restoreFrame(_, let id, let frame) in effects { out[id] = frame }
    return out
}

@Suite struct WorldRuleReloadTests {
    @Test func aNewFloatRuleFloatsOpenWindowsOnReload() {
        let w = appsWorld()
        _ = w.handle(.windowAppeared(snap(1)))
        #expect(w.windows[1]?.isFloating == false)
        let e = w.reload(appsConfig(floatGhostty))
        #expect(w.windows[1]?.isFloating == true)
        #expect(frames(e)[1] != nil)
    }

    @Test func removingATileRuleRestoresTheDefault() {
        let w = appsWorld(tileGhostty)
        _ = w.handle(.windowAppeared(snap(1, kind: .dialog)))
        #expect(w.windows[1]?.isFloating == false)
        _ = w.reload(appsConfig(""))
        #expect(w.windows[1]?.isFloating == true)
    }

    @Test func unchangedRulesLeaveAHandToggledWindowAlone() {
        let w = appsWorld(floatGhostty)
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.run(.floating(.toggle, .active))
        #expect(w.windows[1]?.isFloating == false)
        _ = w.reload(appsConfig("\n" + floatGhostty))
        #expect(w.windows[1]?.isFloating == false)
    }

    @Test func ignoringAnAppRemovesItsOpenWindows() {
        let w = appsWorld()
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.handle(.windowAppeared(snap(2, app: "Zen", bundle: "app.zen", pid: 200)))
        _ = w.reload(appsConfig(ignoreGhostty))
        #expect(w.windows[1] == nil)
        #expect(w.windows[2] != nil)
        #expect(w.ignoredSnapshots[1] != nil)
    }

    @Test func unignoringAnAppBringsItsOpenWindowsBack() {
        let w = appsWorld(ignoreGhostty)
        _ = w.handle(.windowAppeared(snap(1)))
        #expect(w.windows[1] == nil)
        _ = w.reload(appsConfig(""))
        #expect(w.windows[1] != nil)
        #expect(w.ignoredSnapshots[1] == nil)
    }

    @Test func aWorkspaceRuleMovesOpenWindowsSilently() {
        let w = appsWorld()
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.reload(appsConfig("windowrule = workspace 3, match:class com\\.mitchellh\\.ghostty"))
        #expect(w.windows[1]?.workspace == 3)
        #expect(w.activeWorkspace[0] == 1)
    }

    @Test func ignoringAParkedWindowRestoresItOnScreen() {
        let w = appsWorld()
        _ = w.handle(.windowAppeared(snap(1)))
        let onScreen = w.windows[1]?.appliedFrame
        w.switchWorkspace(2)
        #expect(w.windows[1]?.isParked == true)
        let e = w.reload(appsConfig(ignoreGhostty))
        #expect(w.windows[1] == nil)
        #expect(restores(e)[1] == onScreen)
        #expect(e.contains(.restoreFrame(pid: 100, id: 1, frame: onScreen!)))
    }

    @Test func aQuitIgnoredAppLeavesNoGhostTile() {
        let w = appsWorld()
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.reload(appsConfig(ignoreGhostty))
        _ = w.handle(.appTerminated(pid: 100))
        _ = w.reload(appsConfig(tileGhostty))
        #expect(w.windows.isEmpty)
        #expect(w.ignoredSnapshots.isEmpty)
    }

    @Test func aReAddedWindowDoesNotTakeFocus() {
        let w = appsWorld(ignoreGhostty)
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.handle(.windowAppeared(snap(2, app: "Zen", bundle: "app.zen", pid: 200)))
        #expect(w.focusedWindow == 2)
        let e = w.reload(appsConfig(""))
        #expect(w.windows[1] != nil)
        #expect(w.focusedWindow == 2)
        #expect(!e.contains(.focus(1)))
    }

    @Test func aSuspendedWindowTakesTheNewRuleWhenItReturns() {
        let w = appsWorld()
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.handle(.windowSuspended(1, .minimized))
        _ = w.reload(appsConfig(floatGhostty))
        _ = w.handle(.windowResumed(1))
        #expect(w.windows[1]?.isFloating == true)
        #expect(w.workspaces[1]?.floating == [1])
    }

    @Test func changingOnlyTheWorkspaceRuleKeepsAHandToggle() {
        let w = appsWorld(floatGhostty + "\nwindowrule = workspace 2 silent, match:class com\\.mitchellh\\.ghostty")
        _ = w.handle(.windowAppeared(snap(1)))
        w.switchWorkspace(2)
        _ = w.run(.floating(.toggle, .address(1)))
        #expect(w.windows[1]?.isFloating == false)
        _ = w.reload(appsConfig(floatGhostty + "\nwindowrule = workspace 3 silent, match:class com\\.mitchellh\\.ghostty"))
        #expect(w.windows[1]?.workspace == 3)
        #expect(w.windows[1]?.isFloating == false)
    }

    @Test func aRuleInHyprlandConfDoesNotTouchOpenWindows() {
        let w = appsWorld()
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.reload(appsConfig("", floatGhostty))
        #expect(w.windows[1]?.isFloating == false)
    }

    @Test func ruleReasonNamesTheDecidingLine() {
        let w = appsWorld("\n\n\n" + tileGhostty, "windowrule = float on, match:class Calc\n")
        _ = w.handle(.windowAppeared(snap(1)))
        #expect(w.ruleReason(1) == "tiled by apps.conf line 4")
        _ = w.handle(.windowAppeared(snap(2, app: "Calc", bundle: "com.apple.calculator", pid: 200)))
        #expect(w.ruleReason(2) == "floating by t.conf line 6")
        _ = w.handle(.windowAppeared(snap(3, app: "Zen", bundle: "app.zen", pid: 300, kind: .dialog)))
        #expect(w.ruleReason(3) == "floating: dialog")
        _ = w.run(.floating(.toggle, .address(3)))
        #expect(w.ruleReason(3) == "tiled: toggled by hand")
        _ = w.run(.floating(.toggle, .address(1)))
        #expect(w.ruleReason(1) == "floating: toggled by hand")
        _ = w.handle(.windowAppeared(snap(4, app: "Zen", bundle: "app.zen", pid: 300)))
        #expect(w.ruleReason(4) == "tiled: default")
    }

    @Test func flippingTheNewWindowsPolicyLeavesOpenWindowsAlone() {
        var apps = AppsConfig()
        let floatAll = apps.render(names: [:])
        apps.newWindowsFloat = false
        let tileAll = apps.render(names: [:])
        let w = appsWorld(floatAll)
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.handle(.windowAppeared(snap(2, app: "Zen", bundle: "app.zen", pid: 200)))
        _ = w.run(.floating(.toggle, .address(2)))
        #expect(w.windows[1]?.isFloating == true)
        #expect(w.windows[2]?.isFloating == false)
        _ = w.reload(appsConfig(tileAll))
        #expect(w.windows[1]?.isFloating == true)
        #expect(w.windows[2]?.isFloating == false)
        _ = w.handle(.windowAppeared(snap(3, app: "Calc", bundle: "com.apple.calculator", pid: 300)))
        #expect(w.windows[3]?.isFloating == false)
    }

    @Test func anUnignoredWindowReturnsToTheMonitorItSitsOn() {
        let onUltrawide = Rect(x: 2000, y: 200, width: 600, height: 400)
        let w = appsWorld(ignoreGhostty, monitors: [laptop, ultrawide])
        _ = w.handle(.windowAppeared(snap(1, frame: onUltrawide)))
        #expect(w.windows[1] == nil)
        #expect(w.focusedMonitor == 0)
        _ = w.reload(appsConfig(""))
        let ws = w.windows[1].flatMap { w.workspaces[$0.workspace] }
        #expect(ws?.monitor == 1)
        #expect(w.focusedMonitor == 0)
    }
}
