import Foundation

/// Messages between the extension (via the native messaging host) and the agent.
/// Requests and responses are single JSON objects; on the agent socket each is one line.
public enum AgentProtocol {
    public struct Request: Codable, Sendable {
        public var op: String          // "list" | "consume" | "subscribe" | "status" | "clear"
        public var id: String?         // for "consume"
        public var requestId: Int?     // echoed back so the extension can match replies

        public init(op: String, id: String? = nil, requestId: Int? = nil) {
            self.op = op
            self.id = id
            self.requestId = requestId
        }
    }

    public struct Response: Codable, Sendable {
        public var type: String        // "codes" | "code" | "consumed" | "status" | "error"
        public var requestId: Int?
        public var codes: [CodeItem]?
        public var code: CodeItem?
        public var ok: Bool?
        public var error: String?
        public var agentVersion: String?
        public var canReadMessages: Bool?
        public var lifetimeSeconds: Int?

        public init(type: String, requestId: Int? = nil) {
            self.type = type
            self.requestId = requestId
        }
    }

    public static let version = "0.1.0"

    public static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/CodeDrop", isDirectory: true)
    }

    /// `CODEDROP_SOCKET` overrides the path (for development and tests).
    public static var socketPath: String {
        ProcessInfo.processInfo.environment["CODEDROP_SOCKET"]
            ?? supportDirectory.appendingPathComponent("agent.sock").path
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    public static func encodeLine<T: Encodable>(_ value: T) -> Data {
        var data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        data.append(0x0A)
        return data
    }

    /// Chrome native messaging framing: 4-byte little-endian length, then UTF-8 JSON.
    public static func nativeFrame(_ json: Data) -> Data {
        var length = UInt32(json.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(json)
        return frame
    }
}
