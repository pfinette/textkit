import AppKit

private final class LinkFieldCell: NSTextFieldCell {
    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(textObj)

        // Leave room for the last glyph when the field scrolls to the end.
        (editor as? NSTextView)?.textContainerInset = NSSize(width: 6, height: 0)
        return editor
    }
}

@MainActor final class LinkPanel: NSViewController, NSTextFieldDelegate {
    let popover = NSPopover()
    weak var host: MarkdownTextView?
    let target: InlineLink.Target
    let address = NSTextField()
    let titleField = NSTextField()
    let message = NSTextField(labelWithString: "")
    let editing: Bool

    init(_ host: MarkdownTextView, target: InlineLink.Target, editing: Bool) {
        self.host = host
        self.target = target
        self.editing = editing
        super.init(nibName: nil, bundle: nil)
        popover.behavior = .transient
        popover.animates = false
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(at rect: NSRect) {
        guard let host else { return }
        popover.contentViewController = self
        popover.show(relativeTo: rect, of: host, preferredEdge: .maxY)
        if editing { focus() }
    }

    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        let content = NSView()
        content.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
        titleField.cell = LinkFieldCell(textCell: "")
        address.cell = LinkFieldCell(textCell: "")
        titleField.stringValue = target.title
        address.stringValue = target.url
        address.placeholderString = "https://example.com"
        titleField.placeholderString = "Link text"
        for field in [titleField,address] {
            field.font = NSFont(name: "Akkurat-Regular", size: 14) ?? .systemFont(ofSize: 14)
            field.isEditable = true
            field.isBordered = false
            field.drawsBackground = false
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.focusRingType = .none
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.delegate = self
            field.target = self
            field.action = #selector(save)
        }
        if target.address == nil { stack.addArrangedSubview(titleField) }
        stack.addArrangedSubview(address)
        for field in [titleField, address] where field.superview != nil {
            field.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        address.isEditable = editing
        address.isSelectable = editing
        if !editing { address.lineBreakMode = .byTruncatingMiddle }
        address.toolTip = target.url
        address.setAccessibilityLabel("Link address")
        titleField.setAccessibilityLabel("Link text")
        message.font = .systemFont(ofSize: 12)
        message.isHidden = true
        stack.addArrangedSubview(message)
        let row = NSStackView()
        row.spacing = 20
        let actions: [(String,Selector)] = editing ?
            [("Save",#selector(save)), ("Cancel",#selector(dismissLink))] :
            [("Open",#selector(openLink)),("Copy",#selector(copyLink)),("Edit",#selector(editLink)),("Unlink",#selector(unlink))]
        for (name,action) in actions {
            let b = NSButton(title: name, target: self, action: action)
            b.isBordered = false
            b.font = NSFont(name: "Akkurat-Regular", size: 13) ?? .systemFont(ofSize: 13)
            b.refusesFirstResponder = true
            if name == "Cancel" { b.keyEquivalent = "\u{1b}" }
            row.addArrangedSubview(b)
        }
        stack.addArrangedSubview(row)
        content.frame.size = NSSize(width: 332, height: stack.fittingSize.height + 26)
        view = content
        preferredContentSize = content.frame.size
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismissLink()
            return true
        }
        if control === titleField && commandSelector == #selector(NSResponder.insertNewline(_:)) {
            address.selectText(nil)
            return true
        }
        return false
    }

    private func focus() {
        view.window?.makeKey()
        (target.title.isEmpty ? titleField : address).selectText(nil)
    }

    @objc func editLink() {
        let index = target.words.location
        dismissLink()
        host?.showLink(editing: true, at: index)
    }

    @objc func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(target.url, forType: .string)
        dismissLink()
    }

    @objc func openLink() {
        guard let url = InlineLink.address(target.url) else { return }
        dismissLink()
        NSWorkspace.shared.open(url)
    }

    @objc func save() {
        if !titleField.stringValue.isEmpty && address.stringValue.isEmpty {
            address.selectText(nil)
            return
        }
        commit(address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @objc func unlink() { commit(nil) }

    private func commit(_ url: String?) {
        guard let host, let edit = target.replacement(in: host.string, title: titleField.stringValue, url: url) else {
            message.stringValue = "Check the text and use http, https or mailto."
            message.isHidden = false
            popover.contentSize = NSSize(width: view.bounds.width, height: view.fittingSize.height)
            return
        }
        dismissLink()
        host.apply(edit, named: url == nil ? "Unlink" : "Edit Link")
    }

    @objc func dismissLink() {
        popover.close()
        host?.window?.makeFirstResponder(host)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if host?.linkPanel === self { host?.linkPanel = nil }
        popover.contentViewController = nil
    }
}
