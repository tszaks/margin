import AppKit
import SwiftUI

enum SettingsWindow {
    static func make(installCLI: @escaping () -> Void) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        tabs.canPropagateSelectedChildViewControllerTitle = false

        func add(_ title: String, _ symbol: String, _ content: some View) {
            let host = NSHostingController(rootView: content.formStyle(.grouped))
            host.sizingOptions = []
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }

        add("Editor", "textformat.size", EditorSettings())
        add("Typing", "keyboard", TypingSettings())
        add("Agents", "terminal", AgentSettings(installCLI: installCLI))

        let window = NSWindow(contentViewController: tabs)
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable]
        window.tabbingMode = .disallowed
        window.toolbarStyle = .preference
        window.title = "Settings"
        window.setContentSize(NSSize(width: 510, height: 440))
        window.center()
        return window
    }
}

// AppStorage observes changes from the menus. Notify open editors on edits from Settings.
private struct PreferenceToggle: View {
    let title: String
    @AppStorage private var enabled: Bool

    init(_ title: String, _ key: String) {
        self.title = title
        _enabled = AppStorage(wrappedValue: UserDefaults.standard.bool(forKey: key), key)
    }

    var body: some View {
        Toggle(title, isOn: Binding(get: { enabled }, set: {
            enabled = $0
            Prefs.changed()
        }))
    }
}

private struct EditorSettings: View {
    @AppStorage("fontSize") private var size = 13.0
    @AppStorage("monospaced") private var monospaced = true
    @AppStorage("showLineNumbers") private var numbers = false

    var body: some View {
        Form {
            Section("Text") {
                HStack(spacing: 16) {
                    if numbers {
                        Text("1\n2").foregroundStyle(.tertiary).monospacedDigit().accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("# Field notes").bold()
                        Text("A walk by the river.")
                    }
                    .lineLimit(1)
                }
                .font(.system(size: min(48, max(8, size)), design: monospaced ? .monospaced : .default))
                .frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
                .clipped()
                .accessibilityLabel("Editor text preview")

                LabeledContent("Text size") {
                    Button("Reset") { Prefs.fontSize = 13 }
                        .disabled(size == 13)
                    Stepper("\(Int(Prefs.fontSize)) pt", value: Binding(
                        get: { Prefs.fontSize }, set: { Prefs.fontSize = $0 }
                    ), in: 8...48)
                    .monospacedDigit()
                    .accessibilityLabel("Text size")
                }
                PreferenceToggle("Use monospaced font", "monospaced")
            }
            Section("View") {
                PreferenceToggle("Show line numbers", "showLineNumbers")
                PreferenceToggle("Show preview for Markdown files", "showPreview")
            }
        }
    }
}

private struct TypingSettings: View {
    var body: some View {
        Form {
            Section("Spelling and grammar") {
                PreferenceToggle("Check spelling while typing", "continuousSpelling")
                PreferenceToggle("Check grammar with spelling", "grammarChecking")
                PreferenceToggle("Correct spelling automatically", "autoSpellingCorrection")
            }
            Section("Substitutions") {
                PreferenceToggle("Smart quotes", "smartQuotes")
                PreferenceToggle("Smart dashes", "smartDashes")
                PreferenceToggle("Smart links", "linkDetection")
                PreferenceToggle("Smart copy and paste", "smartInsertDelete")
                PreferenceToggle("Text replacement", "textReplacement")
            }
        }
    }
}
