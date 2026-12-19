import SwiftUI
import UIKit

/// Finds where each tab sits in the system tab bar, so a carried task can rest on a tab to open
/// its screen, as it did on the app's own tab bar. SwiftUI's `TabView` doesn't say where its tabs
/// are, so this looks in the window for the tab bar and the tab whose label it carries.
///
/// Frames are in window coordinates, which match SwiftUI's `.global` space for a full-screen app.
@MainActor
enum TabBarItemLocator {
    /// The frame of each tab title found in the window's tab bar.
    static func frames(titles: [String], in window: UIWindow?) -> [String: CGRect] {
        guard let window else { return [:] }
        guard let tabBar = find(UITabBar.self, in: window), !tabBar.isHidden else {
            return systemTabFrames(titles: titles, in: window)
        }
        var found: [String: CGRect] = [:]
        // Each tab is an accessibility element named by its title; the largest such view is the tab.
        visit(tabBar) { view in
            guard let label = view.accessibilityLabel, titles.contains(label), view.window != nil else { return }
            let frame = view.convert(view.bounds, to: window)
            if frame.width * frame.height > (found[label].map { $0.width * $0.height } ?? 0) {
                found[label] = frame
            }
        }
        if found.count == titles.count { return found }

        // Otherwise the bar's width shared equally, in the order the tabs are given.
        let bar = tabBar.convert(tabBar.bounds, to: window)
        let width = bar.width / CGFloat(max(1, titles.count))
        return Dictionary(uniqueKeysWithValues: titles.enumerated().map { index, title in
            (title, CGRect(x: bar.minX + CGFloat(index) * width, y: bar.minY, width: width, height: bar.height))
        })
    }

    /// On iPad the tabs are not a `UITabBar`: they are the bar at the top of the window and the
    /// sidebar it opens into. Their items are found the same way, by title, but only inside the
    /// system's own tab views, so a screen title of the same name is never taken for a tab.
    private static func systemTabFrames(titles: [String], in window: UIWindow) -> [String: CGRect] {
        var found: [String: CGRect] = [:]
        visit(window) { view in
            guard let label = view.accessibilityLabel, titles.contains(label), isInSystemTabs(view) else { return }
            let frame = view.convert(view.bounds, to: window)
            if frame.width * frame.height > (found[label].map { $0.width * $0.height } ?? 0) {
                found[label] = frame
            }
        }
        return found
    }

    private static func isInSystemTabs(_ view: UIView) -> Bool {
        var current: UIView? = view
        var depth = 0
        while let candidate = current, depth < 10 {
            let name = String(describing: type(of: candidate))
            if name.contains("TabBar") || name.contains("TabSidebar") || name.contains("TabOutline") { return true }
            current = candidate.superview
            depth += 1
        }
        return false
    }

    private static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews {
            if let match = find(type, in: sub) { return match }
        }
        return nil
    }

    private static func visit(_ view: UIView, _ body: (UIView) -> Void) {
        body(view)
        for sub in view.subviews where !sub.isHidden && sub.alpha > 0.01 {
            visit(sub, body)
        }
    }
}

/// An invisible view that knows its window, so the tab bar beside it can be found.
struct WindowReader: UIViewRepresentable {
    let onWindow: (UIWindow?) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.onWindow = onWindow
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.onWindow = onWindow
    }

    final class Probe: UIView {
        var onWindow: ((UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window)
        }
    }
}
