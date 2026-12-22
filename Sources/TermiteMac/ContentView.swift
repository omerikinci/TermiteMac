import SwiftUI
import TermiteMacCore
import UniformTypeIdentifiers

// MARK: - Main TermiteMac Window View

@MainActor
struct ContentView: View {
    @Bindable var viewModel: TerminalViewModel
    @FocusState private var isSearchFieldFocused: Bool
    @State private var isDropTargeted: Bool = false

    private let quickBaudRates: [Int] = [9600, 57600, 115200, 230400, 460800, 921600]

    var body: some View {
        VStack(spacing: 0) {
            topToolbar

            Divider()

            if let errorBanner = viewModel.lastErrorBanner {
                errorBannerBar(errorBanner)
                Divider()
            }

            if let fileURL = viewModel.openedFileURL {
                offlineLogBanner(fileURL)
                Divider()
            }

            if viewModel.showFilterBar {
                logAnalyzerBar
                    .transition(.move(edge: .top).combined(with: .opacity))
                Divider()
            }

            terminalArea

            if viewModel.showMacrosBar {
                Divider()
                quickMacrosBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            Divider()

            commandTransmitBar

            Divider()

            bottomStatusBar
        }
        .frame(minWidth: 780, minHeight: 460)
        .animation(.easeInOut(duration: 0.16), value: viewModel.showFilterBar)
        .animation(.easeInOut(duration: 0.16), value: viewModel.showMacrosBar)
        .onChange(of: viewModel.filterFocusToken) { _, _ in
            isSearchFieldFocused = true
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showAboutSheet) {
            AboutSheet()
        }
        .alert("Clear Terminal Logs?", isPresented: $viewModel.showClearConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Clear Logs", role: .destructive) {
                viewModel.clearTerminal()
            }
        } message: {
            let total = viewModel.allEntries.count + viewModel.pausedBufferedCount
            Text("Are you sure you want to clear \(total) log \(total == 1 ? "line" : "lines")? This cannot be undone.")
        }
    }

    // MARK: - 1. Compact Single-Row Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 6) {
            // 1. Connected Serial Device Selector (physical devices only)
            portSelectorMenu

            // 2. Quick Baud Rate Dropdown
            baudRateMenu

            // 3. Direct Connect / Disconnect Button
            connectToggleButton

            Spacer(minLength: 8)

            // Display Mode segmented picker (Text / Hex / Hex+ASCII)
            Picker("", selection: $viewModel.displayMode) {
                Text("Text").tag(DisplayMode.text)
                Text("Hex").tag(DisplayMode.hex)
                Text("Hex+ASCII").tag(DisplayMode.split)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 196)
            .help("Terminal Display Mode")

            toolbarDivider

            // Timestamps toggle
            toolbarIconToggle(
                systemImage: "clock",
                isActive: viewModel.showTimestamps,
                helpText: "Toggle Timestamps (⌘T)"
            ) {
                viewModel.showTimestamps.toggle()
            }

            // Filter / Log Analyzer toggle
            toolbarIconToggle(
                systemImage: "line.3.horizontal.decrease.circle",
                isActive: viewModel.showFilterBar || viewModel.hasActiveFilter,
                badgeDot: viewModel.hasActiveFilter && !viewModel.showFilterBar,
                helpText: "Toggle Log Filter & Analyzer (⌘F)"
            ) {
                viewModel.toggleFilterBar()
            }

            // Pause toggle
            toolbarIconToggle(
                systemImage: viewModel.isPaused ? "play.fill" : "pause.fill",
                isActive: viewModel.isPaused,
                activeColor: .orange,
                helpText: viewModel.isPaused ? "Resume Output (⌘P)" : "Pause Output (⌘P)"
            ) {
                viewModel.isPaused.toggle()
            }

            // Log Menu (Record / Export / Open Offline)
            logFileMenu

            // Clear button (asks for confirmation before wiping logs)
            Button {
                viewModel.requestClearTerminal()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12.5))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(!viewModel.hasLogsToClear)
            .opacity(viewModel.hasLogsToClear ? 1.0 : 0.45)
            .help("Clear Terminal (⌘K)")

            // Settings button
            Button {
                viewModel.openSettings(tab: .serial)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.borderless)
            .help("Serial & App Settings (⌘,)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var connectToggleButton: some View {
        let dotColor: Color = {
            switch viewModel.connectionState {
            case .connected: return Color(red: 0.14, green: 0.72, blue: 0.34)
            case .connecting, .reconnecting: return .orange
            case .error: return .red
            case .disconnected: return Color(nsColor: .tertiaryLabelColor)
            }
        }()

        let buttonTitle: String = {
            switch viewModel.connectionState {
            case .connected: return "Disconnect"
            case .connecting: return "Connecting…"
            case .reconnecting(_, let attempt): return "Retry #\(attempt)"
            case .disconnected, .error: return "Connect"
            }
        }()

        let canConnect = viewModel.isConnected || viewModel.isConnectingOrReconnecting || viewModel.selectedPort != nil

        let borderColor: Color = viewModel.isConnected
            ? Color(red: 0.14, green: 0.72, blue: 0.34).opacity(0.55)
            : Color.accentColor.opacity(canConnect ? 0.55 : 0.25)

        let bgColor: Color = viewModel.isConnected
            ? Color(red: 0.14, green: 0.72, blue: 0.34).opacity(0.14)
            : Color.accentColor.opacity(canConnect ? 0.14 : 0.05)

        return Button {
            viewModel.toggleConnection()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7.5, height: 7.5)
                Text(buttonTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(bgColor)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!canConnect)
        .opacity(canConnect ? 1.0 : 0.5)
        .help(viewModel.isConnected ? "Disconnect from Serial Port (⌘D)" : "Connect to Selected Serial Port (⌘D)")
    }

    private var portSelectorMenu: some View {
        Menu {
            if viewModel.physicalPorts.isEmpty {
                Text("No Connected Serial Devices")
            } else {
                ForEach(viewModel.physicalPorts) { port in
                    Button {
                        viewModel.selectPort(path: port.path)
                    } label: {
                        if port.path == viewModel.selectedPortPath {
                            Label(port.displayName, systemImage: "checkmark")
                        } else {
                            Text(port.displayName)
                        }
                    }
                }
            }

            Divider()

            Button {
                viewModel.refreshPorts()
            } label: {
                Label("Refresh Devices", systemImage: "arrow.clockwise")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "cable.connector")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(viewModel.selectedPort?.displayName ?? "No Device")
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 230, alignment: .leading)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 0.75)
        )
        .help("Select Connected Serial Device")
    }

    private var baudRateMenu: some View {
        let isCustomBaud = !quickBaudRates.contains(viewModel.config.baudRate)

        return Menu {
            ForEach(quickBaudRates, id: \.self) { rate in
                Button {
                    viewModel.updateBaudRate(rate)
                } label: {
                    if viewModel.config.baudRate == rate {
                        Label {
                            Text(verbatim: "\(rate) bps")
                        } icon: {
                            Image(systemName: "checkmark")
                        }
                    } else {
                        Text(verbatim: "\(rate) bps")
                    }
                }
            }

            if isCustomBaud {
                Divider()
                Label {
                    Text(verbatim: "Custom: \(viewModel.config.baudRate) bps")
                } icon: {
                    Image(systemName: "checkmark")
                }
            }

            Divider()

            Button("Custom Baud & Framing…") {
                viewModel.openSettings(tab: .serial)
            }
        } label: {
            Text(verbatim: String(viewModel.config.baudRate))
                .font(.system(size: 11.5, design: .monospaced))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 0.75)
        )
        .help("Baud Rate")
    }

    private var logFileMenu: some View {
        Menu {
            Button {
                viewModel.toggleRecordingWithPanel()
            } label: {
                if viewModel.isRecording {
                    Label("Stop Live Recording", systemImage: "stop.circle.fill")
                } else {
                    Label("Start Live Recording (.log)…", systemImage: "record.circle")
                }
            }

            Divider()

            Menu("Export Visible Log") {
                ForEach(ExportFormat.allCases) { format in
                    Button(format.rawValue) {
                        viewModel.exportLogWithPanel(format: format, visibleOnly: true)
                    }
                }
            }

            Menu("Export All Log") {
                ForEach(ExportFormat.allCases) { format in
                    Button(format.rawValue) {
                        viewModel.exportLogWithPanel(format: format, visibleOnly: false)
                    }
                }
            }

            Divider()

            Button {
                viewModel.openLogFileWithPanel()
            } label: {
                Label("Open .log File Offline…", systemImage: "folder")
            }
        } label: {
            Image(systemName: viewModel.isRecording ? "record.circle.fill" : "doc.text")
                .font(.system(size: 12.5))
                .foregroundStyle(viewModel.isRecording ? Color.red : Color.primary)
                .frame(width: 24, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Record, Export, or Open Log File")
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
    }

    private func toolbarIconToggle(
        systemImage: String,
        isActive: Bool,
        activeColor: Color = .accentColor,
        badgeDot: Bool = false,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5))
                    .foregroundStyle(isActive ? activeColor : Color.primary)
                    .frame(width: 24, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(isActive ? activeColor.opacity(0.14) : Color.clear)
                    )

                if badgeDot {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                        .offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(.borderless)
        .help(helpText)
    }

    // MARK: - Banners (Error & Offline Log)

    private func errorBannerBar(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.caption)
            Text(message)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button {
                viewModel.lastErrorBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.red.opacity(0.08))
    }

    private func offlineLogBanner(_ url: URL) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .foregroundStyle(Color.accentColor)
                .font(.caption)
            Text("Offline Log Analysis: ")
                .font(.caption.weight(.semibold))
                + Text("\(url.lastPathComponent) (\(viewModel.stats.totalLines.formatted()) lines)")
                .font(.caption)
            Spacer()
            Button("Close Log") {
                viewModel.closeOfflineLog()
            }
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Color.accentColor.opacity(0.08))
    }

    // MARK: - 2. Collapsible Log Analyzer Bar

    private var logAnalyzerBar: some View {
        VStack(spacing: 6) {
            // Row 1: Search field, filter mode, regex/case, direction chips, match navigator
            HStack(spacing: 6) {
                // Search Box
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    TextField("Search or filter logs…", text: $viewModel.filterQuery.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($isSearchFieldFocused)
                        .onSubmit {
                            viewModel.nextSearchMatch()
                        }

                    if let regexErr = viewModel.regexError {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .help("Invalid Regular Expression: \(regexErr)")
                    }

                    if !viewModel.filterQuery.searchText.isEmpty {
                        Button {
                            viewModel.filterQuery.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            viewModel.regexError != nil ? Color.red : Color(nsColor: .separatorColor),
                            lineWidth: viewModel.regexError != nil ? 1.25 : 0.75
                        )
                )
                .frame(minWidth: 190, maxWidth: 320)

                // Regex & Case toggles
                analyzerChipToggle(label: ".*", isActive: viewModel.filterQuery.isRegex, helpText: "Regular Expression") {
                    viewModel.filterQuery.isRegex.toggle()
                }
                analyzerChipToggle(label: "Aa", isActive: viewModel.filterQuery.isCaseSensitive, helpText: "Case Sensitive") {
                    viewModel.filterQuery.isCaseSensitive.toggle()
                }

                // Filter Mode Picker
                Picker("", selection: $viewModel.filterQuery.mode) {
                    ForEach(FilterMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 248)

                toolbarDivider

                // Direction filter chips
                directionChip(.rx, label: "RX", color: Color(red: 0.14, green: 0.62, blue: 0.34))
                directionChip(.tx, label: "TX", color: Color(red: 0.08, green: 0.44, blue: 0.86))
                directionChip(.system, label: "SYS", color: .secondary)

                Spacer(minLength: 4)

                // Match Navigator
                HStack(spacing: 3) {
                    Text(matchCounterLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, alignment: .trailing)

                    Button {
                        viewModel.previousSearchMatch()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.borderless)
                    .disabled(viewModel.stats.searchMatchCount == 0)
                    .help("Previous Match (⇧⌘G)")

                    Button {
                        viewModel.nextSearchMatch()
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.borderless)
                    .disabled(viewModel.stats.searchMatchCount == 0)
                    .help("Next Match (⌘G)")
                }

                Button {
                    viewModel.showFilterBar = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help("Hide Filter Bar")
            }

            // Row 2: Quick Highlight Rule chips + edit gear
            HStack(spacing: 6) {
                Text("Rules:")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(viewModel.highlightRules) { rule in
                            highlightRuleChip(rule)
                        }
                    }
                }

                Button {
                    viewModel.openSettings(tab: .rules)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Edit Highlight Rules")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.75))
    }

    private var matchCounterLabel: String {
        let total = viewModel.stats.searchMatchCount
        guard !viewModel.filterQuery.searchText.isEmpty else { return "" }
        if total == 0 {
            return "0"
        }
        let current = min(viewModel.activeMatchIndex + 1, total)
        return "\(current)/\(total)"
    }

    private func analyzerChipToggle(
        label: String,
        isActive: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(isActive ? Color.accentColor.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(isActive ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private func directionChip(_ direction: LogDirection, label: String, color: Color) -> some View {
        let isOn = viewModel.filterQuery.directionFilter.contains(direction)
        return Button {
            viewModel.toggleDirection(direction)
        } label: {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(isOn ? color : Color.secondary.opacity(0.5))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(isOn ? color.opacity(0.12) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(isOn ? color.opacity(0.5) : Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        .help("Toggle \(label) lines")
    }

    private func highlightRuleChip(_ rule: HighlightRule) -> some View {
        let badgeCount: Int? = {
            let upper = rule.label.uppercased()
            if upper.contains("ERR") && viewModel.stats.errorCount > 0 {
                return viewModel.stats.errorCount
            }
            if upper.contains("WARN") && viewModel.stats.warnCount > 0 {
                return viewModel.stats.warnCount
            }
            return nil
        }()

        let tint = rule.color.swiftUIColor

        return Button {
            viewModel.toggleHighlightRule(id: rule.id)
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(rule.isEnabled ? tint : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)
                Text(rule.label)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(rule.isEnabled ? tint : Color.secondary)

                if let count = badgeCount {
                    Text("\(count)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 0.5)
                        .background(tint)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(rule.isEnabled ? tint.opacity(0.11) : Color.clear)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(rule.isEnabled ? tint.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .help("Toggle \(rule.label) highlighting (\(rule.pattern))")
    }

    // MARK: - 3. Main Terminal Area + Floating Jump Pill + Drag & Drop

    private var terminalArea: some View {
        ZStack(alignment: .bottomTrailing) {
            TerminalTextView(viewModel: viewModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating Jump to Bottom / Resume button
            if !viewModel.isAutoScrollEnabled || viewModel.isPaused {
                Button {
                    viewModel.jumpToBottom()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: viewModel.isPaused ? "play.fill" : "arrow.down")
                            .font(.system(size: 10.5, weight: .bold))
                        if viewModel.isPaused && viewModel.pausedBufferedCount > 0 {
                            Text("Resume (+\(viewModel.pausedBufferedCount))")
                        } else if viewModel.isPaused {
                            Text("Paused — Resume")
                        } else {
                            Text("Jump to Bottom")
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.regularMaterial)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 18)
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }

            // Drag & Drop Overlay
            if isDropTargeted {
                ZStack {
                    Color.accentColor.opacity(0.12)
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(Color.accentColor)
                        Text("Drop .log or .txt file to analyze offline")
                            .font(.headline)
                    }
                    .padding(20)
                    .background(.regularMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    )
                }
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let droppedURL: URL?
            if let data = item as? Data {
                droppedURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let url = item as? URL {
                droppedURL = url
            } else if let nsURL = item as? NSURL {
                droppedURL = nsURL as URL
            } else {
                droppedURL = nil
            }

            guard let url = droppedURL else { return }
            Task { @MainActor in
                viewModel.loadLogFile(from: url)
            }
        }
        return true
    }

    // MARK: - 4. Optional Quick Macros Bar

    private var quickMacrosBar: some View {
        HStack(spacing: 6) {
            Text("Macros")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(viewModel.macros) { macro in
                        Button {
                            viewModel.sendMacro(macro)
                        } label: {
                            HStack(spacing: 4) {
                                Text(macro.title)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                if macro.isHex {
                                    Text("HEX")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 3)
                                        .padding(.vertical, 0.5)
                                        .background(Color.accentColor.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!viewModel.isConnected)
                        .opacity(viewModel.isConnected ? 1.0 : 0.55)
                        .help("Send \(macro.isHex ? "HEX" : "ASCII"): \(macro.payload)")
                    }
                }
            }

            Button {
                viewModel.openSettings(tab: .macros)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help("Configure Quick Macros")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    // MARK: - 5. Classic Termite Bottom Command Transmit Bar

    private var commandTransmitBar: some View {
        let hexError = viewModel.hexInputError
        let placeholderText: String = {
            if !viewModel.isConnected {
                return "Select a serial device and click Connect…"
            }
            return viewModel.hexSendMode
                ? "Enter hex bytes (e.g. AA 55 01 00 56) — Return to send"
                : "Type command — Return to send, ↑/↓ history"
        }()

        return HStack(spacing: 7) {
            // Monospaced native AppKit input field inside crisp container
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(viewModel.isConnected ? Color.accentColor : Color.secondary)

                CommandInputField(
                    text: $viewModel.commandInput,
                    placeholder: placeholderText,
                    ghostSuffix: viewModel.currentSuggestion?.ghostSuffix ?? "",
                    isMonospaced: true,
                    onSubmit: { viewModel.sendCurrentCommand() },
                    onAcceptSuggestion: { viewModel.acceptCurrentSuggestion() },
                    onHistoryUp: { viewModel.historyUp() },
                    onHistoryDown: { viewModel.historyDown() },
                    onEscape: { viewModel.resetHistoryNavigation() },
                    onUserEdit: { viewModel.resetHistoryNavigation() }
                )
                .frame(height: 20)

                if let hexError {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .help(hexError)
                } else if viewModel.currentSuggestion != nil {
                    Button {
                        viewModel.acceptCurrentSuggestion()
                    } label: {
                        Text("Tab ⇥")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Accept suggestion (Tab or →)")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        hexError != nil ? Color.red : Color(nsColor: .separatorColor),
                        lineWidth: hexError != nil ? 1.25 : 0.85
                    )
            )

            // HEX send mode toggle
            Button {
                viewModel.hexSendMode.toggle()
            } label: {
                Text("HEX")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(viewModel.hexSendMode ? Color.white : Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(viewModel.hexSendMode ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(viewModel.hexSendMode ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .help("Toggle Hexadecimal Transmit Mode")

            // Line ending picker
            Picker("", selection: $viewModel.lineEnding) {
                ForEach(LineEnding.allCases) { ending in
                    Text(ending.rawValue).tag(ending)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 78)
            .disabled(viewModel.hexSendMode)
            .help("Line Ending Appended on Send")

            // Quick Macros toggle
            toolbarIconToggle(
                systemImage: "bolt.horizontal",
                isActive: viewModel.showMacrosBar,
                helpText: "Toggle Quick Macros Bar (⌘M)"
            ) {
                viewModel.showMacrosBar.toggle()
            }

            // Send Button
            Button {
                viewModel.sendCurrentCommand()
            } label: {
                Text("Send")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!viewModel.canSendCurrentCommand)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 6. Slim Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(spacing: 10) {
            // Left: Connection summary + DTR/RTS controls + CTS/DSR dots
            HStack(spacing: 8) {
                Text(viewModel.statusBarConnectionText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if viewModel.isConnected {
                    modemTogglePill(label: "DTR", isOn: viewModel.dtrEnabled) {
                        viewModel.toggleDTR()
                    }
                    modemTogglePill(label: "RTS", isOn: viewModel.rtsEnabled) {
                        viewModel.toggleRTS()
                    }

                    HStack(spacing: 6) {
                        modemIndicatorDot(label: "CTS", isActive: viewModel.ctsActive)
                        modemIndicatorDot(label: "DSR", isActive: viewModel.dsrActive)
                    }
                    .padding(.leading, 2)
                }
            }

            Spacer(minLength: 8)

            // Right: Telemetry counters, clickable Error/Warn badges, Live Recording pill
            HStack(spacing: 8) {
                if viewModel.isRecording {
                    Button {
                        viewModel.stopRecording()
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 6, height: 6)
                            Text("REC \(TerminalViewModel.formatByteCount(viewModel.recordingBytesWritten))")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.red)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.red.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Recording to \(viewModel.recordingURL?.lastPathComponent ?? "log") — Click to stop")
                }

                if viewModel.stats.errorCount > 0 {
                    Button {
                        viewModel.quickFilterErrors()
                    } label: {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(HighlightColorTag.red.swiftUIColor)
                                .frame(width: 6, height: 6)
                            Text("\(viewModel.stats.errorCount) ERR")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(HighlightColorTag.red.swiftUIColor)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(HighlightColorTag.red.swiftUIColor.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Click to filter ERROR lines")
                }

                if viewModel.stats.warnCount > 0 {
                    Button {
                        viewModel.quickFilterWarnings()
                    } label: {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(HighlightColorTag.orange.swiftUIColor)
                                .frame(width: 6, height: 6)
                            Text("\(viewModel.stats.warnCount) WARN")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(HighlightColorTag.orange.swiftUIColor)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(HighlightColorTag.orange.swiftUIColor.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Click to filter WARN lines")
                }

                Text("RX: \(TerminalViewModel.formatByteCount(viewModel.stats.rxBytes))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text("•")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                Text("TX: \(TerminalViewModel.formatByteCount(viewModel.stats.txBytes))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)

                if viewModel.isConnected {
                    Text("•")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)

                    Text(TerminalViewModel.formatThroughput(viewModel.throughputBytesPerSec))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 56, alignment: .trailing)
                }

                Text("•")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                Text("Lines: \(viewModel.stats.visibleLines)/\(viewModel.stats.totalLines)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(height: 25)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func modemTogglePill(label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(isOn ? Color.white : Color.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(isOn ? Color(red: 0.14, green: 0.65, blue: 0.34) : Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 3.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5)
                        .strokeBorder(isOn ? Color.clear : Color(nsColor: .separatorColor), lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .help("Toggle \(label) modem control line")
    }

    private func modemIndicatorDot(label: String, isActive: Bool) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(isActive ? Color(red: 0.14, green: 0.72, blue: 0.34) : Color(nsColor: .tertiaryLabelColor))
                .frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .help("\(label): \(isActive ? "Active" : "Inactive")")
    }
}
