import ApplicationServices

// A clipboard read does not change the editor. Only a simulated insertion
// moves the caret and makes the new range available to the production checks.
enum ClipboardEditor {
    static var text = ""
    static var selectionResult = AXError.success
    static func insert(_ value: String) { text += value }
}

func AXUIElementCopyAttributeValue(_ field: AXUIElement, _ name: CFString,
                                   _ out: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    precondition(name as String == kAXSelectedTextRangeAttribute)
    guard ClipboardEditor.selectionResult == .success else { return ClipboardEditor.selectionResult }
    var caret = CFRange(location: ClipboardEditor.text.utf16.count, length: 0)
    out.pointee = AXValueCreate(.cfRange, &caret)
    return .success
}

func AXUIElementCopyParameterizedAttributeValue(_ field: AXUIElement, _ name: CFString, _ parameter: CFTypeRef,
                                                _ out: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    precondition(name as String == kAXStringForRangeParameterizedAttribute)
    var range = CFRange()
    precondition(AXValueGetValue(parameter as! AXValue, .cfRange, &range))
    out.pointee = (ClipboardEditor.text as NSString)
        .substring(with: NSRange(location: range.location, length: range.length)) as CFString
    return .success
}
