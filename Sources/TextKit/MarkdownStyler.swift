import AppKit

extension NSString {
    /// Includes both sides of an inserted line break and the next line for paragraph attributes.
    public func stylingRange(around edit: NSRange) -> NSRange {
        guard edit.location <= length, edit.length <= length - edit.location else {
            return NSRange(location: 0, length: length)
        }
        let start = lineRange(for: edit).location
        var end = NSMaxRange(lineRange(for: NSRange(location: NSMaxRange(edit), length: 0)))
        if end < length { end = NSMaxRange(lineRange(for: NSRange(location: end, length: 0))) }
        return NSRange(location: start, length: end - start)
    }
}

/// Styles Markdown in place for a writing column, with heading marks hanging in the gutter.
/// Restyles the edited lines after every edit, plus a line on each side.
/// Every mark lives on one line, so that covers everything an edit can change.
public final class MarkdownStyler: NSObject, NSTextStorageDelegate, NSLayoutManagerDelegate {
    public func layoutManager(_ lm: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>, properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        InlineLink.render(lm, glyphs: glyphs, properties: properties, indexes: characterIndexes, font: font, range: range)
    }

    public struct Look {
        let body: NSFont
        let font: (CGFloat, NSFont.Weight) -> NSFont
        let headings: [CGFloat]
        let mark: CGFloat
        let ink, soft, quiet: NSColor

        /// `headings` holds the sizes for levels 1 to 5, `mark` the size of the # marks. `quiet` lies behind code.
        public init(body: NSFont, font: @escaping (CGFloat, NSFont.Weight) -> NSFont, headings: [CGFloat], mark: CGFloat, ink: NSColor, soft: NSColor, quiet: NSColor) {
            self.body = body
            self.font = font
            self.headings = headings
            self.mark = mark
            self.ink = ink
            self.soft = soft
            self.quiet = quiet
        }
    }

    private let look: Look
    public weak var textView: NSTextView?

    /// Body text starts this far in, so heading marks can hang to its left.
    public static let gutter: CGFloat = 28

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let heading = re("^(#{1,5}) ", .anchorsMatchLines)
    private static let table = re("^\\|.*$", .anchorsMatchLines)
    private static let list = re("^[ \\t]*([-*+] |[0-9]+\\. )", .anchorsMatchLines)
    private static let quote = re("^(> )", .anchorsMatchLines)
    private static func re(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    public init(_ look: Look) {
        self.look = look
        super.init()
    }

    public var base: [NSAttributedString.Key: Any] {
        [.font: look.body, .foregroundColor: look.ink, .paragraphStyle: paragraph()]
    }

    /// The body paragraph style, adjusted by `change`.
    private func paragraph(_ change: (NSMutableParagraphStyle) -> Void = { _ in }) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = look.body.pointSize * 0.5
        p.firstLineHeadIndent = Self.gutter
        p.headIndent = Self.gutter
        change(p)
        return p
    }

    /// The editor lives on the main thread, so its text storage edits arrive there too.
    public func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        let tv = textView
        guard MainActor.assumeIsolated({ tv?.hasMarkedText() }) != true else { return }
        style(storage, around: range)
    }

    /// Styles the lines around `edited`, or the whole text when `edited` is nil.
    func style(_ s: NSTextStorage, around edited: NSRange? = nil) {
        let text = s.string, look = look
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)

        // Reset the edited lines and the line after them, and match from the line before them.
        let reset = edited.map { ns.stylingRange(around: $0) } ?? full
        let lo = reset.location > 0 ? ns.lineRange(for: NSRange(location: reset.location - 1, length: 0)).location : 0
        let area = NSRange(location: lo, length: NSMaxRange(reset) - lo)
        s.setAttributes(base, range: reset)

        let dim: (NSRange) -> Void = { s.addAttribute(.foregroundColor, value: look.soft, range: $0) }
        let claimed = NSMutableIndexSet()
        let free: (NSRange) -> Bool = { !claimed.intersects(in: $0) }

        // Tables already line up in mono. Nothing styles inside them.
        for m in Self.table.matches(in: text, range: area) where free(m.range) {
            claimed.add(in: m.range)
        }

        // Block marks.
        // Headings get room above and sit close to the text they introduce. Their marks hang
        // small in the gutter, so heading text lines up with the body. Deep levels shrink to fit.
        for m in Self.heading.matches(in: text, range: area) where free(m.range) {
            let size = look.headings[m.range(at: 1).length - 1]
            let line = ns.lineRange(for: m.range)
            let marks = ns.substring(with: m.range) as NSString
            let fit = Self.gutter / marks.size(withAttributes: [.font: look.font(look.mark, .semibold)]).width
            let markFont = look.font(look.mark * min(1, fit), .semibold)
            let mark = marks.size(withAttributes: [.font: markFont]).width
            s.addAttributes([.font: look.font(size, .bold), .paragraphStyle: paragraph {
                $0.firstLineHeadIndent = max(0, Self.gutter - mark)
                $0.lineSpacing = size * 0.2
                $0.paragraphSpacingBefore = size * 0.55
            }], range: line)
            s.addAttributes([.font: markFont, .foregroundColor: look.soft], range: m.range)
        }
        for m in Self.list.matches(in: text, range: area) where free(m.range) {
            let marker = (ns.substring(with: m.range) as NSString).size(withAttributes: [.font: look.body]).width
            s.addAttribute(.paragraphStyle, value: paragraph { $0.headIndent += marker }, range: ns.lineRange(for: m.range))
            dim(m.range(at: 1))
        }
        for m in Self.quote.matches(in: text, range: area) where free(m.range) {
            dim(ns.lineRange(for: m.range))
        }

        Self.styleInline(s, area: area, claimed: claimed, ink: look.ink, soft: look.soft, quiet: look.quiet)

        // Bare URLs and emails get a dotted underline.
        for m in Self.detector?.matches(in: text, range: area) ?? [] where free(m.range) {
            guard let url = m.url else { continue }
            s.addAttributes([.underlineStyle: NSUnderlineStyle.single.union(.patternDot).rawValue, .underlineColor: look.soft, .linkURL: url], range: m.range)
        }

        // Resetting attributes drops the fallback fonts AppKit chose, so emoji vanish until it picks them again.
        s.fixAttributes(in: area)
        let tv = textView
        MainActor.assumeIsolated { tv?.needsDisplay = true }
    }

    public static func styleInline(_ s: NSTextStorage, area: NSRange, claimed: NSMutableIndexSet,
                                   ink: NSColor, soft: NSColor, quiet: NSColor,
                                   codeFont: NSFont? = nil, highlights: Bool = true, underscoreBold: Bool = true,
                                   acceptsLink: (URL) -> Bool = { _ in true }) {
        let text = s.string
        func free(_ range: NSRange) -> Bool { !claimed.intersects(in: range) }
        let addresses = NSMutableIndexSet()
        func pair(_ m: NSTextCheckingResult, _ width: Int) -> Bool {
            let start = NSMakeRange(m.range.location, width)
            let end = NSMakeRange(NSMaxRange(m.range) - width, width)
            guard free(start), free(end), !addresses.intersects(in: start), !addresses.intersects(in: end) else { return false }
            CleanMarkdown.mark(s, span: m.range, width: width)
            for r in [start, end] {
                s.addAttribute(.foregroundColor, value: soft, range: r)
                claimed.add(in: r)
            }
            return true
        }
        for m in CleanMarkdown.code.matches(in: text, range: area) where free(m.range) {
            guard pair(m, m.range(at: 1).length) else { continue }
            if let codeFont { s.addAttribute(.font, value: codeFont, range: m.range) }
            s.addAttribute(.backgroundColor, value: quiet, range: m.range)
            claimed.add(in: m.range)
        }
        for m in InlineLink.pattern.matches(in: text, range: area) where free(m.range) {
            let label = m.range(at: 1)
            guard let url = URL(string: (text as NSString).substring(with: m.range(at: 2))), acceptsLink(url) else {
                claimed.add(in: m.range)
                continue
            }
            InlineLink.mark(s, match: m)
            s.addAttribute(.foregroundColor, value: soft, range: m.range)
            s.addAttributes([.foregroundColor: ink, .underlineStyle: NSUnderlineStyle.thick.rawValue,
                             .underlineColor: NSColor.caret, .linkURL: url], range: label)
            claimed.add(in: m.range)
        }
        for m in CleanMarkdown.bare.matches(in: text, range: area) where free(m.range) { addresses.add(in: m.range) }
        if highlights {
            for m in CleanMarkdown.highlight.matches(in: text, range: area) where pair(m, 2) {
                s.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.28), range: m.range(at: 1))
            }
        }
        let both: NSFontTraitMask = [.boldFontMask, .italicFontMask]
        for (matches, trait, width) in [(CleanMarkdown.boldItalic.matches(in: text, range: area), both, 3),
                                        (CleanMarkdown.bold.matches(in: text, range: area), .boldFontMask, 2),
                                        (CleanMarkdown.italic.matches(in: text, range: area), .italicFontMask, 1)] {
            for m in matches where (underscoreBold || width != 2 || (text as NSString).character(at: m.range.location) != 95) && pair(m, width) {
                let inner = NSMakeRange(m.range.location + width, m.range.length - 2 * width)
                s.enumerateAttributes(in: inner) { attributes, r, _ in
                    guard let f = attributes[.font] as? NSFont, free(r) else { return }
                    s.addAttribute(.font, value: NSFontManager.shared.convert(f, toHaveTrait: trait), range: r)
                }
            }
        }
    }
}
