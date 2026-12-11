// SPDX-License-Identifier: GPL-2.0-or-later

@testable import SisterHL2030
import Foundation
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
        try await withDaemon { port, _ in
            let client = Self.client(port: port, printer: "Brother_HL_2030")
            let read = try await client.getAttributes(PrinterSettings.attributeNames)
            // A new printer is announced, under a name of PAPPL's or the driver's: which one depends on whether the
            // driver has had its first status poll yet, and on what else on the network is called Brother HL-2030.
            var first = PrinterSettings(response: read)
            #expect(first.airPrint && !first.airPrintName.isEmpty)
            first.airPrintName = PrinterSettings.defaultAirPrintName
            #expect(first == PrinterSettings.defaults)
            #expect(PrinterSettings.styles(in: read) == ["pencil", "newspaper", "floyd-steinberg", "bayer", "sunflower"])

            // AirPrint off goes with the rest, and comes back off.
            let wanted = PrinterSettings(
                style: "newspaper",
                tonerSaveDraft: false,
                tonerSaveNormal: true,
                tonerSaveFine: true,
                inkMidPoint: 35.5,
                inkSaturationPoint: 85,
                sizes: ["halftone-cell": 6, "floyd-steinberg-dot": 2, "bayer-matrix": 16, "sunflower-seed": 10],
                airPrint: false
            )
            _ = try await client.setAttributes(wanted.attributes(changing: first))
            let stored = try await client.getAttributes(PrinterSettings.attributeNames)
            #expect(PrinterSettings(response: stored) == wanted)

            // Back on, under a name of the user's.
            var named = wanted
            named.airPrint = true
            named.airPrintName = "Sister test \(ProcessInfo.processInfo.processIdentifier)"
            _ = try await client.setAttributes(named.attributes(changing: wanted))
            let renamed = PrinterSettings(response: try await client.getAttributes(PrinterSettings.attributeNames))
            #expect(renamed.airPrint && renamed.airPrintName.hasPrefix(named.airPrintName))
        }
    }

    @Test func tellsAMissingPrinterFromAMissingDaemon() async throws {
        try await withDaemon { port, _ in
            do throws(IPPError) {
                _ = try await Self.client(port: port, printer: "Nobody").getAttributes(["printer-state"])
                Issue.record("a printer that doesn't exist answered")
            }
            catch {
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
        }
        catch {
            guard case .unreachable = error else {
                Issue.record("unexpected error without a daemon: \(error)")
                return
            }
        }
    }

    /// A client of one printer of the daemon on `port`.
    @Test func printsTheCalibrationPageWithItsOwnSettings() async throws {
        let sink = try PrinterSink()
        defer { sink.stop() }
        try await withDaemon(device: "socket://127.0.0.1:\(sink.port)") { port, log in
            let client = Self.client(port: port, printer: "Brother_HL_2030")
            // Settings that differ from the printer's defaults, as an unsaved draft would.
            let draft = PrinterSettings(
                style: "newspaper",
                tonerSaveDraft: true,
                tonerSaveNormal: false,
                tonerSaveFine: false,
                inkMidPoint: 35.5,
                inkSaturationPoint: 85,
                sizes: ["halftone-cell": 6, "floyd-steinberg-dot": 1, "bayer-matrix": 8, "sunflower-seed": 6]
            )
            let page = CalibrationPage(settings: draft, driverVersion: nil, date: Date())
            _ = try await client.printJob(
                name: "Ink calibration",
                format: "image/png",
                jobAttributes: CalibrationPage.jobAttributes(draft),
                document: #require(page.png())
            )

            var printed: Data?
            for _ in 0 ..< 300 where printed == nil {
                printed = sink.job
                if printed == nil {
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
            let job = try String(decoding: #require(printed, "the page never reached the printer"), as: UTF8.self)
            #expect(job.contains("@PJL SET RESOLUTION = 600"), "not Normal quality")
            #expect(job.contains("ECONOMODE = OFF"), "the job's toner-save-normal didn't reach the page")
            let text = try String(contentsOf: log, encoding: .utf8)
            #expect(text.contains("Print style 'newspaper' (job)"), "the job's print-style didn't reach the page")
            #expect(text.contains("Halftone cell 6."), "the job's halftone-cell didn't reach the page")
            #expect(text.contains("ink mid point 50.0%, saturation point 100.0%"), "the page printed with ink levels")

            // The draft printed; the printer's defaults are as they were.
            let stored = try await client.getAttributes(PrinterSettings.attributeNames)
            #expect(PrinterSettings(response: stored) == PrinterSettings.defaults)
        }
    }

    private static func client(port: UInt16, printer: String) -> IPPClient {
        .init(
            url: URL(string: "http://127.0.0.1:\(port)/ipp/print/\(printer)")!,
            printerURI: "ipp://127.0.0.1:\(port)/ipp/print/\(printer)"
        )
    }
}

/// Runs `body` with the daemon listening on a free port and the HL-2030 added to it, pointed at a socket nobody listens
/// on, then stops it. Runs the repository's printer application on a free port, with a printer named Brother_HL_2030 on
/// `device`, and hands the body the port and the server's log.
private func withDaemon(
    device: String = "socket://127.0.0.1:9",
    _ body: (UInt16, URL) async throws -> Void
) async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "sister-app-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let port = try freePort()

    let server = Process()
    server.executableURL = daemon
    server.arguments = [
        "server",
        "-o",
        "server-port=\(port)",
        "-o",
        "spool-directory=\(directory.appending(path: "spool").path)",
        "-o",
        "log-file=\(directory.appending(path: "server.log").path)",
        "-o",
        "log-level=info",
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
        "add",
        "-u",
        "ipp://127.0.0.1:\(port)/",
        "-d",
        "Brother_HL_2030",
        "-m",
        "sister-hl2030",
        "-v",
        device,
    ]
    add.environment = server.environment
    add.standardOutput = FileHandle.nullDevice
    add.standardError = FileHandle.nullDevice
    try add.run()
    add.waitUntilExit()
    try #require(add.terminationStatus == 0, "the daemon didn't add the printer")

    try await body(port, directory.appending(path: "server.log"))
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
    return .init(bigEndian: address.sin_port)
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

/// A printer on a socket, as `socket://` reaches one: it keeps the last job it was sent, and answers the status poll's
/// PJL the way the HL-2030 does.
private final class PrinterSink: @unchecked Sendable {
    /// The port it listens on.
    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var lastJob: Data?
    private var stopped = false

    /// The last mode-1030 job it received, if any.
    var job: Data? {
        lock.withLock { lastJob }
    }

    init() throws {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = loopback(port: 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let listening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0
            }
        } && listen(socket, 5) == 0
        try #require(listening, "the sink couldn't listen")
        listener = socket
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in serve() }
    }

    /// Stops listening.
    func stop() {
        lock.withLock { stopped = true }
    }

    private func serve() {
        defer { close(listener) }
        while !lock.withLock({ stopped }) {
            var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 200) > 0 else {
                continue
            }
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else {
                continue
            }
            receive(connection)
        }
    }

    private func receive(_ connection: Int32) {
        defer { close(connection) }
        var timeout = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(connection, &chunk, chunk.count)
            guard count > 0 else {
                break
            }
            received.append(contentsOf: chunk[0 ..< count])
            if Data(chunk[0 ..< count]).range(of: Data("@PJL INFO".utf8)) != nil {
                let answer = "\u{1B}%-12345X@PJL INFO STATUS\r\nCODE=10001\r\nDISPLAY=\"READY           \"\r\n"
                    + "ONLINE=TRUE\r\n\u{0C}@PJL INFO PAGECOUNT\r\nPAGECOUNT=100\r\n\u{0C}"
                    + "@PJL INFO DRUMLIFE\r\nDRUMLIFE=100\r\n\u{0C}@PJL ECHO SisterHL2030\r\n\u{0C}"
                _ = Array(answer.utf8).withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
            }
        }
        if received.range(of: Data("\u{1B}*b1030m".utf8)) != nil {
            lock.withLock { lastJob = received }
        }
    }
}
