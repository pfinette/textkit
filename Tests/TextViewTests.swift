import AppKit
import TextKit
import XCTest

@MainActor final class TextViewTests: XCTestCase {
    private func look(_ size: CGFloat = 16) -> MarkdownStyler.Look {
        .init(body: .monospacedSystemFont(ofSize: size, weight: .regular), font: { .monospacedSystemFont(ofSize: $0, weight: $1) },
              headings: [24, 20, 17.5, 16, 16], mark: 13, ink: .black, soft: .gray, quiet: .lightGray)
    }

    /// Restyling only the edited lines must leave the text styled as a full restyle would.
    func testEditedLinesMatchAFullRestyle() {
        let start = "---\ntags: [a]\n---\n# Title\n\nBody with `code` and **bold**.\n\n## Next\n- item\n"
        let edits: [(NSRange, String)] = [
            (NSRange(location: 4, length: 0), "x"),
            (NSRange(location: 15, length: 3), ""),
            (NSRange(location: 21, length: 0), "#"),
            (NSRange(location: 45, length: 0), "\n# New\n"),
            (NSRange(location: 26, length: 0), "\n"),
            (NSRange(location: 0, length: 4), ""),
        ]
        let live = NSTextStorage(string: start), styler = MarkdownStyler(look())
        live.delegate = styler
        live.replaceCharacters(in: NSRange(location: 0, length: live.length), with: start)
        for (r, s) in edits {
            live.replaceCharacters(in: r, with: s)
            let fresh = NSTextStorage(string: live.string), check = MarkdownStyler(look())
            fresh.delegate = check
            fresh.replaceCharacters(in: NSRange(location: 0, length: fresh.length), with: live.string)
            XCTAssertTrue(live.isEqual(to: fresh), "after replacing \(r) with \(s.debugDescription)")
        }
    }

    func testCleanMarkdownEditing() {
        let previous = UserDefaults.standard.object(forKey: "cleanMarkdown")
        defer { UserDefaults.standard.set(previous, forKey: "cleanMarkdown") }
        CleanMarkdown.enabled = true
        let tv = MarkdownTextView(usingTextLayoutManager: false)
        tv.setUp(font: .systemFont(ofSize: 16), scrolls: false)
        let styler = MarkdownStyler(look())
        let lm = tv.layoutManager!
        lm.delegate = styler
        tv.textStorage?.delegate = styler
        tv.presentsLinks = true
        tv.enableCleanMarkdown()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = tv
        w.makeFirstResponder(tv)
        let source = "A **bold** ==mark== `**literal**` [site](https://example.org) \\*escaped*"
        tv.string = source
        func hidden(_ part: String) -> Bool {
            lm.ensureLayout(for: tv.textContainer!)
            let i = (source as NSString).range(of: part).location
            return lm.propertyForGlyph(at: lm.glyphIndexForCharacter(at: i)).contains(.null)
        }
        tv.setSelectedRange(NSMakeRange(10, 0))
        XCTAssertTrue(hidden("**bold"))
        XCTAssertTrue(hidden("==mark"))
        XCTAssertTrue(hidden("`**"))
        XCTAssertFalse(hidden("**literal"))
        XCTAssertFalse(hidden("*escaped"))
        tv.deleteBackward(nil)
        XCTAssertEqual(tv.selectedRange().location, 8)
        XCTAssertFalse(hidden("**bold"))
        w.makeFirstResponder(nil)
        XCTAssertTrue(hidden("**bold"))
        CleanMarkdown.enabled = false
        XCTAssertFalse(hidden("**bold"))
        XCTAssertTrue(hidden("https"))
        CleanMarkdown.enabled = true
        XCTAssertTrue(hidden("**bold"))
        XCTAssertEqual(tv.string, source)
    }

    func testUnclosedBracketsBeforeALink() {
        let s = NSTextStorage(), styler = MarkdownStyler(look())
        s.delegate = styler
        s.replaceCharacters(in: NSRange(location: 0, length: 0),
                            with: String(repeating: "[", count: 8000) + "[site](https://example.org)")
        XCTAssertNil(s.attribute(.linkURL, at: 1, effectiveRange: nil))
        XCTAssertEqual(s.attribute(.linkURL, at: 8001, effectiveRange: nil) as? URL, URL(string: "https://example.org"))
    }

    func testStylingRangeIncludesTheSplitLine() {
        let text = "a\nb\nc\nd\ne" as NSString
        XCTAssertEqual(text.substring(with: text.stylingRange(around: NSRange(location: 3, length: 1))), "b\nc\nd\n")
        XCTAssertEqual(text.substring(with: text.stylingRange(around: NSRange(location: 8, length: 0))), "e")
    }

    func testCaretFitsTheLettersOnEveryKindOfLine() {
        let tv = PlainTextView(usingTextLayoutManager: false), styler = MarkdownStyler(look())
        tv.setUp(font: .monospacedSystemFont(ofSize: 16, weight: .regular), scrolls: true)
        tv.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        tv.textStorage?.delegate = styler
        XCTAssertGreaterThan(tv.caretSpan(at: 0)!.height, 10, "an empty page")
        tv.string = "# Title\n\nPlain words here.\n\n- item\n"
        let lm = tv.layoutManager!, end = (tv.string as NSString).length
        lm.ensureLayout(for: tv.textContainer!)
        for i in 0..<end {
            let line = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: i), effectiveRange: nil), c = tv.caretSpan(at: i)!
            XCTAssertLessThan(c.top + c.height, line.maxY + tv.textContainerOrigin.y, "character \(i)")
        }
        let body = tv.caretSpan(at: 12)!
        XCTAssertGreaterThan(tv.caretSpan(at: 4)!.height, body.height, "taller in a heading")
        XCTAssertEqual(tv.caretSpan(at: end)!.height, body.height, accuracy: 1)
        tv.string = "climb 🧗\n"
        XCTAssertEqual(tv.caretSpan(at: 8)!.height, body.height, accuracy: 1, "next to emoji")
        tv.string = "no break at the end"
        XCTAssertNotNil(tv.caretSpan(at: 19))
    }

    /// The live caret, which AppKit lays out itself, takes the fitted size.
    func testAppKitsCaretIsFitted() {
        let tv = PlainTextView(usingTextLayoutManager: false)
        tv.setUp(font: .systemFont(ofSize: 16), scrolls: false)
        tv.string = "word"
        tv.setSelectedRange(NSRange(location: 2, length: 0))
        let bar = NSTextInsertionIndicator(frame: NSRect(x: 0, y: 0, width: 1, height: 40)), fit = tv.caretSpan(at: 2)!
        tv.addSubview(bar)
        XCTAssertEqual(bar.frame.height, fit.height)
        bar.frame = NSRect(x: 9, y: 0, width: 1, height: 40)
        XCTAssertEqual(bar.frame, NSRect(x: 9, y: fit.top, width: 1, height: fit.height))
    }

    func testMeasuringLeavesTheLayoutAlone() {
        let tv = PlainTextView(usingTextLayoutManager: false)
        tv.setUp(font: .systemFont(ofSize: 16), scrolls: false)
        tv.setFrameSize(NSSize(width: 500, height: 100))
        tv.string = "A line that fits on one row at the full width"
        let one = tv.fittingHeight(width: 500)
        XCTAssertGreaterThan(tv.fittingHeight(width: 100), one * 2)
        XCTAssertEqual(tv.textContainer!.size.width, 500)
    }

    func testMarksGoOnAndOff() {
        let tv = MarkdownTextView(usingTextLayoutManager: false)
        tv.string = "say hi now"
        tv.setSelectedRange(NSRange(location: 4, length: 2))
        tv.toggleBold(nil)
        XCTAssertEqual(tv.string, "say **hi** now")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 6, length: 2))
        tv.toggleItalic(nil)
        XCTAssertEqual(tv.string, "say ***hi*** now")
        tv.toggleBold(nil)
        XCTAssertEqual(tv.string, "say *hi* now")
        tv.toggleItalic(nil)
        XCTAssertEqual(tv.string, "say hi now")
        tv.insertMarkdownLink(nil)
        XCTAssertEqual(tv.string, "say [hi]() now")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 9, length: 0))
        tv.string = "ab"
        tv.setSelectedRange(NSRange(location: 1, length: 0))
        tv.toggleItalic(nil)
        XCTAssertEqual(tv.string, "a**b")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 2, length: 0))
    }
}
