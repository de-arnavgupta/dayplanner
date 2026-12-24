import SwiftUI

extension View {
    /// A line beneath the screen's title, where the system puts a subtitle: "3 waiting", the date
    /// beneath Today, the week's dates beneath Week (MIN-8.6). Not on iOS 18, which has none.
    @ViewBuilder
    func plannerSubtitle(_ text: String) -> some View {
        if #available(iOS 26.0, *) {
            navigationSubtitle(text)
        } else {
            self
        }
    }
}
