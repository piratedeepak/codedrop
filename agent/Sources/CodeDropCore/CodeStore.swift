import Foundation

/// A code as sent to the extension. Deliberately excludes the message text.
public struct CodeItem: Codable, Equatable, Sendable {
    public let id: String
    public let code: String
    public let sender: String?
    /// Milliseconds since 1970, when the message arrived.
    public let receivedAt: Int64
    public let domain: String?
    public let isTransaction: Bool
    public let amount: String?

    public init(id: String = UUID().uuidString, code: ExtractedCode, sender: String?, receivedAt: Date) {
        self.id = id
        self.code = code.code
        self.sender = sender
        self.receivedAt = Int64(receivedAt.timeIntervalSince1970 * 1000)
        self.domain = code.domain
        self.isTransaction = code.isTransaction
        self.amount = code.amount
    }
}

/// Recent codes, kept in memory only. Codes expire after `lifetime` and are removed once used.
public final class CodeStore: @unchecked Sendable {
    public let lifetime: TimeInterval
    private var items: [CodeItem] = []
    private let lock = NSLock()
    private let now: () -> Date

    public init(lifetime: TimeInterval = 180, now: @escaping () -> Date = Date.init) {
        self.lifetime = lifetime
        self.now = now
    }

    /// Adds a code unless the same code from the same sender is already stored. Returns the new item.
    @discardableResult
    public func add(_ item: CodeItem) -> CodeItem? {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        guard !isExpired(item) else { return nil }
        guard !items.contains(where: { $0.code == item.code && $0.sender == item.sender }) else { return nil }
        items.append(item)
        return item
    }

    /// Current codes, newest first.
    public func current() -> [CodeItem] {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        return items.reversed()
    }

    /// Removes a code after it has been filled or copied. Returns false if it was already gone.
    @discardableResult
    public func consume(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items.remove(at: index)
        return true
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        items.removeAll()
    }

    private func isExpired(_ item: CodeItem) -> Bool {
        Double(item.receivedAt) / 1000 < now().timeIntervalSince1970 - lifetime
    }

    private func pruneLocked() {
        items.removeAll(where: isExpired)
    }
}
