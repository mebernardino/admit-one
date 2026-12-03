import SafariServices
import SwiftUI

extension View {
    /// Opens links inside this view in a panel over the app, so closing it returns
    /// the user to the same spot instead of leaving them in Safari.
    func opensLinksInApp() -> some View {
        modifier(InAppBrowser())
    }
}

private struct InAppBrowser: ViewModifier {
    private struct Page: Identifiable {
        let url: URL

        var id: URL { url }
    }

    @State private var page: Page?

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                page = Page(url: url)
                return .handled
            })
            .sheet(item: $page) { page in
                SafariPanel(url: page.url)
                    .ignoresSafeArea()
            }
    }
}

private struct SafariPanel: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
