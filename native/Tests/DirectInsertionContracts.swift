import AppKit
import ApplicationServices

// Standalone executable. Only the OS boundary is simulated. Never send an
// event, access a real field, or put a dictation on the general clipboard.
private final class Editor {
    static var live = Editor()
    let app: DestinationApplication
    init(_ id: String? = "com.openai.codex") {
        app = DestinationApplication(bundleID: id, processID: 7100)
    }
    let window = AXUIElementCreateApplication(7101)
    let field = AXUIElementCreateApplication(7102)
    let other = AXUIElementCreateApplication(7103)
    var text = ""
    var selection = NSRange(location: 0, length: 0)
    var moved = false, secure = false, selectionTimedOut = false
    var role = "AXTextArea"
    var writable = true, applyWrite = false
    var selectionResult = AXError.success, writeResult = AXError.success
    var reads = 0, axWrites = 0
    var onRead: (Int) -> Void = { _ in }

    func access(cursor: Bool) -> DestinationAccess {
        DestinationAccess(frontmost: { self.app }, focused: { _ in
            DestinationFocus(window: self.window, field: self.moved ? self.other : self.field,
                             role: self.role, subrole: self.secure ? "AXSecureTextField" : nil,
                             editable: true, enabled: true)
        }, pasteAtCursor: { cursor })
    }

    func target(_ access: DestinationAccess, version: Int) -> DictationDestination {
        DictationDestination(bundleID: app.bundleID, processID: app.processID, appName: "Fixture",
                             clipboardVersion: version).captureFocusedFieldAtStart(using: access)
    }

    func insert(_ payload: String) {
        text = (text as NSString).replacingCharacters(in: selection, with: payload)
        selection = NSRange(location: selection.location + payload.utf16.count, length: 0)
    }
}

// Module-local functions shadow the four AX calls in Paster for this test only.
func AXUIElementIsAttributeSettable(_ field: AXUIElement, _ name: CFString,
                                     _ out: UnsafeMutablePointer<DarwinBoolean>) -> AXError {
    precondition(name as String == kAXSelectedTextAttribute)
    out.pointee = DarwinBoolean(Editor.live.writable)
    return .success
}

func AXUIElementSetAttributeValue(_ field: AXUIElement, _ name: CFString, _ value: CFTypeRef) -> AXError {
    let editor = Editor.live
    precondition(CFEqual(field, editor.field) && !editor.moved && !editor.secure && editor.writable)
    precondition(name as String == kAXSelectedTextAttribute)
    editor.axWrites += 1
    if editor.applyWrite { editor.insert(value as! String) }
    return editor.writeResult
}

func AXUIElementCopyAttributeValue(_ field: AXUIElement, _ name: CFString,
                                   _ out: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    let editor = Editor.live
    precondition(CFEqual(field, editor.field))
    if name as String == kAXNumberOfCharactersAttribute {
        out.pointee = editor.text.utf16.count as NSNumber
        return .success
    }
    precondition(name as String == kAXSelectedTextRangeAttribute)
    editor.reads += 1
    editor.onRead(editor.reads)
    if editor.selectionTimedOut && editor.reads == 1 { return .cannotComplete }
    if editor.selectionResult != .success { return editor.selectionResult }
    var range = CFRange(location: editor.selection.location, length: editor.selection.length)
    out.pointee = AXValueCreate(.cfRange, &range)
    return .success
}

func AXUIElementCopyParameterizedAttributeValue(_ field: AXUIElement, _ name: CFString, _ parameter: CFTypeRef,
                                                _ out: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    let editor = Editor.live
    precondition(CFEqual(field, editor.field) && name as String == kAXStringForRangeParameterizedAttribute)
    var range = CFRange()
    precondition(AXValueGetValue(parameter as! AXValue, .cfRange, &range))
    out.pointee = (editor.text as NSString).substring(with: NSRange(location: range.location, length: range.length)) as CFString
    return .success
}

@main struct DirectInsertionContracts {
    @MainActor static func main() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        precondition(board.setString("previous", forType: .string))
        let clipboard = SystemDictationPasteboard(board)
        let sample = "OVF 🧭 नमस्ते 世界!"
        let unknown = "test.\(UUID().uuidString)"
        let original = ["com.openai.codex", "com.hnc.Discord", "com.brave.Browser", "com.google.Chrome",
                        "com.tinyspeck.slackmacgap", "com.microsoft.edgemac", "com.google.Chrome.canary",
                        "com.anthropic.claudefordesktop"]
        let apps: [String?] = original + ["com.apple.Safari", "org.mozilla.firefox", "com.apple.TextEdit", unknown, nil]
        for (id, cursor) in apps.flatMap({ [($0, true), ($0, false)] }) {
            let editor = Editor(id)
            Editor.live = editor
            let access = editor.access(cursor: cursor)
            func start() -> DictationDestination { editor.target(access, version: board.changeCount) }
            func direct(_ text: String, expected: DeliveryStatus, events: Int = 0, writes: Int = 0,
                        to captured: DictationDestination? = nil, current: Bool = true,
                        issue: PasteFailureDetail? = nil, onWait: () -> Void = {}, apply: (String) -> Void = { _ in }) async {
                let before = board.changeCount
                let beforeWrites = editor.axWrites
                let target = (captured ?? start()).validatedAtRelease(using: access)
                var keys: [CGEventType] = []
                var actualIssue: PasteFailureDetail?
                let status = await Paster.deliver(text, allowClipboard: { false }, to: target,
                    isCurrent: { current }, access: access, clipboard: clipboard,
                    onWait: { delivered in precondition(!delivered); onWait() },
                    onFailure: { actualIssue = $0 },
                    postTextEvent: { event, pid in
                        precondition(!editor.moved && !editor.secure && pid == editor.app.processID)
                        precondition(event.flags.isEmpty && event.getIntegerValueField(.keyboardEventKeycode) == 0)
                        keys.append(event.type)
                        guard event.type == .keyDown else { return }
                        var units = [UniChar](repeating: 0, count: text.utf16.count + 1)
                        var count = 0
                        event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &count,
                                                       unicodeString: &units)
                        let payload = String(decoding: units.prefix(count), as: UTF16.self)
                        precondition(payload == text)
                        apply(payload)
                    }, sendCommandV: { preconditionFailure("Copy off must never use the clipboard") })
                if let issue { precondition(actualIssue == issue) }
                precondition(keys == (events == 0 ? [] : [.keyDown, .keyUp]))
                precondition(status == expected && editor.axWrites == beforeWrites + writes && before == board.changeCount)
            }

            if id == "com.hnc.Discord" || id == unknown {
                // Empty Slate fields can start with the caret AFTER a marker.
                // The actual first edit discards the marker and its newline.
                func reset() {
                    editor.text = "\u{FEFF}\n"
                    editor.selection = NSRange(location: 1, length: 0)
                }
                func replaceMarker(_ value: String) {
                    editor.text = value
                    editor.selection = NSRange(location: value.utf16.count, length: 0)
                }
                reset()
                await direct(sample, expected: .pasteDispatched, events: 1, apply: replaceMarker)
                precondition(editor.text == sample)
                reset()
                let pasted = await Paster.deliver(sample, allowClipboard: { true },
                    to: start().validatedAtRelease(using: access), isCurrent: { true }, access: access,
                    clipboard: clipboard, sendCommandV: {
                        replaceMarker(board.string(forType: .string)!)
                        return true
                    }, wait: {})
                precondition(pasted == .pasteDispatched && editor.text == sample)
                reset()
                editor.text = "ab"
                await direct(sample, expected: .pasteUnconfirmed, events: 1, apply: replaceMarker)
                reset()
                editor.text = "ab"
                await direct(sample, expected: .pasteDispatched, events: 1, apply: editor.insert)
                precondition(editor.text == "a" + sample + "b")
            }
            editor.text = "🙌 old draft"
            editor.selection = NSRange(location: 3, length: 3)
            await direct(sample, expected: .pasteDispatched, events: 1, apply: editor.insert)
            precondition(editor.text == "🙌 " + sample + " draft")

            var pending = ""
            await direct(sample, expected: .pasteDispatched, events: 1,
                         onWait: { editor.insert(pending) }, apply: { pending = $0 })
            precondition(editor.text == "🙌 " + sample + sample + " draft")
            await direct(sample, expected: .pasteUnconfirmed, events: 1, issue: .caretMismatch)
            precondition(editor.text == "🙌 " + sample + sample + " draft")
            await direct("wrong", expected: .pasteUnconfirmed, events: 1, issue: .textMismatch, apply: { _ in editor.insert("other") })

            // Before release only Current field in a generic app may follow
            // a move. After release even a retry must keep the same field.
            let anchored = !cursor || original.contains(id ?? "")
            let captured = anchored ? start() : start().validatedAtRelease(using: access)
            editor.moved = true
            await direct(sample, expected: .targetChanged, to: captured)
            editor.moved = false
            editor.secure = true
            await direct(sample, expected: .unsafeField)
            editor.secure = false
            editor.reads = 0
            editor.onRead = { if $0 == 2 { editor.moved = true } }
            await direct(sample, expected: .targetChanged)
            editor.moved = false
            editor.reads = 0
            editor.onRead = { if $0 == 2 { editor.selection.length = 1 } }
            await direct(sample, expected: .targetChanged)
            editor.reads = 0
            editor.selection.length = 0
            let before = board.string(forType: .string)
            let replaced = await Paster.deliver(sample, allowClipboard: { true },
                to: start().validatedAtRelease(using: access), isCurrent: { true }, access: access,
                clipboard: clipboard, sendCommandV: { preconditionFailure("selection changed during paste") })
            precondition(replaced == .targetChanged && board.string(forType: .string) == before)
            editor.onRead = { _ in }
            // A timeout cannot leave the paste without a selection guard.
            // The next successful read may describe an entirely new selection.
            editor.reads = 0
            editor.selectionTimedOut = true
            let version = board.changeCount
            var commands = 0
            let unreadable = await Paster.deliver(sample, allowClipboard: { true },
                to: start().validatedAtRelease(using: access), isCurrent: { true }, access: access,
                clipboard: clipboard, sendCommandV: { commands += 1; return true }, wait: {})
            precondition(unreadable == .fieldUnverified && commands == 0 && board.changeCount == version,
                         "an unreadable selection must stop paste before changing the clipboard")
            editor.selectionTimedOut = false
            await direct(sample, expected: .copyAvailable, current: false)
            for unsafe in ["x\t", "a\0b", "a\n\tb", "\u{009D}", "\u{F700}", "a\n\u{F700}",
                           String(repeating: "x", count: 65_537)] {
                await direct(unsafe, expected: .fieldUnverified)
            }
            // Literal multiline replacement never simulates Return. Failure
            // or timeout after a write must not trigger another input path.
            editor.text = ""
            editor.selection = NSRange(location: 0, length: 0)
            editor.writable = false
            await direct("a\nb", expected: .fieldUnverified, issue: .directInputUnsupported)
            await direct(sample, expected: .pasteDispatched, events: 1, apply: editor.insert)
            editor.writable = true
            await direct("a\nb", expected: .pasteUnconfirmed, writes: 1, issue: .caretMismatch)
            editor.applyWrite = true
            let beforeLines = editor.text
            await direct("a\nb", expected: .pasteDispatched, writes: 1)
            editor.writeResult = .cannotComplete
            await direct("c\nd", expected: .pasteUnconfirmed, writes: 1, issue: .writeTimedOut)
            precondition(editor.text == beforeLines + "a\nbc\nd")
            editor.applyWrite = false
            editor.writeResult = .success
            if id == unknown {
                for role in ["AXTextField", "AXComboBox", "AXGroup", "AXWebArea", "AXSearchField"] {
                    editor.role = role
                    let draft = editor.text
                    await direct(sample, expected: .pasteDispatched, events: 1, apply: editor.insert)
                    await direct("a\nb", expected: .fieldUnverified, issue: .directInputUnsupported)
                    precondition(editor.text == draft + sample)
                }
                editor.role = "AXTextArea"
                for error in [AXError.attributeUnsupported, .noValue] {
                    let draft = editor.text
                    editor.selectionResult = error
                    await direct(sample, expected: .pasteUnconfirmed, events: 1, issue: .selectionUnavailable,
                                 apply: editor.insert)
                    await direct("a\nb", expected: .fieldUnverified, issue: .directInputUnsupported)
                    precondition(editor.text == draft + sample)
                }
                editor.selectionResult = .cannotComplete
                await direct(sample, expected: .fieldUnverified, issue: .selectionUnavailable)
                editor.selectionResult = .success
            }
            editor.text = ""
            editor.selection = NSRange(location: 0, length: 0)
            var expected = ""
            for i in 1...50 {
                let token = "[\(i)]"
                await direct(token, expected: .pasteDispatched, events: 1, apply: editor.insert)
                expected += token
                precondition(editor.text == expected)
            }

            // Let a new take supersede the first while its event is still in
            // flight. A late acknowledgement must never send either one again.
            var firstCurrent = true
            var saved = false
            var sent = 0
            let first = Task { @MainActor in
                await Paster.deliver("first", allowClipboard: { false },
                    to: start().validatedAtRelease(using: access), isCurrent: { firstCurrent },
                    access: access, clipboard: clipboard,
                    onWait: { delivered in precondition(!delivered); saved = true },
                    postTextEvent: { event, _ in if event.type == .keyDown { sent += 1 } })
            }
            for _ in 0..<100 where !saved { await Task.yield() }
            precondition(saved)
            firstCurrent = false
            editor.insert("first")
            await direct("second", expected: .pasteDispatched, events: 1, apply: editor.insert)
            let earlier = await first.value
            precondition(earlier == .pasteUnconfirmed && sent == 1 && editor.text == expected + "firstsecond")

            for insert in [false, true] {
                let target = start().validatedAtRelease(using: access)
                var copied = false
                let status = await Paster.deliver(sample, allowClipboard: { true }, to: target,
                    isCurrent: { true }, access: access, clipboard: clipboard, keepOnClipboard: true,
                    onCopy: { copied = true }, onWait: { precondition(!$0) }, sendCommandV: {
                        precondition(board.string(forType: .string) == sample)
                        if insert { editor.insert(sample) }
                        return true
                    }, wait: {
                        board.clearContents()
                        precondition(board.setString("newer", forType: .string))
                    })
                precondition(status == (insert ? .pasteDispatched : .pasteUnconfirmed))
                precondition(!copied && board.string(forType: .string) == "newer")
            }
        }
        print("PASS: \(apps.count) simulated app identities, both modes, web marker, exact UTF-16 replacement, delayed/ignored/wrong input, literal multiline, \(apps.count * 100) rapid inserts, focus and clipboard safety")
    }
}
