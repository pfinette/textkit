import AppKit

/// Return and Tab work on lists, ⌘-click opens a link, and the Format commands add Markdown marks.
open class MarkdownTextView: PlainTextView {
    /// Makes the edit as one undoable change. False leaves the key to AppKit.
    @discardableResult
    open func apply(_ e: Edit?, named name: String? = nil) -> Bool {
        guard let e else { return false }
        breakUndoCoalescing()
        guard shouldChangeText(in: e.range, replacementString: e.text) else { return false }
        replaceCharacters(in: e.range, with: e.text)
        didChangeText()
        if let name { undoManager?.setActionName(name) }
        setSelectedRange(NSRange(location: e.caret, length: 0))
        scrollRangeToVisible(selectedRange())
        return true
    }

    // MARK: Lists

    /// The caret, when there is no selection and no text being composed.
    private var caret: Int? {
        let r = selectedRange()
        return r.length == 0 && !hasMarkedText() ? r.location : nil
    }

    open override func insertNewline(_ sender: Any?) {
        if !apply(caret.flatMap { ListEdit.newline(in: string, at: $0) }) { super.insertNewline(sender) }
    }

    open override func insertTab(_ sender: Any?) {
        if !apply(caret.flatMap { ListEdit.indent(in: string, at: $0, outdent: false) }) { super.insertTab(sender) }
    }

    open override func insertBacktab(_ sender: Any?) {
        if !apply(caret.flatMap { ListEdit.indent(in: string, at: $0, outdent: true) }) { super.insertBacktab(sender) }
    }

    // MARK: Marks

    @objc public func toggleBold(_ sender: Any?) { wrap("**") }
    @objc public func toggleItalic(_ sender: Any?) { wrap("*") }

    /// Leaves the caret between the parentheses, ready for the URL.
    @objc open func insertMarkdownLink(_ sender: Any?) {
        let r = selectedRange()
        apply(Edit(range: r, text: "[\((string as NSString).substring(with: r))]()", caret: r.location + r.length + 3))
    }

    private func wrap(_ mark: String) {
        let e = Self.toggle(mark, in: string as NSString, selectedRange())
        if apply(e.edit) { setSelectedRange(e.select) }
    }

    /// Adds a mark around the selection, or takes it off when it's there already.
    public static func toggle(_ mark: String, in s: NSString, _ r: NSRange) -> (edit: Edit, select: NSRange) {
        let n = (mark as NSString).length, inner = s.substring(with: r), star = unichar(42)
        func stars(_ from: Int, _ step: Int) -> Int {
            var k = 0
            while from + k * step >= 0, from + k * step < s.length, s.character(at: from + k * step) == star { k += 1 }
            return k
        }
        let around = min(stars(r.location - 1, -1), stars(NSMaxRange(r), 1))
        // One star is italic, two are bold and three are both.
        if around == n || around == 3 {
            let out = NSRange(location: r.location - n, length: r.length + 2 * n)
            return (Edit(range: out, text: inner, caret: out.location), NSRange(location: out.location, length: r.length))
        }
        return (Edit(range: r, text: mark + inner + mark, caret: r.location + n), NSRange(location: r.location + n, length: r.length))
    }

    // MARK: Links

    open override func mouseDown(with event: NSEvent) {
        // The text can come from anyone, so its links never open files or apps.
        if event.modifierFlags.contains(.command), let url = url(at: event), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
        } else { super.mouseDown(with: event) }
    }
}
