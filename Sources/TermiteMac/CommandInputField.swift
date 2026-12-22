import AppKit
import SwiftUI

// MARK: - Transparent Subpixel-Aligned Ghost Text Overlay

private final class GhostTextOverlayView: NSView {
    var ghostText: String = "" {
        didSet {
            if oldValue != ghostText {
                needsDisplay = true
            }
        }
    }

    var ghostFont: NSFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular) {
        didSet {
            if oldValue != ghostFont {
                needsDisplay = true
            }
        }
    }

    var drawOrigin: NSPoint = .zero {
        didSet {
            if oldValue != drawOrigin {
                needsDisplay = true
            }
        }
    }

    var isGhostVisible: Bool = false {
        didSet {
            if oldValue != isGhostVisible {
                needsDisplay = true
            }
        }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isGhostVisible, !ghostText.isEmpty else { return }

        let maxWidth = bounds.width - drawOrigin.x
        guard maxWidth > 4 else { return }

        let clipRect = NSRect(x: drawOrigin.x, y: 0, width: maxWidth, height: bounds.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: clipRect).addClip()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: ghostFont,
            .foregroundColor: NSColor.placeholderTextColor
        ]
        (ghostText as NSString).draw(at: drawOrigin, withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Container Hosting NSTextField + Inline Ghost Overlay

final class CommandInputContainerView: NSView {
    let textField = NSTextField()
    private let ghostOverlay = GhostTextOverlayView()

    var ghostSuffix: String = "" {
        didSet {
            updateGhostOverlay()
        }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupViews()
    }

    private func setupViews() {
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.alignment = .left
        textField.baseWritingDirection = .leftToRight
        textField.lineBreakMode = .byClipping
        textField.usesSingleLineMode = true
        textField.cell?.isScrollable = true
        textField.cell?.wraps = false

        addSubview(textField)
        addSubview(ghostOverlay)
    }

    override func layout() {
        super.layout()
        textField.frame = bounds
        ghostOverlay.frame = bounds
        updateGhostOverlay()
    }

    func updateGhostOverlay() {
        let font = textField.font ?? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        ghostOverlay.ghostFont = font

        let currentText: String
        if let editor = textField.currentEditor() as? NSTextView {
            currentText = editor.string
        } else {
            currentText = textField.stringValue
        }

        guard !ghostSuffix.isEmpty, !currentText.isEmpty else {
            ghostOverlay.isGhostVisible = false
            ghostOverlay.ghostText = ""
            return
        }

        if let editor = textField.currentEditor() as? NSTextView {
            let nsLen = (currentText as NSString).length
            // Only show inline ghost when caret is at the very end with no selection
            guard editor.selectedRange.location == nsLen, editor.selectedRange.length == 0 else {
                ghostOverlay.isGhostVisible = false
                return
            }

            // Hide ghost if user has scrolled horizontally inside the field
            if let clip = editor.enclosingScrollView?.contentView, clip.bounds.origin.x > 0.5 {
                ghostOverlay.isGhostVisible = false
                return
            }

            if let lm = editor.layoutManager, let tc = editor.textContainer {
                lm.ensureLayout(for: tc)
                let charRange = NSRange(location: 0, length: nsLen)
                let glyphRange = lm.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
                let rectInContainer = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
                let rectInEditor = rectInContainer.offsetBy(
                    dx: editor.textContainerOrigin.x,
                    dy: editor.textContainerOrigin.y
                )
                let rectInSelf = convert(rectInEditor, from: editor)

                guard rectInSelf.maxX < bounds.width - 4 else {
                    ghostOverlay.isGhostVisible = false
                    return
                }

                ghostOverlay.ghostText = ghostSuffix
                ghostOverlay.drawOrigin = NSPoint(x: rectInSelf.maxX, y: rectInSelf.minY)
                ghostOverlay.isGhostVisible = true
                return
            }
        }

        // Fallback when field is not actively editing
        let titleRect = textField.cell?.titleRect(forBounds: textField.bounds) ?? textField.bounds
        let typedSize = (currentText as NSString).size(withAttributes: [.font: font])
        let startX = titleRect.origin.x + typedSize.width + 2
        guard startX < bounds.width - 4 else {
            ghostOverlay.isGhostVisible = false
            return
        }
        ghostOverlay.ghostText = ghostSuffix
        ghostOverlay.drawOrigin = NSPoint(x: startX, y: titleRect.origin.y)
        ghostOverlay.isGhostVisible = true
    }
}

// MARK: - Native AppKit Command Input Field with Inline Autocomplete

/// Custom AppKit `NSTextField` tailored for classic Termite-style bottom command entry:
/// - Inline dimmed ghost-text suggestions learned from previously sent commands and words.
/// - `Tab` or `Right Arrow (→)` at end of line accepts the inline suggestion.
/// - `Return` ALWAYS sends only what you actually typed (never forces an unwanted completion).
/// - `Up Arrow` / `Down Arrow` cycle `CommandHistory` cleanly with the caret placed at the end.
/// - `Escape` clears the current input.
@MainActor
struct CommandInputField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var ghostSuffix: String = ""
    var isMonospaced: Bool = true
    var onSubmit: () -> Void
    var onAcceptSuggestion: () -> Void
    var onHistoryUp: () -> Void
    var onHistoryDown: () -> Void
    var onEscape: () -> Void
    var onUserEdit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> CommandInputContainerView {
        let container = CommandInputContainerView()
        let field = container.textField
        field.delegate = context.coordinator
        field.placeholderString = placeholder
        field.font = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : NSFont.systemFont(ofSize: 12.5)
        field.stringValue = text
        container.ghostSuffix = ghostSuffix
        context.coordinator.container = container
        return container
    }

    func updateNSView(_ nsView: CommandInputContainerView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.container = nsView

        let field = nsView.textField
        field.placeholderString = placeholder

        let expectedFont = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : NSFont.systemFont(ofSize: 12.5)
        if field.font != expectedFont {
            field.font = expectedFont
        }

        if field.stringValue != text {
            field.stringValue = text
            if let editor = field.currentEditor() as? NSTextView {
                editor.string = text
                let end = (text as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
                if text.isEmpty {
                    editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
                    if let clip = editor.enclosingScrollView?.contentView {
                        clip.scroll(to: .zero)
                    }
                }
            }
        }

        nsView.ghostSuffix = ghostSuffix
        nsView.updateGhostOverlay()
    }

    static func dismantleNSView(_ nsView: CommandInputContainerView, coordinator: Coordinator) {
        coordinator.stopObservingSelection()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandInputField
        weak var container: CommandInputContainerView?
        private weak var observedEditor: NSTextView?

        init(_ parent: CommandInputField) {
            self.parent = parent
        }

        func stopObservingSelection() {
            NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
            observedEditor = nil
        }

        private func observeEditorIfNeeded(_ editor: NSTextView) {
            guard observedEditor !== editor else { return }
            stopObservingSelection()
            observedEditor = editor
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleSelectionChanged(_:)),
                name: NSTextView.didChangeSelectionNotification,
                object: editor
            )
        }

        @objc private func handleSelectionChanged(_ notification: Notification) {
            container?.updateGhostOverlay()
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField,
               let editor = field.currentEditor() as? NSTextView {
                observeEditorIfNeeded(editor)
            }
            container?.updateGhostOverlay()
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            stopObservingSelection()
            container?.updateGhostOverlay()
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if let editor = field.currentEditor() as? NSTextView {
                observeEditorIfNeeded(editor)
            }
            let updated = field.stringValue
            if parent.text != updated {
                parent.text = updated
            }
            parent.onUserEdit()
            container?.updateGhostOverlay()
        }

        private func applyAcceptedText(_ updated: String, field: NSTextField?, textView: NSTextView) {
            field?.stringValue = updated
            textView.string = updated
            let end = (updated as NSString).length
            textView.selectedRange = NSRange(location: end, length: 0)
            container?.ghostSuffix = ""
            container?.updateGhostOverlay()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            observeEditorIfNeeded(textView)

            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                guard !parent.ghostSuffix.isEmpty else { return false }
                parent.onAcceptSuggestion()
                applyAcceptedText(parent.text, field: control as? NSTextField, textView: textView)
                return true

            case #selector(NSResponder.moveRight(_:)):
                let nsLen = (textView.string as NSString).length
                if !parent.ghostSuffix.isEmpty,
                   textView.selectedRange.location == nsLen,
                   textView.selectedRange.length == 0 {
                    parent.onAcceptSuggestion()
                    applyAcceptedText(parent.text, field: control as? NSTextField, textView: textView)
                    return true
                }
                return false

            case #selector(NSResponder.insertNewline(_:)):
                // Enter ALWAYS sends only what the user actually typed — never forces autocomplete
                parent.onSubmit()
                if let field = control as? NSTextField {
                    let updated = parent.text
                    field.stringValue = updated
                    textView.string = updated
                    let end = (updated as NSString).length
                    textView.selectedRange = NSRange(location: end, length: 0)
                    textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
                    if let clip = textView.enclosingScrollView?.contentView {
                        clip.scroll(to: .zero)
                    }
                }
                container?.updateGhostOverlay()
                return true

            case #selector(NSResponder.moveUp(_:)):
                parent.onHistoryUp()
                if let field = control as? NSTextField {
                    field.stringValue = parent.text
                    textView.string = parent.text
                    let end = (parent.text as NSString).length
                    textView.selectedRange = NSRange(location: end, length: 0)
                }
                container?.updateGhostOverlay()
                return true

            case #selector(NSResponder.moveDown(_:)):
                parent.onHistoryDown()
                if let field = control as? NSTextField {
                    field.stringValue = parent.text
                    textView.string = parent.text
                    let end = (parent.text as NSString).length
                    textView.selectedRange = NSRange(location: end, length: 0)
                }
                container?.updateGhostOverlay()
                return true

            case #selector(NSResponder.cancelOperation(_:)):
                parent.text = ""
                parent.onEscape()
                if let field = control as? NSTextField {
                    field.stringValue = ""
                    textView.string = ""
                    textView.selectedRange = NSRange(location: 0, length: 0)
                }
                container?.ghostSuffix = ""
                container?.updateGhostOverlay()
                return true

            default:
                return false
            }
        }
    }
}
