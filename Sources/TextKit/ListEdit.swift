import Foundation

/// One replacement in the text and where the caret goes after it.
public struct Edit: Equatable, Sendable {
    public let range: NSRange
    public let text: String
    public let caret: Int

    public init(range: NSRange, text: String, caret: Int) {
        self.range = range
        self.text = text
        self.caret = caret
    }
}

/// Return and Tab on list and quote lines. Plain text in, one replacement out, so it tests without a view.
public enum ListEdit {
    /// Indent, then `-`, `*`, `+`, `1.` or `1)`, an optional task box, and the space after.
    private static let item = try! NSRegularExpression(pattern: #"^([ \t]*)(?:([-*+])|([0-9]{1,9})([.)]))( \[[ xX]\])?[ \t]+"#)
    private static let quote = try! NSRegularExpression(pattern: #"^[ \t]*(?:>[ \t]?)+"#)

    /// Return at `caret`. Continues the list or quote, splitting the line at the caret,
    /// or clears an item that has no text. Nil means a plain newline.
    public static func newline(in text: String, at caret: Int) -> Edit? {
        let (line, s) = line(in: text, at: caret)
        let all = NSRange(location: 0, length: s.length)
        let prefix: NSRange, next: String
        if let m = item.firstMatch(in: s as String, range: all) {
            let number = m.range(at: 3).location == NSNotFound ? nil : Int(s.substring(with: m.range(at: 3)))
            let marker = number.map { "\($0 + 1)" + s.substring(with: m.range(at: 4)) } ?? s.substring(with: m.range(at: 2))
            let box = m.range(at: 5).location == NSNotFound ? "" : " [ ]"
            prefix = m.range
            next = s.substring(with: m.range(at: 1)) + marker + box + " "
        } else if let m = quote.firstMatch(in: s as String, range: all) {
            prefix = m.range
            next = s.substring(with: m.range)
        } else {
            return nil
        }
        // On the indent or the marker, Return is a plain newline.
        guard caret >= line.location + prefix.length else { return nil }
        if s.substring(from: prefix.length).trimmingCharacters(in: .whitespaces).isEmpty {
            return Edit(range: line, text: "", caret: line.location)
        }
        return Edit(range: NSRange(location: caret, length: 0), text: "\n" + next, caret: caret + 1 + (next as NSString).length)
    }

    /// Tab or ⇧Tab anywhere on a list item shifts the line by two spaces, the nesting the notes use.
    /// Nil leaves the key to AppKit.
    public static func indent(in text: String, at caret: Int, outdent: Bool) -> Edit? {
        let (line, s) = line(in: text, at: caret)
        guard item.firstMatch(in: s as String, range: NSRange(location: 0, length: s.length)) != nil else { return nil }
        guard outdent else { return Edit(range: NSRange(location: line.location, length: 0), text: "  ", caret: caret + 2) }
        let lead = s.hasPrefix("\t") ? 1 : (s.hasPrefix("  ") ? 2 : (s.hasPrefix(" ") ? 1 : 0))
        guard lead > 0 else { return nil }
        return Edit(range: NSRange(location: line.location, length: lead), text: "", caret: max(line.location, caret - lead))
    }

    /// The line holding `i`, without its line break.
    private static func line(in text: String, at i: Int) -> (NSRange, NSString) {
        let ns = text as NSString
        var start = 0, end = 0
        ns.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: i, length: 0))
        let r = NSRange(location: start, length: end - start)
        return (r, ns.substring(with: r) as NSString)
    }
}
