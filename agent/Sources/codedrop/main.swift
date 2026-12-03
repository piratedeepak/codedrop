import CodeDropCore
import Foundation

let usage = """
codedrop: SMS verification codes for Chrome (agent + CLI)

Usage:
  codedrop extract "<message text>"   Print the code found in one message
  codedrop scan [--minutes N]         Print codes from the last N minutes of Messages (default 10)
  codedrop watch                      Print new codes as they arrive
  codedrop agent                      Run the background agent (started by launchd after install)
  codedrop status                     Ask the running agent whether it can read Messages
  codedrop list                       Print the codes the agent currently holds

Reading Messages needs Full Disk Access for the app running this command
(for the agent: the installed codedrop binary itself).

Chrome starts this binary as a native messaging host, passing the extension origin as the argument.
"""

let arguments = Array(CommandLine.arguments.dropFirst())

func describe(_ code: ExtractedCode) -> String {
    var parts = [code.code]
    if let domain = code.domain { parts.append("only on \(domain)") }
    if code.isTransaction { parts.append("payment\(code.amount.map { " of \($0)" } ?? "")") }
    return parts.joined(separator: "  ·  ")
}

func printCodes(from messages: [ChatMessage]) {
    for message in messages where !message.isFromMe {
        guard let text = message.text, let code = CodeExtractor.extract(from: text) else { continue }
        let time = DateFormatter.localizedString(from: message.date, dateStyle: .none, timeStyle: .medium)
        print("\(time)  \(message.sender ?? "unknown")  \(describe(code))")
    }
}

// Chrome launches native hosts with the calling extension's origin as the first argument.
if let first = arguments.first, first.hasPrefix("chrome-extension://") || first == "--host" {
    exit(NativeHost.run())
}

func timeString(_ millis: Int64) -> String {
    DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(millis) / 1000), dateStyle: .none, timeStyle: .medium)
}

do {
    switch arguments.first {
    case "agent":
        let agent = Agent()
        let listener = try agent.listen()
        FileHandle.standardError.write(Data("codedrop agent \(AgentProtocol.version) listening on \(AgentProtocol.socketPath)\n".utf8))
        agent.start()
        agent.acceptLoop(listener)

    case "status":
        let response = try AgentClient().send(.init(op: "status"))
        print("agent \(response.agentVersion ?? "?") running")
        if response.canReadMessages == true {
            print("reading Messages: yes")
        } else {
            print("reading Messages: no (\(response.error ?? "unknown error"))")
            exit(2)
        }

    case "list":
        let codes = try AgentClient().send(.init(op: "list")).codes ?? []
        if codes.isEmpty { print("no codes") }
        for item in codes {
            let code = ExtractedCode(code: item.code, domain: item.domain, isTransaction: item.isTransaction, amount: item.amount)
            print("\(timeString(item.receivedAt))  \(item.sender ?? "unknown")  \(describe(code))")
        }

    case "extract":
        guard arguments.count >= 2 else { print(usage); exit(64) }
        if let code = CodeExtractor.extract(from: arguments[1...].joined(separator: " ")) {
            print(describe(code))
        } else {
            print("no code found")
            exit(1)
        }

    case "scan":
        var minutes = 10.0
        if let i = arguments.firstIndex(of: "--minutes"), i + 1 < arguments.count, let m = Double(arguments[i + 1]) { minutes = m }
        let db = try ChatDatabase()
        printCodes(from: try db.messages(since: Date().addingTimeInterval(-minutes * 60)))

    case "watch":
        let db = try ChatDatabase()
        var lastRowID = try db.latestRowID()
        print("Watching Messages for new codes (Ctrl-C to stop)…")
        while true {
            let messages = try db.messages(afterRowID: lastRowID)
            if let last = messages.last { lastRowID = last.rowID }
            printCodes(from: messages)
            Thread.sleep(forTimeInterval: 1.0)
        }

    default:
        print(usage)
        exit(arguments.isEmpty ? 0 : 64)
    }
} catch let error as SocketError {
    FileHandle.standardError.write(Data("error: the CodeDrop agent isn't running (\(error)). Run scripts/install.sh, or `codedrop agent` to start it in this terminal.\n".utf8))
    exit(1)
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
