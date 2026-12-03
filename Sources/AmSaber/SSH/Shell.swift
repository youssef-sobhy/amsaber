import Foundation

/// Runs a local process with optional stdin, capturing output, with a timeout.
enum Shell {
    struct Result { var status: Int32; var out: String; var err: String; var timedOut: Bool }

    static func run(_ launchPath: String, _ args: [String], stdin: String? = nil, timeout: TimeInterval = 30,
                    environment: [String: String]? = nil) async -> Result {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: launchPath)
            p.arguments = args
            var env = environment ?? ProcessInfo.processInfo.environment
            // GUI apps start with a minimal PATH; make Homebrew and friends visible
            env["PATH"] = (env["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            p.environment = env
            let out = Pipe(), err = Pipe(), inp = Pipe()
            p.standardOutput = out; p.standardError = err; p.standardInput = inp
            let buf = Buffer()
            out.fileHandleForReading.readabilityHandler = { h in buf.add(h.availableData, err: false) }
            err.fileHandleForReading.readabilityHandler = { h in buf.add(h.availableData, err: true) }
            let timer = DispatchWorkItem { if p.isRunning { buf.timedOut = true; p.terminate() } }
            p.terminationHandler = { proc in
                timer.cancel()
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                buf.add(out.fileHandleForReading.readDataToEndOfFile(), err: false)
                buf.add(err.fileHandleForReading.readDataToEndOfFile(), err: true)
                let (o, e) = buf.strings()
                cont.resume(returning: Result(status: proc.terminationStatus, out: o, err: e, timedOut: buf.timedOut))
            }
            do {
                try p.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                if let stdin { inp.fileHandleForWriting.write(Data(stdin.utf8)) }
                try? inp.fileHandleForWriting.close()
            } catch {
                cont.resume(returning: Result(status: -1, out: "", err: error.localizedDescription, timedOut: false))
            }
        }
    }
}

private final class Buffer: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data(), err = Data()
    var timedOut = false
    func add(_ d: Data, err isErr: Bool) { lock.lock(); if isErr { err.append(d) } else { out.append(d) }; lock.unlock() }
    func strings() -> (String, String) { lock.lock(); defer { lock.unlock() }; return (String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self)) }
}

/// Trusting a new server's key: fetch it, show its fingerprint, add it to known_hosts when confirmed.
enum HostKeys {
    struct Scan { var lines: String; var fingerprints: [String] }

    static func scan(_ s: Server) async -> Scan? {
        let r = await Shell.run("/usr/bin/ssh-keyscan", ["-T", "5", "-p", String(s.port ?? 22), s.host], timeout: 10)
        let lines = r.out.split(separator: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n")
        guard !lines.isEmpty else { return nil }
        let fp = await Shell.run("/usr/bin/ssh-keygen", ["-lf", "-"], stdin: lines + "\n", timeout: 10)
        return Scan(lines: lines, fingerprints: fp.out.split(separator: "\n").map(String.init))
    }

    static func trust(_ scan: Scan) throws {
        let url = URL(fileURLWithPath: NSString(string: "~/.ssh/known_hosts").expandingTildeInPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let prefix = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        try h.write(contentsOf: Data((prefix + scan.lines + "\n").utf8))
    }
}

/// SSH with connection reuse: the first call opens a master connection that later
/// calls (and terminal tabs) share, so polling costs one handshake per host.
enum SSH {
    static let controlDir: String = {
        let dir = "/tmp/amsaber-\(getuid())"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }()

    static func baseArgs(for server: Server, batch: Bool = true) -> [String] {
        // only servers whose key is already in known_hosts; new keys are trusted by hand (HostKeys)
        var a = ["-o", "ControlMaster=auto", "-o", "ControlPath=\(controlDir)/%C", "-o", "ControlPersist=600",
                 "-o", "StrictHostKeyChecking=yes",
                 "-o", "ServerAliveInterval=15", "-o", "ConnectTimeout=8"]
        if batch { a += ["-o", "BatchMode=yes"] }
        if let key = server.identityFile { a += ["-i", NSString(string: key).expandingTildeInPath, "-o", "IdentitiesOnly=yes"] }
        if let user = server.user { a += ["-l", user] }
        if let port = server.port, port != 22 { a += ["-p", String(port)] }
        return a
    }

    /// Runs a POSIX sh script on the server (sent on stdin, nothing written to disk there).
    static func script(_ server: Server, _ script: String, timeout: TimeInterval = 25) async -> Shell.Result {
        await Shell.run("/usr/bin/ssh", baseArgs(for: server) + [server.host, "sh", "-s"], stdin: script, timeout: timeout)
    }

    /// The command line a terminal tab runs for an interactive session.
    static func interactiveArgs(_ server: Server, command: String? = nil) -> [String] {
        var a = baseArgs(for: server, batch: false)
        if command != nil { a.append("-t") }
        a.append(server.host)
        if let command { a.append(command) }
        return a
    }
}
