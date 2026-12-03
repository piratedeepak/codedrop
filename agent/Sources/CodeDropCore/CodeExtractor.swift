import Foundation

/// A verification code found in a message.
public struct ExtractedCode: Equatable, Sendable {
    /// The code exactly as it should be typed, e.g. "482913" or "G-482913".
    public let code: String
    /// Set for origin-bound codes ("@example.com #123456"): the code may only be filled on this domain.
    public let domain: String?
    /// True when the message looks like a payment / debit authorisation.
    public let isTransaction: Bool
    /// The amount mentioned in a transaction message, e.g. "Rs 5,000.00".
    public let amount: String?

    public init(code: String, domain: String? = nil, isTransaction: Bool = false, amount: String? = nil) {
        self.code = code
        self.domain = domain
        self.isTransaction = isTransaction
        self.amount = amount
    }
}

/// Finds one-time codes in SMS / iMessage text.
///
/// Rules, in order:
/// 1. Origin-bound format (WebKit / Apple): a final line `@domain #code`.
/// 2. Otherwise the message must contain a code keyword (OTP, code, verification, ...),
///    and the best 4–8 character candidate near that keyword wins.
/// Amounts, phone numbers, account suffixes, times and dates are never returned.
public enum CodeExtractor {

    public static func extract(from text: String) -> ExtractedCode? {
        let message = normalize(text)
        if let bound = originBound(message) { return bound }

        let lower = message.lowercased()
        guard let keywordRanges = keywordMatches(in: lower), !keywordRanges.isEmpty else { return nil }

        let (isTransaction, amount) = transactionInfo(message)
        var best: (code: String, score: Int)?
        for candidate in candidates(in: message) {
            guard !isExcluded(candidate, in: message) else { continue }
            let score = self.score(candidate, keywordRanges: keywordRanges, in: message)
            if best == nil || score > best!.score { best = (candidate.value, score) }
        }
        guard let best else { return nil }
        return ExtractedCode(code: best.code, isTransaction: isTransaction, amount: amount)
    }

    // MARK: - Normalisation

    static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    // MARK: - Origin-bound codes

    // "@example.com #123456" optionally followed by "%other.example" (iframe form).
    private static let originBoundRegex = try! NSRegularExpression(
        pattern: #"^@([A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+)\s+#([A-Za-z0-9-]{4,12})(?:\s+%\S+)?\s*$"#
    )

    static func originBound(_ message: String) -> ExtractedCode? {
        guard let lastLine = message.split(separator: "\n", omittingEmptySubsequences: true).last else { return nil }
        let line = String(lastLine).trimmingCharacters(in: .whitespaces)
        let range = NSRange(line.startIndex..., in: line)
        guard let match = originBoundRegex.firstMatch(in: line, range: range),
              let domainRange = Range(match.range(at: 1), in: line),
              let codeRange = Range(match.range(at: 2), in: line) else { return nil }
        let (isTransaction, amount) = transactionInfo(message)
        return ExtractedCode(
            code: String(line[codeRange]),
            domain: String(line[domainRange]).lowercased(),
            isTransaction: isTransaction,
            amount: amount
        )
    }

    // MARK: - Keywords

    private static let keywordRegex = try! NSRegularExpression(
        pattern: #"\b(otp|one[ -]?time (?:password|passcode|pin|code)|verification|verify|verif|code|passcode|pin|security code|login|log in|sign[ -]?in|2fa|mfa|authenticat\w*|confirm\w*)\b|ओटीपी|कोड|सत्यापन"#,
        options: [.caseInsensitive]
    )

    static func keywordMatches(in lower: String) -> [Range<String.Index>]? {
        let range = NSRange(lower.startIndex..., in: lower)
        let matches = keywordRegex.matches(in: lower, range: range).compactMap { Range($0.range, in: lower) }
        return matches
    }

    // MARK: - Candidates

    struct Candidate {
        let value: String
        let range: Range<String.Index>
    }

    // G-123456, 123-456, 123 456, 4–8 digits, or 6–8 alphanumerics containing at least two digits.
    private static let candidateRegex = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}₹$.,:/@#-])(G-\d{4,8}|\d{3}[- ]\d{3}|\d{4,8}|(?=[A-Z0-9]*\d[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{6,8})(?![\p{L}\p{N}:/@-]|[.,]\d)"#
    )

    static func candidates(in message: String) -> [Candidate] {
        let range = NSRange(message.startIndex..., in: message)
        return candidateRegex.matches(in: message, range: range).compactMap { match in
            guard let r = Range(match.range(at: 1), in: message) else { return nil }
            return Candidate(value: String(message[r]), range: r)
        }
    }

    // MARK: - Exclusions

    private static let currencyBefore = try! NSRegularExpression(
        pattern: #"(rs\.?|inr|usd|eur|₹|\$|amt|amount)\s*$"#, options: [.caseInsensitive]
    )
    private static let accountBefore = try! NSRegularExpression(
        pattern: #"(x{2,}|\*{2,}|ending(?: with)?|a/c(?: no\.?)?|acct|account(?: no\.?)?|card(?: no\.?)?|ref(?:erence)?(?: no\.?)?|txn id|order(?: id| no\.?)?|call|tel|ph(?:one)?|toll[ -]free|helpline)\s*[:#]?\s*$"#,
        options: [.caseInsensitive]
    )

    static func isExcluded(_ candidate: Candidate, in message: String) -> Bool {
        let prefixStart = message.index(candidate.range.lowerBound, offsetBy: -16, limitedBy: message.startIndex) ?? message.startIndex
        let prefix = String(message[prefixStart..<candidate.range.lowerBound])
        let nsPrefix = NSRange(prefix.startIndex..., in: prefix)
        if currencyBefore.firstMatch(in: prefix, range: nsPrefix) != nil { return true }
        if accountBefore.firstMatch(in: prefix, range: nsPrefix) != nil { return true }

        // "123 456" style only counts when it is not part of a longer number (phone numbers).
        let digits = candidate.value.filter(\.isNumber)
        if digits.count > 8 { return true }

        // Words like "MAR2026", short tokens followed by units ("10000 km"), etc. are caught by the regex;
        // here we only drop plain years when the message talks about dates.
        if candidate.value.count == 4, let year = Int(candidate.value), (1990...2099).contains(year) {
            let lower = message.lowercased()
            if lower.contains("valid till") || lower.contains("dated") || lower.contains(" on ") && lower.contains("-") {
                return true
            }
        }
        return false
    }

    // MARK: - Scoring

    static func score(_ candidate: Candidate, keywordRanges: [Range<String.Index>], in message: String) -> Int {
        var score = 0
        // Closer to a keyword is better; codes usually follow "OTP is", "code:", etc.
        let distance = keywordRanges.map { keyword -> Int in
            if keyword.upperBound <= candidate.range.lowerBound {
                return message.distance(from: keyword.upperBound, to: candidate.range.lowerBound)
            } else {
                return message.distance(from: candidate.range.upperBound, to: keyword.lowerBound) + 15
            }
        }.min() ?? 1000
        score -= min(distance, 300)

        let digitsOnly = candidate.value.allSatisfy(\.isNumber)
        switch candidate.value.filter({ $0.isLetter || $0.isNumber }).count {
        case 6: score += 30
        case 4, 5, 7, 8: score += 15
        default: break
        }
        if digitsOnly { score += 10 }
        if candidate.value.hasPrefix("G-") { score += 40 }

        // "is 123456" / "code: 123456" / "OTP 123456"
        let beforeStart = message.index(candidate.range.lowerBound, offsetBy: -6, limitedBy: message.startIndex) ?? message.startIndex
        let before = message[beforeStart..<candidate.range.lowerBound].lowercased()
        if before.hasSuffix("is ") || before.hasSuffix(": ") || before.hasSuffix(":") || before.hasSuffix("- ") { score += 20 }
        return score
    }

    // MARK: - Transactions

    private static let amountRegex = try! NSRegularExpression(
        pattern: #"(?:rs\.?|inr|₹|\$|usd)\s?[0-9][0-9,]*(?:\.[0-9]{1,2})?"#, options: [.caseInsensitive]
    )
    private static let transactionWordRegex = try! NSRegularExpression(
        pattern: #"\b(txn|transaction|debit\w*|payment|purchase|pay(?:ing)?|spend|transfer|upi|withdraw\w*|e-?mandate)\b"#,
        options: [.caseInsensitive]
    )

    static func transactionInfo(_ message: String) -> (Bool, String?) {
        let range = NSRange(message.startIndex..., in: message)
        let amount = amountRegex.firstMatch(in: message, range: range).flatMap { Range($0.range, in: message) }.map { String(message[$0]) }
        let hasWord = transactionWordRegex.firstMatch(in: message, range: range) != nil
        return (hasWord && amount != nil, hasWord ? amount : nil)
    }
}
