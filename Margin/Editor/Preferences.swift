import AppKit

extension Notification.Name {
    static let marginPrefsChanged = Notification.Name("MarginPrefsChanged")
}

enum Prefs {
    private static let d = UserDefaults.standard

    static func register() {
        d.register(defaults: [
            "fontSize": 13.0,
            "monospaced": true,
            "wrapLines": true,
            "showLineNumbers": true,
            "showPreview": false,
            "smartQuotes": false,
            "smartDashes": false,
            "textReplacement": false,
            "linkDetection": false,
            "smartInsertDelete": false,
            "autoSpellingCorrection": false,
            "continuousSpelling": true,
            "grammarChecking": false,
        ])
    }

    private static func changed() { NotificationCenter.default.post(name: .marginPrefsChanged, object: nil) }

    static var fontSize: Double {
        get { max(8, min(48, d.double(forKey: "fontSize"))) }
        set { d.set(max(8, min(48, newValue)), forKey: "fontSize"); changed() }
    }
    static var monospaced: Bool {
        get { d.bool(forKey: "monospaced") }
        set { d.set(newValue, forKey: "monospaced"); changed() }
    }
    static var wrapLines: Bool {
        get { d.bool(forKey: "wrapLines") }
        set { d.set(newValue, forKey: "wrapLines"); changed() }
    }
    static var showLineNumbers: Bool {
        get { d.bool(forKey: "showLineNumbers") }
        set { d.set(newValue, forKey: "showLineNumbers"); changed() }
    }
    static var showPreview: Bool {
        get { d.bool(forKey: "showPreview") }
        set { d.set(newValue, forKey: "showPreview"); changed() }
    }

    static var baseFont: NSFont {
        monospaced
            ? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            : NSFont.systemFont(ofSize: fontSize)
    }

    // Substitution and spelling choices made in the Edit menu.
    static func apply(to tv: NSTextView) {
        tv.isAutomaticQuoteSubstitutionEnabled = d.bool(forKey: "smartQuotes")
        tv.isAutomaticDashSubstitutionEnabled = d.bool(forKey: "smartDashes")
        tv.isAutomaticTextReplacementEnabled = d.bool(forKey: "textReplacement")
        tv.isAutomaticLinkDetectionEnabled = d.bool(forKey: "linkDetection")
        tv.smartInsertDeleteEnabled = d.bool(forKey: "smartInsertDelete")
        tv.isAutomaticSpellingCorrectionEnabled = d.bool(forKey: "autoSpellingCorrection")
        tv.isContinuousSpellCheckingEnabled = d.bool(forKey: "continuousSpelling")
        tv.isGrammarCheckingEnabled = d.bool(forKey: "grammarChecking")
    }

    static func save(from tv: NSTextView) {
        d.set(tv.isAutomaticQuoteSubstitutionEnabled, forKey: "smartQuotes")
        d.set(tv.isAutomaticDashSubstitutionEnabled, forKey: "smartDashes")
        d.set(tv.isAutomaticTextReplacementEnabled, forKey: "textReplacement")
        d.set(tv.isAutomaticLinkDetectionEnabled, forKey: "linkDetection")
        d.set(tv.smartInsertDeleteEnabled, forKey: "smartInsertDelete")
        d.set(tv.isAutomaticSpellingCorrectionEnabled, forKey: "autoSpellingCorrection")
        d.set(tv.isContinuousSpellCheckingEnabled, forKey: "continuousSpelling")
        d.set(tv.isGrammarCheckingEnabled, forKey: "grammarChecking")
    }
}
