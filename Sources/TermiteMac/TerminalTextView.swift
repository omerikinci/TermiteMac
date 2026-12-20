import AppKit
import SwiftUI
import TermiteMacCore

// MARK: - Terminal Color Palette

private struct TerminalPalette {
    let background: NSColor
    let rxText: NSColor
    let txText: NSColor
    let systemText: NSColor
    let timestampText: NSColor
    let searchBackground: NSColor
    let searchForeground: NSColor
    let activeSearchBackground: NSColor
    let activeSearchForeground: NSColor
    let isDark: Bool

    static func resolve(theme: TerminalTheme, appearance: NSAppearance?) -> TerminalPalette {
        switch theme {
        case .classicTermite:
            return .classicLight
        case .darkTerminal:
            return .modernDark
        case .system:
            let match = appearance?.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? .modernDark : .classicLight
        }
    }

    static let classicLight = TerminalPalette(
        background: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        rxText: NSColor(srgbRed: 0.043, green: 0.365, blue: 0.231, alpha: 1.0),       // #0B5D3B crisp forest/emerald
        txText: NSColor(srgbRed: 0.0, green: 0.322, blue: 0.800, alpha: 1.0),         // #0052CC classic Termite blue
        systemText: NSColor(srgbRed: 0.420, green: 0.459, blue: 0.518, alpha: 1.0),   // #6B7584 muted slate
        timestampText: NSColor(srgbRed: 0.576, green: 0.624, blue: 0.686, alpha: 1.0),// #939FAF subtle dim gray
        searchBackground: NSColor(srgbRed: 0.996, green: 0.890, blue: 0.345, alpha: 0.72),
        searchForeground: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1.0),
        activeSearchBackground: NSColor(srgbRed: 0.961, green: 0.455, blue: 0.086, alpha: 1.0),
        activeSearchForeground: NSColor.white,
        isDark: false
    )

    static let modernDark = TerminalPalette(
        background: NSColor(srgbRed: 0.071, green: 0.082, blue: 0.110, alpha: 1.0),   // #12151C
        rxText: NSColor(srgbRed: 0.659, green: 0.855, blue: 0.620, alpha: 1.0),       // #A8DA9E crisp mint green
        txText: NSColor(srgbRed: 0.380, green: 0.686, blue: 0.937, alpha: 1.0),       // #61AFEF soft sky blue
        systemText: NSColor(srgbRed: 0.510, green: 0.561, blue: 0.635, alpha: 1.0),   // #828FA2 muted slate
        timestampText: NSColor(srgbRed: 0.384, green: 0.431, blue: 0.502, alpha: 1.0),// #626E80 subtle gray
        searchBackground: NSColor(srgbRed: 0.960, green: 0.769, blue: 0.188, alpha: 0.34),
        searchForeground: NSColor(srgbRed: 1.0, green: 0.965, blue: 0.820, alpha: 1.0),
        activeSearchBackground: NSColor(srgbRed: 0.961, green: 0.486, blue: 0.125, alpha: 1.0),
        activeSearchForeground: NSColor.white,
        isDark: true
    )

    func ruleColors(for tag: HighlightColorTag) -> (foreground: NSColor, background: NSColor) {
        if isDark {
            switch tag {
            case .red:
                return (
                    NSColor(srgbRed: 0.996, green: 0.471, blue: 0.471, alpha: 1.0),
                    NSColor(srgbRed: 0.937, green: 0.267, blue: 0.267, alpha: 0.22)
                )
            case .orange:
                return (
                    NSColor(srgbRed: 0.996, green: 0.690, blue: 0.325, alpha: 1.0),
                    NSColor(srgbRed: 0.976, green: 0.451, blue: 0.086, alpha: 0.22)
                )
            case .yellow:
                return (
                    NSColor(srgbRed: 0.992, green: 0.878, blue: 0.278, alpha: 1.0),
                    NSColor(srgbRed: 0.918, green: 0.702, blue: 0.031, alpha: 0.22)
                )
            case .green:
                return (
                    NSColor(srgbRed: 0.431, green: 0.906, blue: 0.592, alpha: 1.0),
                    NSColor(srgbRed: 0.133, green: 0.773, blue: 0.369, alpha: 0.20)
                )
            case .cyan:
                return (
                    NSColor(srgbRed: 0.404, green: 0.910, blue: 0.976, alpha: 1.0),
                    NSColor(srgbRed: 0.024, green: 0.714, blue: 0.831, alpha: 0.20)
                )
            case .purple:
                return (
                    NSColor(srgbRed: 0.788, green: 0.624, blue: 0.996, alpha: 1.0),
                    NSColor(srgbRed: 0.659, green: 0.333, blue: 0.969, alpha: 0.22)
                )
            }
        } else {
            switch tag {
            case .red:
                return (
                    NSColor(srgbRed: 0.753, green: 0.114, blue: 0.145, alpha: 1.0),
                    NSColor(srgbRed: 0.937, green: 0.267, blue: 0.267, alpha: 0.14)
                )
            case .orange:
                return (
                    NSColor(srgbRed: 0.761, green: 0.310, blue: 0.024, alpha: 1.0),
                    NSColor(srgbRed: 0.976, green: 0.451, blue: 0.086, alpha: 0.15)
                )
            case .yellow:
                return (
                    NSColor(srgbRed: 0.569, green: 0.400, blue: 0.008, alpha: 1.0),
                    NSColor(srgbRed: 0.961, green: 0.780, blue: 0.067, alpha: 0.22)
                )
            case .green:
                return (
                    NSColor(srgbRed: 0.082, green: 0.494, blue: 0.235, alpha: 1.0),
                    NSColor(srgbRed: 0.133, green: 0.773, blue: 0.369, alpha: 0.15)
                )
            case .cyan:
                return (
                    NSColor(srgbRed: 0.035, green: 0.443, blue: 0.545, alpha: 1.0),
                    NSColor(srgbRed: 0.024, green: 0.714, blue: 0.831, alpha: 0.14)
                )
            case .purple:
                return (
                    NSColor(srgbRed: 0.486, green: 0.176, blue: 0.753, alpha: 1.0),
                    NSColor(srgbRed: 0.580, green: 0.200, blue: 0.918, alpha: 0.14)
                )
            }
        }
    }
}

// MARK: - Appearance-Aware NSTextView & Width-Tracking ScrollView

private final class AppearanceTrackingTextView: NSTextView {
    var onAppearanceChanged: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }
}

private final class TerminalScrollView: NSScrollView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

// MARK: - High-Performance Terminal Text View

@MainActor
struct TerminalTextView: NSViewRepresentable {
    var viewModel: TerminalViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = TerminalScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = !viewModel.wordWrap
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(size: NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 6
        textContainer.widthTracksTextView = viewModel.wordWrap
        layoutManager.addTextContainer(textContainer)

        let textView = AppearanceTrackingTextView(frame: .zero, textContainer: textContainer)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.usesFindBar = false
        textView.usesFindPanel = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.alignment = .left
        textView.baseWritingDirection = .leftToRight
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = !viewModel.wordWrap
        textView.autoresizingMask = viewModel.wordWrap ? [.width] : []

        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true

        let coordinator = context.coordinator
        coordinator.scrollView = scrollView
        coordinator.textView = textView
        coordinator.observeScroll(scrollView)

        scrollView.onLayout = { [weak coordinator] in
            coordinator?.syncTextContainerWidth()
        }

        textView.onAppearanceChanged = { [weak coordinator] in
            Task { @MainActor in
                coordinator?.handleAppearanceChanged()
            }
        }

        coordinator.applyThemeAndLayout()
        coordinator.performFullRebuild()
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.viewModel = viewModel

        // Read observable tokens to establish SwiftUI tracking dependencies.
        let fullToken = viewModel.fullRebuildToken
        let appendToken = viewModel.appendBatchToken
        let scrollToken = viewModel.scrollToBottomToken
        let navToken = viewModel.navigateMatchToken
        let wrap = viewModel.wordWrap
        let theme = viewModel.theme
        let fontSize = viewModel.fontSize

        let layoutChanged = coordinator.lastWordWrap != wrap
            || coordinator.lastTheme != theme
            || coordinator.lastFontSize != fontSize

        if layoutChanged {
            coordinator.applyThemeAndLayout()
        }

        if coordinator.lastFullRebuildToken != fullToken {
            coordinator.lastFullRebuildToken = fullToken
            coordinator.lastAppendBatchToken = appendToken
            coordinator.performFullRebuild()
        } else if coordinator.lastAppendBatchToken != appendToken {
            coordinator.lastAppendBatchToken = appendToken
            coordinator.performIncrementalAppend()
        }

        if coordinator.lastNavigateMatchToken != navToken {
            coordinator.lastNavigateMatchToken = navToken
            coordinator.focusActiveSearchMatch()
        }

        if coordinator.lastScrollToBottomToken != scrollToken {
            coordinator.lastScrollToBottomToken = scrollToken
            coordinator.scrollToBottom()
        }
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.stopObservingScroll()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject {
        var viewModel: TerminalViewModel
        weak var scrollView: NSScrollView?
        weak var textView: NSTextView?

        var lastFullRebuildToken: UInt64 = .max
        var lastAppendBatchToken: UInt64 = .max
        var lastScrollToBottomToken: UInt64 = 0
        var lastNavigateMatchToken: UInt64 = 0
        var lastWordWrap: Bool?
        var lastTheme: TerminalTheme?
        var lastFontSize: CGFloat?

        private var palette: TerminalPalette = .classicLight
        private var searchMatchRanges: [NSRange] = []
        private var highlightedActiveIndex: Int?
        private var isProgrammaticScroll = false

        private var regularFont: NSFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        private var boldFont: NSFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)
        private var italicFont: NSFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        private var paragraphStyle: NSParagraphStyle = {
            let p = NSMutableParagraphStyle()
            p.alignment = .left
            p.baseWritingDirection = .leftToRight
            p.firstLineHeadIndent = 0
            p.headIndent = 0
            p.lineSpacing = 2.0
            return p
        }()

        init(viewModel: TerminalViewModel) {
            self.viewModel = viewModel
        }

        func observeScroll(_ scrollView: NSScrollView) {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleScrollBoundsNotification(_:)),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
        }

        func stopObservingScroll() {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        }

        @objc private func handleScrollBoundsNotification(_ notification: Notification) {
            handleScrollBoundsChanged()
        }

        func handleAppearanceChanged() {
            guard viewModel.theme == .system else { return }
            applyThemeAndLayout()
            performFullRebuild()
        }

        func applyThemeAndLayout() {
            guard let scrollView, let textView else { return }

            let resolvedPalette = TerminalPalette.resolve(
                theme: viewModel.theme,
                appearance: textView.effectiveAppearance
            )
            palette = resolvedPalette

            scrollView.backgroundColor = resolvedPalette.background
            textView.backgroundColor = resolvedPalette.background
            textView.insertionPointColor = resolvedPalette.txText

            // Update scroller appearance to match dark/light terminal background
            switch viewModel.theme {
            case .classicTermite:
                scrollView.appearance = NSAppearance(named: .aqua)
            case .darkTerminal:
                scrollView.appearance = NSAppearance(named: .darkAqua)
            case .system:
                scrollView.appearance = nil
            }

            // Fonts
            let size = viewModel.fontSize
            regularFont = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            boldFont = NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
            let italicDescriptor = regularFont.fontDescriptor.withSymbolicTraits(.italic)
            italicFont = NSFont(descriptor: italicDescriptor, size: size) ?? regularFont

            // Word wrap toggle
            let wrap = viewModel.wordWrap
            scrollView.hasHorizontalScroller = !wrap
            textView.isHorizontallyResizable = !wrap
            textView.textContainer?.widthTracksTextView = wrap
            if wrap {
                textView.autoresizingMask = [.width]
                syncTextContainerWidth()
            } else {
                textView.textContainer?.containerSize = NSSize(
                    width: CGFloat.greatestFiniteMagnitude,
                    height: CGFloat.greatestFiniteMagnitude
                )
                textView.autoresizingMask = []
            }

            lastWordWrap = wrap
            lastTheme = viewModel.theme
            lastFontSize = size
        }

        func syncTextContainerWidth() {
            guard let scrollView, let textView, viewModel.wordWrap else { return }
            let clipWidth = scrollView.contentSize.width
            guard clipWidth > 40 else { return }

            if abs(textView.frame.width - clipWidth) > 0.5 || textView.frame.origin.x != 0 {
                var frame = textView.frame
                frame.origin.x = 0
                frame.size.width = clipWidth
                textView.frame = frame
            }

            if let tc = textView.textContainer {
                let insetWidth = textView.textContainerInset.width * 2
                let targetWidth = max(40, clipWidth - insetWidth)
                if abs(tc.containerSize.width - targetWidth) > 0.5 {
                    tc.containerSize = NSSize(width: targetWidth, height: CGFloat.greatestFiniteMagnitude)
                }
            }

            if scrollView.contentView.bounds.origin.x != 0 {
                var origin = scrollView.contentView.bounds.origin
                origin.x = 0
                scrollView.contentView.scroll(to: origin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }

        func performFullRebuild() {
            guard let textView, let storage = textView.textStorage else { return }

            // Drain any pending incremental entries since we're rendering the entire visible list.
            _ = viewModel.drainPendingVisualEntries()

            let entries = viewModel.visibleEntries
            searchMatchRanges.removeAll(keepingCapacity: true)
            highlightedActiveIndex = nil

            let combined = NSMutableAttributedString()
            var currentOffset = 0

            for (idx, entry) in entries.enumerated() {
                let isLast = (idx == entries.count - 1)
                let (attrLine, matchRanges) = buildAttributedEntry(
                    entry,
                    baseUTF16Offset: currentOffset,
                    appendNewline: !isLast
                )
                combined.append(attrLine)
                searchMatchRanges.append(contentsOf: matchRanges)
                currentOffset += attrLine.length
            }

            storage.beginEditing()
            storage.setAttributedString(combined)
            applyActiveSearchHighlight(in: storage, targetIndex: viewModel.activeMatchIndex)
            storage.endEditing()

            if viewModel.isAutoScrollEnabled {
                scrollToBottom()
            }
        }

        func performIncrementalAppend() {
            guard let textView, let storage = textView.textStorage else { return }
            let batch = viewModel.drainPendingVisualEntries()
            guard !batch.isEmpty else { return }

            let wasAtBottom = viewModel.isAutoScrollEnabled
            let hadExistingContent = storage.length > 0

            let appended = NSMutableAttributedString()
            if hadExistingContent {
                appended.append(NSAttributedString(string: "\n", attributes: [
                    .font: regularFont,
                    .paragraphStyle: paragraphStyle
                ]))
            }

            var currentOffset = storage.length + appended.length

            for (idx, entry) in batch.enumerated() {
                let isLast = (idx == batch.count - 1)
                let (attrLine, matchRanges) = buildAttributedEntry(
                    entry,
                    baseUTF16Offset: currentOffset,
                    appendNewline: !isLast
                )
                appended.append(attrLine)
                searchMatchRanges.append(contentsOf: matchRanges)
                currentOffset += attrLine.length
            }

            storage.beginEditing()
            storage.append(appended)
            if highlightedActiveIndex == nil && !searchMatchRanges.isEmpty {
                applyActiveSearchHighlight(in: storage, targetIndex: viewModel.activeMatchIndex)
            }
            storage.endEditing()

            if wasAtBottom {
                scrollToBottom()
            }
        }

        func focusActiveSearchMatch() {
            guard let textView, let storage = textView.textStorage else { return }
            guard !searchMatchRanges.isEmpty else { return }

            let target = min(max(0, viewModel.activeMatchIndex), searchMatchRanges.count - 1)

            storage.beginEditing()
            applyActiveSearchHighlight(in: storage, targetIndex: target)
            storage.endEditing()

            let range = searchMatchRanges[target]
            guard NSMaxRange(range) <= storage.length else { return }

            isProgrammaticScroll = true
            textView.scrollRangeToVisible(range)
            textView.showFindIndicator(for: range)
            DispatchQueue.main.async { [weak self] in
                self?.isProgrammaticScroll = false
            }
        }

        func scrollToBottom() {
            guard let scrollView, let textView else { return }
            isProgrammaticScroll = true

            syncTextContainerWidth()
            if let layoutManager = textView.layoutManager, let textContainer = textView.textContainer {
                layoutManager.ensureLayout(for: textContainer)
                let usedHeight = layoutManager.usedRect(for: textContainer).height + textView.textContainerInset.height * 2
                let clipHeight = scrollView.contentView.bounds.height
                let docHeight = max(textView.frame.height, usedHeight)
                let targetY = max(0, docHeight - clipHeight)
                let targetX: CGFloat = viewModel.wordWrap ? 0 : scrollView.contentView.bounds.origin.x
                scrollView.contentView.scroll(to: NSPoint(x: targetX, y: targetY))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            } else if let documentView = scrollView.documentView {
                let docHeight = documentView.frame.height
                let clipHeight = scrollView.contentView.bounds.height
                let targetY = max(0, docHeight - clipHeight)
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }

            DispatchQueue.main.async { [weak self] in
                self?.isProgrammaticScroll = false
            }
        }

        private func handleScrollBoundsChanged() {
            guard !isProgrammaticScroll, let scrollView, let documentView = scrollView.documentView else {
                return
            }

            let visibleRect = scrollView.contentView.bounds
            let docHeight = documentView.bounds.height
            let distanceFromBottom = docHeight - visibleRect.maxY
            let nearBottom = docHeight <= visibleRect.height || distanceFromBottom <= 32

            if viewModel.isAutoScrollEnabled != nearBottom {
                viewModel.isAutoScrollEnabled = nearBottom
            }
        }

        // MARK: - Attributed Line Construction

        private func buildAttributedEntry(
            _ entry: LogEntry,
            baseUTF16Offset: Int,
            appendNewline: Bool
        ) -> (NSAttributedString, [NSRange]) {
            let lineAttr = NSMutableAttributedString()
            var foundSearchRanges: [NSRange] = []

            // 1. Optional Timestamp `[HH:mm:ss.SSS] `
            if viewModel.showTimestamps {
                let tsString = "[\(LogAnalyzer.formatTimestamp(entry.timestamp))] "
                let tsAttr = NSAttributedString(
                    string: tsString,
                    attributes: [
                        .font: regularFont,
                        .foregroundColor: palette.timestampText,
                        .paragraphStyle: paragraphStyle
                    ]
                )
                lineAttr.append(tsAttr)
            }

            // 2. Classic Termite flush-left alignment:
            // TX is color-coded blue flush-left (matching RX column-for-column); SYS gets subtle [SYS] tag.
            if entry.direction == .system {
                let prefix = NSAttributedString(
                    string: "[SYS] ",
                    attributes: [
                        .font: italicFont,
                        .foregroundColor: palette.systemText,
                        .paragraphStyle: paragraphStyle
                    ]
                )
                lineAttr.append(prefix)
            }

            // 3. Body Text
            let bodyText = formatBodyText(for: entry)
            let bodyFont: NSFont
            let bodyColor: NSColor
            switch entry.direction {
            case .rx:
                bodyFont = regularFont
                bodyColor = palette.rxText
            case .tx:
                bodyFont = regularFont
                bodyColor = palette.txText
            case .system:
                bodyFont = italicFont
                bodyColor = palette.systemText
            }

            let bodyStartOffset = baseUTF16Offset + lineAttr.length
            let bodyAttr = NSMutableAttributedString(
                string: bodyText,
                attributes: [
                    .font: bodyFont,
                    .foregroundColor: bodyColor,
                    .paragraphStyle: paragraphStyle
                ]
            )

            // 4. Apply Highlight Rules & Search Matches
            let matches = viewModel.analyzer.computeHighlights(
                for: bodyText,
                query: viewModel.filterQuery,
                rules: viewModel.highlightRules
            )

            for match in matches {
                let nsRange = NSRange(match.range, in: bodyText)
                guard nsRange.length > 0, NSMaxRange(nsRange) <= bodyAttr.length else { continue }

                if match.isSearchMatch {
                    bodyAttr.addAttributes([
                        .backgroundColor: palette.searchBackground,
                        .foregroundColor: palette.searchForeground,
                        .font: boldFont
                    ], range: nsRange)
                    foundSearchRanges.append(
                        NSRange(location: bodyStartOffset + nsRange.location, length: nsRange.length)
                    )
                } else {
                    let ruleStyle = palette.ruleColors(for: match.color)
                    bodyAttr.addAttributes([
                        .backgroundColor: ruleStyle.background,
                        .foregroundColor: ruleStyle.foreground,
                        .font: boldFont
                    ], range: nsRange)
                }
            }

            lineAttr.append(bodyAttr)

            if appendNewline {
                lineAttr.append(NSAttributedString(string: "\n", attributes: [
                    .font: regularFont,
                    .paragraphStyle: paragraphStyle
                ]))
            }

            return (lineAttr, foundSearchRanges)
        }

        private func formatBodyText(for entry: LogEntry) -> String {
            switch viewModel.displayMode {
            case .text:
                let cleaned = viewModel.stripANSI ? HexFormatter.stripANSI(entry.text) : entry.text
                let trimmedLine = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
                return HexFormatter.escapeNonPrintable(trimmedLine)
            case .hex:
                return HexFormatter.formatHexBytes(entry.rawBytes)
            case .split:
                return HexFormatter.formatHexDump(entry.rawBytes)
            }
        }

        private func applyActiveSearchHighlight(in storage: NSTextStorage, targetIndex: Int) {
            // Restore previously active match to standard search highlight
            if let prevIdx = highlightedActiveIndex,
               prevIdx < searchMatchRanges.count {
                let prevRange = searchMatchRanges[prevIdx]
                if NSMaxRange(prevRange) <= storage.length {
                    storage.addAttributes([
                        .backgroundColor: palette.searchBackground,
                        .foregroundColor: palette.searchForeground
                    ], range: prevRange)
                }
            }

            guard !searchMatchRanges.isEmpty,
                  targetIndex >= 0,
                  targetIndex < searchMatchRanges.count else {
                highlightedActiveIndex = nil
                return
            }

            let activeRange = searchMatchRanges[targetIndex]
            if NSMaxRange(activeRange) <= storage.length {
                storage.addAttributes([
                    .backgroundColor: palette.activeSearchBackground,
                    .foregroundColor: palette.activeSearchForeground
                ], range: activeRange)
                highlightedActiveIndex = targetIndex
            }
        }
    }
}
