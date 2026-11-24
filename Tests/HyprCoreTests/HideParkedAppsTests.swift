import Testing
@testable import HyprCore

private func twoAppsParked(_ text: String = "") -> World {
    let w = world(text)
    _ = w.handle(.windowAppeared(snap(1, pid: 100)))
    _ = w.handle(.windowAppeared(snap(2, app: "Slack", bundle: "com.tinyspeck.slackmacgap", pid: 200)))
    w.switchWorkspace(2)
    _ = w.takeEffects()
    return w
}

private func index(_ effects: [Effect], _ match: (Effect) -> Bool) -> Int? { effects.firstIndex(where: match) }

@Suite struct HideParkedAppsTests {
    @Test func anAppWithOnlyParkedWindowsIsHidden() {
        let w = twoAppsParked()
        #expect(w.hideParkedApps(frontmost: nil) == [.hideApp(100), .hideApp(200)])
        #expect(w.hiddenApps == [100, 200])
        #expect(w.hideParkedApps(frontmost: nil).isEmpty)
    }

    @Test func theFrontmostAppIsNeverHidden() {
        let w = twoAppsParked()
        #expect(w.hideParkedApps(frontmost: 200) == [.hideApp(100)])
        #expect(w.hiddenApps == [100])
    }

    @Test func anAppWithAVisibleWindowStays() {
        let w = twoAppsParked()
        _ = w.handle(.windowAppeared(snap(3, pid: 100)))
        #expect(w.hideParkedApps(frontmost: nil) == [.hideApp(200)])
    }

    @Test func theOptionTurnsItOff() {
        let w = twoAppsParked("macos:hide_parked_apps = false")
        #expect(w.hideParkedApps(frontmost: nil).isEmpty)
        #expect(w.hiddenApps.isEmpty)
    }

    @Test func showingTheWorkspaceUnhidesBeforeFrames() {
        let w = twoAppsParked()
        _ = w.hideParkedApps(frontmost: nil)
        w.switchWorkspace(1)
        let e = w.takeEffects()
        let unhide = index(e) { $0 == .unhideApp(100) }
        let frames = index(e) { if case .setFrames = $0 { return true } else { return false } }
        #expect((unhide ?? .max) < (frames ?? -1))
        #expect(e.contains(.unhideApp(200)))
        #expect(w.hiddenApps.isEmpty)
    }

    @Test func ourOwnHideDoesNotSuspendWindows() {
        let w = twoAppsParked()
        _ = w.hideParkedApps(frontmost: nil)
        let e = w.handle(.appHidden(pid: 100, byUser: false))
        #expect(w.windows[1]?.suspended == nil)
        #expect(!e.contains(.unhideApp(100)))
    }

    @Test func aLateOwnHideUnhidesInsteadOfSuspending() {
        let w = twoAppsParked()
        let e = w.handle(.appHidden(pid: 100, byUser: false))
        #expect(e.contains(.unhideApp(100)))
        #expect(w.windows[1]?.suspended == nil)
    }

    @Test func aFullscreenWindowKeepsTheAppVisible() {
        let w = world()
        _ = w.handle(.windowAppeared(snap(1, pid: 100)))
        _ = w.handle(.windowAppeared(snap(2, pid: 100)))
        _ = w.handle(.windowSuspended(2, .nativeFullscreen))
        w.switchWorkspace(2)
        #expect(w.hideParkedApps(frontmost: nil).isEmpty)
    }

    @Test func aMinimizedWindowDoesNotKeepTheAppVisible() {
        let w = world()
        _ = w.handle(.windowAppeared(snap(1, pid: 100)))
        _ = w.handle(.windowAppeared(snap(2, pid: 100)))
        _ = w.handle(.windowSuspended(2, .minimized))
        w.switchWorkspace(2)
        #expect(w.hideParkedApps(frontmost: nil) == [.hideApp(100)])
    }

    @Test func anIgnoredWindowKeepsTheAppVisible() {
        let w = world("windowrule = ignore on, match:title Secret")
        _ = w.handle(.windowAppeared(snap(1, pid: 100)))
        _ = w.handle(.windowAppeared(snap(2, pid: 100, title: "Secret")))
        w.switchWorkspace(2)
        #expect(w.windows[2] == nil)
        #expect(w.hideParkedApps(frontmost: nil).isEmpty)
    }

    @Test func aNewWindowOfAHiddenAppUnhidesIt() {
        let w = twoAppsParked()
        _ = w.hideParkedApps(frontmost: nil)
        let e = w.handle(.windowAppeared(snap(3, pid: 100)))
        let unhide = index(e) { $0 == .unhideApp(100) }
        let frames = index(e) { if case .setFrames = $0 { return true } else { return false } }
        #expect((unhide ?? .max) < (frames ?? -1))
        #expect(w.hiddenApps == [200])
    }

    @Test func ignoringAWindowOfAHiddenAppUnhidesIt() {
        let w = world("windowrule = ignore on, match:title Secret")
        _ = w.handle(.windowAppeared(snap(1, pid: 100, title: "")))
        w.switchWorkspace(2)
        _ = w.hideParkedApps(frontmost: nil)
        let e = w.handle(.windowTitleChanged(1, "Secret", early: true))
        #expect(w.windows[1] == nil)
        #expect(e.contains(.unhideApp(100)))
        #expect(w.hiddenApps.isEmpty)
    }

    @Test func aUserHideStillSuspends() {
        let w = twoAppsParked()
        _ = w.handle(.appHidden(pid: 100, byUser: true))
        #expect(w.windows[1]?.suspended == .appHidden)
    }

    @Test func unhideTerminateAndReleaseClearTheSet() {
        let w = twoAppsParked()
        _ = w.hideParkedApps(frontmost: nil)
        _ = w.handle(.appUnhidden(pid: 100))
        _ = w.handle(.appTerminated(pid: 200))
        #expect(w.hiddenApps.isEmpty)
        let again = twoAppsParked()
        _ = again.hideParkedApps(frontmost: nil)
        _ = again.releaseParked()
        #expect(again.hiddenApps.isEmpty)
    }
}
