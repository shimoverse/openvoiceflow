import AppKit
import SwiftUI

private struct FramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func reportFrame(_ name: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: FramesKey.self, value: [name: proxy.frame(in: .named("home"))])
        })
    }
}

@MainActor
private final class Probe {
    var frames: [String: CGRect] = [:]
}

@MainActor
private struct Fixture: View {
    let width: CGFloat
    let longText: Bool
    let probe: Probe

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading) {
                    Text("Your menu bar is full, so macOS is hiding the waveform.")
                    Text("Dictation still works — the hotkey doesn't need the icon. To see it again, hold ⌘ and drag other icons off the bar, or drag ours toward the clock: rightmost icons are the last macOS hides. Apps can't set their own priority; where you drop it is where it stays.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1))
                .reportFrame("banner")

            HomeCardRow(minimumHeight: 256, rightWidth: 300) {
                VStack { Text("TIME BACK"); Spacer(); Text("3,199 words · 91 takes") }
                    .padding(20).frame(maxWidth: .infinity, minHeight: 256).background(Color.white)
            } right: {
                VStack(alignment: .leading) {
                    Text("YOUR FIRST WORDS")
                    Text(longText ? String(repeating: "A very long first dictation has many paragraphs and must remain readable. ", count: 24) : "A short first dictation.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text("1 December · in Notes")
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white)
                .reportFrame("firstWords")
            }

            Text("This week — minutes returned per day")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).background(Color.white)
                .reportFrame("chart")
            }
        }
        .frame(width: width)
        .coordinateSpace(name: "home")
        .onPreferenceChange(FramesKey.self) { probe.frames = $0 }
    }
}

@main
@MainActor
struct HomeCardLayoutTest {
    static func main() {
        for width: CGFloat in [700, 1000] {
            for longText in [false, true] {
                let probe = Probe()
                let host = NSHostingView(rootView: Fixture(width: width, longText: longText, probe: probe))
                host.frame = NSRect(x: 0, y: 0, width: width, height: 1400)
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                host.layoutSubtreeIfNeeded()
                guard let banner = probe.frames["banner"],
                      let first = probe.frames["firstWords"],
                      let chart = probe.frames["chart"] else {
                    fatalError("Missing rendered frames at width \(width)")
                }
                // SwiftUI's named coordinate space is top-down for these views.
                precondition(banner.maxY + 13 <= first.minY,
                             "Banner and First Words overlap at \(width): \(banner), \(first)")
                precondition(first.maxY + 13 <= chart.minY,
                             "First Words and chart overlap at \(width): \(first), \(chart)")
                print("PASS width=\(width), longText=\(longText): \(banner), \(first), \(chart)")
                if width == 700 && longText,
                   let directory = ProcessInfo.processInfo.environment["OVF_LAYOUT_SCREENSHOT_DIR"],
                   let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    guard let png = bitmap.representation(using: .png, properties: [:]) else {
                        fatalError("Could not render layout screenshot")
                    }
                    let url = URL(fileURLWithPath: directory).appendingPathComponent("home-card-layout.png")
                    try! png.write(to: url)
                    print("SCREENSHOT \(url.path)")
                }
            }
        }
    }
}
