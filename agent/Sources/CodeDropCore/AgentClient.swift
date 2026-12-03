import Darwin
import Foundation

/// Blocking request/response client for the agent socket, used by the CLI.
public final class AgentClient {
    private let fd: Int32
    private let reader: LineReader

    public init(socketPath: String = AgentProtocol.socketPath) throws {
        fd = try UnixSocket.connect(to: socketPath)
        reader = LineReader(fd: fd)
    }

    deinit { close(fd) }

    public func send(_ request: AgentProtocol.Request) throws -> AgentProtocol.Response {
        guard UnixSocket.writeAll(fd, AgentProtocol.encodeLine(request)) else { throw SocketError.system("write", errno) }
        return try next()
    }

    /// Waits for the next message from the agent (a reply or a pushed update).
    public func next() throws -> AgentProtocol.Response {
        guard let line = reader.next() else { throw SocketError.system("read", ECONNRESET) }
        return try JSONDecoder().decode(AgentProtocol.Response.self, from: line)
    }
}
