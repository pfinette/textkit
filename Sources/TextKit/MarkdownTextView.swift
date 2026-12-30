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
        clearSelection()
        leaveLink()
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

    /// Apps with compact links edit the destination in a popover.
    @objc open func insertMarkdownLink(_ sender: Any?) {
        if presentsLinks { showLink(editing: true); return }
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

    var clean = false
    var revealed = Set<NSRange>()
    public var marksChanged: (() -> Void)?

    open override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { refreshMarks(focused: true) }
        return ok
    }

    open override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { refreshMarks(focused: false) }
        return ok
    }

    public var presentsLinks = false
    public var isShowingLink: Bool { linkPanel != nil }
    var linkPanel: LinkPanel?
    private var pendingLink: Task<Void,Never>?

    func showLink(editing: Bool, at index: Int? = nil) {
        guard presentsLinks, window != nil, !hasMarkedText(), let s = textStorage,
              let target = InlineLink.Target(s, selection: index.map { NSMakeRange($0,0) } ?? selectedRange(), create: editing),
              let lm = layoutManager, let tc = textContainer else { return }
        hideLink()
        let point = min(max(index ?? selectedRange().location, target.words.location), max(target.words.location,NSMaxRange(target.words)-1))
        var rect: NSRect
        if point < s.length {
            let g = lm.glyphIndexForCharacter(at: point)
            rect = lm.boundingRect(forGlyphRange: NSMakeRange(g,1), in: tc)
        } else if lm.extraLineFragmentRect.height > 0 || s.length == 0 {
            rect = lm.extraLineFragmentRect
            rect.size = NSSize(width: 2,height: max(16,rect.height))
        } else {
            let g = lm.glyphIndexForCharacter(at: point-1)
            rect = lm.boundingRect(forGlyphRange: NSMakeRange(g,1), in: tc)
            rect.origin.x = rect.maxX
            rect.size.width = 2
        }
        let panel = LinkPanel(self, target: target, editing: editing)
        linkPanel = panel
        panel.show(at: rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
    }

    private func hideLink() {
        pendingLink?.cancel()
        pendingLink = nil
        linkPanel?.popover.close()
        linkPanel = nil
    }

    open override func keyDown(with event: NSEvent) {
        guard presentsLinks else { super.keyDown(with: event); return }
        let dismiss = event.keyCode == 53 && linkPanel != nil
        hideLink()
        if dismiss { return }
        super.keyDown(with: event)
        guard (123...126).contains(event.keyCode), !hasMarkedText(), selectedRange().length == 0,
              let s = textStorage, InlineLink.run(InlineLink.label, at: selectedRange().location, in: s) != nil else { return }
        let anchor = selectedRange()
        pendingLink = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, let self, self.window?.firstResponder === self,
                  self.selectedRange() == anchor else { return }
            self.showLink(editing: false)
        }
    }

    open override func didChangeText() {
        if presentsLinks { hideLink() }
        super.didChangeText()
        refreshMarks()
    }

    open override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        defer {
            let now = selectedRange()
            if now.length == 0 { anchor = now.location } else if anchor != now.location, anchor != NSMaxRange(now) { anchor = nil }
            if !stillSelecting { refreshMarks() }
        }
        guard presentsLinks, ranges.count == 1, let s = textStorage, !hasMarkedText() else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            return
        }
        var r = ranges[0].rangeValue
        if r.length > 0, NSMaxRange(r) <= s.length, !stillSelecting {
            let start = r.location, end = NSMaxRange(r)
            if let gap = InlineLink.run(InlineLink.hidden, at: start, in: s), start > gap.location,
               end >= NSMaxRange(gap) {
                r = NSMakeRange(NSMaxRange(gap),end - NSMaxRange(gap))
            }
            if let gap = InlineLink.run(InlineLink.hidden, at: end, in: s), end > gap.location,
               r.location <= gap.location { r.length = gap.location - r.location }
        }
        if r.length == 0, let gap = InlineLink.run(InlineLink.hidden, at: r.location, in: s), r.location > gap.location {
            r.location = selectedRange().location > r.location ? gap.location : NSMaxRange(gap)
        }
        super.setSelectedRanges([NSValue(range: r)], affinity: affinity, stillSelecting: stillSelecting)
    }

    // AppKit can jump to the start of the line when the next glyph is null.
    private func crossLink(backward: Bool) -> Bool {
        let r = selectedRange()
        guard presentsLinks, !hasMarkedText(), r.length == 0, let s = textStorage else { return false }
        let i = backward ? r.location-1 : r.location
        guard i >= 0, i < s.length else { return false }
        let step: NSRange
        if clean, let mark = InlineLink.run(CleanMarkdown.delimiter, at: i, in: s), !revealed.contains(mark) {
            step = mark
        } else if let gap = InlineLink.run(InlineLink.hidden, at: i, in: s) {
            step = gap
        } else if s.attribute(InlineLink.label, at: i, effectiveRange: nil) != nil {
            step = (s.string as NSString).rangeOfComposedCharacterSequence(at: i)
        } else {
            return false
        }
        let next = NSMakeRange(backward ? step.location : NSMaxRange(step),0)
        setSelectedRange(next)
        scrollRangeToVisible(next)
        return true
    }

    open override func moveRight(_ sender: Any?) {
        if !crossLink(backward: false) { super.moveRight(sender) }
    }

    open override func moveLeft(_ sender: Any?) {
        if !crossLink(backward: true) { super.moveLeft(sender) }
    }

    // MARK: Selecting with ⇧

    /// The end of the selection that stays put, when known.
    private var anchor: Int?
    /// The last selection set here. AppKit doesn't know its anchor.
    private var extended: NSRange?

    /// AppKit selects from the start of the line when it meets a null glyph, so near hidden marks this extends the selection.
    private func extend(backward: Bool, word: Bool) -> Bool {
        guard presentsLinks, !hasMarkedText(), selectedRanges.count == 1 else { return false }
        let r = selectedRange(), fixed = anchor ?? (backward ? NSMaxRange(r) : r.location)
        let active = fixed == r.location ? NSMaxRange(r) : r.location
        let to = visibleEdge(from: active, backward: backward, word: word)
        guard r == extended || !hiddenRuns(touching: NSMakeRange(min(active, to), abs(active - to))).isEmpty else { return false }
        // With only hidden marks left between the ends, the selection is empty.
        let between = NSMakeRange(min(fixed, to), abs(fixed - to))
        let covered = hiddenRuns(touching: between).reduce(0) { $0 + NSIntersectionRange($1, between).length }
        select(from: fixed, to: covered == between.length ? fixed : to)
        return true
    }

    private func select(from fixed: Int, to: Int) {
        setSelectedRange(NSMakeRange(min(fixed, to), abs(fixed - to)))
        anchor = fixed
        extended = selectedRange()
        scrollRangeToVisible(NSMakeRange(to, 0))
    }

    /// ⇧↑ and ⇧↓ shrink a selection made by `extend`. AppKit would grow its other end.
    private func shrink(up: Bool, _ move: () -> Void) -> Bool {
        let r = selectedRange()
        guard r.length > 0, r == extended, let fixed = anchor, up == (fixed == r.location) else { return false }
        setSelectedRange(NSMakeRange(up ? NSMaxRange(r) : r.location, 0))
        move()
        select(from: fixed, to: selectedRange().location)
        return true
    }

    open override func moveRightAndModifySelection(_ sender: Any?) {
        if !extend(backward: false, word: false) { super.moveRightAndModifySelection(sender) }
    }

    open override func moveLeftAndModifySelection(_ sender: Any?) {
        if !extend(backward: true, word: false) { super.moveLeftAndModifySelection(sender) }
    }

    open override func moveWordRightAndModifySelection(_ sender: Any?) {
        if !extend(backward: false, word: true) { super.moveWordRightAndModifySelection(sender) }
    }

    open override func moveWordLeftAndModifySelection(_ sender: Any?) {
        if !extend(backward: true, word: true) { super.moveWordLeftAndModifySelection(sender) }
    }

    open override func moveUpAndModifySelection(_ sender: Any?) {
        if !shrink(up: true, { super.moveUp(sender) }) { super.moveUpAndModifySelection(sender) }
    }

    open override func moveDownAndModifySelection(_ sender: Any?) {
        if !shrink(up: false, { super.moveDown(sender) }) { super.moveDownAndModifySelection(sender) }
    }

    // MARK: Deleting

    private func erase(backward: Bool, word: Bool) -> Bool {
        guard presentsLinks, !hasMarkedText(), selectedRanges.count == 1 else { return false }
        let r = selectedRange(), p = r.location
        if r.length > 0 { return eraseVisible(r) }
        // The first ⌫ at a hidden pair only reveals it.
        if !word, clean, let s = textStorage, let mark = InlineLink.run(CleanMarkdown.delimiter, at: backward ? p - 1 : p, in: s), !revealed.contains(mark) {
            return crossLink(backward: backward)
        }
        let to = visibleEdge(from: p, backward: backward, word: word)
        return eraseVisible(NSMakeRange(min(p, to), abs(p - to)))
    }

    open override func deleteBackward(_ sender: Any?) {
        if !erase(backward: true, word: false) { super.deleteBackward(sender) }
    }

    open override func deleteForward(_ sender: Any?) {
        if !erase(backward: false, word: false) { super.deleteForward(sender) }
    }

    open override func deleteWordBackward(_ sender: Any?) {
        if !erase(backward: true, word: true) { super.deleteWordBackward(sender) }
    }

    open override func deleteWordForward(_ sender: Any?) {
        if !erase(backward: false, word: true) { super.deleteWordForward(sender) }
    }

    open override func delete(_ sender: Any?) {
        if selectedRange().length == 0 || !erase(backward: true, word: false) { super.delete(sender) }
    }

    /// The characters of the line on screen that holds character `i`.
    private func screenLine(at i: Int) -> NSRange? {
        guard let lm = layoutManager, i >= 0, i < (string as NSString).length else { return nil }
        var line = NSRange()
        lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: i), effectiveRange: &line)
        return lm.characterRange(forGlyphRange: line, actualGlyphRange: nil)
    }

    /// The caret, where deleting to the end of a line has to mind hidden marks.
    private var eraser: Int? { presentsLinks ? caret : nil }

    open override func deleteToBeginningOfLine(_ sender: Any?) {
        // At the start of a line, the character before belongs to the line above.
        if let p = eraser, p > 0, (string as NSString).character(at: p - 1) != 10, let line = screenLine(at: p - 1),
           eraseVisible(NSMakeRange(line.location, p - line.location)) { return }
        super.deleteToBeginningOfLine(sender)
    }

    open override func deleteToEndOfLine(_ sender: Any?) {
        if let p = eraser, let line = screenLine(at: p), eraseVisible(NSMakeRange(p, min(NSMaxRange(line), paragraphEnd(p)) - p)) { return }
        super.deleteToEndOfLine(sender)
    }

    open override func deleteToEndOfParagraph(_ sender: Any?) {
        if let p = eraser, eraseVisible(NSMakeRange(p, paragraphEnd(p) - p)) { return }
        super.deleteToEndOfParagraph(sender)
    }

    /// The end of the paragraph holding `i`, before its line break.
    private func paragraphEnd(_ i: Int) -> Int {
        var end = 0
        (string as NSString).getParagraphStart(nil, end: nil, contentsEnd: &end, for: NSMakeRange(i, 0))
        return max(i, end)
    }

    // MARK: Replacing a selection

    /// Deletes a selection that crosses a hidden mark, so what replaces it can't take half a pair along.
    private func clearSelection() {
        let r = selectedRange()
        guard presentsLinks, r.length > 0, !hasMarkedText(), selectedRanges.count == 1,
              hiddenRuns(touching: r).contains(where: { NSIntersectionRange($0, r).length > 0 }) else { return }
        _ = eraseVisible(r)
    }

    /// Before a paste, and only when there is text to paste.
    func clearSelection(for pasteboard: NSPasteboard) {
        if isEditable, pasteboard.string(forType: .string) != nil { clearSelection() }
    }

    /// At either edge of a link's words, a line break goes outside the link. Within them it would end the link.
    private func leaveLink() {
        guard presentsLinks, let p = caret, let s = textStorage else { return }
        if let close = InlineLink.run(InlineLink.hidden, at: p, in: s), close.length > 1 {
            setSelectedRange(NSMakeRange(NSMaxRange(close), 0))
        } else if let open = InlineLink.run(InlineLink.hidden, at: p - 1, in: s), open.length == 1 {
            setSelectedRange(NSMakeRange(open.location, 0))
        }
    }

    open override func insertText(_ string: Any, replacementRange: NSRange) {
        // Tab names the selection as its range.
        let selection = selectedRange(), replaces = replacementRange.location == NSNotFound || (selection.length > 0 && replacementRange == selection)
        if replaces { clearSelection() }
        super.insertText(string, replacementRange: replaces ? NSMakeRange(NSNotFound, 0) : replacementRange)
    }

    open override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if replacementRange.location == NSNotFound { clearSelection() }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    open override func paste(_ sender: Any?) {
        clearSelection(for: .general)
        super.paste(sender)
    }

    open override func pasteAsPlainText(_ sender: Any?) {
        clearSelection(for: .general)
        super.pasteAsPlainText(sender)
    }

    open override func mouseDown(with event: NSEvent) {
        // The text can come from anyone, so its links never open files or apps.
        if event.modifierFlags.contains(.command), let url = url(at: event), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
        } else {
            if presentsLinks { hideLink() }
            super.mouseDown(with: event)
            // After a drag, ⇧ and an arrow grow the selection on the arrow's side, as in AppKit.
            if selectedRange().length > 0 { anchor = nil }
            guard presentsLinks, event.clickCount == 1, selectedRange().length == 0,
                  url(at: event) != nil, let lm = layoutManager, let tc = textContainer else { return }
            let pt = convert(event.locationInWindow, from: nil)
            let g = lm.glyphIndex(for: NSPoint(x: pt.x-textContainerOrigin.x, y: pt.y-textContainerOrigin.y), in: tc)
            showLink(editing: false, at: lm.characterIndexForGlyph(at: g))
        }
    }
}
