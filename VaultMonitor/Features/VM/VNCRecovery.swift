import Foundation

/// A display port and domain stamp can both change on reboot. Retain the
/// identity only and fetch a fresh, validated target for every reconnect.
struct VNCDestination: Sendable {
    let id, name: String

    init(_ machine: VMGuest) {
        id = machine.id
        name = machine.name
    }

    enum Unavailable: Error { case changed, offline, unsupported }

    func machine(in inventory: VMInventory) throws -> VMGuest {
        guard let guest = inventory.machines.first(where: { $0.id == id }), guest.name == name else {
            throw Unavailable.changed
        }
        guard guest.active, let display = guest.display else { throw Unavailable.offline }
        guard display.kind == "vnc", (5900...65535).contains(display.port) else { throw Unavailable.unsupported }
        return guest
    }
}

struct VNCRetries {
    // Limit repeated attempts even when a server drops each new connection
    // immediately after a successful handshake.
    static let delays = [1, 2, 4, 8, 15, 30]
    private(set) var count = 0
    private var connectedAt: ContinuousClock.Instant?

    mutating func connected(at now: ContinuousClock.Instant = .now) {
        connectedAt = now
    }

    mutating func next(at now: ContinuousClock.Instant = .now) -> Int? {
        if let connectedAt, now - connectedAt >= .seconds(10) { count = 0 }
        connectedAt = nil
        guard count < Self.delays.count else { return nil }
        count += 1
        return Self.delays[count - 1]
    }
}
