import AppKit

/// Moving and deleting by what is on screen, where AppKit would stumble over hidden marks.
extension MarkdownTextView {
    /// The hidden link part or hidden delimiter holding character `i`.
    func hiddenRun(at i: Int) -> NSRange? {
        guard let s = textStorage else { return nil }
        if let run = InlineLink.run(InlineLink.hidden, at: i, in: s) { return run }
        guard clean, let run = InlineLink.run(CleanMarkdown.delimiter, at: i, in: s), !revealed.contains(run) else { return nil }
        return run
    }

    /// The hidden runs that overlap or touch `r`.
    func hiddenRuns(touching r: NSRange) -> [NSRange] {
        var runs: [NSRange] = [], i = max(0, r.location - 1)
        while i <= NSMaxRange(r), i < (textStorage?.length ?? 0) {
            if let run = hiddenRun(at: i) {
                runs.append(run)
                i = NSMaxRange(run)
            } else { i += 1 }
        }
        return runs
    }

    /// The marks on both sides of the span that `run` opens or closes.
    private func pair(of run: NSRange) -> (open: NSRange, close: NSRange)? {
        guard let s = textStorage else { return nil }
        if let side = s.attribute(InlineLink.hidden, at: run.location, effectiveRange: nil) as? Int {
            guard let words = InlineLink.run(InlineLink.label, at: side == 1 ? NSMaxRange(run) : run.location - 1, in: s),
                  let open = InlineLink.run(InlineLink.hidden, at: words.location - 1, in: s),
                  let close = InlineLink.run(InlineLink.hidden, at: NSMaxRange(words), in: s) else { return nil }
            return (open, close)
        }
        guard let span = s.attribute(CleanMarkdown.delimiter, at: run.location, effectiveRange: nil) as? Int else { return nil }
        let start = span > 0 ? run.location : NSMaxRange(run) + span
        return (NSMakeRange(start, run.length), NSMakeRange(start + abs(span) - run.length, run.length))
    }

    /// Where one character or word on screen ends, going from `p`.
    func visibleEdge(from p: Int, backward: Bool, word: Bool) -> Int {
        guard let s = textStorage else { return p }
        let ns = s.string as NSString
        var area = ns.lineRange(for: NSMakeRange(p, 0))
        while true {
            var units: [unichar] = [], map: [Int] = [], i = area.location
            while i < NSMaxRange(area) {
                if let run = hiddenRun(at: i) { i = NSMaxRange(run); continue }
                units.append(ns.character(at: i))
                map.append(i)
                i += 1
            }
            let text = NSString(characters: units, length: units.count)
            let at = map.firstIndex { $0 >= p } ?? map.count
            let edge: Int
            if backward {
                edge = at == 0 ? 0 : word ? NSAttributedString(string: text as String).nextWord(from: at, forward: false)
                    : text.rangeOfComposedCharacterSequence(at: at - 1).location
            } else {
                edge = at == map.count ? at : word ? Self.wordEnd(in: text, from: at) : NSMaxRange(text.rangeOfComposedCharacterSequence(at: at))
            }
            // The word may lie on another line.
            if backward, edge == 0, area.location > 0 {
                area = NSUnionRange(area, ns.lineRange(for: NSMakeRange(area.location - 1, 0)))
            } else if !backward, edge == map.count, NSMaxRange(area) < ns.length {
                area = NSUnionRange(area, ns.lineRange(for: NSMakeRange(NSMaxRange(area), 0)))
            } else if edge == at {
                return p
            } else {
                return backward ? map[edge] : map[edge - 1] + 1
            }
        }
    }

    private static func wordEnd(in text: NSString, from p: Int) -> Int {
        let s = NSAttributedString(string: text as String)
        var i = p
        while i < text.length {
            let r = s.doubleClick(at: i)
            i = max(i + 1, NSMaxRange(r))
            if text.substring(with: r).rangeOfCharacter(from: .alphanumerics) != nil { break }
        }
        return i
    }

    /// Deletes the visible text in `r`. A hidden mark goes only with its partner, and a span left without words loses both.
    /// False when no hidden mark is involved, so AppKit can do it.
    func eraseVisible(_ r: NSRange) -> Bool {
        guard r.length > 0, let s = textStorage else { return false }
        func holds(_ outer: NSRange, _ inner: NSRange) -> Bool { NSIntersectionRange(outer, inner).length == inner.length }
        var range = r, grew = true
        while grew {
            grew = false
            for run in hiddenRuns(touching: range) {
                guard let (open, close) = pair(of: run), !holds(range, open) || !holds(range, close) else { continue }
                let words = NSMakeRange(NSMaxRange(open), close.location - NSMaxRange(open))
                if holds(range, words) {
                    range = NSUnionRange(range, NSUnionRange(open, close))
                    grew = true
                }
            }
        }
        var pieces: [NSRange] = [], from = range.location, caret = range.location, kept = 0
        for run in hiddenRuns(touching: range) {
            let part = NSIntersectionRange(run, range)
            guard part.length > 0, let (open, close) = pair(of: run), !holds(range, open) || !holds(range, close) else { continue }
            if part.location > from { pieces.append(NSMakeRange(from, part.location - from)) }
            from = NSMaxRange(part)
            // Go inside a span whose start is kept, but never past the end of another.
            if run == open, caret == range.location + kept { caret += part.length }
            kept += part.length
        }
        if NSMaxRange(range) > from { pieces.append(NSMakeRange(from, NSMaxRange(range) - from)) }
        if pieces == [r] { return false }
        guard !pieces.isEmpty else { return true }

        breakUndoCoalescing()
        guard shouldChangeText(inRanges: pieces.map { NSValue(range: $0) }, replacementStrings: pieces.map { _ in "" }) else { return true }
        s.beginEditing()
        for piece in pieces.reversed() { s.replaceCharacters(in: piece, with: "") }
        s.endEditing()
        didChangeText()
        undoManager?.setActionName("Delete")
        setSelectedRange(NSMakeRange(caret, 0))
        scrollRangeToVisible(selectedRange())
        return true
    }
}
