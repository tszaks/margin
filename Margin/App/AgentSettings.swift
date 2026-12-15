import SwiftUI

struct AgentConfiguration: Equatable {
    var host: String?
    var folder: String
    var allowWrites: Bool

    var arguments: [String]? {
        var args = ["mcp"]
        if let host {
            guard !host.isEmpty, !host.hasPrefix("-"),
                  !host.contains(where: \.isWhitespace) else { return nil }
            args += ["--host", host]
        }
        guard !folder.isEmpty, !folder.hasPrefix("-"), !folder.hasPrefix("~"),
              !folder.contains("\n"), folder != "/",
              !folder.split(separator: "/").contains("..") else { return nil }
        args += ["--root", folder]
        if allowWrites { args.append("--write") }
        return args
    }

    func json(command: String) -> String? {
        guard let arguments else { return nil }
        let server: [String: Any] = ["command": command, "args": arguments]
        let config = ["mcpServers": ["margin": server]]
        guard let data = try? JSONSerialization.data(withJSONObject: config,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

struct AgentSettings: View {
    let installCLI: () -> Void
    @AppStorage("mcpUseSSH") private var useSSH = false
    @AppStorage("mcpSSHHost") private var host = ""
    @AppStorage("mcpSSHFolder") private var remoteFolder = "notes"
    @AppStorage("mcpLocalFolder") private var localFolder = ""
    @State private var allowWrites = false
    @State private var copied = false
    @State private var installed = Self.isInstalled

    private static var isInstalled: Bool {
        let link = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/margin")
        return link.resolvingSymlinksInPath() == Bundle.main.url(forResource: "margin", withExtension: nil)
    }

    private var configuration: AgentConfiguration {
        AgentConfiguration(host: useSSH ? host : nil, folder: useSSH ? remoteFolder : localFolder,
                           allowWrites: allowWrites)
    }

    var body: some View {
        Form {
            Section("Command line") {
                LabeledContent("margin") {
                    if installed {
                        Label("Installed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Install…") {
                            installCLI()
                            installed = Self.isInstalled
                        }
                    }
                }
            }
            Section {
                Picker("Location", selection: $useSSH) {
                    Text("This Mac").tag(false)
                    Text("SSH host").tag(true)
                }
                .pickerStyle(.segmented)
                if useSSH {
                    TextField("SSH host", text: $host, prompt: Text("Host name or alias"))
                    TextField("Remote folder", text: $remoteFolder, prompt: Text("notes"))
                } else {
                    LabeledContent("Folder") {
                        Text(localFolder.isEmpty ? "None selected" : localFolder)
                            .foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                            .help(localFolder)
                        Button("Choose…", action: chooseFolder)
                    }
                }
                Toggle("Allow file creation and editing", isOn: $allowWrites)
            } header: {
                Text("MCP configuration")
            } footer: {
                Text(useSSH
                     ? "Use an SSH alias and a folder on the host. The Margin companion must be installed there."
                     : "Agents can read documents in this folder, see selected text and open files in Margin.")
            }
            HStack {
                Text("Paste the JSON into your MCP client.").foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy Configuration", action: copy)
                    .disabled(configuration.arguments == nil)
            }
        }
        .onChange(of: configuration) { old, new in
            copied = false
            if old.host != new.host || old.folder != new.folder { allowWrites = false }
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            localFolder = url.resolvingSymlinksInPath().path
        }
    }

    private func copy() {
        guard let command = Bundle.main.url(forResource: "margin", withExtension: nil),
              let json = configuration.json(command: command.path) else { return }
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(json, forType: .string)
    }
}
