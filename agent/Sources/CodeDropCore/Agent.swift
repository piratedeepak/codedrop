import Darwin
import Foundation

/// Where the agent reads messages from. `ChatDatabase` in production, a fake in tests.
public protocol MessageSource: AnyObject {
    func latestRowID() throws -> Int64
    func messages(afterRowID rowID: Int64, limit: Int) throws -> [ChatMessage]
    func messages(since date: Date, limit: Int) throws -> [ChatMessage]
}

extension ChatDatabase: MessageSource {}

/// One client of the agent socket (normally the native messaging host).
final class Connection: @unchecked Sendable {
    let fd: Int32
    private let writeLock = NSLock()

    init(fd: Int32) { self.fd = fd }

    @discardableResult
    func send<T: Encodable>(_ value: T) -> Bool {
        sendData(AgentProtocol.encodeLine(value))
    }

    /// Writes all of `data` atomically with respect to other senders on this connection.
    func sendData(_ data: Data) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        return UnixSocket.writeAll(fd, data)
    }
}

/// The background agent: watches Messages, keeps recent codes in memory and serves them on a Unix socket.
public final class Agent: @unchecked Sendable {
    public let store: CodeStore
    private let openSource: () throws -> MessageSource
    private let log: @Sendable (String) -> Void

    // Touched only on `queue`.
    private var source: MessageSource?
    private var lastRowID: Int64 = 0
    private var nextOpenAttempt = Date.distantPast
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "codedrop.agent")

    // Guarded by `lock`.
    private let lock = NSLock()
    private var sourceError: String?
    private var canRead = false
    private var subscribers: [ObjectIdentifier: Connection] = [:]
    private var lastBroadcast: [String] = []

    public init(store: CodeStore = CodeStore(),
                openSource: @escaping () throws -> MessageSource = { try ChatDatabase() },
                log: @escaping @Sendable (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }) {
        self.store = store
        self.openSource = openSource
        self.log = log
    }

    // MARK: Watching Messages

    /// Starts polling Messages. Polling a single indexed `ROWID` query each second is cheap and,
    /// unlike file events on `chat.db-wal`, survives Messages recreating its files.
    public func start(pollInterval: TimeInterval = 1) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: pollInterval, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.pollOnQueue() }
        timer.resume()
        self.timer = timer
    }

    /// One polling step. Public so tests can drive it without timers.
    public func poll() {
        queue.sync { pollOnQueue() }
    }

    private func pollOnQueue() {
        do {
            if source == nil {
                guard Date() >= nextOpenAttempt else { return }
                let opened = try openSource()
                lastRowID = try opened.latestRowID()
                source = opened
                setStatus(canRead: true, error: nil)
                log("reading Messages")
                // Pick up codes that arrived shortly before the agent started.
                ingest(try opened.messages(since: Date().addingTimeInterval(-store.lifetime), limit: 200))
            } else if let source {
                let messages = try source.messages(afterRowID: lastRowID, limit: 200)
                if let last = messages.last { lastRowID = last.rowID }
                ingest(messages)
            }
        } catch {
            if source != nil || status.error != "\(error)" { log("cannot read Messages: \(error)") }
            source = nil
            nextOpenAttempt = Date().addingTimeInterval(10)
            setStatus(canRead: false, error: "\(error)")
        }
        broadcastIfChanged()
    }

    /// Extracts codes from incoming messages into the store. Message text is never kept or logged.
    public func ingest(_ messages: [ChatMessage]) {
        for message in messages where !message.isFromMe {
            guard let text = message.text, let code = CodeExtractor.extract(from: text) else { continue }
            if store.add(CodeItem(code: code, sender: message.sender, receivedAt: message.date)) != nil {
                log("new code from \(message.sender ?? "unknown sender")")
            }
        }
    }

    private var status: (canRead: Bool, error: String?) {
        lock.lock(); defer { lock.unlock() }
        return (canRead, sourceError)
    }

    private func setStatus(canRead: Bool, error: String?) {
        lock.lock(); defer { lock.unlock() }
        self.canRead = canRead
        sourceError = error
    }

    // MARK: Requests

    public func handle(_ request: AgentProtocol.Request) -> AgentProtocol.Response {
        switch request.op {
        case "list", "subscribe":
            var response = AgentProtocol.Response(type: "codes", requestId: request.requestId)
            response.codes = store.current()
            return response
        case "consume":
            var response = AgentProtocol.Response(type: "consumed", requestId: request.requestId)
            response.ok = request.id.map { store.consume(id: $0) } ?? false
            queue.async { [weak self] in self?.broadcastIfChanged() }
            return response
        case "clear":
            store.clear()
            var response = AgentProtocol.Response(type: "cleared", requestId: request.requestId)
            response.ok = true
            queue.async { [weak self] in self?.broadcastIfChanged() }
            return response
        case "status":
            let snapshot = status
            var response = AgentProtocol.Response(type: "status", requestId: request.requestId)
            response.agentVersion = AgentProtocol.version
            response.canReadMessages = snapshot.canRead
            response.error = snapshot.error
            response.lifetimeSeconds = Int(store.lifetime)
            return response
        default:
            var response = AgentProtocol.Response(type: "error", requestId: request.requestId)
            response.error = "unknown op"
            return response
        }
    }

    /// Sends the current code list to subscribers whenever it changes (new code, used, expired).
    func broadcastIfChanged() {
        let codes = store.current()
        let ids = codes.map(\.id)
        lock.lock()
        let changed = ids != lastBroadcast
        lastBroadcast = ids
        let targets = Array(subscribers.values)
        lock.unlock()
        guard changed else { return }
        var push = AgentProtocol.Response(type: "codes")
        push.codes = codes
        for connection in targets where !connection.send(push) {
            removeSubscriber(connection)
        }
    }

    private func addSubscriber(_ connection: Connection) {
        lock.lock(); defer { lock.unlock() }
        subscribers[ObjectIdentifier(connection)] = connection
    }

    private func removeSubscriber(_ connection: Connection) {
        lock.lock(); defer { lock.unlock() }
        subscribers.removeValue(forKey: ObjectIdentifier(connection))
    }

    // MARK: Socket server

    /// Creates the listening socket (mode 0600 inside a 0700 directory).
    public func listen(at path: String = AgentProtocol.socketPath) throws -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        return try UnixSocket.listen(at: path)
    }

    /// Accepts clients until the listening socket is closed. Blocks the calling thread.
    public func acceptLoop(_ listener: Int32) {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            guard UnixSocket.peerIsSameUser(client) else { close(client); continue }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { [self] in serve(client) }
        }
    }

    private func serve(_ fd: Int32) {
        let connection = Connection(fd: fd)
        let reader = LineReader(fd: fd)
        defer {
            removeSubscriber(connection)
            close(fd)
        }
        while let line = reader.next() {
            guard let request = try? JSONDecoder().decode(AgentProtocol.Request.self, from: line) else {
                var response = AgentProtocol.Response(type: "error")
                response.error = "bad request"
                connection.send(response)
                continue
            }
            if request.op == "subscribe" { addSubscriber(connection) }
            guard connection.send(handle(request)) else { return }
        }
    }
}
