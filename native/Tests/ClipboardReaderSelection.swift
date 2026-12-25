import ApplicationServices

// These standalone clipboard readers have a stable insertion point, but
// never edit the field. A read alone must leave delivery unconfirmed.
func AXUIElementCopyAttributeValue(_ field: AXUIElement, _ name: CFString,
                                   _ out: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    precondition(name as String == kAXSelectedTextRangeAttribute)
    var caret = CFRange(location: 0, length: 0)
    out.pointee = AXValueCreate(.cfRange, &caret)
    return .success
}
