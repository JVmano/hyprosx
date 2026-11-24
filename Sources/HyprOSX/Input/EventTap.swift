import CoreGraphics
import Foundation

private func eventTapCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    let consumed = Unmanaged<EventTap>.fromOpaque(info).takeUnretainedValue().consumes(type, event)
    return consumed ? nil : Unmanaged.passUnretained(event)
}

private final class TapSession {
    let port: CFMachPort
    let finished = DispatchSemaphore(value: 0)
    var runLoop: CFRunLoop?
    var stopped = false

    init(port: CFMachPort) { self.port = port }
}

final class EventTap {
    private let lock = NSLock()
    private var session: TapSession?
    private var handler: ((CGEventType, CGEvent) -> Bool)?

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return session != nil
    }

    func start(mask: CGEventMask, name: String, handler: @escaping (CGEventType, CGEvent) -> Bool) -> Bool {
        lock.lock()
        self.handler = handler
        lock.unlock()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                           callback: eventTapCallback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        let ready = DispatchSemaphore(value: 0)
        let session = TapSession(port: port)
        lock.lock()
        self.session = session
        lock.unlock()
        let thread = Thread { [self] in
            lock.lock()
            let abandoned = session.stopped
            if !abandoned { session.runLoop = CFRunLoopGetCurrent() }
            lock.unlock()
            if abandoned {
                ready.signal()
                session.finished.signal()
                return
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()
            CFRunLoopRun()
            session.finished.signal()
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
        _ = ready.wait(timeout: .now() + 2)
        return true
    }

    @discardableResult
    func stop() -> Bool {
        lock.lock()
        let current = session
        session = nil
        current?.stopped = true
        let runLoop = current?.runLoop
        lock.unlock()
        guard let current else { return false }
        CGEvent.tapEnable(tap: current.port, enable: false)
        CFMachPortInvalidate(current.port)
        if let runLoop {
            CFRunLoopStop(runLoop)
            _ = current.finished.wait(timeout: .now() + 1)
        }
        return true
    }

    func ensureEnabled() -> Bool {
        lock.lock()
        let current = session?.port
        lock.unlock()
        guard let current, !CGEvent.tapIsEnabled(tap: current) else { return true }
        CGEvent.tapEnable(tap: current, enable: true)
        return CGEvent.tapIsEnabled(tap: current)
    }

    func reenable() {
        lock.lock()
        let current = session?.port
        lock.unlock()
        if let current { CGEvent.tapEnable(tap: current, enable: true) }
    }

    fileprivate func consumes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        lock.lock()
        let handler = handler
        lock.unlock()
        return handler?(type, event) ?? false
    }
}
