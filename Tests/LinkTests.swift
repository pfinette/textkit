import AppKit
import XCTest
@testable import TextKit

@MainActor final class LinkTests: XCTestCase, NSLayoutManagerDelegate {
    nonisolated func layoutManager(_ lm: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>, properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        InlineLink.render(lm, glyphs: glyphs, properties: properties, indexes: characterIndexes, font: font, range: range)
    }
    private func setup(_ text: String) -> MarkdownTextView {
        let tv = MarkdownTextView(usingTextLayoutManager: false)
        tv.setUp(font: .systemFont(ofSize: 16), scrolls: false)
        tv.presentsLinks = true
        tv.layoutManager?.delegate = self
        tv.frame = NSRect(x: 0,y: 0,width: 420,height: 200)
        tv.string = text
        let s = tv.textStorage!
        let re = InlineLink.pattern
        s.beginEditing()
        for m in re.matches(in: text, range: NSMakeRange(0,s.length)) {
            InlineLink.mark(s, match: m)
        }
        s.endEditing()
        tv.layoutManager!.ensureLayout(for: tv.textContainer!)
        return tv
    }

    func testWidth() {
        let address = "https://example.org/" + String(repeating:"path/",count:100)
        let tv = setup("See [this](\(address)) now")
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:420,height:200),styleMask:[.titled],backing:.buffered,defer:false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentView = tv
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(tv)
        let plain = setup("See this now")
        let actual = tv.layoutManager!.usedRect(for:tv.textContainer!)
        let expected = plain.layoutManager!.usedRect(for:plain.textContainer!)
        XCTAssertEqual(actual.height,expected.height,accuracy:1)
        XCTAssertEqual(actual.width,expected.width,accuracy:1)
        XCTAssertEqual(tv.string,"See [this](\(address)) now")
        tv.setSelectedRange(NSMakeRange(9,0))
        XCTAssertEqual(tv.selectedRange().location,9)
        tv.moveRight(nil)
        XCTAssertGreaterThanOrEqual(tv.selectedRange().location, tv.string.utf16.count-4)
        tv.moveLeft(nil)
        XCTAssertEqual(tv.selectedRange().location,9)
        tv.moveLeft(nil)
        XCTAssertEqual(tv.selectedRange().location,8)
        tv.moveRight(nil)
        XCTAssertEqual(tv.selectedRange().location,9)
        tv.moveRight(nil)
        tv.deleteBackward(nil)
        XCTAssertEqual(tv.string,"See [thi](\(address)) now")
    }

    func testTarget() throws {
        let tv = setup("🦉 [two words](https://example.org \"Title\")!")
        let link = try XCTUnwrap(InlineLink.Target(tv.textStorage!, selection: NSMakeRange(6,0), create: false))
        XCTAssertEqual(link.url,"https://example.org")
        XCTAssertEqual(link.title,"two words")
        XCTAssertNil(link.replacement(in:"x"+tv.string,title:"",url:nil))
        XCTAssertNil(link.replacement(in:tv.string,title:"",url:"file:///tmp/x"))
        let edit = try XCTUnwrap(link.replacement(in:tv.string,title:"",url:"https://example.com"))
        XCTAssertEqual((tv.string as NSString).replacingCharacters(in: edit.range, with: edit.text),"🦉 [two words](https://example.com \"Title\")!")
        tv.apply(link.replacement(in:tv.string,title:"",url:nil))
        XCTAssertEqual(tv.string,"🦉 two words!")
    }

    func testBalancedAddressAndLastCharacter() throws {
        let tv = setup("A [🦉](https://example.org/Bird_(film))!")
        let link = try XCTUnwrap(InlineLink.Target(tv.textStorage!, selection: NSMakeRange(3,0), create: false))
        XCTAssertEqual(link.url,"https://example.org/Bird_(film)")
        tv.setSelectedRange(NSMakeRange(5,0))
        tv.deleteBackward(nil)
        XCTAssertEqual(tv.string, "A !")
    }

    func testPanel() throws {
        let tv = setup("See [this](https://example.com) now")
        let w = NSWindow(contentRect: NSRect(x:0,y:0,width:500,height:240),styleMask:[.titled],backing:.buffered,defer:false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentView = tv
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(tv)
        tv.setSelectedRange(NSMakeRange(6,0))
        let keyBefore = w.isKeyWindow
        tv.showLink(editing:false)
        RunLoop.main.run(until:Date()+0.1)
        let panel = try XCTUnwrap(tv.linkPanel)
        XCTAssertTrue(panel.popover.isShown)
        XCTAssertTrue(w.firstResponder === tv)
        XCTAssertEqual(w.isKeyWindow,keyBefore)
        XCTAssertEqual(panel.address.stringValue,"https://example.com")
        XCTAssertGreaterThan(panel.view.bounds.width,280)
        if let dir = ProcessInfo.processInfo.environment["PREVIEW_DIR"] {
            let view = panel.view
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir+"/Panel.png"))
        }
        panel.editLink()
        RunLoop.main.run(until:Date()+0.1)
        let edit = try XCTUnwrap(tv.linkPanel)
        XCTAssertTrue(edit.address.isEditable)
        func checkInsets(_ field: NSTextField, in panel: LinkPanel) {
            panel.view.layoutSubtreeIfNeeded()
            let aligned = field.alignmentRect(forFrame: field.frame)
            let rect = panel.view.convert(aligned, from: field.superview)
            XCTAssertEqual(field.focusRingType, .none)
            XCTAssertEqual(rect.minX, 16, accuracy: 1)
            XCTAssertEqual(panel.view.bounds.width - rect.maxX, 16, accuracy: 1)
            XCTAssertTrue(field.cell?.isScrollable == true)
        }
        checkInsets(edit.address, in: edit)
        let long = "https://example.org/" + String(repeating: "path/", count: 100) + "articles/testing"
        let editor = try XCTUnwrap(edit.address.currentEditor() as? NSTextView)
        editor.string = long
        editor.setSelectedRange(NSMakeRange(long.utf16.count,0))
        editor.scrollRangeToVisible(editor.selectedRange())
        RunLoop.main.run(until: Date()+0.05)
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        let end = editor.textContainerOrigin.x + layout.usedRect(for: container).maxX
        XCTAssertGreaterThanOrEqual(editor.visibleRect.maxX - end, 2)
        checkInsets(edit.address, in: edit)
        if let dir = ProcessInfo.processInfo.environment["PREVIEW_DIR"] {
            let view = edit.view
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir+"/Edit.png"))
        }
        editor.string = "https://example.org/path"
        edit.save()
        XCTAssertEqual(tv.string,"See [this](https://example.org/path) now")
        XCTAssertFalse(edit.popover.isShown)
        tv.string = "Say hello"
        tv.setSelectedRange(NSMakeRange(4,5))
        tv.insertMarkdownLink(nil)
        let create = try XCTUnwrap(tv.linkPanel)
        XCTAssertEqual(create.titleField.stringValue,"hello")
        checkInsets(create.titleField, in: create)
        checkInsets(create.address, in: create)
        create.address.selectText(nil)
        let urlEditor = try XCTUnwrap(create.address.currentEditor() as? NSTextView)
        XCTAssertGreaterThan(urlEditor.textContainerInset.width, 0)
        urlEditor.string = "https://example.org"
        create.save()
        XCTAssertEqual(tv.string,"Say [hello](https://example.org)")
    }
}
