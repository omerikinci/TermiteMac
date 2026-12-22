import AppKit
import SwiftUI
import TermiteMacCore

// MARK: - AppKit Delegate for Direct CLI / Bundle Activation

@MainActor
final class TermiteAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

// MARK: - TermiteMac App Entry Point

@main
struct TermiteMacApp: App {
    @NSApplicationDelegateAdaptor(TermiteAppDelegate.self) private var appDelegate
    @State private var viewModel = TerminalViewModel()

    var body: some Scene {
        WindowGroup("TermiteMac") {
            ContentView(viewModel: viewModel)
                .onAppear {
                    appDelegate.onTerminate = { [weak viewModel] in
                        viewModel?.shutdown()
                    }
                }
        }
        .defaultSize(width: 1040, height: 680)
        .commands {
            // App Info & Settings
            CommandGroup(replacing: .appInfo) {
                Button("About TermiteMac") {
                    viewModel.showAboutSheet = true
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    viewModel.openSettings(tab: .serial)
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            // File Menu
            CommandGroup(replacing: .newItem) {
                Button("Open Log File…") {
                    viewModel.openLogFileWithPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button(viewModel.isRecording ? "Stop Live Recording" : "Start Live Recording…") {
                    viewModel.toggleRecordingWithPanel()
                }
                .keyboardShortcut("r", modifiers: .command)

                Divider()

                Button("Export Log (.log)…") {
                    viewModel.exportLogWithPanel(format: .log, visibleOnly: true)
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("Export Visible as CSV…") {
                    viewModel.exportLogWithPanel(format: .csv, visibleOnly: true)
                }

                Button("Export Visible as JSONL…") {
                    viewModel.exportLogWithPanel(format: .jsonl, visibleOnly: true)
                }

                Button("Export Full Buffer (.log)…") {
                    viewModel.exportLogWithPanel(format: .log, visibleOnly: false)
                }
            }

            // Edit Menu Additions
            CommandGroup(after: .textEditing) {
                Divider()

                Button("Find / Filter Logs…") {
                    viewModel.openFilterBarAndFocus()
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("Next Match") {
                    viewModel.nextSearchMatch()
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(viewModel.stats.searchMatchCount == 0)

                Button("Previous Match") {
                    viewModel.previousSearchMatch()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(viewModel.stats.searchMatchCount == 0)

                Divider()

                Button("Clear Terminal…") {
                    viewModel.requestClearTerminal()
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(!viewModel.hasLogsToClear)
            }

            // Port Menu
            CommandMenu("Port") {
                Button(viewModel.isConnected ? "Disconnect" : "Connect") {
                    viewModel.toggleConnection()
                }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(!viewModel.isConnected && !viewModel.isConnectingOrReconnecting && viewModel.selectedPort == nil)

                Button("Refresh Serial Devices") {
                    viewModel.refreshPorts()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Divider()

                Button(viewModel.isPaused ? "Resume Output" : "Pause Output") {
                    viewModel.isPaused.toggle()
                }
                .keyboardShortcut("p", modifiers: .command)

                Divider()

                Button("Toggle DTR (\(viewModel.dtrEnabled ? "ON" : "OFF"))") {
                    viewModel.toggleDTR()
                }
                .disabled(!viewModel.isConnected)

                Button("Toggle RTS (\(viewModel.rtsEnabled ? "ON" : "OFF"))") {
                    viewModel.toggleRTS()
                }
                .disabled(!viewModel.isConnected)

                Divider()

                Menu("Developer") {
                    Button("Virtual Demo Simulator") {
                        viewModel.connectToDemo()
                    }
                }
            }

            // View Menu Additions
            CommandGroup(after: .toolbar) {
                Button(viewModel.showTimestamps ? "Hide Timestamps" : "Show Timestamps") {
                    viewModel.showTimestamps.toggle()
                }
                .keyboardShortcut("t", modifiers: .command)

                Button(viewModel.showMacrosBar ? "Hide Quick Macros" : "Show Quick Macros") {
                    viewModel.showMacrosBar.toggle()
                }
                .keyboardShortcut("m", modifiers: .command)

                Toggle("Word Wrap", isOn: $viewModel.wordWrap)

                Divider()

                Picker("Display Mode", selection: $viewModel.displayMode) {
                    ForEach(DisplayMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                Picker("Theme", selection: $viewModel.theme) {
                    ForEach(TerminalTheme.allCases) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }

                Divider()

                Button("Increase Font Size") {
                    viewModel.increaseFontSize()
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("Decrease Font Size") {
                    viewModel.decreaseFontSize()
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Font Size") {
                    viewModel.resetFontSize()
                }
                .keyboardShortcut("0", modifiers: .command)
            }
        }
    }
}
