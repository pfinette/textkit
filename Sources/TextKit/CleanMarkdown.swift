import AppKit

/// Finds pairs within a line. A mark that never closes takes the rest of its line and is left out,
/// so the marks after it aren't each searched to the end of the line again.
public struct LinePattern: Sendable {
    private let patterns: [NSRegularExpression]
    /// The group that is only there when the pair closes.
    private let words: Int

    init(_ patterns: [String], words: Int) {
        self.patterns = patterns.map { try! NSRegularExpression(pattern: $0) }
        self.words = words
    }

    public func matches(in text: String, range: NSRange) -> [NSTextCheckingResult] {
        patterns.flatMap { $0.matches(in: text, range: range) }.filter { $0.range(at: words).location != NSNotFound }
    }
}

/// A delimiter stores its span length, positive at the start and negative at the end.
/// Relative lengths stay valid when a paragraph moves or the text before it changes.
public enum CleanMarkdown {
    public static let code = try! NSRegularExpression(pattern: #"(`+)(?!`)([^\n]*?[^`\n])\1(?!`)"#)
    public static let bold = LinePattern([#"(\*\*)(?=\S)(?:([^\n]+?)(?<=\S)\1|[^\n]*)"#,
                                          #"(?<![\p{L}\p{N}_\\])(__)(?=\S)(?:([^\n]+?)(?<=\S)\1(?![\p{L}\p{N}_])|[^\n]*)"#], words: 2)
    public static let italic = try! NSRegularExpression(pattern: #"(?<![*\w\\])\*(?![*\s])([^*\n]*(?:\*\*[^*\n]+\*\*[^*\n]*)*)(?<![\s*])\*(?![*\w])|(?<![_\w\\])_(?![_\s])([^_\n]+)(?<!\s)_(?![_\w])"#)
    public static let boldItalic = try! NSRegularExpression(pattern: #"\*\*\*(?=\S)([^*\n]+?)(?<=\S)\*\*\*"#)
    public static let highlight = LinePattern([#"(?<![=\p{L}\p{N}])==(?=[^\s=])(?:([^\n]*?)(?<=[^\s=])==(?![=\p{L}\p{N}])|[^\n]*)"#], words: 1)
    /// Addresses hold underscores that aren't marks.
    static let bare = try! NSRegularExpression(pattern: #"(?<![\w(<])https?://[^\s<>)\]*]*[^\s<>)\]*_=.,;:!?'"]"#)

    static let delimiter = NSAttributedString.Key("TextKit.delimiter")
    static let scope = NSAttributedString.Key("TextKit.formatted")
    static let changed = Notification.Name("TextKit.cleanMarkdownChanged")

    public static func mark(_ storage: NSTextStorage, span: NSRange, width: Int) {
        guard width > 0, span.length > 2 * width else { return }
        let start = NSMakeRange(span.location, width)
        let end = NSMakeRange(NSMaxRange(span)-width, width)
        let text = storage.string as NSString
        guard start.location == 0 || text.character(at: start.location-1) != 92,
              text.character(at: end.location-1) != 92 else { return }
        // Underscores in pairs are often part of a name, such as __init__, so they stay on screen.
        guard width != 2 || text.character(at: start.location) != 95 else { return }
        storage.addAttribute(scope, value: true, range: span)
        storage.addAttribute(delimiter, value: span.length, range: start)
        storage.addAttribute(delimiter, value: -span.length, range: end)
    }

    public static func clear(_ storage: NSTextStorage, range: NSRange) {
        storage.removeAttribute(delimiter, range: range)
        storage.removeAttribute(scope, range: range)
    }

    /// Find the pairs at the selection ends, including nested pairs.
    static func visible(in s: NSTextStorage, selection r: NSRange) -> Set<NSRange> {
        var result = Set<NSRange>()
        guard r.location <= s.length, NSMaxRange(r) <= s.length else { return result }
        for i in r.length == 0 ? [r.location] : [r.location, NSMaxRange(r)] {
            guard i > 0, i < s.length, s.attribute(scope, at: i, effectiveRange: nil) != nil else { continue }
            let line = (s.string as NSString).lineRange(for: NSMakeRange(i,0))
            s.enumerateAttribute(delimiter, in: line) { value, range, _ in
                guard let length = value as? Int, length > 0, i > range.location, i < range.location + length else { return }
                result.insert(range)
                result.insert(NSMakeRange(range.location + length - range.length, range.length))
            }
        }
        return result
    }

    @MainActor public static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "cleanMarkdown") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "cleanMarkdown")
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    @MainActor private final class Switch: NSObject, NSMenuItemValidation {
        static let shared = Switch()
        @objc func toggle(_ sender: Any?) { CleanMarkdown.enabled.toggle() }
        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            item.state = CleanMarkdown.enabled ? .on : .off
            return true
        }
    }

    @MainActor public static func addToggle(to menu: NSMenu) {
        let item = menu.addItem(withTitle: "Clean Markdown", action: #selector(Switch.toggle(_:)), keyEquivalent: "")
        item.target = Switch.shared
    }
}

extension MarkdownTextView {
    /// Opt in only on views whose styler supplies delimiter ranges.
    public func enableCleanMarkdown() {
        NotificationCenter.default.addObserver(self, selector: #selector(updateMode), name: CleanMarkdown.changed, object: nil)
        updateMode()
    }

    @objc private func updateMode() {
        clean = CleanMarkdown.enabled
        refreshMarks(all: true)
    }

    func refreshMarks(all: Bool = false, focused: Bool? = nil) {
        guard clean || all, let s = textStorage, let lm = layoutManager else { return }
        let next = clean && (focused ?? (window?.firstResponder === self)) ? CleanMarkdown.visible(in: s, selection: selectedRange()) : []
        let changes = revealed.symmetricDifference(next)
        guard all || !changes.isEmpty else { return }
        revealed = next
        let ranges = all ? [NSMakeRange(0,s.length)] : Array(changes)
        for r in ranges where r.length > 0 && NSMaxRange(r) <= s.length {
            lm.invalidateGlyphs(forCharacterRange: r, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: r, actualCharacterRange: nil)
        }
        needsDisplay = true
        marksChanged?()
    }
}
