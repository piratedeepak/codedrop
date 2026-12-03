import Darwin
import Foundation
import Testing
@testable import CodeDropCore

final class FakeSource: MessageSource, @unchecked Sendable {
    var rows: [ChatMessage] = []
    var failing = false

    func add(_ text: String, from sender: String = "AD-BANK", fromMe: Bool = false, at date: Date = Date()) {
        rows.append(ChatMessage(rowID: Int64(rows.count + 1), text: text, sender: sender, date: date, isFromMe: fromMe))
    }

    struct Denied: Error {}

    func latestRowID() throws -> Int64 { if failing { throw Denied() }; return rows.last?.rowID ?? 0 }
    func messages(afterRowID rowID: Int64, limit: Int) throws -> [ChatMessage] {
        if failing { throw Denied() }
        return Array(rows.filter { $0.rowID > rowID }.prefix(limit))
    }
    func messages(since date: Date, limit: Int) throws -> [ChatMessage] {
        if failing { throw Denied() }
        return Array(rows.filter { $0.date >= date }.prefix(limit))
    }
}

func item(_ code: String, sender: String = "S", at date: Date) -> CodeItem {
    CodeItem(code: ExtractedCode(code: code), sender: sender, receivedAt: date)
}

@Suite struct CodeStoreTests {
    @Test func expiresAfterLifetime() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = CodeStore(lifetime: 180, now: { clock })
        store.add(item("123456", at: clock))
        #expect(store.current().count == 1)
        clock += 181
        #expect(store.current().isEmpty)
    }

    @Test func refusesAlreadyExpiredAndDuplicates() {
        let now = Date()
        let store = CodeStore(lifetime: 180, now: { now })
        #expect(store.add(item("111111", at: now - 600)) == nil)
        #expect(store.add(item("222222", at: now)) != nil)
        #expect(store.add(item("222222", at: now)) == nil)
        #expect(store.add(item("222222", sender: "Other", at: now)) != nil)
    }

    @Test func consumeIsSingleUseAndNewestFirst() {
        let now = Date()
        let store = CodeStore(now: { now })
        let first = store.add(item("111111", at: now - 10))!
        store.add(item("222222", at: now))
        #expect(store.current().map(\.code) == ["222222", "111111"])
        #expect(store.consume(id: first.id))
        #expect(!store.consume(id: first.id))
        #expect(store.current().map(\.code) == ["222222"])
    }

    @Test func jsonNeverContainsMessageText() throws {
        let code = CodeExtractor.extract(from: "123456 is your OTP for login. Do not share. -Example Bank")!
        let data = try JSONEncoder().encode(CodeItem(code: code, sender: "AD-EXBANK", receivedAt: Date()))
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("123456"))
        #expect(!json.contains("Do not share"))
    }
}

@Suite struct AgentTests {
    @Test func picksUpRecentAndNewCodesButNotOwnMessages() {
        let source = FakeSource()
        source.add("Your Example verification code is 482913", at: Date() - 30)
        source.add("Old code 777777 is your OTP", at: Date() - 3600)
        let agent = Agent(openSource: { source }, log: { _ in })
        agent.poll()
        #expect(agent.store.current().map(\.code) == ["482913"])

        source.add("My code is 555555, what's yours?", fromMe: true)
        source.add("G-731904 is your Google verification code.", from: "Google")
        agent.poll()
        #expect(agent.store.current().map(\.code) == ["G-731904", "482913"])
    }

    @Test func statusReportsMissingPermission() {
        let source = FakeSource()
        source.failing = true
        let agent = Agent(openSource: { source }, log: { _ in })
        agent.poll()
        let status = agent.handle(.init(op: "status", requestId: 7))
        #expect(status.requestId == 7)
        #expect(status.canReadMessages == false)
        #expect(status.error != nil)
    }

    @Test func consumeAndUnknownOps() {
        let source = FakeSource()
        source.add("123456 is your OTP", at: Date())
        let agent = Agent(openSource: { source }, log: { _ in })
        agent.poll()
        let id = agent.handle(.init(op: "list")).codes!.first!.id
        #expect(agent.handle(.init(op: "consume", id: id)).ok == true)
        #expect(agent.handle(.init(op: "consume", id: id)).ok == false)
        #expect(agent.handle(.init(op: "rm -rf")).type == "error")
    }

    @Test func socketRoundTripAndPush() throws {
        let path = NSTemporaryDirectory() + "cd-\(getpid())-\(Int.random(in: 0..<1_000_000)).sock"
        defer { unlink(path) }
        let source = FakeSource()
        let agent = Agent(openSource: { source }, log: { _ in })
        agent.poll()
        let listener = try agent.listen(at: path)
        defer { close(listener) }
        Thread.detachNewThread { agent.acceptLoop(listener) }

        var info = stat()
        #expect(stat(path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o600)

        let client = try AgentClient(socketPath: path)
        let first = try client.send(.init(op: "subscribe", requestId: 1))
        #expect(first.type == "codes" && first.requestId == 1 && first.codes == [])

        source.add("Your login OTP is 908172. Valid for 5 minutes.")
        agent.poll()
        let pushed = try client.next()
        #expect(pushed.type == "codes" && pushed.requestId == nil)
        #expect(pushed.codes?.map(\.code) == ["908172"])

        let status = try client.send(.init(op: "status", requestId: 2))
        #expect(status.canReadMessages == true && status.agentVersion == AgentProtocol.version)
    }
}

@Suite struct NativeFramingTests {
    @Test func frameRoundTrip() throws {
        var fds: [Int32] = [0, 0]
        #expect(pipe(&fds) == 0)
        defer { close(fds[0]) }
        let json = Data(#"{"op":"list","requestId":3}"#.utf8)
        _ = UnixSocket.writeAll(fds[1], AgentProtocol.nativeFrame(json))
        close(fds[1])
        #expect(NativeHost.readFrame(fds[0]) == json)
        #expect(NativeHost.readFrame(fds[0]) == nil)
    }

    @Test func rejectsOversizedFrames() throws {
        var fds: [Int32] = [0, 0]
        #expect(pipe(&fds) == 0)
        defer { close(fds[0]) }
        var huge = UInt32(10_000_000).littleEndian
        _ = UnixSocket.writeAll(fds[1], Data(bytes: &huge, count: 4))
        close(fds[1])
        #expect(NativeHost.readFrame(fds[0]) == nil)
    }
}
