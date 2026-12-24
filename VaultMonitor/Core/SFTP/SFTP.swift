import Foundation
import Darwin

/// A single SFTP v3 channel of the authenticated OpenSSH master.
/// This object never crosses the worker boundary. Paths are binary protocol
/// fields, never shell arguments. Bound both packet sizes and idle reads.
final class SFTP {
    private let process = Process()
    private let readOnly: Bool
    private let input = Pipe(), output = Pipe()
    private var sequence: UInt32 = 0
    private var extensions = Set<String>()
    private static let maxPacket = 1_048_576

    private struct Packet {
        var data = Data()
        var cursor = 0
        mutating func put(_ n: UInt32) { withUnsafeBytes(of: n.bigEndian) { data.append(contentsOf: $0) } }
        mutating func put64(_ n: UInt64) { withUnsafeBytes(of: n.bigEndian) { data.append(contentsOf: $0) } }
        mutating func blob(_ payload: Data) { put(UInt32(payload.count)); data.append(payload) }
        mutating func text(_ value: String) { blob(Data(value.utf8)) }

        mutating func take(_ n: Int) throws -> Data {
            guard n >= 0, n <= data.count - cursor else { throw Failure(tr("Invalid SFTP response.")) }
            defer { cursor += n }
            return data.subdata(in: cursor..<(cursor + n))
        }

        mutating func uint() throws -> UInt32 {
            try take(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
        }
        mutating func uint64() throws -> UInt64 {
            try take(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
        }
        mutating func bytes() throws -> Data { try take(Int(uint())) }
        mutating func string() throws -> String {
            guard let text = String(data: try bytes(), encoding: .utf8), !text.utf8.contains(0) else {
                throw Failure(tr("The server returned a non-UTF-8 path."))
            }
            return text
        }
        mutating func attributes(_ path: String) throws -> FileEntry {
            let flags = try uint()
            let size = flags & 1 == 1 ? try uint64() : 0
            let uid = flags & 2 != 0 ? try uint() : nil
            let gid = flags & 2 != 0 ? try uint() : nil
            let mode = flags & 4 != 0 ? try uint() : 0
            var date: Date?
            if flags & 8 != 0 { _ = try uint(); date = Date(timeIntervalSince1970: TimeInterval(try uint())) }
            if flags & 0x80000000 != 0 {
                for _ in 0..<(try uint()) { _ = try bytes(); _ = try bytes() }
            }
            return FileEntry(path: path, size: size, mode: mode, modified: date, uid: uid, gid: gid)
        }
    }

    init(_ connection: SSHSession) throws {
        readOnly = connection.profile.readOnly
        guard connection.connected else { throw Failure(tr("The SSH connection is closed.")) }
        process.executableURL = URL(filePath: "/usr/bin/ssh")
        process.arguments = ["-s"] + connection.arguments(tty: false) + ["sftp"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try send(1, id: 3) // SSH_FXP_INIT carries a version, not a request ID.
            var response = try receive()
            guard try response.take(1).first == 2, try response.uint() == 3 else {
                throw Failure(tr("SFTP version 3 is required."))
            }
            while response.cursor < response.data.count {
                extensions.insert(try response.string())
                _ = try response.bytes()
            }
        } catch { stop(); throw error }
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        try? output.fileHandleForReading.close()
    }
    deinit { stop() }

    private func read(_ count: Int) throws -> Data {
        guard count > 0 && count <= Self.maxPacket else { throw Failure(tr("Invalid SFTP response.")) }
        let fd = output.fileHandleForReading.fileDescriptor
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            var offset = 0
            let deadline = Date().addingTimeInterval(30)
            while offset < count {
                var wait = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&wait, 1, 200)
                if ready == 0 || (ready < 0 && errno == EINTR) {
                    if Date() > deadline { throw Failure(tr("SFTP timed out.")) }
                    continue
                }
                let n = Darwin.read(fd, bytes.baseAddress!.advanced(by: offset), count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure(tr("SFTP disconnected. Check the SSH subsystem on the server.")) }
                offset += n
            }
        }
        return data
    }

    private func receive() throws -> Packet {
        var prefix = Packet(data: try read(4))
        return Packet(data: try read(Int(prefix.uint())))
    }

    private func send(_ type: UInt8, id: UInt32, _ payload: Packet = Packet()) throws {
        // INIT, OPEN (read flags checked separately), CLOSE, READ, LSTAT, OPENDIR, READDIR, REALPATH.
        if readOnly && ![1, 3, 4, 5, 7, 11, 12, 16].contains(type) {
            throw Failure(tr("This connection is read only."))
        }
        var header = Packet()
        guard payload.data.count <= Self.maxPacket - 5 else { throw Failure(tr("SFTP request too large.")) }
        header.put(UInt32(payload.data.count + 5))
        header.data.append(type)
        header.put(id)
        header.data.append(payload.data)
        try input.fileHandleForWriting.write(contentsOf: header.data)
    }

    private func request(_ type: UInt8, expecting: UInt8 = 101, eof: Bool = false,
                         _ encode: (inout Packet) -> Void) throws -> Packet? {
        var outgoing = Packet()
        encode(&outgoing)
        sequence &+= 1
        try send(type, id: sequence, outgoing)
        var incoming = try receive()
        let kind = try incoming.take(1).first
        guard try incoming.uint() == sequence else { throw Failure(tr("Invalid SFTP response.")) }
        if kind == 101, try !checkStatus(&incoming, eof: eof) { return nil }
        guard kind == expecting else { throw Failure(tr("Invalid SFTP response.")) }
        return incoming
    }

    private func checkStatus(_ packet: inout Packet, eof: Bool = false) throws -> Bool {
        let code = try packet.uint()
        if code == 1 && eof { return false }
        if code == 2 { throw CocoaError(.fileNoSuchFile) }
        guard code == 0 else {
            let reason = (try? packet.string()) ?? ""
            throw Failure("SFTP \(code) · \(reason)")
        }
        return true
    }

    func canonical(_ path: String) throws -> String {
        var packet = try request(16, expecting: 104) { $0.text(path) }!
        guard try packet.uint() == 1 else { throw Failure(tr("Invalid SFTP response.")) }
        let result = try packet.string()
        guard result.hasPrefix("/") else { throw Failure(tr("Invalid SFTP response.")) }
        return result
    }

    func stat(_ path: String) throws -> FileEntry {
        var packet = try request(7, expecting: 105) { $0.text(path) }!
        return try packet.attributes(path)
    }

    func list(_ path: String) throws -> [FileEntry] {
        var packet = try request(11, expecting: 102) { $0.text(path) }!
        let handle = try packet.bytes()
        defer { try? close(handle) }
        var entries: [FileEntry] = []
        while var reply = try request(12, expecting: 104, eof: true, { $0.blob(handle) }) {
            try Task.checkCancellation()
            let count = try reply.uint()
            guard count > 0, entries.count + Int(count) < 250_000 else { throw Failure(tr("Directory is too large.")) }
            for _ in 0..<count {
                let name = try reply.string()
                _ = try reply.bytes() // Ignore the localized longname, parse structured attributes.
                let attributes = try reply.attributes(FilePath.join(path, name))
                if name == "." || name == ".." { continue }
                try FilePath.validate(name)
                entries.append(attributes)
            }
        }
        return entries
    }

    func open(_ path: String, writing: Bool) throws -> Data {
        if readOnly && writing { throw Failure(tr("This connection is read only.")) }
        var response = try request(3, expecting: 102) { p in
            p.text(path)
            p.put(writing ? 0x02 | 0x08 | 0x20 : 1) // WRITE | CREAT | EXCL
            if writing { p.put(4); p.put(0o600) } else { p.put(0) }
        }!
        return try response.bytes()
    }

    func read(_ handle: Data, offset: UInt64, count: UInt32) throws -> Data {
        guard var packet = try request(5, expecting: 103, eof: true, { p in
            p.blob(handle); p.put64(offset); p.put(count)
        }) else { return Data() }
        let data = try packet.bytes()
        guard data.count <= count else { throw Failure(tr("Invalid SFTP response.")) }
        return data
    }

    /// Keep up to 2 MiB (64 × 32 KiB) in flight on a dedicated upload
    /// channel. Other producers may need to read on this very same channel.
    /// Each append returns confirmed bytes. Return the final batch on flush.
    func writeFile(_ handle: Data, pipelined: Bool,
                   producer: (_ append: (Data, UInt64) throws -> UInt64) throws -> Void) throws -> UInt64 {
        let limit = pipelined ? 64 : 1
        var pending: [UInt32: Int] = [:]
        pending.reserveCapacity(limit)
        var outstanding = 0
        func acknowledge() throws -> UInt64 {
            var packet: Packet
            do {
                packet = try receive()
                outstanding -= 1
            } catch {
                // A short packet or a timed-out read loses framing.
                outstanding = 0
                stop()
                throw error
            }
            let type = try packet.take(1).first
            let id = try packet.uint()
            guard let count = pending.removeValue(forKey: id), type == 101 else {
                throw Failure(tr("Invalid SFTP response."))
            }
            _ = try checkStatus(&packet)
            return UInt64(count)
        }

        do {
            try producer { data, offset in
                var payload = Packet()
                payload.blob(handle)
                payload.put64(offset)
                payload.blob(data)
                sequence &+= 1
                try send(6, id: sequence, payload)
                pending[sequence] = data.count
                outstanding += 1
                return pending.count == limit ? try acknowledge() : 0
            }
            var tail: UInt64 = 0
            while !pending.isEmpty { tail += try acknowledge() }
            return tail
        } catch {
            // Consume outstanding WRITE replies before CLOSE and REMOVE on
            // cancellation or a failed write. Never publish a partial upload.
            for _ in 0..<outstanding {
                if (try? receive()) == nil { stop(); break }
            }
            throw error
        }
    }
    func close(_ handle: Data) throws { _ = try request(4) { $0.blob(handle) } }
    func mkdir(_ path: String) throws { _ = try request(14) { $0.text(path); $0.put(4); $0.put(0o700) } }
    func remove(_ path: String, directory: Bool) throws { _ = try request(directory ? 15 : 13) { $0.text(path) } }
    func chmod(_ path: String, mode: UInt32) throws {
        _ = try request(9) { $0.text(path); $0.put(4); $0.put(mode & 0o777) }
    }
    func symlink(_ target: String, at path: String) throws {
        // OpenSSH's SFTP v3 extension uses target, link path in this order.
        _ = try request(20) { $0.text(target); $0.text(path) }
    }
    func owner(_ path: String, uid: UInt32, gid: UInt32) throws {
        _ = try request(9) { $0.text(path); $0.put(2); $0.put(uid); $0.put(gid) }
    }
    func restoreOwner(_ path: String, original: FileEntry) throws {
        let staged = try stat(path)
        if let uid = original.uid, let gid = original.gid, staged.uid != uid || staged.gid != gid {
            _ = try request(9) { $0.text(path); $0.put(2); $0.put(uid); $0.put(gid) }
        }
    }
    func move(_ source: String, to destination: String, replace: Bool) throws {
        if replace {
            let name = "posix-rename@openssh.com"
            guard extensions.contains(name) else { throw Failure(tr("This SFTP server does not support atomic replacement.")) }
            _ = try request(200) { $0.text(name); $0.text(source); $0.text(destination) }
        } else {
            _ = try request(18) { $0.text(source); $0.text(destination) }
        }
    }
}
