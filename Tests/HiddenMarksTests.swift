import AppKit
import XCTest
@testable import TextKit

@MainActor final class HiddenMarksTests: XCTestCase {
    private var styler: MarkdownStyler?
    private var window: NSWindow?

    /// `|` is the caret, and a pair of them the selection.
    private func page(_ marked: String) -> MarkdownTextView {
        let parts = marked.components(separatedBy: "|"), font = NSFont.systemFont(ofSize: 16)
        let tv = MarkdownTextView(usingTextLayoutManager: false)
        tv.setUp(font: font, scrolls: false)
        let st = MarkdownStyler(.init(body: font, font: { .systemFont(ofSize: $0, weight: $1) }, headings: [24, 20, 18, 16, 16], mark: 13, ink: .black, soft: .gray, quiet: .lightGray))
        st.textView = tv
        tv.textStorage?.delegate = st
        tv.layoutManager?.delegate = st
        tv.presentsLinks = true
        tv.clean = true
        tv.allowsUndo = true
        tv.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        let w = NSWindow(contentRect: tv.frame, styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = tv
        (styler, window) = (st, w)
        tv.string = parts.joined()
        w.makeFirstResponder(tv)
        let start = parts[0].utf16.count
        tv.setSelectedRange(NSMakeRange(start, parts.count == 3 ? parts[1].utf16.count : 0))
        tv.layoutManager!.ensureLayout(for: tv.textContainer!)
        return tv
    }

    private func shown(_ tv: MarkdownTextView) -> String {
        let lm = tv.layoutManager!, ns = tv.string as NSString
        lm.ensureLayout(for: tv.textContainer!)
        return (0..<ns.length).filter { !lm.propertyForGlyph(at: lm.glyphIndexForCharacter(at: $0)).contains(.null) }
            .map { ns.substring(with: NSMakeRange($0, 1)) }.joined()
    }

    private func state(_ tv: MarkdownTextView) -> String {
        let r = tv.selectedRange(), s = NSMutableString(string: tv.string)
        if r.length > 0 { s.insert("|", at: NSMaxRange(r)) }
        s.insert("|", at: r.location)
        return s as String
    }

    private func check(_ before: String, _ after: String, line: UInt = #line, _ act: (MarkdownTextView) -> Void) {
        let tv = page(before)
        act(tv)
        XCTAssertEqual(state(tv), after, line: line)
    }

    // MARK: ⇧ and the arrows

    func testShiftArrowsAtHiddenMarks() {
        let u = "](https://a.org/some/path)"
        check("one two |[my page\(u) now", "one two |[m|y page\(u) now") { $0.moveRightAndModifySelection(nil) }
        check("one two [my page|\(u) now", "one two [my page|\(u) |now") { $0.moveRightAndModifySelection(nil) }
        check("one two [my page\(u)| now", "one two [my pag|e\(u)| now") { $0.moveLeftAndModifySelection(nil) }
        check("one two [|my page\(u) now", "one two| [|my page\(u) now") { $0.moveLeftAndModifySelection(nil) }
        check("one |**bold** now", "one |**b|old** now") { $0.moveRightAndModifySelection(nil) }
        check("one **bold**| now", "one **bol|d**| now") { $0.moveLeftAndModifySelection(nil) }
        check("one two [my page\(u)| now", "one two [my |page\(u)| now") { $0.moveWordLeftAndModifySelection(nil) }
        check("one two [my page|\(u) now", "one two [my page|\(u) now|") { $0.moveWordRightAndModifySelection(nil) }
    }

    func testShiftArrowsGoBackTheWayTheyCame() {
        let t = "one two |[my page](https://a.org) now\nsecond line with words"
        for steps in 1...9 {
            check(t, t) { tv in
                for _ in 0..<steps { tv.moveRightAndModifySelection(nil) }
                for _ in 0..<steps { tv.moveLeftAndModifySelection(nil) }
            }
        }
        let tv = page("one\ntwo |**bold** now\nthree four five")
        tv.moveRightAndModifySelection(nil)
        tv.moveDownAndModifySelection(nil)
        XCTAssertEqual(tv.selectedRange().location, 8)
        XCTAssertGreaterThan(NSMaxRange(tv.selectedRange()), 21)
        let up = page("one\ntwo |**bold** now\nthree four five")
        up.moveRightAndModifySelection(nil)
        up.moveUpAndModifySelection(nil)
        XCTAssertEqual(NSMaxRange(up.selectedRange()), 8, "the end that stays is the caret's")
        XCTAssertLessThan(up.selectedRange().location, 4)
    }

    func testShiftArrowsInPlainTextAreAppKits() {
        let t = "Don't stop, e.g. here (ok) foo_bar.\n\nNext line"
        let tv = page("|" + t), plain = NSTextView(usingTextLayoutManager: false)
        plain.string = t
        for p in 0...t.utf16.count {
            for act in [#selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveLeftAndModifySelection(_:)),
                        #selector(NSResponder.moveWordRightAndModifySelection(_:)), #selector(NSResponder.moveWordLeftAndModifySelection(_:))] {
                for v in [tv, plain] {
                    v.setSelectedRange(NSMakeRange(p, 0))
                    v.perform(act, with: nil)
                }
                XCTAssertEqual(tv.selectedRange(), plain.selectedRange(), "\(act) at \(p)")
                if act == #selector(NSResponder.moveWordRightAndModifySelection(_:)) {
                    XCTAssertEqual(tv.visibleEdge(from: p, backward: false, word: true), NSMaxRange(plain.selectedRange()), "word end from \(p)")
                } else if act == #selector(NSResponder.moveWordLeftAndModifySelection(_:)) {
                    XCTAssertEqual(tv.visibleEdge(from: p, backward: true, word: true), plain.selectedRange().location, "word start from \(p)")
                }
            }
        }
    }

    // MARK: Deleting

    func testDeletingWordsKeepsMarksPaired() {
        let u = "](https://a.org/some/path)"
        check("see [my page\(u)| now", "see [my |\(u) now") { $0.deleteWordBackward(nil) }
        check("see [my page\(u) |now", "see [my |\(u)now") { $0.deleteWordBackward(nil) }
        check("see [page\(u)| now", "see | now") { $0.deleteWordBackward(nil) }
        check("see [page|\(u) now", "see | now") { $0.deleteWordBackward(nil) }
        check("see [my page|\(u) now", "see [my page|\(u)") { $0.deleteWordForward(nil) }
        check("see |[my page\(u) now", "see [| page\(u) now") { $0.deleteWordForward(nil) }
        check("a **bold word**| z", "a **bold |** z") { $0.deleteWordBackward(nil) }
        check("a |**bold word** z", "a **| word** z") { $0.deleteWordForward(nil) }
        check("a **bold**| z", "a | z") { $0.deleteWordBackward(nil) }
        check("a ***bold***| z", "a | z") { $0.deleteWordBackward(nil) }
        check("a **[page\(u)**| z", "a | z") { $0.deleteWordBackward(nil) }
        check("see [my |page\(u) now", "[|page\(u) now") { $0.deleteToBeginningOfLine(nil) }
        check("plain words|", "plain |") { $0.deleteWordBackward(nil) }
    }

    func testDeletingLettersKeepsMarksPaired() {
        check("x **bo**[|a](https://a.org) y", "x **b|**[a](https://a.org) y") { $0.deleteBackward(nil) }
        check("x **b**[|a](https://a.org) y", "x [|a](https://a.org) y") { $0.deleteBackward(nil) }
        check("x [ab|](https://a.org)**bo** y", "x [ab|](https://a.org)**o** y") { $0.deleteForward(nil) }
        check("a **bold**| z", "a **bold|** z") { $0.deleteBackward(nil) }
        check("|two [my| page](https://a.org) z", "[| page](https://a.org) z") { $0.deleteBackward(nil) }
        // The caret inside shows the marks, and then they are text like any other.
        check("on|e\ntwo **bo|ld** z", "on|ld** z") { $0.deleteBackward(nil) }
    }

    func testDeletingAcrossMarksUndoesInOneStep() {
        let t = "see [my page](https://a.org) now", tv = page("|two " + t)
        tv.undoManager?.removeAllActions()
        tv.setSelectedRange(NSMakeRange(0, 11))
        tv.deleteBackward(nil)
        XCTAssertEqual(tv.string, "[ page](https://a.org) now")
        tv.undoManager?.undo()
        XCTAssertEqual(tv.string, "two " + t)
    }

    func testDeletingToTheEndKeepsMarksPaired() {
        let u = "](https://a.org/some/path)"
        for act in [{ $0.deleteToEndOfParagraph(nil) }, { $0.deleteToEndOfLine(nil) }] as [(MarkdownTextView) -> Void] {
            check("see [my |page\(u) now\nnext", "see [my |\(u)\nnext", act)
            check("see |[my page\(u) now\nnext", "see |\nnext", act)
            check("a |**bold** b [c\(u)", "a |", act)
            check("plain |words\nnext", "plain |\nnext", act)
        }
        check("see [page\(u)|\nnext", "see [page\(u)|next") { $0.deleteToEndOfParagraph(nil) }
    }

    // MARK: Replacing

    func testReplacingPartOfALinkKeepsItWhole() {
        let u = "](https://a.org/some/path)", none = NSMakeRange(NSNotFound, 0)
        let type: (MarkdownTextView) -> Void = { $0.insertText("X", replacementRange: none) }
        check("|two [my| page\(u) z", "[X| page\(u) z", type)
        check("see [my |page\(u) now| z", "see [my X|\(u) z", type)
        check("|two [my page\(u) now| z", "X| z", type)
        check("a |b **bold word** c| z", "a X| z", type)
        // Inside one span, the new words take the place of the old.
        check("see [|my page|\(u) z", "see [X|\(u) z", type)
        check("see [my |page|\(u) z", "see [my X|\(u) z", type)
        check("|two [my| page\(u) z", "\n|[ page\(u) z") { $0.insertNewline(nil) }
        check("see [my |page\(u) now| z", "see [my \(u)\n| z") { $0.insertNewline(nil) }
        check("see [page|\(u)", "see [page\(u)\n|") { $0.insertNewline(nil) }
        check("- see [page|\(u)", "- see [page\(u)\n- |") { $0.insertNewline(nil) }
        check("|two [my| page\(u) z", "[\t| page\(u) z") { $0.insertTab(nil) }
        check("|two [my| page\(u) z", "[| page\(u) z") { $0.delete(nil) }
        let tv = page("|two [my| page\(u) z")
        tv.setMarkedText("¨", selectedRange: NSMakeRange(1, 0), replacementRange: none)
        tv.insertText("ü", replacementRange: none)
        XCTAssertEqual(tv.string, "[ü page\(u) z")
    }

    func testPastingOverPartOfALinkUndoesInOneStep() {
        // A private pasteboard, so the test leaves the clipboard alone.
        let pb = NSPasteboard(name: .init("TextKitTests-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        func paste(_ tv: MarkdownTextView) {
            tv.clearSelection(for: pb)
            _ = tv.readSelection(from: pb)
        }
        let before = "two [my page](https://a.org) z", tv = page("|two [my| page](https://a.org) z")
        tv.undoManager?.removeAllActions()
        pb.clearContents()
        paste(tv)
        XCTAssertEqual(tv.string, before, "nothing to paste")
        pb.setString("new", forType: .string)
        paste(tv)
        XCTAssertEqual(tv.string, "[new page](https://a.org) z")
        tv.undoManager?.undo()
        XCTAssertEqual(tv.string, before)
    }

    // MARK: Underscores

    func testUnderscoreBoldCanBeOff() {
        let s = NSTextStorage(string: "a __b__ **c**", attributes: [.font: NSFont.systemFont(ofSize: 16)])
        MarkdownStyler.styleInline(s, area: NSMakeRange(0, s.length), claimed: NSMutableIndexSet(), ink: .black, soft: .gray, quiet: .lightGray, underscoreBold: false)
        func bold(_ i: Int) -> Bool { (s.attribute(.font, at: i, effectiveRange: nil) as! NSFont).fontDescriptor.symbolicTraits.contains(.bold) }
        XCTAssertFalse(bold(4))
        XCTAssertTrue(bold(10))
    }

    func testUnderscoresInNamesAndAddressesStay() {
        for t in ["https://docs.python.org/3/library/__main__.html ok", "https://en.wikipedia.org/wiki/_Foo_/x ok", "see https://a.org/x__y__z ok",
                  "my__var__name and obj.__init__()", "if __name__ == \"__main__\":", "path ~/__pycache__/x"] {
            let tv = page(t)
            XCTAssertEqual(shown(tv), t)
        }
        let tv = page("https://docs.python.org/3/library/__main__.html ok")
        XCTAssertEqual((tv.textStorage?.attribute(.linkURL, at: 36, effectiveRange: nil) as? URL)?.absoluteString, "https://docs.python.org/3/library/__main__.html")
        for (t, s) in [("a **https://a.org/x** b", "a https://a.org/x b"), ("a _https://a.org/x_ b", "a https://a.org/x b"), ("_it_ **b** ==h==", "it b h")] {
            let tv = page(t)
            tv.setSelectedRange(NSMakeRange(0, 0))
            XCTAssertEqual(shown(tv), s)
        }
    }

    // MARK: Speed

    func testUnclosedMarksTakeLinearTime() {
        for (p, unit) in [(CleanMarkdown.bold, " **a"), (CleanMarkdown.bold, " __a"), (CleanMarkdown.highlight, " ==a")] {
            let s = String(repeating: unit, count: 20_000), start = Date()
            XCTAssertTrue(p.matches(in: s, range: NSMakeRange(0, s.utf16.count)).isEmpty)
            XCTAssertLessThan(Date().timeIntervalSince(start), 1, unit)
        }
        let s = "**a __b__ c** ==d== **open __e__"
        XCTAssertEqual(CleanMarkdown.bold.matches(in: s, range: NSMakeRange(0, s.utf16.count)).map { (s as NSString).substring(with: $0.range) }, ["**a __b__ c**", "__b__", "__e__"])
    }

    /// Measuring at the view's own width keeps the layout, and still sees every change.
    func testMeasuringAtItsOwnWidthKeepsTheLayout() {
        final class Counter: NSObject, NSLayoutManagerDelegate {
            var resized = 0
            func layoutManager(_ lm: NSLayoutManager, textContainer: NSTextContainer, didChangeGeometryFrom old: NSSize) { resized += 1 }
        }
        let tv = page("|" + String(repeating: "Some words with **bold** in them.\n", count: 50))
        tv.setFrameSize(NSSize(width: 500, height: 100))
        let counter = Counter(), before = tv.fittingHeight(width: 500)
        tv.layoutManager?.delegate = counter
        XCTAssertGreaterThan(before, 500, "text taller than the view is measured in full")
        tv.insertText("one\ntwo\n", replacementRange: NSMakeRange(NSNotFound, 0))
        XCTAssertGreaterThan(tv.fittingHeight(width: 500), before)
        XCTAssertEqual(counter.resized, 0)
        XCTAssertGreaterThan(tv.fittingHeight(width: 100), before)
        XCTAssertEqual(tv.textContainer?.size.width, 500)
    }
}
