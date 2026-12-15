import XCTest
@testable import Margin

@MainActor
final class SettingsTests: XCTestCase {
    func testCommandCommaShowsOneReopenableSettingsWindow() throws {
        let menu = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Margin")?.submenu)
        let item = try XCTUnwrap(menu.item(withTitle: "Settings…"))
        let app = try XCTUnwrap(item.target as? AppDelegate)
        XCTAssertEqual(item.action, #selector(AppDelegate.showSettings(_:)))
        XCTAssertEqual(item.keyEquivalent, ",")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command])
        menu.performActionForItem(at: menu.index(of: item))
        let window = try XCTUnwrap(app.settingsWindow)
        XCTAssertTrue(window.isVisible)
        let tabs = try XCTUnwrap(window.contentViewController as? NSTabViewController)
        XCTAssertEqual(tabs.tabViewItems.map(\.label), ["Editor", "Typing", "Agents"])
        for index in tabs.tabViewItems.indices {
            tabs.selectedTabViewItemIndex = index
            window.layoutIfNeeded()
            XCTAssertTrue(tabs.tabViewItems[index].viewController?.view.window === window)
        }
        app.showSettings(nil)
        XCTAssertTrue(app.settingsWindow === window)
        window.close()
        XCTAssertNil(app.settingsWindow)
        app.showSettings(nil)
        XCTAssertTrue(app.settingsWindow?.isVisible == true)
        app.settingsWindow?.close()
    }

    func testTypingPreferenceAppliesToOpenDocumentWithoutEditingIt() throws {
        let doc = TextDocument()
        let text = "\"Plain\" -- text"
        try doc.read(from: Data(text.utf8), ofType: TextDocument.markdownTypeID)
        doc.makeWindowControllers()
        defer { doc.close() }
        let editor = try XCTUnwrap(doc.editor)
        _ = editor.view
        let original = editor.textView.isAutomaticQuoteSubstitutionEnabled
        editor.textView.isAutomaticQuoteSubstitutionEnabled = !original
        Prefs.changed()
        XCTAssertEqual(editor.textView.isAutomaticQuoteSubstitutionEnabled, original)
        XCTAssertEqual(editor.textView.string, text)
        XCTAssertFalse(doc.isDocumentEdited)
    }

    func testLocalConfigurationUsesLiteralPathsAndDefaultsToReadOnly() throws {
        let config = AgentConfiguration(host: nil, folder: "/Users/me/My \"notes\"", allowWrites: false)
        let command = "/Applications/Margin.app/Contents/Resources/margin"
        let json = try XCTUnwrap(config.json(command: command))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let servers = try XCTUnwrap(root["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual(servers["margin"]?["command"] as? String, command)
        XCTAssertEqual(servers["margin"]?["args"] as? [String], ["mcp", "--root", config.folder])
    }

    func testRemoteConfigurationRequiresExplicitHostAndFolder() {
        var config = AgentConfiguration(host: "vm", folder: "notes", allowWrites: true)
        XCTAssertEqual(config.arguments, ["mcp", "--host", "vm", "--root", "notes", "--write"])
        for host in ["", "-o", "two words"] {
            config.host = host
            XCTAssertNil(config.arguments)
        }
        config.host = "vm"
        for folder in ["", "/", "../", "~/notes", "--write"] {
            config.folder = folder
            XCTAssertNil(config.arguments)
        }
    }
}
