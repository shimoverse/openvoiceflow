import SwiftUI

/// A dashboard row must grow with its content. First Words can contain an
/// arbitrarily long dictation, so a fixed row height lets its card paint over
/// the notice above and the chart below.
struct HomeCardRow<Left: View, Right: View>: View {
    let minimumHeight: CGFloat
    let rightWidth: CGFloat?
    @ViewBuilder let left: () -> Left
    @ViewBuilder let right: () -> Right

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            left().frame(maxWidth: .infinity)
            if let rightWidth {
                right().frame(width: rightWidth)
            } else {
                right().frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: minimumHeight)
    }
}
