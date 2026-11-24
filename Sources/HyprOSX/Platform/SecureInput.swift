import Carbon.HIToolbox
import CoreGraphics

enum SecureInput {
    static func owner() -> (on: Bool, pid: pid_t?) {
        guard IsSecureEventInputEnabled() else { return (false, nil) }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (true, (session?["kCGSSessionSecureInputPID"] as? NSNumber).map { pid_t($0.int32Value) })
    }
}
