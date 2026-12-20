import AppKit

enum MainMenu {
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        main.addItem(submenuItem(appMenu(target)))
        main.addItem(submenuItem(fileMenu(target)))
        main.addItem(submenuItem(editMenu()))
        main.addItem(submenuItem(viewMenu(target)))
        let window = windowMenu()
        main.addItem(submenuItem(window))
        NSApp.windowsMenu = window
        let help = helpMenu(target)
        main.addItem(submenuItem(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, _ action: String?, _ key: String = "",
                            _ mods: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action.map { Selector($0) }, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        item.target = target
        item.tag = tag
        menu.addItem(item)
        return item
    }

    private static func appMenu(_ t: AppDelegate) -> NSMenu {
        let m = NSMenu(title: "Margin")
        add(m, "About Margin", "orderFrontStandardAboutPanel:")
        m.addItem(.separator())
        add(m, "Settings…", "showSettings:", ",", target: t)
        m.addItem(.separator())
        add(m, "Install Command Line Tool…", "installCommandLineTool:", target: t)
        m.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        m.addItem(services)
        m.addItem(.separator())
        add(m, "Hide Margin", "hide:", "h")
        add(m, "Hide Others", "hideOtherApplications:", "h", [.command, .option])
        add(m, "Show All", "unhideAllApplications:")
        m.addItem(.separator())
        add(m, "Quit Margin", "terminate:", "q")
        return m
    }

    private static func fileMenu(_ t: AppDelegate) -> NSMenu {
        let m = NSMenu(title: "File")
        add(m, "New", "newDocument:", "n")
        add(m, "New Tab", "newTab:", "t", target: t)
        add(m, "Open…", "openDocument:", "o")
        let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        add(recentMenu, "Clear Menu", "clearRecentDocuments:")
        recent.submenu = recentMenu
        m.addItem(recent)
        m.addItem(.separator())
        add(m, "Close", "performClose:", "w")
        add(m, "Save", "saveDocument:", "s")
        add(m, "Duplicate", "duplicateDocument:", "s", [.command, .shift])
        add(m, "Save As…", "saveDocumentAs:", "s", [.command, .option, .shift])
        add(m, "Rename…", "renameDocument:")
        add(m, "Move To…", "moveDocument:")
        add(m, "Revert To Saved", "revertDocumentToSaved:")
        m.addItem(.separator())
        add(m, "Print…", "printDocument:", "p")
        return m
    }

    static func buildForFilePanel() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenuItem(NSMenu(title: "Margin")))
        main.addItem(submenuItem(editMenu(forFilePanel: true)))
        return main
    }

    private static func editMenu(forFilePanel: Bool = false) -> NSMenu {
        let m = NSMenu(title: "Edit")
        add(m, "Undo", "undo:", "z")
        add(m, "Redo", "redo:", "z", [.command, .shift])
        m.addItem(.separator())
        add(m, "Cut", "cut:", "x")
        add(m, "Copy", "copy:", "c")
        add(m, "Paste", "paste:", "v")
        if !forFilePanel {
            add(m, "Paste and Match Style", "pasteAsPlainText:", "v", [.command, .option, .shift])
            add(m, "Delete", "delete:")
        }
        add(m, "Select All", "selectAll:", "a")
        if forFilePanel { return m }
        m.addItem(.separator())
        add(m, "Copy for LLM", "copyForLLM:", "c", [.command, .shift])
        m.addItem(.separator())

        let find = NSMenu(title: "Find")
        add(find, "Find…", "performTextFinderAction:", "f", tag: 1)
        add(find, "Find and Replace…", "performTextFinderAction:", "f", [.command, .option], tag: 12)
        add(find, "Find Next", "performTextFinderAction:", "g", tag: 2)
        add(find, "Find Previous", "performTextFinderAction:", "g", [.command, .shift], tag: 3)
        add(find, "Use Selection for Find", "performTextFinderAction:", "e", tag: 7)
        add(find, "Jump to Selection", "centerSelectionInVisibleArea:", "j")
        let findItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        findItem.submenu = find
        m.addItem(findItem)

        let spelling = NSMenu(title: "Spelling and Grammar")
        add(spelling, "Show Spelling and Grammar", "showGuessPanel:", ":")
        add(spelling, "Check Document Now", "checkSpelling:", ";")
        spelling.addItem(.separator())
        add(spelling, "Check Spelling While Typing", "toggleContinuousSpellChecking:")
        add(spelling, "Check Grammar With Spelling", "toggleGrammarChecking:")
        add(spelling, "Correct Spelling Automatically", "toggleAutomaticSpellingCorrection:")
        let spellItem = NSMenuItem(title: "Spelling and Grammar", action: nil, keyEquivalent: "")
        spellItem.submenu = spelling
        m.addItem(spellItem)

        let subs = NSMenu(title: "Substitutions")
        add(subs, "Show Substitutions", "orderFrontSubstitutionsPanel:")
        subs.addItem(.separator())
        add(subs, "Smart Copy/Paste", "toggleSmartInsertDelete:")
        add(subs, "Smart Quotes", "toggleAutomaticQuoteSubstitution:")
        add(subs, "Smart Dashes", "toggleAutomaticDashSubstitution:")
        add(subs, "Smart Links", "toggleAutomaticLinkDetection:")
        add(subs, "Text Replacement", "toggleAutomaticTextReplacement:")
        let subsItem = NSMenuItem(title: "Substitutions", action: nil, keyEquivalent: "")
        subsItem.submenu = subs
        m.addItem(subsItem)

        let transforms = NSMenu(title: "Transformations")
        add(transforms, "Make Upper Case", "uppercaseWord:")
        add(transforms, "Make Lower Case", "lowercaseWord:")
        add(transforms, "Capitalize", "capitalizeWord:")
        let transformsItem = NSMenuItem(title: "Transformations", action: nil, keyEquivalent: "")
        transformsItem.submenu = transforms
        m.addItem(transformsItem)
        return m
    }

    private static func viewMenu(_ t: AppDelegate) -> NSMenu {
        let m = NSMenu(title: "View")
        add(m, "Show Line Numbers", "toggleLineNumbers:", target: t)
        add(m, "Use Monospaced Font", "toggleMonospaced:", target: t)
        m.addItem(.separator())
        add(m, "Bigger", "biggerFont:", "+", [.command], target: t)
        // Cmd-= (no Shift) matches the item above; this alternate makes Cmd-Shift-= (a typed "+") work too.
        let shifted = add(m, "Bigger", "biggerFont:", "+", [.command, .shift], target: t)
        shifted.isAlternate = true
        add(m, "Smaller", "smallerFont:", "-", target: t)
        add(m, "Actual Size", "actualSizeFont:", "0", target: t)
        m.addItem(.separator())
        add(m, "Show Preview", "togglePreview:", "p", [.command, .shift], target: t)
        m.addItem(.separator())
        add(m, "Show Tab Bar", "toggleTabBar:")
        add(m, "Enter Full Screen", "toggleFullScreen:", "f", [.command, .control])
        return m
    }

    private static func windowMenu() -> NSMenu {
        let m = NSMenu(title: "Window")
        add(m, "Minimize", "performMiniaturize:", "m")
        add(m, "Zoom", "performZoom:")
        m.addItem(.separator())
        add(m, "Show Previous Tab", "selectPreviousTab:", "\t", [.control, .shift])
        add(m, "Show Next Tab", "selectNextTab:", "\t", [.control])
        add(m, "Move Tab to New Window", "moveTabToNewWindow:")
        add(m, "Merge All Windows", "mergeAllWindows:")
        m.addItem(.separator())
        add(m, "Bring All to Front", "arrangeInFront:")
        return m
    }

    private static func helpMenu(_ t: AppDelegate) -> NSMenu {
        let m = NSMenu(title: "Help")
        add(m, "Margin Help", "openHelp:", "?", target: t)
        add(m, "Using Margin with AI Agents", "openAgentGuide:", target: t)
        m.addItem(.separator())
        add(m, "Report an Issue", "openIssues:", target: t)
        return m
    }
}
