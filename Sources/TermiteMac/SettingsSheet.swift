import SwiftUI
import TermiteMacCore

// MARK: - Highlight Color Swatch Helper

extension HighlightColorTag {
    var swiftUIColor: Color {
        switch self {
        case .red: return Color(red: 0.86, green: 0.22, blue: 0.24)
        case .orange: return Color(red: 0.90, green: 0.45, blue: 0.10)
        case .yellow: return Color(red: 0.85, green: 0.65, blue: 0.08)
        case .green: return Color(red: 0.16, green: 0.65, blue: 0.34)
        case .cyan: return Color(red: 0.08, green: 0.62, blue: 0.74)
        case .purple: return Color(red: 0.58, green: 0.32, blue: 0.86)
        }
    }
}

// MARK: - Termite Settings Sheet

@MainActor
struct SettingsSheet: View {
    @Bindable var viewModel: TerminalViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SettingsTab = .serial
    @State private var customBaudText: String = ""
    @State private var draftConfig: SerialConfig = SerialConfig()

    private let bufferSizeOptions: [Int] = [5_000, 10_000, 25_000, 50_000, 100_000]

    var body: some View {
        VStack(spacing: 0) {
            // Header bar with tab picker
            HStack(spacing: 12) {
                Text("TermiteMac Settings")
                    .font(.headline)

                Spacer()

                Picker("", selection: $selectedTab) {
                    ForEach(SettingsTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.systemImage).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 420)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // Content area
            Group {
                switch selectedTab {
                case .serial:
                    serialSettingsTab
                case .appearance:
                    appearanceSettingsTab
                case .rules:
                    highlightRulesTab
                case .macros:
                    quickMacrosTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Footer
            HStack {
                if selectedTab == .serial {
                    Text("Port framing: \(draftConfig.summary)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else if selectedTab == .rules {
                    Button("Reset Defaults") {
                        viewModel.resetHighlightRulesToDefaults()
                    }
                    .controlSize(.small)
                } else if selectedTab == .macros {
                    Button("Reset Defaults") {
                        viewModel.resetMacrosToDefaults()
                    }
                    .controlSize(.small)
                }

                Spacer()

                Button("Done") {
                    commitSerialDraftIfChanged()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 650, height: 470)
        .onAppear {
            selectedTab = viewModel.settingsInitialTab
            draftConfig = viewModel.config
            customBaudText = "\(viewModel.config.baudRate)"
        }
        .onDisappear {
            commitSerialDraftIfChanged()
        }
    }

    // MARK: - 1. Serial Port Settings Tab

    private var serialSettingsTab: some View {
        Form {
            Section("Port Parameters") {
                HStack {
                    Text("Baud Rate")
                    Spacer()
                    Picker("Preset", selection: Binding(
                        get: {
                            SerialConfig.standardBaudRates.contains(draftConfig.baudRate) ? draftConfig.baudRate : -1
                        },
                        set: { newValue in
                            if newValue > 0 {
                                draftConfig.baudRate = newValue
                                customBaudText = "\(newValue)"
                            }
                        }
                    )) {
                        ForEach(SerialConfig.standardBaudRates, id: \.self) { rate in
                            Text(verbatim: String(rate)).tag(rate)
                        }
                        if !SerialConfig.standardBaudRates.contains(draftConfig.baudRate) {
                            Text(verbatim: "Custom (\(draftConfig.baudRate))").tag(-1)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 135)

                    TextField("Custom", text: $customBaudText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 96)
                        .onChange(of: customBaudText) { _, newValue in
                            let filtered = newValue.filter { $0.isNumber }
                            if filtered != newValue {
                                customBaudText = filtered
                            }
                            if let rate = Int(filtered), rate >= 50 && rate <= 12_000_000 {
                                draftConfig.baudRate = rate
                            }
                        }
                        .help("Any custom macOS IOSSIOSPEED baud rate (e.g. 74880, 250000, 1000000)")
                }

                Picker("Data Bits", selection: $draftConfig.dataBits) {
                    ForEach(DataBits.allCases) { bits in
                        Text(bits.label).tag(bits)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Parity", selection: $draftConfig.parity) {
                    ForEach(Parity.allCases) { parity in
                        Text(parity.rawValue).tag(parity)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Stop Bits", selection: $draftConfig.stopBits) {
                    ForEach(StopBits.allCases) { stop in
                        Text(stop.label).tag(stop)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Flow Control", selection: $draftConfig.flowControl) {
                    ForEach(FlowControl.allCases) { fc in
                        Text(fc.rawValue).tag(fc)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Behavior & Modem Signals") {
                Toggle("Assert DTR on connect", isOn: $draftConfig.dtrOnConnect)
                Toggle("Assert RTS on connect", isOn: $draftConfig.rtsOnConnect)
                Toggle("Local echo (display transmitted commands in terminal)", isOn: $draftConfig.localEcho)
                Toggle("Auto-reconnect when USB serial port reappears", isOn: $draftConfig.autoReconnect)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 2. Appearance & Terminal Tab

    private var appearanceSettingsTab: some View {
        Form {
            Section("Theme") {
                HStack(spacing: 12) {
                    ForEach(TerminalTheme.allCases) { themeOption in
                        themeCard(themeOption)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Typography & Rendering") {
                HStack {
                    Text("Font Size")
                    Spacer()
                    Slider(value: $viewModel.fontSize, in: 9...24, step: 0.5)
                        .frame(width: 180)
                    Text(String(format: "%.1f pt", viewModel.fontSize))
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 56, alignment: .trailing)
                }

                Picker("Display Mode", selection: $viewModel.displayMode) {
                    ForEach(DisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Show Timestamps ([HH:mm:ss.SSS])", isOn: $viewModel.showTimestamps)
                Toggle("Strip ANSI Escape Sequences", isOn: $viewModel.stripANSI)
                Toggle("Word Wrap Long Lines", isOn: $viewModel.wordWrap)
            }

            Section("Command Autocomplete") {
                Toggle("Learn & Suggest Sent Commands (Tab / →)", isOn: $viewModel.autocompleteEnabled)
                HStack {
                    Text(verbatim: "\(viewModel.learnedCommandCount) learned \(viewModel.learnedCommandCount == 1 ? "command" : "commands")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear Learned Words", role: .destructive) {
                        viewModel.clearLearnedCommands()
                    }
                    .controlSize(.small)
                    .disabled(viewModel.learnedCommandCount == 0)
                }
            }

            Section("Scrollback Buffer") {
                Picker("Maximum Lines in Memory", selection: $viewModel.maxBufferLines) {
                    ForEach(bufferSizeOptions, id: \.self) { count in
                        Text("\(count.formatted()) lines").tag(count)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func themeCard(_ themeOption: TerminalTheme) -> some View {
        let isSelected = viewModel.theme == themeOption
        let bg: Color = {
            switch themeOption {
            case .classicTermite: return .white
            case .darkTerminal: return Color(red: 0.071, green: 0.082, blue: 0.110)
            case .system: return Color(nsColor: .textBackgroundColor)
            }
        }()
        let rxColor: Color = {
            switch themeOption {
            case .classicTermite: return Color(red: 0.043, green: 0.365, blue: 0.231)
            case .darkTerminal: return Color(red: 0.659, green: 0.855, blue: 0.620)
            case .system: return Color.green
            }
        }()
        let txColor: Color = {
            switch themeOption {
            case .classicTermite: return Color(red: 0.0, green: 0.322, blue: 0.800)
            case .darkTerminal: return Color(red: 0.380, green: 0.686, blue: 0.937)
            case .system: return Color.blue
            }
        }()

        return Button {
            viewModel.theme = themeOption
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("→ STATUS")
                        .foregroundStyle(txColor)
                    Text("[OK] VCC=3.30V")
                        .foregroundStyle(rxColor)
                }
                .font(.system(size: 10, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.75)
                )

                HStack {
                    Text(themeOption.rawValue)
                        .font(.caption.weight(isSelected ? .semibold : .regular))
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                            .font(.caption)
                    }
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? Color.accentColor.opacity(0.09) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isSelected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Highlight Rules Tab

    private var highlightRulesTab: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Colorize matching patterns automatically in the terminal output.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    var updated = viewModel.highlightRules
                    updated.append(
                        HighlightRule(
                            label: "RULE",
                            pattern: "PATTERN",
                            isRegex: false,
                            isCaseSensitive: false,
                            color: .purple,
                            isEnabled: true
                        )
                    )
                    viewModel.highlightRules = updated
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(spacing: 8) {
                    ForEach($viewModel.highlightRules) { $rule in
                        highlightRuleRow(rule: $rule)
                    }
                }
                .padding(14)
            }
        }
    }

    private func highlightRuleRow(rule: Binding<HighlightRule>) -> some View {
        let isValidRegex: Bool = {
            guard rule.wrappedValue.isRegex, !rule.wrappedValue.pattern.isEmpty else { return true }
            return (try? NSRegularExpression(pattern: rule.wrappedValue.pattern)) != nil
        }()

        return HStack(spacing: 8) {
            Toggle("", isOn: rule.isEnabled)
                .toggleStyle(.checkbox)
                .labelsHidden()

            Picker("", selection: rule.color) {
                ForEach(HighlightColorTag.allCases) { tag in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(tag.swiftUIColor)
                            .frame(width: 8, height: 8)
                        Text(tag.rawValue)
                    }
                    .tag(tag)
                }
            }
            .labelsHidden()
            .frame(width: 92)

            TextField("Label", text: rule.label)
                .textFieldStyle(.roundedBorder)
                .frame(width: 82)

            TextField("Pattern or Regex", text: rule.pattern)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(isValidRegex ? Color.clear : Color.red, lineWidth: 1)
                )

            Toggle(".*", isOn: rule.isRegex)
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Regular Expression")

            Toggle("Aa", isOn: rule.isCaseSensitive)
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Case Sensitive")

            Button(role: .destructive) {
                viewModel.highlightRules.removeAll { $0.id == rule.wrappedValue.id }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Delete Rule")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.75)
        )
    }

    // MARK: - 4. Quick Macros Tab

    private var quickMacrosTab: some View {
        VStack(spacing: 0) {
            HStack {
                Text("One-click commands shown in the optional Quick Macros bar (⌘M).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    var updated = viewModel.macros
                    updated.append(QuickMacro(title: "NEW", payload: "AT", isHex: false, lineEnding: .crlf))
                    viewModel.macros = updated
                } label: {
                    Label("Add Macro", systemImage: "plus")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(spacing: 8) {
                    ForEach($viewModel.macros) { $macro in
                        macroRow(macro: $macro)
                    }
                }
                .padding(14)
            }
        }
    }

    private func macroRow(macro: Binding<QuickMacro>) -> some View {
        let hexValid: Bool = {
            guard macro.wrappedValue.isHex else { return true }
            let trimmed = macro.wrappedValue.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return true }
            return (try? HexFormatter.parseHexString(trimmed)) != nil
        }()

        return HStack(spacing: 8) {
            TextField("Title", text: macro.title)
                .textFieldStyle(.roundedBorder)
                .frame(width: 110)

            TextField(macro.wrappedValue.isHex ? "AA 55 01 00" : "Command payload", text: macro.payload)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(hexValid ? Color.clear : Color.red, lineWidth: 1)
                )

            Toggle("HEX", isOn: macro.isHex)
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Send payload as raw hexadecimal bytes")

            Picker("", selection: macro.lineEnding) {
                ForEach(LineEnding.allCases) { ending in
                    Text(ending.rawValue).tag(ending)
                }
            }
            .labelsHidden()
            .frame(width: 82)

            Button(role: .destructive) {
                viewModel.macros.removeAll { $0.id == macro.wrappedValue.id }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Delete Macro")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.75)
        )
    }

    // MARK: - Helpers

    private func commitSerialDraftIfChanged() {
        guard draftConfig != viewModel.config else { return }
        let needsReconnect =
            draftConfig.baudRate != viewModel.config.baudRate ||
            draftConfig.dataBits != viewModel.config.dataBits ||
            draftConfig.parity != viewModel.config.parity ||
            draftConfig.stopBits != viewModel.config.stopBits ||
            draftConfig.flowControl != viewModel.config.flowControl

        viewModel.config = draftConfig
        if needsReconnect {
            viewModel.applyUpdatedConfig()
        }
    }
}

// MARK: - About Sheet

@MainActor
struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)
                .padding(.top, 4)

            Text("TermiteMac")
                .font(.title2.bold())

            Text("Version 1.2.1 — Clean, fast serial terminal & log analyzer for macOS")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Text("Inspired by classic Termite RS-232 Terminal, built natively for macOS 14+ with SwiftUI, AppKit, POSIX termios & IOKit.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            VStack(spacing: 6) {
                Text("Open Source • MIT License")
                    .font(.caption.weight(.medium))
                Link("github.com/omerikinci/TermiteMac", destination: URL(string: "https://github.com/omerikinci/TermiteMac")!)
                    .font(.caption)
            }
            .padding(.top, 4)

            Button("Close") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 380)
    }
}
