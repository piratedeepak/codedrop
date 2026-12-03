import Darwin
import Foundation

/// The native messaging host Chrome starts for the extension. It has no access to Messages itself:
/// it only relays between Chrome (length-prefixed JSON on stdio) and the agent's Unix socket.
public enum NativeHost {
    /// Largest message accepted from the extension. Requests are tiny; anything bigger is a bug or an attack.
    static let maxIncoming = 64 * 1024

    /// Reads one native messaging frame. Returns nil at end of input or on a malformed frame.
    static func readFrame(_ fd: Int32) -> Data? {
        guard let header = readExactly(fd, 4) else { return nil }
        let length = header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard length <= maxIncoming else { return nil }
        return readExactly(fd, length)
    }

    static func readExactly(_ fd: Int32, _ count: Int) -> Data? {
        var data = Data(capacity: count)
        var chunk = [UInt8](repeating: 0, count: max(count, 1))
        while data.count < count {
            let n = read(fd, &chunk, count - data.count)
            if n <= 0 { return nil }
            data.append(contentsOf: chunk[0..<n])
        }
        return data
    }

    /// Runs the relay until Chrome closes stdin or the agent goes away. Returns the exit code.
    public static func run(socketPath: String = AgentProtocol.socketPath) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        let output = Connection(fd: STDOUT_FILENO)

        guard let agent = try? UnixSocket.connect(to: socketPath) else {
            // Answer every request so the extension can tell the user the agent isn't running.
            while let frame = readFrame(STDIN_FILENO) {
                let request = try? JSONDecoder().decode(AgentProtocol.Request.self, from: frame)
                var response = AgentProtocol.Response(type: "error", requestId: request?.requestId)
                response.error = "agent-not-running"
                output.sendFrame(response)
            }
            return 0
        }

        // Agent → Chrome.
        Thread.detachNewThread {
            let reader = LineReader(fd: agent)
            while let line = reader.next() {
                guard output.sendRawFrame(line) else { break }
            }
            exit(0) // Agent stopped; Chrome sees the port close and reconnects later.
        }

        // Chrome → agent. Requests are decoded and re-encoded so only known fields reach the agent.
        while let frame = readFrame(STDIN_FILENO) {
            guard let request = try? JSONDecoder().decode(AgentProtocol.Request.self, from: frame) else { continue }
            guard UnixSocket.writeAll(agent, AgentProtocol.encodeLine(request)) else { break }
        }
        close(agent)
        return 0
    }
}

extension Connection {
    @discardableResult
    func sendFrame<T: Encodable>(_ value: T) -> Bool {
        var line = AgentProtocol.encodeLine(value)
        line.removeLast() // newline
        return sendRawFrame(line)
    }

    @discardableResult
    func sendRawFrame(_ json: Data) -> Bool {
        sendData(AgentProtocol.nativeFrame(json))
    }
}
