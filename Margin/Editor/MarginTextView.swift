import AppKit

final class MarginTextView: NSTextView {
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { Prefs.apply(to: self) }
        return ok
    }

    // Persist the choices the user makes in the Edit menu (Substitutions and Spelling).
    override func toggleAutomaticQuoteSubstitution(_ sender: Any?) { super.toggleAutomaticQuoteSubstitution(sender); Prefs.save(from: self) }
    override func toggleAutomaticDashSubstitution(_ sender: Any?) { super.toggleAutomaticDashSubstitution(sender); Prefs.save(from: self) }
    override func toggleAutomaticTextReplacement(_ sender: Any?) { super.toggleAutomaticTextReplacement(sender); Prefs.save(from: self) }
    override func toggleAutomaticLinkDetection(_ sender: Any?) { super.toggleAutomaticLinkDetection(sender); Prefs.save(from: self) }
    override func toggleSmartInsertDelete(_ sender: Any?) { super.toggleSmartInsertDelete(sender); Prefs.save(from: self) }
    override func toggleAutomaticSpellingCorrection(_ sender: Any?) { super.toggleAutomaticSpellingCorrection(sender); Prefs.save(from: self) }
    override func toggleContinuousSpellChecking(_ sender: Any?) { super.toggleContinuousSpellChecking(sender); Prefs.save(from: self) }
    override func toggleGrammarChecking(_ sender: Any?) { super.toggleGrammarChecking(sender); Prefs.save(from: self) }
}
