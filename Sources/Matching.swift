import Foundation

/// Precomputed search keys for one app: localized name, English file name, pinyin and initials.
struct SearchKeys: Equatable {
    var names: [String]
    var pinyin: String
    var initials: [String]

    init(names raw: [String]) {
        names = raw.map(Self.fold)
        let first = raw.first ?? ""
        let latin = Self.latin(first)
        pinyin = latin.replacingOccurrences(of: " ", with: "")
        initials = ([latin] + raw.map(Self.splitWords))
            .map { $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).compactMap(\.first).map(String.init).joined().lowercased() }
            .filter { $0.count > 1 }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    static func latin(_ s: String) -> String {
        // Pad every Han character so each syllable becomes its own word.
        let padded = s.map { $0.unicodeScalars.first!.properties.isIdeographic ? " \($0) " : String($0) }.joined()
        let m = NSMutableString(string: padded)
        CFStringTransform(m, nil, kCFStringTransformMandarinLatin, false)
        CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false)
        return fold(m as String)
    }

    /// "FileZilla" -> "File Zilla"
    static func splitWords(_ s: String) -> String {
        var out = "", prevLower = false
        for ch in s {
            if ch.isUppercase && prevLower { out.append(" ") }
            out.append(ch)
            prevLower = ch.isLowercase
        }
        return out
    }

    /// Higher is better; nil means no match.
    func score(_ query: String) -> Int? {
        let q = Self.fold(query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        let compact = q.replacingOccurrences(of: " ", with: "")
        var best: Int?
        func consider(_ s: Int) { best = max(best ?? 0, s) }
        for n in names {
            if n == q { consider(100) }
            else if n.hasPrefix(q) { consider(90) }
            else if n.contains(" " + q) { consider(80) }
            else if n.contains(q) || n.replacingOccurrences(of: " ", with: "").contains(compact) { consider(60) }
        }
        if pinyin.hasPrefix(compact) { consider(85) } else if compact.count > 2, pinyin.contains(compact) { consider(50) }
        if initials.contains(where: { $0.hasPrefix(compact) }) { consider(75) }
        return best
    }
}

/// Small arithmetic evaluator. NSExpression raises Objective-C exceptions on malformed input, so it is not used.
enum Calculator {
    static func evaluate(_ text: String) -> Double? {
        let s = text.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: ",", with: "").filter { !$0.isWhitespace && $0 != "=" }
        guard s.contains(where: \.isNumber), s.dropFirst().contains(where: { "+-*/^%".contains($0) }) else { return nil }
        var p = Parser(chars: Array(s))
        guard let v = p.sum(), p.i == p.chars.count, v.isFinite else { return nil }
        return v
    }

    static func format(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 10
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    private struct Parser {
        let chars: [Character]
        var i = 0
        var depth = 0
        var peek: Character? { i < chars.count ? chars[i] : nil }

        mutating func sum() -> Double? {
            guard var v = product() else { return nil }
            while let c = peek, c == "+" || c == "-" {
                i += 1
                guard let r = product() else { return nil }
                v = c == "+" ? v + r : v - r
            }
            return v
        }
        mutating func product() -> Double? {
            guard var v = unary() else { return nil }
            while let c = peek, c == "*" || c == "/" {
                i += 1
                guard let r = unary() else { return nil }
                v = c == "*" ? v * r : v / r
            }
            return v
        }
        mutating func unary() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 200 else { return nil }
            if peek == "-" { i += 1; return unary().map { -$0 } }
            guard let base = postfix() else { return nil }
            if peek == "^" { i += 1; return unary().map { pow(base, $0) } }
            return base
        }
        mutating func postfix() -> Double? {
            guard var v = atom() else { return nil }
            while peek == "%" { i += 1; v /= 100 }
            return v
        }
        mutating func atom() -> Double? {
            if peek == "(" {
                i += 1
                guard let v = sum(), peek == ")" else { return nil }
                i += 1
                return v
            }
            let start = i
            while let c = peek, c.isASCII, c.isNumber || c == "." { i += 1 }
            return start == i ? nil : Double(String(chars[start..<i]))
        }
    }
}
