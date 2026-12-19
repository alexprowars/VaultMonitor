import Foundation

struct RecoveryStatus {
    static let bootCommand = "cat /proc/sys/kernel/random/boot_id"
    static let attempts = 32
    let reboot: Bool
    var attempt = 0

    static func delay(_ attempt: Int) -> Int { [1, 2, 4, 8, 12][min(4, max(0, attempt-1))] }
    static func transient(_ message: String) -> Bool {
        let errors = ["refused", "timed out", "unreachable", "no route", "network is down", "broken pipe",
                      "connection closed", "connection reset", "could not resolve", "temporary failure",
                      "operation timeout", "kex_exchange_identification", "connection aborted",
                      tr("The SSH connection timed out."), tr("The server did not respond in time.")]
        return errors.contains { message.localizedCaseInsensitiveContains($0) }
    }
}
