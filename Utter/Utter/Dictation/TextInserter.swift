import AppKit
import ApplicationServices
import Carbon.HIToolbox
import UtterKit

/// What happened when Utter tried to type the transcript.
enum InsertOutcome: Equatable {
    case pasted
    /// A password field (or another secure-input app) is focused; nothing was typed.
    case blockedSecureInput
    /// Accessibility isn't granted, so the text was only put on the clipboard.
    case copiedOnly
}

/// Reads the focused text field through the Accessibility API.
enum FocusContext {
    /// Up to `limit` characters immediately before the cursor in the focused field, if readable.
    static func textBeforeCursor(limit: Int = 200) -> String? {
        guard let element = focusedElement() else { return nil }
        var rangeRef: CFTypeRef?
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let rangeValue = rangeRef, CFGetTypeID(rangeValue) == AXValueGetTypeID(),
              let value = valueRef as? String
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else { return nil }
        let utf16 = value.utf16
        let location = min(max(range.location, 0), utf16.count)
        let end = utf16.index(utf16.startIndex, offsetBy: location)
        let start = utf16.index(end, offsetBy: -min(limit, location))
        return String(utf16[start..<end]) ?? nil
    }

    /// True when the focused element is a password field.
    static func focusedElementIsSecure() -> Bool {
        guard let element = focusedElement() else { return false }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        return (subrole as? String) == (kAXSecureTextFieldSubrole as String)
    }

    private static func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }
}

/// Types text into the frontmost app the way Wispr Flow does: put it on the clipboard,
/// send ⌘V, then put the user's previous clipboard back.
@MainActor
final class TextInserter {
    /// Pasteboard types that tell clipboard managers to ignore this entry (nspasteboard.org).
    private static let markerTypes: [NSPasteboard.PasteboardType] = [
        .init("org.nspasteboard.TransientType"),
        .init("org.nspasteboard.ConcealedType"),
        .init("com.utter.transcript"),
    ]

    func insert(_ transcript: String, restoreClipboard: Bool) async -> InsertOutcome {
        let pasteboard = NSPasteboard.general

        guard AXIsProcessTrusted() else {
            pasteboard.clearContents()
            pasteboard.setString(transcript.trimmingCharacters(in: .whitespacesAndNewlines), forType: .string)
            return .copiedOnly
        }
        if IsSecureEventInputEnabled() || FocusContext.focusedElementIsSecure() {
            return .blockedSecureInput
        }

        let text = TextSpacing.prepare(transcript, textBeforeCursor: FocusContext.textBeforeCursor())
        let saved = restoreClipboard ? snapshot(pasteboard) : []

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for type in Self.markerTypes { item.setData(Data(), forType: type) }
        pasteboard.writeObjects([item])
        let ourChangeCount = pasteboard.changeCount

        postCommandV()

        if restoreClipboard {
            // Give the target app time to read the clipboard before restoring it.
            try? await Task.sleep(for: .milliseconds(350))
            if pasteboard.changeCount == ourChangeCount {
                restore(saved, to: pasteboard)
            }
        }
        return .pasted
    }

    /// Puts text on the clipboard without pasting (for "Copy last transcript").
    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func postCommandV() {
        // A private event source keeps the user's real modifier state out of the synthetic event.
        let source = CGEventSource(stateID: .privateState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private typealias SavedItem = [(NSPasteboard.PasteboardType, Data)]

    private func snapshot(_ pasteboard: NSPasteboard) -> [SavedItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    private func restore(_ saved: [SavedItem], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !saved.isEmpty else { return }
        let items = saved.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(items)
    }
}
