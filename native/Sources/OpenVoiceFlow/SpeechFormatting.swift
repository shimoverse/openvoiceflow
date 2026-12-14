import Foundation

/// User-approved, literal substitutions. No observing other apps or sending
/// the list to cleanup providers. Longest match wins, without cascading.
struct Correction: Codable, Equatable, Identifiable {
    let heard: String
    let replacement: String
    var id: String { heard.lowercased() }

    static func suggestion(from old: String, to new: String) -> Correction? {
        let a = old.split(whereSeparator: \.isWhitespace)
        let b = new.split(whereSeparator: \.isWhitespace)
        var start = 0, end = 0
        let limit = min(a.count, b.count)
        while start < limit, a[start] == b[start] { start += 1 }
        while end < limit - start, a[a.count-1-end] == b[b.count-1-end] { end += 1 }
        let punctuation = CharacterSet(charactersIn: ".,!?:;।\"“”")
        let before = a.dropFirst(start).dropLast(end).joined(separator: " ").trimmingCharacters(in: punctuation)
        let after = b.dropFirst(start).dropLast(end).joined(separator: " ").trimmingCharacters(in: punctuation)
        guard !before.isEmpty, !after.isEmpty, before != after, max(before.count,after.count) <= 80,
              before.contains(where: \.isLetter), after.contains(where: \.isLetter) else { return nil }
        return Correction(heard: before, replacement: after)
    }

    static func apply(_ rules: [Self], to text: String) -> String {
        guard !rules.isEmpty else { return text }
        var pairs = [String:String]()
        for rule in rules where !rule.heard.isEmpty { pairs[rule.id] = rule.replacement }
        let pattern = pairs.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern(for:)).joined(separator:"|")
        guard !pattern.isEmpty else { return text }
        return text.replacingMatches(#"(?i)(?<![\p{L}\p{M}\p{N}_])(?:"# + pattern + #")(?![\p{L}\p{M}\p{N}_])"#) {
            pairs[$0[0].lowercased()] ?? $0[0]
        }
    }
}

private extension String {
    func replacingMatches(_ pattern: String, _ transform: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return self }
        let source = self as NSString
        let output = NSMutableString(string: self)
        let matches = regex.matches(in: self, range: NSRange(location: 0, length: source.length))
        for match in matches.reversed() {
            let groups = (0..<match.numberOfRanges).map { i -> String in
                let range = match.range(at: i)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            output.replaceCharacters(in: match.range, with: transform(groups))
        }
        return output as String
    }
}

/// Opt-in local formatting for recognizable patterns in prose. No commands.
enum SpeechFormatting {
    static func apply(_ text: String) -> String {
        var value = text.replacingMatches(#"(?i)\b([a-z0-9_+-]+(?: dot [a-z0-9_+-]+)*) at ([a-z0-9-]+(?: dot [a-z0-9-]+)*) dot (com|org|net|in|io|edu|co|ai)\b"#) { parts in
            (parts[1]+"@"+parts[2]+"."+parts[3]).lowercased().replacingOccurrences(of:" dot ",with:".")
        }
        let days = "first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth thirteenth fourteenth fifteenth sixteenth seventeenth eighteenth nineteenth twentieth twenty-first twenty-second twenty-third twenty-fourth twenty-fifth twenty-sixth twenty-seventh twenty-eighth twenty-ninth thirtieth thirty-first".components(separatedBy:" ")
        value = value.replacingMatches(#"(?i)\b(January|February|March|April|May|June|July|August|September|October|November|December) (?:the )?([a-z-]+)\b"#) { p in
            guard let day = days.firstIndex(of:p[2].lowercased()) else { return p[0] }
            return "\(p[1].capitalized) \(day + 1)"
        }
        let digits = "zero one two three four five six seven eight nine".components(separatedBy:" ")
        value = value.replacingMatches(#"(?i)\b(?:zero |one |two |three |four |five |six |seven |eight |nine ){2,}(?:zero|one|two|three|four|five|six|seven|eight|nine)\b"#) { p in
            p[0].lowercased().components(separatedBy:" ").compactMap { digits.firstIndex(of:$0).map(String.init) }.joined()
        }
        // Require ordered markers, so "I came first" is ordinary prose.
        if let list = try? NSRegularExpression(pattern:#"(?i)(?:^|[.!?;:]\s+)(first|second|third|fourth|fifth)[,:]\s+"#) {
            let ns = value as NSString
            let matches = list.matches(in: value, range:NSRange(location:0,length:ns.length))
            let names = matches.map { ns.substring(with:$0.range(at:1)).lowercased() }
            if names.count >= 2, names == Array(["first","second","third","fourth","fifth"].prefix(names.count)) {
                let output = NSMutableString(string:value)
                for (i, match) in matches.enumerated().reversed() {
                    let start = match.range(at:1).location
                    let end = NSMaxRange(match.range)
                    output.replaceCharacters(in:NSRange(location:start,length:end-start),with:"\(i+1). ")
                    if start > 0 {
                        let space = ns.rangeOfCharacter(from:.whitespacesAndNewlines.inverted,options:.backwards,range:NSRange(location:0,length:start))
                        if space.location != NSNotFound {
                            output.replaceCharacters(in:NSRange(location:space.location+1,length:start-space.location-1),with:"\n")
                        }
                    }
                }
                return output as String
            }
        }
        guard value.count >= 280, !value.contains("\n") else { return value }
        var sentences = 0
        // The matcher works backwards. Count from the start using the total.
        let boundary = #"([.!?।]) +(?=[\p{Lu}\p{Devanagari}])"#
        if let regex = try? NSRegularExpression(pattern:boundary) {
            sentences = regex.numberOfMatches(in:value,range:NSRange(value.startIndex...,in:value))
        }
        return value.replacingMatches(boundary) { p in
            defer { sentences -= 1 }
            return sentences.isMultiple(of:3) ? p[1]+"\n\n" : p[0]
        }
    }
}
