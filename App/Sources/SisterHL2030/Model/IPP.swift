// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

/// One value of an IPP attribute: as much of RFC 8010's encoding as the app reads or writes.
enum IPPValue: Equatable, Sendable {
    /// `integer`, four bytes.
    case integer(Int32)
    /// `boolean`, one byte.
    case boolean(Bool)
    /// `enum`, four bytes.
    case enumeration(Int32)
    /// `rangeOfInteger`, two integers.
    case range(Int32, Int32)
    /// Any of the string syntaxes, such as `keyword`, `uri`, `charset` or `textWithoutLanguage`, with its tag.
    case string(tag: UInt8, String)
    /// Anything else, kept as it came, such as a collection's parts.
    case other(tag: UInt8, Data)

    /// The value as text, the way `ippAttributeString` would write it, or `nil` for the syntaxes it has no text for.
    var text: String? {
        switch self {
        case let .integer(value), let .enumeration(value):
            String(value)
        case let .boolean(value):
            value ? "true" : "false"
        case let .range(lower, upper):
            "\(lower)-\(upper)"
        case let .string(_, value):
            value
        case .other:
            nil
        }
    }
}

/// The tags of RFC 8010: the delimiters of the attribute groups and the syntaxes of the values.
enum IPPTag {
    /// `operation-attributes-tag`.
    static let operationAttributes: UInt8 = 0x01
    /// `job-attributes-tag`.
    static let jobAttributes: UInt8 = 0x02
    /// `end-of-attributes-tag`.
    static let endOfAttributes: UInt8 = 0x03
    /// `printer-attributes-tag`.
    static let printerAttributes: UInt8 = 0x04
    /// `integer`.
    static let integer: UInt8 = 0x21
    /// `boolean`.
    static let boolean: UInt8 = 0x22
    /// `enum`.
    static let enumeration: UInt8 = 0x23
    /// `rangeOfInteger`.
    static let range: UInt8 = 0x33
    /// `textWithoutLanguage`.
    static let text: UInt8 = 0x41
    /// `nameWithoutLanguage`.
    static let name: UInt8 = 0x42
    /// `keyword`.
    static let keyword: UInt8 = 0x44
    /// `uri`.
    static let uri: UInt8 = 0x45
    /// `charset`.
    static let charset: UInt8 = 0x47
    /// `naturalLanguage`.
    static let naturalLanguage: UInt8 = 0x48
    /// `mimeMediaType`.
    static let mimeMediaType: UInt8 = 0x49
}

/// An attribute: its group, its name and its values.
struct IPPAttribute: Equatable, Sendable {
    /// The group it belongs to, such as ``IPPTag/printerAttributes``.
    var group: UInt8
    /// Its name, such as `print-style-default`.
    var name: String
    /// Its values, one or more.
    var values: [IPPValue]
}

/// What went wrong talking to the printer application.
enum IPPError: Error, Equatable, Sendable {
    /// Nothing answered: the daemon isn't running, or isn't installed.
    case unreachable(String)
    /// The server answered over HTTP, but not with success.
    case http(Int)
    /// The answer wasn't an IPP message.
    case malformed
    /// The server answered with an IPP status other than success, and the message it gave, if any.
    case status(UInt16, String?)
}

/// An IPP request or response: the version, the operation or status, the request ID and the attributes in order.
struct IPPMessage: Equatable, Sendable {
    /// Print-Job.
    static let printJob: UInt16 = 0x0002
    /// Get-Printer-Attributes.
    static let getPrinterAttributes: UInt16 = 0x000B
    /// Set-Printer-Attributes.
    static let setPrinterAttributes: UInt16 = 0x0013
    /// client-error-not-found: no printer at that URI.
    static let notFound: UInt16 = 0x0406

    /// The operation of a request, or the status of a response.
    var code: UInt16
    /// The number that pairs a response with its request.
    var requestID: Int32
    /// The attributes, in the order they're encoded; a group starts wherever the group changes.
    var attributes: [IPPAttribute]

    /// Whether a response's status is one of the successful ones, 0x0000 to 0x00FF.
    var succeeded: Bool {
        code <= 0x00FF
    }

    /// The values of the first attribute called `name`, in any group.
    func values(_ name: String) -> [IPPValue]? {
        attributes.first { $0.name == name }?.values
    }

    /// The message in RFC 8010's encoding, as IPP version 2.0.
    func encoded() -> Data {
        var data = Data([2, 0])
        data.appendBigEndian(code)
        data.appendBigEndian(requestID)
        var group: UInt8?
        for attribute in attributes {
            if attribute.group != group {
                data.append(attribute.group)
                group = attribute.group
            }
            for (index, value) in attribute.values.enumerated() {
                // A value after the first goes with an empty name: "additional value".
                Self.append(value, named: index == 0 ? attribute.name : "", to: &data)
            }
        }
        data.append(IPPTag.endOfAttributes)
        return data
    }

    /// Reads a message in RFC 8010's encoding.
    ///
    /// Collections aren't taken apart: their parts land among the values of the attribute they belong to, as
    /// ``IPPValue/other(tag:_:)``, which is enough for the attributes this app reads, none of which are collections.
    ///
    /// - Parameter data: The whole message, after the HTTP headers.
    /// - Returns: The message.
    /// - Throws: ``IPPError/malformed`` when the data ends early or isn't IPP.
    static func decode(_ data: Data) throws(IPPError) -> IPPMessage {
        var reader = ByteReader(data: data)
        guard reader.skip(2), let code = reader.uint16(), let requestID = reader.int32() else {
            throw .malformed
        }
        var message = IPPMessage(code: code, requestID: requestID, attributes: [])
        var group: UInt8 = 0
        while true {
            guard let tag = reader.uint8() else {
                throw .malformed
            }
            if tag == IPPTag.endOfAttributes {
                return message
            }
            if tag < 0x10 {
                group = tag
                continue
            }
            guard let nameLength = reader.uint16(), let nameBytes = reader.bytes(Int(nameLength)),
                  let valueLength = reader.uint16(), let valueBytes = reader.bytes(Int(valueLength))
            else {
                throw .malformed
            }
            let value = Self.value(tag: tag, bytes: valueBytes)
            if nameLength == 0, !message.attributes.isEmpty {
                message.attributes[message.attributes.count - 1].values.append(value)
            } else {
                let name = String(decoding: nameBytes, as: UTF8.self)
                message.attributes.append(IPPAttribute(group: group, name: name, values: [value]))
            }
        }
    }

    /// Appends one value, with its tag and the name it goes under.
    private static func append(_ value: IPPValue, named name: String, to data: inout Data) {
        let nameBytes = Data(name.utf8)
        let tag: UInt8
        var bytes = Data()
        switch value {
        case let .integer(number):
            tag = IPPTag.integer
            bytes.appendBigEndian(number)
        case let .enumeration(number):
            tag = IPPTag.enumeration
            bytes.appendBigEndian(number)
        case let .boolean(flag):
            tag = IPPTag.boolean
            bytes.append(flag ? 1 : 0)
        case let .range(lower, upper):
            tag = IPPTag.range
            bytes.appendBigEndian(lower)
            bytes.appendBigEndian(upper)
        case let .string(stringTag, text):
            tag = stringTag
            bytes = Data(text.utf8)
        case let .other(otherTag, raw):
            tag = otherTag
            bytes = raw
        }
        data.append(tag)
        data.appendBigEndian(UInt16(nameBytes.count))
        data.append(nameBytes)
        data.appendBigEndian(UInt16(bytes.count))
        data.append(bytes)
    }

    /// Reads one value of the syntax that `tag` names.
    private static func value(tag: UInt8, bytes: Data) -> IPPValue {
        var reader = ByteReader(data: bytes)
        switch tag {
        case IPPTag.integer where bytes.count == 4:
            return .integer(reader.int32() ?? 0)
        case IPPTag.enumeration where bytes.count == 4:
            return .enumeration(reader.int32() ?? 0)
        case IPPTag.boolean where bytes.count == 1:
            return .boolean(bytes.first != 0)
        case IPPTag.range where bytes.count == 8:
            return .range(reader.int32() ?? 0, reader.int32() ?? 0)
        case 0x41 ... 0x49:
            // text, name, keyword, uri, uriScheme, charset, naturalLanguage, mimeMediaType.
            return .string(tag: tag, String(decoding: bytes, as: UTF8.self))
        default:
            return .other(tag: tag, bytes)
        }
    }
}

/// A client of one printer of the printer application, over IPP on HTTP.
struct IPPClient: Sendable {
    /// The HTTP address the requests are posted to.
    let url: URL
    /// The printer's `printer-uri`, which every request names.
    let printerURI: String

    /// The printer the driver installs: `Brother_HL_2030` on the daemon's port, 8631.
    ///
    /// An IP address rather than `localhost`, so that the system's App Transport Security, which exempts addresses,
    /// lets plain HTTP through, and so that the name can't resolve to an IPv6 address the daemon doesn't listen on.
    static let sister = IPPClient(
        url: URL(string: "http://127.0.0.1:8631/ipp/print/Brother_HL_2030")!,
        printerURI: "ipp://127.0.0.1:8631/ipp/print/Brother_HL_2030"
    )

    /// Asks for some of the printer's attributes.
    ///
    /// - Parameter names: The attributes to ask for, as `requested-attributes`.
    /// - Returns: The response, whose status is a success.
    func getAttributes(_ names: [String]) async throws(IPPError) -> IPPMessage {
        var attributes = operationAttributes()
        attributes.append(IPPAttribute(
            group: IPPTag.operationAttributes,
            name: "requested-attributes",
            values: names.map { .string(tag: IPPTag.keyword, $0) }
        ))
        return try await send(IPPMessage(code: IPPMessage.getPrinterAttributes, requestID: 1, attributes: attributes))
    }

    /// Changes some of the printer's attributes.
    ///
    /// - Parameter printerAttributes: The attributes to set, in the printer-attributes group.
    /// - Returns: The response, whose status is a success.
    func setAttributes(_ printerAttributes: [IPPAttribute]) async throws(IPPError) -> IPPMessage {
        let attributes = operationAttributes() + printerAttributes
        return try await send(IPPMessage(code: IPPMessage.setPrinterAttributes, requestID: 2, attributes: attributes))
    }

    /// Prints a document.
    ///
    /// - Parameters:
    ///   - name: The job's name, as the queue shows it.
    ///   - format: The document's MIME type, such as `image/png`.
    ///   - jobAttributes: How to print it, in the job-attributes group: the job's own settings, which win over the
    ///     printer's defaults for this job only.
    ///   - document: The document.
    /// - Returns: The response, whose status is a success: the job is queued, not yet printed.
    func printJob(
        name: String,
        format: String,
        jobAttributes: [IPPAttribute],
        document: Data
    ) async throws(IPPError) -> IPPMessage {
        var attributes = operationAttributes()
        attributes.append(IPPAttribute(
            group: IPPTag.operationAttributes,
            name: "requesting-user-name",
            values: [.string(tag: IPPTag.name, NSUserName())]
        ))
        attributes.append(IPPAttribute(
            group: IPPTag.operationAttributes,
            name: "job-name",
            values: [.string(tag: IPPTag.name, name)]
        ))
        attributes.append(IPPAttribute(
            group: IPPTag.operationAttributes,
            name: "document-format",
            values: [.string(tag: IPPTag.mimeMediaType, format)]
        ))
        attributes += jobAttributes
        return try await send(
            IPPMessage(code: IPPMessage.printJob, requestID: 3, attributes: attributes),
            document: document,
            timeout: 30
        )
    }

    /// The operation attributes every request starts with.
    private func operationAttributes() -> [IPPAttribute] {
        [
            IPPAttribute(
                group: IPPTag.operationAttributes,
                name: "attributes-charset",
                values: [.string(tag: IPPTag.charset, "utf-8")]
            ),
            IPPAttribute(
                group: IPPTag.operationAttributes,
                name: "attributes-natural-language",
                values: [.string(tag: IPPTag.naturalLanguage, "en")]
            ),
            IPPAttribute(
                group: IPPTag.operationAttributes,
                name: "printer-uri",
                values: [.string(tag: IPPTag.uri, printerURI)]
            ),
        ]
    }

    /// Posts a request and reads the response, which must be a success.
    ///
    /// - Parameters:
    ///   - request: The request.
    ///   - document: The document that follows the attributes, for an operation that prints.
    ///   - timeout: How long to wait for the answer, in seconds.
    private func send(
        _ request: IPPMessage,
        document: Data = Data(),
        timeout: TimeInterval = 5
    ) async throws(IPPError) -> IPPMessage {
        var http = URLRequest(url: url, timeoutInterval: timeout)
        http.httpMethod = "POST"
        http.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
        http.httpBody = request.encoded() + document
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: http)
        } catch {
            throw .unreachable(error.localizedDescription)
        }
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw .http(status)
        }
        let message = try IPPMessage.decode(data)
        guard message.succeeded else {
            let text = message.values("status-message")?.first?.text
            throw .status(message.code, text)
        }
        return message
    }
}

/// Reads big-endian numbers and byte runs from the front of some data.
private struct ByteReader {
    /// What there is to read.
    let data: Data
    /// How far it has read.
    private var offset = 0

    /// Starts at the beginning of `data`.
    init(data: Data) {
        self.data = data
    }

    /// Skips `count` bytes; `false` if there aren't that many.
    mutating func skip(_ count: Int) -> Bool {
        bytes(count) != nil
    }

    /// The next `count` bytes, or `nil` if there aren't that many.
    mutating func bytes(_ count: Int) -> Data? {
        guard count >= 0, offset + count <= data.count else {
            return nil
        }
        let start = data.startIndex + offset
        offset += count
        return data.subdata(in: start ..< start + count)
    }

    /// The next byte.
    mutating func uint8() -> UInt8? {
        bytes(1)?.first
    }

    /// The next two bytes, big-endian.
    mutating func uint16() -> UInt16? {
        bytes(2).map { $0.reduce(0) { $0 << 8 | UInt16($1) } }
    }

    /// The next four bytes, big-endian, signed.
    mutating func int32() -> Int32? {
        bytes(4).map { Int32(bitPattern: $0.reduce(0) { $0 << 8 | UInt32($1) }) }
    }
}

extension Data {
    /// Appends an integer in network byte order.
    fileprivate mutating func appendBigEndian(_ value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
