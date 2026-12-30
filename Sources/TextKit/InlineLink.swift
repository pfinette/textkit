import AppKit

/// The file keeps its Markdown. Only the layout omits the delimiters and address.
public enum InlineLink {
    /// Captures the label and destination, including paired parentheses in article URLs.
    public static let pattern = try! NSRegularExpression(pattern: #"!?\[([^\[\]\n]*)\]\(((?:[^()\s]++|\([^()\s]*\))+)(?: "[^"\n]*")?\)"#)

    static let hidden = NSAttributedString.Key("TextKit.hiddenLink")
    static let label = NSAttributedString.Key("TextKit.linkLabel")

    public static func clear(in storage: NSTextStorage, range: NSRange) {
        storage.removeAttribute(hidden, range: range)
        storage.removeAttribute(label, range: range)
    }

    public static func mark(_ storage: NSTextStorage, match: NSTextCheckingResult) {
        let ns = storage.string as NSString
        let words = match.range(at: 1), url = match.range(at: 2)
        guard words.length > 0, words.location == match.range.location + 1,
              match.range.location == 0 || ![33, 92].contains(ns.character(at: match.range.location-1)),
              let destination = address(ns.substring(with: url)) else { return }
        let end = NSMaxRange(words)
        storage.addAttribute(hidden, value: 1, range: NSMakeRange(match.range.location, 1))
        storage.addAttribute(label, value: destination.absoluteString, range: words)
        storage.addAttribute(hidden, value: 2, range: NSMakeRange(end, NSMaxRange(match.range)-end))
    }

    static func address(_ text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https": return (url.host ?? "").isEmpty ? nil : url
        case "mailto": return url.path.isEmpty ? nil : url
        default: return nil
        }
    }

    /// Call after any typographic substitutions, including curly quotes.
    public static func render(_ lm: NSLayoutManager, glyphs: UnsafePointer<CGGlyph>,
                              properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                              indexes: UnsafePointer<Int>, font: NSFont, range: NSRange) -> Int {
        guard let s = lm.textStorage, range.length > 0 else { return 0 }
        var k = 0
        var changed: [NSLayoutManager.GlyphProperty]?
        while k < range.length {
            let index = indexes[k]
            guard index < s.length else { break }
            var run = NSRange()
            let attributes = s.attributes(at: index, effectiveRange: &run)
            var hide = attributes[hidden] != nil
            if !hide, attributes[CleanMarkdown.delimiter] != nil {
                let view = lm.firstTextView
                hide = MainActor.assumeIsolated {
                    guard let tv = view as? MarkdownTextView, tv.clean else { return false }
                    return !tv.revealed.contains { NSLocationInRange(index, $0) }
                }
            }
            if hide, changed == nil { changed = Array(UnsafeBufferPointer(start: properties, count: range.length)) }
            repeat {
                if hide { changed![k].insert(.null) }
                k += 1
            } while k < range.length && NSLocationInRange(indexes[k],run)
        }
        guard let changed else { return 0 }
        lm.setGlyphs(glyphs, properties: changed, characterIndexes: indexes, font: font, forGlyphRange: range)
        return range.length
    }

    static func run(_ key: NSAttributedString.Key, at i: Int, in s: NSTextStorage) -> NSRange? {
        guard i >= 0, i < s.length, s.attribute(key, at: i, effectiveRange: nil) != nil else { return nil }
        var r = NSRange()
        guard s.attribute(key, at: i, longestEffectiveRange: &r, in: NSMakeRange(0,s.length)) != nil else { return nil }
        return r
    }

    struct Target {
        let range: NSRange
        let words: NSRange
        let address: NSRange?
        let original: String
        let title: String
        let url: String

        init?(_ s: NSTextStorage, selection: NSRange, create: Bool) {
            let ns = s.string as NSString
            guard selection.location <= ns.length, NSMaxRange(selection) <= ns.length else { return nil }
            var i = selection.location
            if i < s.length, let hiddenRun = run(hidden, at: i, in: s) {
                i = s.attribute(hidden, at: i, effectiveRange: nil) as? Int == 1 ? NSMaxRange(hiddenRun) : hiddenRun.location-1
            }
            if let r = run(label, at: i, in: s), let tail = run(hidden, at: NSMaxRange(r), in: s), tail.length > 3,
               r.location > 0, NSMaxRange(selection) <= NSMaxRange(tail) {
                words = r
                range = NSMakeRange(r.location-1, NSMaxRange(tail)-r.location+1)
                let start = tail.location + 2
                let contents = NSMakeRange(start,tail.length-3)
                let space = ns.rangeOfCharacter(from: .whitespaces, options: [], range: contents)
                let dest = space.location == NSNotFound ? contents : NSMakeRange(start,space.location-start)
                address = dest
                url = ns.substring(with: dest)
            } else {
                guard create else { return nil }
                range = selection
                words = selection
                address = nil
                url = ""
            }
            original = ns.substring(with: range)
            title = ns.substring(with: words)
        }

        func replacement(in text: String, title: String, url: String?) -> Edit? {
            let ns = text as NSString
            guard NSMaxRange(range) <= ns.length, ns.substring(with: range) == original else { return nil }
            guard let url else { return Edit(range: range, text: self.title, caret: range.location + words.length) }
            guard InlineLink.address(url) != nil else { return nil }
            let escaped = url.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
            if let address {
                return Edit(range: address, text: escaped, caret: NSMaxRange(range) + escaped.utf16.count - address.length)
            }
            guard !title.isEmpty, title.rangeOfCharacter(from: CharacterSet(charactersIn: "[]\n\r")) == nil else { return nil }
            let value = "[\(title)](\(escaped))"
            return Edit(range: range, text: value, caret: range.location + value.utf16.count)
        }
    }
}
