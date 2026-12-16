import SwiftUI
import UIKit

// MARK: - iOS 15 compatibility shims
// The upstream project targets iOS 16 and uses a handful of iOS 16-only SwiftUI
// APIs. These shims keep the UI source untouched while running on iOS 15.

/// Drop-in replacement for SwiftUI.NavigationStack (iOS 16+).
/// All upstream call sites use the plain `NavigationStack { ... }` container form
/// without NavigationPath or navigationDestination, so NavigationView with a
/// stack style is behaviourally equivalent on iOS 15.
struct NavigationStack<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        NavigationView { content }
            .navigationViewStyle(StackNavigationViewStyle())
    }
}

/// Drop-in replacement for SwiftUI.LabeledContent (iOS 16+).
/// Upstream only uses the `LabeledContent(title, value: String)` convenience form.
struct LabeledContent: View {
    private let title: String
    private let value: String

    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).foregroundColor(.secondary)
            Spacer(minLength: 8)
            Text(value).foregroundColor(.primary).multilineTextAlignment(.trailing)
        }
    }
}

/// iOS 15 replacement for SwiftUI.ShareLink (iOS 16+).
@MainActor
enum NiuNiuShare {
    static func present(url: URL, subject: String, message: String) {
        let items: [Any] = [message, url]
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = topViewController()?.view
            popover.sourceRect = CGRect(x: UIScreen.main.bounds.midX, y: UIScreen.main.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        topViewController()?.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            if let nav = presented as? UINavigationController, let visible = nav.visibleViewController {
                top = visible
            } else if let tab = presented as? UITabBarController, let selected = tab.selectedViewController {
                top = selected
            } else {
                top = presented
            }
        }
        return top
    }
}

/// iOS 15 replacement for `TextField(..., axis: .vertical)` (iOS 16+).
struct NiuNiuMultilineTextField: View {
    @Binding var text: String
    let placeholder: String
    var minHeight: CGFloat = 60
    var maxHeight: CGFloat = 120

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .frame(minHeight: minHeight, maxHeight: maxHeight)
            if text.isEmpty {
                Text(placeholder)
                    .foregroundColor(Color(UIColor.placeholderText))
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
            }
        }
    }
}