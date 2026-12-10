// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation
@testable import SisterHL2030
import Testing

/// The daemon in the repository's own build tree, `build/`, as its README builds it.
private let daemon = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appending(path: "../../../build/sister-printer-app")
    .standardizedFileURL

/// The app's IPP client against the repository's daemon, started on a port of its own with its state in a temporary
/// directory, so that it never meets an installed driver. Skipped until the driver is built with SISTER_WITH_PAPPL.
@Suite(.serialized, .enabled(if: FileManager.default.isExecutableFile(atPath: daemon.path)))
struct DaemonTests {
    @Test func readsAndStoresTheSettings() async throws {
        try await withDaemon { port in
            let client = Self.client(port: port, printer: "Brother_HL_2030")
            let read = try await client.getAttributes(PrinterSettings.attributeNames)
            #expect(PrinterSettings(response: read) == PrinterSettings.defaults)
            #expect(PrinterSettings.styles(in: read) == ["pencil", "newspaper"])

            let wanted = PrinterSettings(
                style: "newspaper",
                tonerSaveDraft: false,
                tonerSaveNormal: true,
                tonerSaveFine: true,
                inkMidpoint: 35,
                inkMaximum: 85
            )
            _ = try await client.setAttributes(wanted.attributes)
            let stored = try await client.getAttributes(PrinterSettings.attributeNames)
            #expect(PrinterSettings(response: stored) == wanted)
        }
    }

    @Test func tellsAMissingPrinterFromAMissingDaemon() async throws {
        try await withDaemon { port in
            do throws(IPPError) {
                _ = try await Self.client(port: port, printer: "Nobody").getAttributes(["printer-state"])
                Issue.record("a printer that doesn't exist answered")
            } catch {
                switch error {
                case .http(404), .status(IPPMessage.notFound, _):
                    break
                default:
                    Issue.record("unexpected error for a missing printer: \(error)")
                }
            }
        }
        // Nothing listens on that port any more.
        let port = try freePort()
        do throws(IPPError) {
            _ = try await Self.client(port: port, printer: "Brother_HL_2030").getAttributes(["printer-state"])
            Issue.record("a port with no daemon answered")
        } catch {
            guard case .unreachable = error else {
                Issue.record("unexpected error without a daemon: \(error)")
                return
            }
        }
    }

    /// A client of one printer of the daemon on `port`.
    private static func client(port: UInt16, printer: String) -> IPPClient {
        IPPClient(
            url: URL(string: "http://127.0.0.1:\(port)/ipp/print/\(printer)")!,
            printerURI: "ipp://127.0.0.1:\(port)/ipp/print/\(printer)"
        )
    }
}

/// Runs `body` with the daemon listening on a free port and the HL-2030 added to it, pointed at a socket nobody
/// listens on, then stops it.
private func withDaemon(_ body: (UInt16) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "sister-app-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let port = try freePort()

    let server = Process()
    server.executableURL = daemon
    server.arguments = [
        "server",
        "-o", "server-port=\(port)",
        "-o", "spool-directory=\(directory.appending(path: "spool").path)",
        "-o", "log-file=\(directory.appending(path: "server.log").path)",
        "-o", "log-level=info",
    ]
    // PAPPL keeps a user's printers in XDG_CONFIG_HOME: a directory of the test's own.
    server.environment = ["XDG_CONFIG_HOME": directory.path, "HOME": directory.path]
    server.standardOutput = FileHandle.nullDevice
    server.standardError = FileHandle.nullDevice
    try server.run()
    defer {
        server.terminate()
        // PAPPL can take a while to honour SIGTERM; the test needs it gone, not tidy.
        if !wait(for: server, seconds: 5) {
            kill(server.processIdentifier, SIGKILL)
            server.waitUntilExit()
        }
    }

    var listening = false
    for _ in 0 ..< 50 where !listening {
        listening = canConnect(port: port)
        if !listening {
            try await Task.sleep(for: .milliseconds(200))
        }
    }
    try #require(listening, "the daemon didn't listen on \(port)")

    let add = Process()
    add.executableURL = daemon
    add.arguments = [
        "add", "-u", "ipp://127.0.0.1:\(port)/", "-d", "Brother_HL_2030",
        "-m", "sister-hl2030", "-v", "socket://127.0.0.1:9",
    ]
    add.environment = server.environment
    add.standardOutput = FileHandle.nullDevice
    add.standardError = FileHandle.nullDevice
    try add.run()
    add.waitUntilExit()
    try #require(add.terminationStatus == 0, "the daemon didn't add the printer")

    try await body(port)
}

/// Whether `process` ended within `seconds`.
private func wait(for process: Process, seconds: Double) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while process.isRunning, Date() < deadline {
        usleep(100_000)
    }
    return !process.isRunning
}

/// A TCP port on 127.0.0.1 that nothing listens on now.
private func freePort() throws -> UInt16 {
    let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    defer { close(socket) }
    var address = loopback(port: 0)
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0
        }
    }
    try #require(bound, "no free port")
    return UInt16(bigEndian: address.sin_port)
}

/// Whether something accepts a connection on 127.0.0.1 at `port`.
private func canConnect(port: UInt16) -> Bool {
    let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    defer { close(socket) }
    var address = loopback(port: port)
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
        }
    }
}

/// 127.0.0.1 at `port`.
private func loopback(port: UInt16) -> sockaddr_in {
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    return address
}
