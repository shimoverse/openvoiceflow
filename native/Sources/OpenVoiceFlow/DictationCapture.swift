import Foundation

struct DictationCapture {
    let settings: Settings
    let mode: RewriteMode
    let style: Settings.Style
    var museConsent: UUID? = nil
    var routerConsent: UUID? = nil
    var privateMode = false
}
