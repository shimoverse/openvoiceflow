import SwiftUI

extension LocalModel {
    // Keep the same mark for every size of a model family.
    var symbolName: String {
        switch self {
        case .parakeet: return "bird.fill"
        case .turbo, .large, .medium, .small, .tiny: return "waveform"
        case .qwen: return "globe"
        case .tara: return "character.bubble"
        case .whistle: return "wind"
        }
    }

    fileprivate func iconColor(dark: Bool) -> Color {
        switch self {
        case .parakeet: return Color(hex: dark ? 0x9FD880 : 0x42721F)
        case .turbo, .large, .medium, .small, .tiny: return Color(hex: dark ? 0x71D1D5 : 0x086C76)
        case .qwen: return Color(hex: dark ? 0xA9B7FF : 0x4F55AE)
        case .tara: return Color(hex: dark ? 0xE9A4D0 : 0x9B407A)
        case .whistle: return dark ? DT.emberDark : DT.emberLight
        }
    }
}

/// Decorative companion to an engine name, including saved models outside the catalog.
struct LocalModelIcon: View {
    let model: LocalModel?
    var size: CGFloat = 24
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = model?.iconColor(dark: scheme == .dark) ?? Color.secondary
        Image(systemName: model?.symbolName ?? "mic.fill")
            .font(.system(size: size * 0.56, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: size / 4))
            .accessibilityHidden(true)
    }
}
