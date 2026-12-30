import AppKit

extension NSColor {
    /// The blue every app's cursor has. Text fields set it with `.tint(Color(.caret))`.
    public static let caret = NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x74 / 255, green: 0xC5 / 255, blue: 0xEA / 255, alpha: 1)
            : NSColor(srgbRed: 0x2B / 255, green: 0x9B / 255, blue: 0xD3 / 255, alpha: 1)
    }
}

extension NSAttributedString.Key {
    /// The URL a click on this text opens. Set by the styler, never saved.
    public static let linkURL = NSAttributedString.Key("linkURL")
}

/// A plain-text NSTextView on TextKit 1, so spelling, dictation, Services, emoji and undo are the system's.
/// The caret fits the letters instead of the line.
open class PlainTextView: NSTextView {
    /// The font of body text, which sizes the caret where there are no letters.
    public var bodyFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    /// Called before AppKit sees a key. Return true to swallow it.
    public var keyHandler: ((NSEvent) -> Bool)?

    /// `scrolls` is for a view that fills a scroll view. Otherwise the view is as tall as its container makes it, see `fittingHeight`.
    public func setUp(font: NSFont, scrolls: Bool) {
        isRichText = false
        allowsUndo = true
        drawsBackground = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isContinuousSpellCheckingEnabled = true
        isHorizontallyResizable = false
        isVerticallyResizable = scrolls
        textContainer?.widthTracksTextView = !scrolls
        if scrolls {
            autoresizingMask = [.width]
            maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        } else {
            textContainerInset = .zero
            textContainer?.lineFragmentPadding = 0
            textContainer?.size.height = .greatestFiniteMagnitude
        }
        insertionPointColor = .caret
        self.font = font
        bodyFont = font
    }

    /// Height of the text set to `width`. SwiftUI asks about widths it doesn't use, so the layout goes back to the view's own.
    public func fittingHeight(width: CGFloat) -> CGFloat {
        guard let lm = layoutManager, let tc = textContainer else { return 0 }
        let own = tc.size
        // A new size lays out the whole text again, so keep it when the width is the view's own.
        let resizes = own.width != width || own.height < 1e6
        if resizes { tc.size = NSSize(width: width, height: .greatestFiniteMagnitude) }
        defer { if resizes { tc.size = own } }
        lm.ensureLayout(for: tc)
        return ceil(lm.usedRect(for: tc).height) + textContainerInset.height * 2
    }

    open override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    /// The link under the pointer, if the pointer sits on the glyph itself and not past a line end.
    public func url(at event: NSEvent) -> URL? {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { return nil }
        let p = convert(event.locationInWindow, from: nil), o = textContainerOrigin
        let pt = NSPoint(x: p.x - o.x, y: p.y - o.y)
        let glyph = lm.glyphIndex(for: pt, in: tc)
        guard lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc).contains(pt) else { return nil }
        return ts.attribute(.linkURL, at: lm.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }

    // MARK: Caret

    /// AppKit makes the caret as tall as the line, with the space below it. This fits it to the letters each time AppKit moves it.
    open override func didAddSubview(_ view: NSView) {
        super.didAddSubview(view)
        guard let bar = view as? NSTextInsertionIndicator else { return }
        bar.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(caretMoved(_:)), name: NSView.frameDidChangeNotification, object: bar)
        fitCaret(bar)
    }

    open override func willRemoveSubview(_ view: NSView) {
        if view is NSTextInsertionIndicator { NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: view) }
        super.willRemoveSubview(view)
    }

    @objc private func caretMoved(_ n: Notification) {
        if let bar = n.object as? NSTextInsertionIndicator { fitCaret(bar) }
    }

    private func fitCaret(_ bar: NSTextInsertionIndicator) {
        guard bar.frame.height > 0, let (top, height) = caretSpan(at: selectedRange().location) else { return }
        var f = bar.frame
        f.origin.y = top
        f.size.height = height
        // Setting the frame calls back here, and the second time nothing differs.
        if abs(f.minY - bar.frame.minY) > 0.01 || abs(f.height - bar.frame.height) > 0.01 { bar.frame = f }
    }

    /// The caret's top and height at character `i`, from just above the capitals to just below the baseline.
    public func caretSpan(at i: Int) -> (top: CGFloat, height: CGFloat)? {
        guard let lm = layoutManager, let ts = textStorage else { return nil }
        let s = ts.string as NSString
        var font = bodyFont, baseline: CGFloat
        if i >= s.length, s.length == 0 || lm.extraLineFragmentRect.height > 0 {
            // The empty last line has no letters to ask.
            baseline = lm.extraLineFragmentRect.minY + lm.defaultBaselineOffset(for: font)
        } else {
            let line = s.lineRange(for: NSRange(location: min(i, s.length), length: 0))
            let near = [i, i - 1].filter { NSLocationInRange($0, line) }
            let fonts = near.compactMap { ts.attribute(.font, at: $0, effectiveRange: nil) as? NSFont }
            // In small type, such as code, and next to emoji, the caret keeps the size it has in the words around it.
            for f in fonts where f.capHeight > font.capHeight && !CTFontGetSymbolicTraits(f).contains(.traitColorGlyphs) { font = f }
            guard let at = near.first else { return nil }
            let g = lm.glyphIndexForCharacter(at: at)
            // A blank line reports its baseline too low.
            let blank = s.substring(with: line).allSatisfy(\.isNewline)
            baseline = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY + (blank ? lm.defaultBaselineOffset(for: font) : lm.location(forGlyphAt: g).y)
        }
        baseline += textContainerOrigin.y
        let top = (baseline - font.capHeight * 1.3).rounded()
        return (top, (baseline + font.capHeight * 0.35).rounded() - top)
    }
}

/// A scroll bar without the system's white track.
public final class QuietScroller: NSScroller {
    public override class var isCompatibleWithOverlayScrollers: Bool { true }
    public override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}

extension NSScrollView {
    /// A clear scroll view around `view`, with the quiet scroll bar.
    public convenience init(around view: NSView) {
        self.init()
        drawsBackground = false
        verticalScroller = QuietScroller()
        verticalScroller?.alphaValue = 0.5
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = view
    }
}
