import AppKit
import SwiftUI

// MARK: - Native AppKit Command Input Field

/// Custom AppKit `NSTextField` tailored for classic Termite-style bottom command entry:
/// - `Return` sends immediately while keeping keyboard focus in the field.
/// - `Up Arrow` / `Down Arrow` cycle `CommandHistory` cleanly with the caret placed at the end.
/// - `Escape` clears the current input.
@MainActor
struct CommandInputField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isMonospaced: Bool = true
    var onSubmit: () -> Void
    var onHistoryUp: () -> Void
    var onHistoryDown: () -> Void
    var onEscape: () -> Void
    var onUserEdit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .left
        field.baseWritingDirection = .leftToRight
        field.lineBreakMode = .byClipping
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderString = placeholder
        field.font = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : NSFont.systemFont(ofSize: 12.5)
        field.stringValue = text
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.placeholderString = placeholder

        let expectedFont = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : NSFont.systemFont(ofSize: 12.5)
        if nsView.font != expectedFont {
            nsView.font = expectedFont
        }

        if nsView.stringValue != text {
            nsView.stringValue = text
            if let editor = nsView.currentEditor() as? NSTextView {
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
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandInputField

        init(_ parent: CommandInputField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let updated = field.stringValue
            if parent.text != updated {
                parent.text = updated
            }
            parent.onUserEdit()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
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
                return true

            case #selector(NSResponder.moveUp(_:)):
                parent.onHistoryUp()
                if let field = control as? NSTextField {
                    field.stringValue = parent.text
                    let end = (parent.text as NSString).length
                    textView.selectedRange = NSRange(location: end, length: 0)
                }
                return true

            case #selector(NSResponder.moveDown(_:)):
                parent.onHistoryDown()
                if let field = control as? NSTextField {
                    field.stringValue = parent.text
                    let end = (parent.text as NSString).length
                    textView.selectedRange = NSRange(location: end, length: 0)
                }
                return true

            case #selector(NSResponder.cancelOperation(_:)):
                parent.text = ""
                parent.onEscape()
                if let field = control as? NSTextField {
                    field.stringValue = ""
                }
                return true

            default:
                return false
            }
        }
    }
}
