import SwiftUI
import UIKit

extension View {
    /// Makes the sheet this is in as tall as `height`, and changes it as `height` changes. Nil is
    /// full height.
    ///
    /// `presentationDetents` is only read as the sheet opens: a height measured from what is in the
    /// sheet, or changed later, was not taken. So the sheet has one size of its own that looks the
    /// height up, and is told to look again.
    func sheetHeight(_ height: CGFloat?) -> some View {
        background(FittedSheetReader(height: height))
            .presentationDetents([.custom(FittedDetent.self)])
    }
}

private struct FittedDetent: CustomPresentationDetent {
    /// The height wanted now. One sheet of this kind is open at a time.
    @MainActor static var wanted: CGFloat?

    static func height(in context: Context) -> CGFloat? {
        MainActor.assumeIsolated { wanted.map { min($0, context.maxDetentValue) } ?? context.maxDetentValue }
    }
}

private struct FittedSheetReader: UIViewControllerRepresentable {
    let height: CGFloat?

    func makeUIViewController(context: Context) -> UIViewController {
        FittedDetent.wanted = height
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard FittedDetent.wanted != height else { return }
        FittedDetent.wanted = height
        // After this update, when the controller is in the sheet.
        Task { @MainActor in
            guard let sheet = controller.sheetPresentationController else { return }
            sheet.animateChanges { sheet.invalidateDetents() }
        }
    }
}
