import AppKit
import ApplicationServices
import HyprCore
import os

final class AppController: NSObject, NSApplicationDelegate {
    static let version = "0.1.0"
    private static let startupTimeout: TimeInterval = 2
    private static let quitFlushSeconds: TimeInterval = 1
    private static let hideParkedDelay: TimeInterval = 1.5
    private static let appsErrorPrefix = "apps.conf:"
    private static let notSourcedPrefix = "apps.conf is not sourced"
    private static let hintShownKey = "systemCheckHintShown"

    private let log = Logger(subsystem: "dev.hyprosx", category: "app")
    private let configStore = ConfigStore()
    private let stateStore = StateStore()
    private lazy var appsFile = AppsFile(path: configStore.appsPath)
    private let dropPreview = DropPreview()
    private let borders = BorderWindows()
    private let dims = DimWindows()
    private var status: StatusItem!
    private let banner = ErrorBanner()
    private lazy var settings = SettingsWindow(makeApps: { [unowned self] in makeAppsModel() },
                                              makeKeybinds: { [unowned self] in makeKeybindsModel() },
                                              makeGeneral: { [unowned self] in makeGeneralModel() },
                                              onClose: { [unowned self] in restoreFocus() })
    private var world: World?
    private var settingsFocus: FocusCapture?
    private var tracker: AppTracker!
    private var executor: EffectExecutor!
    private var motion: MotionEngine!
    private var hotkeys: HotkeyManager!
    private var mouseTap: MouseTap!
    private var mouseUp: MouseUpMonitor!
    private var mouseMonitor: Any?
    private var configErrors: [Diagnostic] = []
    private var hotkeyInstallError: Diagnostic?
    private var runtimeErrors: [String] = []
    private var trustTimer: Timer?
    private var isSetUp = false
    private var socketStarted = false
    private var paused = false
    private var hotkeysSuspended = false
    private weak var keybindsModel: KeybindsModel?
    private var systemHint = false
    private var ranExecOnce = false
    private var collecting = false
    private var startupGeneration = 0
    private var startupWindows: [WindowSnapshot] = []
    private var startupEvents: [PlatformEvent] = []
    private var startupFocus: PlatformEvent?
    private var hideParkedWork: DispatchWorkItem?
    private var dragPending = false
    private var delayedPending = false
    private var handlingSocket = false
    private var signalSources: [DispatchSourceSignal] = []
    private var observers: [NSObjectProtocol] = []
    private let launched = Date()

    private var secureInput: String?
    private var allErrors: [String] { (configErrors + hotkeyDiagnostics()).map(\.description) + runtimeErrors }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        installSignalHandlers()
        status = StatusItem()
        status.state = { [weak self] full in self?.statusState(full: full) ?? StatusState() }
        status.onWorkspace = { [weak self] id in self?.dispatch(.workspace(.id(id))) }
        status.onReload = { [weak self] in self?.reloadConfig() }
        status.onOpenConfigFolder = { [weak self] in
            if let dir = self?.configStore.directory { NSWorkspace.shared.open(URL(fileURLWithPath: dir)) }
        }
        status.onTogglePause = { [weak self] in self?.togglePause() }
        status.onErrors = { [weak self] errors in self?.banner.update(errors) }
        status.onAppMode = { [weak self] bundleID, mode in self?.setAppMode(mode, bundleID: bundleID) }
        status.onSettings = { [weak self] in self?.showSettings(nil) }
        status.onGrantAccessibility = { [weak self] in self?.openAccessibilitySettings() }
        status.onSystemHint = { [weak self] in self?.showSettings(.general) }
        status.onHintSeen = { [weak self] in
            UserDefaults.standard.set(true, forKey: Self.hintShownKey)
            self?.systemHint = false
        }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            setUp()
            return
        }
        status.update()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            self?.trustTimer = nil
            self?.setUp()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        mouseTap?.stop()
        hotkeys?.deactivate()
        dropPreview.hide()
        guard isSetUp, let world else { return }
        if !paused {
            motion.stopAll()
            tracker.unhideAllHiddenByUs()
            execute(world.releaseParked())
            saveStateNow()
        }
        runExec(world.config.execShutdown)
        let threads = Array(tracker.threads.values)
        DispatchQueue.concurrentPerform(iterations: threads.count) { threads[$0].flush(timeout: Self.quitFlushSeconds) }
        if socketStarted { unlink(SocketPaths.socket()) }
        borders.removeAll()
        dims.removeAll()
    }

    private func installSignalHandlers() {
        signal(SIGPIPE, SIG_IGN)
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    private func setUp() {
        isSetUp = true
        tracker = AppTracker { [weak self] event in self?.trackerEvent(event) }
        tracker.onDelayedRegistration = { [weak self] in
            self?.delayedPending = true
            self?.mouseUp.arm()
        }
        tracker.onDragStarted = { [weak self] in
            self?.dragPending = true
            self?.mouseUp.arm()
        }
        tracker.onInitialScanDone = { [weak self] in self?.finishStartup() }
        tracker.onActivated = { [weak self] in self?.scheduleHideParked() }
        motion = MotionEngine(thread: { [weak self] id in
            self?.world?.windows[id].flatMap { self?.tracker.threads[$0.pid] }
        }, world: { [weak self] in self?.world })
        motion.onSettled = { [weak self] id in self?.readBack(id) }
        motion.onFrame = { [weak self] id, frame in
            self?.borders.move(id, frame)
            self?.dims.move(id, frame)
        }
        executor = EffectExecutor(tracker: tracker, windowPID: { [weak self] id in self?.world?.windows[id]?.pid }, environment: { [weak self] in
            Spawner.environment(base: ProcessInfo.processInfo.environment, extra: self?.world?.config.environment ?? [])
        }, motion: motion)
        executor.onRaised = { [weak self] id in
            self?.dims.reorder(id)
            self?.borders.reorder(id)
        }
        executor.onSpawned = { [weak self] token, pid in self?.world?.registerSpawn(token: token, pid: pid) }
        executor.onSpawnFailed = { [weak self] message in
            guard let self, !self.runtimeErrors.contains(message) else { return }
            self.runtimeErrors.append(message)
            self.status.update()
        }
        executor.onAppEffect = { [weak self] effect in self?.appEffect(effect) }
        hotkeys = HotkeyManager { [weak self] binds in self?.runBinds(binds) }
        if !hotkeys.install() {
            hotkeyInstallError = Diagnostic(SourceLocation(file: configStore.path, line: 1),
                                            "hotkeys are unavailable: the Carbon event handler could not be installed")
        }
        mouseTap = MouseTap(onDecision: { [weak self] decision in self?.mouseDecision(decision) },
                            onLeftUp: { [weak self] in self?.mouseUp.fire() })
        mouseUp = MouseUpMonitor { [weak self] in self?.mouseReleased() }
        do {
            try SocketServer(path: SocketPaths.socket(), queue: .main) { [weak self] raw in self?.ipc(raw) ?? "" }.start()
            socketStarted = true
        } catch {
            runtimeErrors.append("hyprctl socket: \(error)")
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        })
        secureInput = secureInputApp()
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.secureInput = self?.secureInputApp()
            self?.status.update()
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        })
        beginManaging()
    }

    private func beginManaging() {
        paused = false
        let (config, diagnostics) = configStore.load(writingDefaults: true)
        let world = World(config: config)
        self.world = world
        applyConfig(diagnostics)
        world.isStartingUp = true
        world.cursor = Screens.cursor()
        let monitors = Screens.current()
        tracker.screenSizes = monitors.map(\.frame.size)
        execute(world.handle(.monitorsChanged(monitors)))
        collecting = true
        startupWindows = []
        startupEvents = []
        startupFocus = nil
        startupGeneration += 1
        let generation = startupGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startupTimeout) { [weak self] in
            if self?.startupGeneration == generation { self?.finishStartup() }
        }
        tracker.start()
        status.update()
        keybindsModel?.refresh()
    }

    private func finishStartup() {
        guard collecting, let world else { return }
        collecting = false
        world.cursor = Screens.cursor()
        if let saved = stateStore.load() {
            execute(world.restore(saved, alive: startupWindows))
        } else {
            for snapshot in startupWindows { execute(world.handle(.windowAppeared(snapshot))) }
        }
        for event in startupEvents { execute(world.handle(event)) }
        startupWindows = []
        startupEvents = []
        world.isStartingUp = false
        execute(world.handle(startupFocus ?? .focusChanged(nil)))
        startupFocus = nil
        if !ranExecOnce {
            ranExecOnce = true
            runExec(world.config.execOnce)
        }
        runExec(world.config.exec)
        scheduleSave()
        systemHint = !UserDefaults.standard.bool(forKey: Self.hintShownKey) && SystemCheck.settings.contains { !$0.isOK(SystemPreferences.value($0)) }
        status.update()
    }

    private func applyConfig(_ diagnostics: [Diagnostic]) {
        guard let world else { return }
        refreshHotkeys()
        var all = diagnostics
        for bind in world.config.binds where !bind.flags.contains(.mouse) {
            if case .failure(let error) = CommandParser.parse(dispatcher: bind.dispatcher, arguments: bind.arguments) {
                all.append(Diagnostic(bind.location, error.message))
            }
        }
        if !Spawner.isAvailable {
            all.append(Diagnostic(SourceLocation(file: configStore.path, line: 1), "commands are disabled: responsibility_spawnattrs_setdisclaim is missing"))
        }
        configErrors = all
        runtimeErrors.removeAll { $0.hasPrefix("AeroSpace") }
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace").isEmpty {
            runtimeErrors.append("AeroSpace is running; quit it, or both apps will move windows")
        }
        followMouse(world.config.input.followMouse == 1)
        watchConfig()
    }

    private func watchConfig() {
        guard let world else { return }
        configStore.watch(sourced: world.config.sourcedFiles, enabled: !world.config.misc.disableAutoreload) { [weak self] in
            self?.reloadConfig(manual: false)
        }
    }

    private func refreshHotkeys() {
        guard let world, !paused, !hotkeysSuspended else { return }
        hotkeys.activate(world.activeBinds, allBinds: world.config.binds)
        let message = "Mouse binds need the mouse event tap; it could not start"
        if mouseTap.update(world.activeBinds, dragThreshold: world.config.bindsOptions.dragThreshold,
                           scrollEventDelayMs: world.config.bindsOptions.scrollEventDelay) {
            runtimeErrors.removeAll { $0 == message }
        } else if !runtimeErrors.contains(message) {
            runtimeErrors.append(message)
        }
        status.update()
    }

    private func hotkeyDiagnostics() -> [Diagnostic] {
        let failures = (hotkeys?.failures ?? []).map { failure -> Diagnostic in
            guard let world, world.submap != "", let bind = world.activeBinds.first(where: { $0.location == failure.location }),
                  bind.dispatcher == "submap" else { return failure }
            return Diagnostic(failure.location, "the key that leaves submap \(world.submap) could not be registered; pause and resume HyprOSX to leave it")
        }
        return (hotkeyInstallError.map { [$0] } ?? []) + failures
    }

    private func followMouse(_ enabled: Bool) {
        if enabled, mouseMonitor == nil {
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                self?.cursorMoved()
            }
        } else if !enabled, let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
    }

    private func cursorMoved() {
        guard let world, !paused, !collecting else { return }
        let point = Screens.cursor()
        world.cursor = point
        execute(world.handle(.cursorMoved(point)))
    }

    private func reloadConfig(fromSocket: Bool = false, manual: Bool = true) {
        guard let world, !paused else { return }
        guard configStore.mainFileExists else {
            let missing = Diagnostic(SourceLocation(file: configStore.path, line: 0), "config file \(configStore.path) is inaccessible")
            if manual, !configErrors.contains(missing) {
                configErrors.append(missing)
                status.update()
            }
            return
        }
        let runsExec = !fromSocket || world.config.macos.ipcExec
        world.cursor = Screens.cursor()
        let (config, diagnostics) = configStore.load()
        execute(world.reload(config))
        applyConfig(diagnostics)
        if runsExec { runExec(world.config.exec) }
        status.update()
        keybindsModel?.refresh()
    }

    var isPaused: Bool { paused }

    var loadedBinds: [Bind] { world?.config.binds ?? [] }

    /// Turns HyprOSX's hotkeys and key tap off while the owner records a key; a config reload keeps them off until `resumeHotkeys`.
    func suspendHotkeys() {
        hotkeysSuspended = true
        hotkeys?.deactivate()
    }

    func resumeHotkeys() {
        guard hotkeysSuspended else { return }
        hotkeysSuspended = false
        refreshHotkeys()
    }

    /// Writes new keys into the bind's own config line, reloads the config and checks that the bind still exists.
    func updateBind(_ bind: Bind, expectedLine: String, modifiers: Modifiers, keyCode: UInt16) -> KeybindSaveResult {
        guard let world, !paused else { return .refused("Resume HyprOSX to change keys") }
        let file = bind.location.file
        guard configStore.isUnchanged(file) else { return .refused("The file changed after the last load. Reload the config first.") }
        let text: String
        do {
            text = try String(contentsOf: URL(fileURLWithPath: file).resolvingSymlinksInPath(), encoding: .utf8)
        } catch {
            return .refused(error.localizedDescription)
        }
        let rewritten = BindLineEditor.rewrite(fileText: text, bind: bind, expectedLine: expectedLine, modifiers: modifiers,
                                               keyCode: keyCode, variables: world.config.variables, mainPath: configStore.path,
                                               environment: configStore.environment,
                                               readFile: { try? String(contentsOfFile: $0, encoding: .utf8) }, glob: ConfigLoader.expandGlob)
        let result: BindRewrite
        switch rewritten {
        case .success(let value): result = value
        case .failure(.lineChanged): return .refused("The line changed after the last load. Reload the config first.")
        case .failure(.fieldsNotFound): return .refused("This line has no keys HyprOSX can change; edit the file.")
        case .failure(.wouldNotParse), .failure(.execRefused), .failure(.inSubmap):
            return .refused("The new line would not mean the same bind; edit the file.")
        case .failure(.sameKeys): return .refused("These are already the keys of this bind.")
        }
        do {
            try KeybindsFile.write(result.text, to: file)
        } catch {
            return .refused(error.localizedDescription)
        }
        reloadConfig(manual: true)
        let present = loadedBinds.contains { $0.location == bind.location && $0.modifiers == modifiers && $0.trigger == .key(keyCode) }
        if present { return .saved }
        let line = result.removedBy.map { " (\(($0.file as NSString).lastPathComponent):\($0.line))" } ?? ""
        return .savedButMissing("Saved, but a later line removes this bind" + line)
    }

    /// Appends one bind line for `action` to the end of the main config file, reloads and checks that the bind loaded.
    func addBind(_ action: CatalogAction, modifiers: Modifiers, keyCode: UInt16) -> KeybindSaveResult {
        guard let world, !paused else { return .refused("Resume HyprOSX to change keys") }
        let file = configStore.path
        guard configStore.isUnchanged(file) else { return .refused("The file changed after the last load. Reload the config first.") }
        let text: String
        do {
            text = try String(contentsOf: URL(fileURLWithPath: file).resolvingSymlinksInPath(), encoding: .utf8)
        } catch {
            return .refused(error.localizedDescription)
        }
        let appended = BindLineEditor.append(fileText: text, keyword: action.keyword, modifiers: modifiers, keyCode: keyCode,
                                             dispatcher: action.dispatcher, arguments: action.arguments,
                                             variables: world.config.variables, mainPath: file, environment: configStore.environment,
                                             readFile: { try? String(contentsOfFile: $0, encoding: .utf8) }, glob: ConfigLoader.expandGlob)
        let result: String
        switch appended {
        case .success(let value): result = value
        case .failure(.execRefused): return .refused("HyprOSX does not add exec binds; edit the file.")
        case .failure(.inSubmap): return .refused("The config ends inside a submap; edit the file.")
        case .failure: return .refused("The new line would not mean the same bind; edit the file.")
        }
        do {
            try KeybindsFile.write(result, to: file)
        } catch {
            return .refused(error.localizedDescription)
        }
        reloadConfig(manual: true)
        let present = loadedBinds.contains {
            KeybindCatalog.matches(action, $0) && $0.modifiers == modifiers && $0.trigger == .key(keyCode)
        }
        return present ? .saved : .savedButMissing("Saved, but the new bind did not load")
    }

    /// Deletes the bind's own config line and reloads.
    func clearBind(_ bind: Bind, expectedLine: String) -> KeybindSaveResult {
        guard world != nil, !paused else { return .refused("Resume HyprOSX to change keys") }
        let file = bind.location.file
        guard file != "hyprctl" else { return .refused("This bind was set over hyprctl and has no line to clear.") }
        guard configStore.isUnchanged(file) else { return .refused("The file changed after the last load. Reload the config first.") }
        let text: String
        do {
            text = try String(contentsOf: URL(fileURLWithPath: file).resolvingSymlinksInPath(), encoding: .utf8)
        } catch {
            return .refused(error.localizedDescription)
        }
        let result: String
        switch BindLineEditor.clear(fileText: text, bind: bind, expectedLine: expectedLine) {
        case .success(let value): result = value
        case .failure(.lineChanged): return .refused("The line changed after the last load. Reload the config first.")
        case .failure: return .refused("HyprOSX cannot clear this line; edit the file.")
        }
        do {
            try KeybindsFile.write(result, to: file)
        } catch {
            return .refused(error.localizedDescription)
        }
        reloadConfig(manual: true)
        return .saved
    }

    /// The first config error or hotkey registration failure reported at `location`.
    func bindError(at location: SourceLocation) -> String? {
        (configErrors.filter { !$0.isWarning } + hotkeyDiagnostics()).first { $0.location == location }?.message
    }

    func setAppMode(_ mode: AppMode, bundleID: String) {
        updateApps { $0.setMode(mode, for: bundleID) }
    }

    func setAppWorkspace(_ workspace: String?, bundleID: String) {
        updateApps { $0.setWorkspace(workspace, for: bundleID) }
    }

    func setNewWindowsFloat(_ on: Bool) {
        updateApps { $0.newWindowsFloat = on; return true }
    }

    private func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    private func makeGeneralModel() -> GeneralModel {
        GeneralModel(
            configFolder: configStore.directory,
            notSourced: { [weak self] in self?.configErrors.contains { $0.message.hasPrefix(Self.notSourcedPrefix) } ?? false },
            onOpenAccessibility: { [weak self] in self?.openAccessibilitySettings() },
            onOpenFolder: { [weak self] in
                if let dir = self?.configStore.directory { NSWorkspace.shared.open(URL(fileURLWithPath: dir)) }
            },
            onReload: { [weak self] in self?.reloadConfig() },
            onFixSource: { [weak self] in self?.fixAppsSource() }
        )
    }

    private func fixAppsSource() {
        let path = configStore.path
        do {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let text = try String(contentsOf: url, encoding: .utf8)
            if !text.contains(AppsConfig.sourceLine) {
                try Data((AppsConfig.sourceLine + "\n" + text).utf8).write(to: url, options: .atomic)
            }
        } catch {
            runtimeErrors.removeAll { $0.hasPrefix(Self.appsErrorPrefix) }
            runtimeErrors.append("\(Self.appsErrorPrefix) cannot add the source line to \(path): \(error.localizedDescription)")
            status.update()
            return
        }
        reloadConfig()
    }

    private func makeKeybindsModel() -> KeybindsModel {
        let model = KeybindsModel(
            binds: { [weak self] in self?.loadedBinds ?? [] },
            isPaused: { [weak self] in self?.isPaused ?? true },
            suspend: { [weak self] in self?.suspendHotkeys() },
            resume: { [weak self] in self?.resumeHotkeys() },
            save: { [weak self] bind, line, modifiers, keyCode in
                self?.updateBind(bind, expectedLine: line, modifiers: modifiers, keyCode: keyCode) ?? .refused("HyprOSX is not running")
            },
            add: { [weak self] action, modifiers, keyCode in
                self?.addBind(action, modifiers: modifiers, keyCode: keyCode) ?? .refused("HyprOSX is not running")
            },
            clear: { [weak self] bind, line in
                self?.clearBind(bind, expectedLine: line) ?? .refused("HyprOSX is not running")
            },
            onReload: { [weak self] in self?.reloadConfig() },
            error: { [weak self] in self?.bindError(at: $0) }
        )
        keybindsModel = model
        return model
    }

    private func makeAppsModel() -> AppsModel {
        AppsModel(
            read: { [appsFile] in try? appsFile.read() },
            isTracked: { [weak self] in self?.tracker?.isTracked($0) ?? false },
            onMode: { [weak self] mode, id in self?.setAppMode(mode, bundleID: id) },
            onWorkspace: { [weak self] workspace, id in self?.setAppWorkspace(workspace, bundleID: id) },
            onNewWindowsFloat: { [weak self] on in self?.setNewWindowsFloat(on) }
        )
    }

    private func updateApps(_ change: (inout AppsConfig) -> Bool) {
        runtimeErrors.removeAll { $0.hasPrefix(Self.appsErrorPrefix) }
        do {
            var config = try appsFile.read()
            guard change(&config) else {
                runtimeErrors.append("\(Self.appsErrorPrefix) refused an unsafe bundle id or workspace")
                status.update()
                return
            }
            try appsFile.write(config, names: appNames(Set(config.modes.keys).union(config.workspaces.keys)))
        } catch {
            runtimeErrors.append("\(Self.appsErrorPrefix) \(error.localizedDescription)")
            status.update()
            return
        }
        status.update()
        reloadConfig()
    }

    private func appNames(_ bundleIDs: Set<String>) -> [String: String] {
        var names: [String: String] = [:]
        for id in bundleIDs {
            if let name = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName {
                names[id] = name
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                names[id] = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
        }
        return names
    }

    private func togglePause() {
        guard isSetUp else { return }
        if paused {
            beginManaging()
            return
        }
        guard let world else { return }
        mouseTap.stop()
        dropPreview.hide()
        hideParkedWork?.cancel()
        hideParkedWork = nil
        motion.stopAll()
        tracker.unhideAllHiddenByUs()
        execute(world.releaseParked())
        saveStateNow()
        hotkeys.deactivate()
        mouseUp.disarm()
        followMouse(false)
        configStore.watch(sourced: [], enabled: false) {}
        tracker.stop()
        collecting = false
        dragPending = false
        delayedPending = false
        paused = true
        borders.removeAll()
        dims.removeAll()
        status.update()
        keybindsModel?.refresh()
    }

    private func trackerEvent(_ event: PlatformEvent) {
        guard collecting else { return handle(event) }
        switch event {
        case .windowAppeared(let snapshot):
            startupWindows.removeAll { $0.id == snapshot.id }
            startupWindows.append(snapshot)
        case .windowDisappeared(let id):
            startupWindows.removeAll { $0.id == id }
        case .appTerminated(let pid):
            startupWindows.removeAll { $0.pid == pid }
        case .windowSuspended, .windowResumed, .appHidden:
            startupEvents.append(event)
        case .focusChanged:
            startupFocus = event
        default:
            break
        }
    }

    private func handle(_ event: PlatformEvent) {
        guard let world, !paused else { return }
        var event = event
        switch event {
        case .windowDisappeared(let id): motion.cancel(id)
        case .appTerminated(let pid): for w in world.windows.values where w.pid == pid { motion.cancel(w.id) }
        case .windowFrameChanged(let id, _, _) where motion.isMoving(id) && world.windows[id]?.isFloating == true:
            return
        case .windowFrameChanged(let id, let frame, userDriven: true) where motion.isMoving(id):
            event = .windowFrameChanged(id, frame, userDriven: false)
        case .windowFrameChanged(let id, let frame, _) where !motion.isMoving(id):
            motion.observed(id, frame)
        default: break
        }
        world.cursor = Screens.cursor()
        execute(world.handle(event))
        switch event {
        case .windowDisappeared: scheduleHideParked()
        case .windowFrameChanged(let id, let frame, userDriven: true):
            updateDropPreview()
            borders.move(id, frame)
            dims.move(id, frame)
        case .dragEnded: dropPreview.hide()
        default: break
        }
    }

    private func readBack(_ id: WindowID) {
        guard let pid = world?.windows[id]?.pid else { return }
        tracker.threads[pid]?.readFrame(id) { [weak self] frame in
            guard let frame else { return }
            self?.handle(.windowFrameChanged(id, frame, userDriven: false))
            self?.borders.move(id, frame)
            self?.dims.move(id, frame)
        }
    }

    private func updateDropPreview() {
        guard let world, let frame = world.dropPreview(cursor: Screens.cursor()) else { return dropPreview.hide() }
        dropPreview.show(frame, border: world.config.general.activeBorder)
    }

    private func dispatch(_ command: Command) {
        guard let world, !paused else { return }
        world.cursor = Screens.cursor()
        execute(world.run(command).effects)
    }

    private func showSettings(_ pane: SettingsPane?) {
        if let world, !paused, !settings.isOpen || world.focusedWindow != nil { settingsFocus = world.focusCapture() }
        settings.show(pane: pane)
    }

    private func restoreFocus() {
        let capture = settingsFocus
        settingsFocus = nil
        guard let world, !paused, NSApp.isActive else { return }
        world.cursor = Screens.cursor()
        execute(world.restoreFocus(to: capture))
    }

    private func mouseDecision(_ decision: MouseDecision) {
        switch decision {
        case .run(let binds): runBinds(binds)
        case .start(let action, let p): handle(.mouseBindStarted(action, p))
        case .move(let p):
            handle(.mouseBindMoved(p))
            updateDropPreview()
        case .end(let p):
            handle(.mouseBindEnded(p))
            dropPreview.hide()
        case .pass, .consume: break
        }
    }

    private func runBinds(_ binds: [Bind]) {
        guard let world, !paused, !binds.isEmpty else { return }
        tracker.pruneAll()
        world.cursor = Screens.cursor()
        var effects: [Effect] = []
        for bind in binds {
            switch CommandParser.parse(dispatcher: bind.dispatcher, arguments: bind.arguments) {
            case .success(let command): effects += world.run(command).effects
            case .failure(let error): log.error("\(bind.location.file, privacy: .public):\(bind.location.line): \(error.message, privacy: .public)")
            }
        }
        execute(effects)
    }

    private func runExec(_ commands: [ExecCommand]) {
        guard let world, !commands.isEmpty else { return }
        world.cursor = Screens.cursor()
        var effects: [Effect] = []
        for c in commands {
            if case .success(let command) = CommandParser.parse(dispatcher: c.raw ? "execr" : "exec", arguments: c.command) {
                effects += world.run(command).effects
            }
        }
        execute(effects)
    }

    private func execute(_ effects: [Effect]) {
        guard !effects.isEmpty else { return }
        executor.execute(effects)
        decorate()
        if effects.contains(where: { if case .park = $0 { return true } else { return false } }) { scheduleHideParked() }
    }

    private func scheduleHideParked() {
        hideParkedWork?.cancel()
        guard world != nil, !paused else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let world = self.world, !self.paused, !self.collecting else { return }
            self.execute(world.hideParkedApps(frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier))
        }
        hideParkedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hideParkedDelay, execute: work)
    }

    private func decorate() {
        guard let world, !paused else { return }
        let c = world.config
        let angleLeaf = c.animations.leaf("borderangle")
        let angle = Motion.decorationTiming("borderangle", config: c).map { (timing: $0, loop: angleLeaf.style == "loop") }
        let set = world.decorations()
        let animating = motion.animating
        let ringed = dims.apply(set, animating: animating,
                                timing: Motion.timing("fadeDim", config: c, environment: MotionEngine.environment),
                                noAnim: { [weak world] id in world?.motion(for: id).noAnim ?? false },
                                monitorFrame: { [weak world] id in world?.monitorFrame(of: id) })
        borders.apply(set, animating: animating,
                      radius: c.macos.borderRadius >= 0 ? Double(c.macos.borderRadius) : BorderWindows.defaultRadius(),
                      colorTiming: Motion.decorationTiming("border", config: c), angle: angle)
        if let ringed { borders.reorder(ringed) }
    }

    private func saveStateNow() {
        if let world, !collecting { stateStore.saveNow(world.snapshot()) }
    }

    private func scheduleSave() {
        stateStore.schedule { [weak self] in
            guard let self, !self.collecting else { return nil }
            return self.world?.snapshot()
        }
    }

    private func appEffect(_ effect: Effect) {
        switch effect {
        case .submapChanged:
            DispatchQueue.main.async { [weak self] in
                self?.refreshHotkeys()
            }
        case .statusChanged:
            status.update()
        case .saveState:
            scheduleSave()
        case .reloadConfig:
            reloadConfig(fromSocket: handlingSocket)
        case .exitApp:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApp.terminate(nil)
            }
        default:
            break
        }
    }

    private func ipc(_ raw: String) -> String {
        guard let world else { return "HyprOSX is waiting for Accessibility permission" }
        if paused { return "HyprOSX is paused" }
        tracker.pruneAll()
        world.cursor = Screens.cursor()
        let autoreload = world.config.misc.disableAutoreload
        let reply = IPCResponder.handle(raw, world: world, version: Self.version, configErrors: allErrors, perfReport: { perfReport() })
        handlingSocket = true
        defer { handlingSocket = false }
        execute(reply.effects)
        if reply.configChanged {
            refreshHotkeys()
            followMouse(world.config.input.followMouse == 1)
            if world.config.misc.disableAutoreload != autoreload { watchConfig() }
            keybindsModel?.refresh()
        }
        return reply.text
    }

    private func screensChanged() {
        guard isSetUp else { return }
        let monitors = Screens.current()
        tracker.screenSizes = monitors.map(\.frame.size)
        handle(.monitorsChanged(monitors))
    }

    private func mouseReleased() {
        dropPreview.hide()
        if delayedPending {
            delayedPending = false
            tracker.threads.values.forEach { $0.flushDelayed() }
        }
        if dragPending {
            dragPending = false
            handle(.dragEnded(cursor: Screens.cursor()))
        }
    }

    private func statusState(full: Bool) -> StatusState {
        guard let world else { return StatusState(trusted: isSetUp || AXIsProcessTrusted(), errors: allErrors) }
        let current = world.activeWorkspace[world.focusedMonitor]
        let workspaces = world.workspaces.values.filter { !$0.isSpecial }.sorted { $0.id < $1.id }
            .map { StatusWorkspace(id: $0.id, name: $0.name, active: $0.id == current) }
        let name = current.flatMap { world.workspaces[$0]?.name } ?? "-"
        if full { secureInput = secureInputApp() }
        let front = full ? frontAppState(world) : nil
        return StatusState(title: paused ? "\(name) ⏸" : name, trusted: true, paused: paused, workspaces: workspaces, errors: allErrors,
                           frontApp: front?.app, reason: front?.reason, secureInputApp: secureInput, systemHint: systemHint)
    }

    private func secureInputApp() -> String? {
        let secure = SecureInput.owner()
        guard secure.on else { return nil }
        return secure.pid.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName } ?? "an app"
    }

    private func frontAppState(_ world: World) -> (app: (name: String, bundleID: String, mode: AppMode), reason: String?)? {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier else { return nil }
        let mode = (try? appsFile.read())?.mode(of: bundleID) ?? .standard
        let windows = world.windows.values.filter { $0.pid == app.processIdentifier }
        let window = windows.first { $0.id == world.focusedWindow } ?? windows.min { $0.id < $1.id }
        let reason = window.map { world.ruleReason($0.id) } ?? (mode == .ignore ? "ignored by apps.conf" : nil)
        return ((app.localizedName ?? bundleID, bundleID, mode), reason)
    }

    private func perfReport() -> PerfReport {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        let rss = result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
        let threads = (tracker?.threads.values).map { Array($0) } ?? []
        let slowest = threads.map { PerfApp(name: $0.appName, averageMs: $0.averageLatencyMs, p95Ms: $0.p95LatencyMs) }
            .sorted { $0.p95Ms > $1.p95Ms }.prefix(5)
        let calls = threads.reduce(0) { $0 + $1.callCount }
        return PerfReport(
            cpuSeconds: cpu, residentMB: rss, uptimeSeconds: Date().timeIntervalSince(launched), trackedApps: threads.count,
            axCalls: calls, axErrors: threads.reduce(0) { $0 + $1.errorCount }, slowestApps: Array(slowest),
            framesWritten: calls, framesSkipped: (world?.framesSkipped ?? 0) + threads.reduce(0) { $0 + $1.replacedCount },
            layoutPasses: world?.layoutPasses ?? 0, events: world?.eventCounts ?? [:]
        )
    }
}
