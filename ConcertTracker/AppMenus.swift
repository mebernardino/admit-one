import Observation
import SwiftUI

/// Which of the main screen's drop-down menus is open, and where their buttons are.
///
/// Kept in its own object so that opening a menu redraws only the menu and its button.
/// When this was the main screen's own state, every open and close redrew the whole
/// concert list, re-sorting it, on the animation's first frame, which made it stutter.
@Observable
final class AppMenuState {
    enum Menu { case more, sort }

    private(set) var open: Menu?
    /// Where each menu's button is on screen, for the menu to drop from.
    var moreButtonFrame: CGRect?
    var sortButtonFrame: CGRect?

    static let animation = Animation.spring(response: 0.35, dampingFraction: 0.8)

    func toggle(_ menu: Menu) {
        withAnimation(Self.animation) { open = open == menu ? nil : menu }
    }

    /// Not animated when the menu leads to another screen, so it doesn't shrink into its
    /// button while that screen slides in over it.
    func close(animated: Bool = true) {
        var transaction = Transaction(animation: animated ? Self.animation : nil)
        transaction.disablesAnimations = !animated
        withTransaction(transaction) { open = nil }
    }
}

/// Sizes the menus are placed by.
enum AppMenuLayout {
    /// The least room left between a menu and the screen's edge.
    static let screenMargin: CGFloat = 12
    static let sortMenuWidth: CGFloat = 290
}

/// The open menu over the screen, with everything behind it dimmed a little. Tapping
/// outside it, or its button again, closes it.
struct AppMenuOverlay<MoreMenu: View, SortMenu: View>: View {
    let state: AppMenuState
    let moreMenu: MoreMenu
    let sortMenu: SortMenu

    var body: some View {
        ZStack {
            if state.open != nil {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .onTapGesture { state.close() }
                    // Found by the second break-it run: a swipe here did nothing, neither
                    // scrolling the list nor closing the menu. Like an iOS menu, a swipe
                    // outside it now closes it, and the next swipe scrolls.
                    .gesture(DragGesture(minimumDistance: 8).onChanged { _ in state.close() })
                    .accessibilityLabel("Close menu")
                    .accessibilityAddTraits(.isButton)
                    .transition(.opacity)
            }
            GeometryReader { geometry in
                let origin = geometry.frame(in: .global).origin
                // Before the bar has placed a button, it reports a spot above the screen.
                let more = Self.placed(state.moreButtonFrame)
                    ?? CGRect(x: geometry.size.width - 64, y: 66, width: 38, height: 36)
                let sort = Self.placed(state.sortButtonFrame)
                    ?? CGRect(x: 16, y: 124, width: 110, height: 32)
                switch state.open {
                case .more:
                    // Under the More button, its right edge lined up with the button's group.
                    moreMenu
                        .padding(.top, more.maxY - origin.y + 10)
                        .padding(.trailing, max(Self.screenMargin, geometry.size.width - (more.maxX - origin.x) - 6))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .transition(Self.growing(from: more, in: geometry.size, origin: origin))
                case .sort:
                    // Under the Sort button, lined up with its left edge.
                    // Kept on screen when the button is scrolled partway off the left edge.
                    sortMenu
                        .padding(.top, sort.maxY - origin.y + 8)
                        .padding(.leading, min(max(Self.screenMargin, sort.minX - origin.x), Self.maxLeading(in: geometry.size.width)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .transition(Self.growing(from: sort, in: geometry.size, origin: origin))
                case nil:
                    EmptyView()
                }
            }
            .ignoresSafeArea()
        }
        // Lets taps through to the screen while no menu is open.
        .allowsHitTesting(state.open != nil)
    }

    private static var screenMargin: CGFloat { AppMenuLayout.screenMargin }

    /// The furthest right the sort menu can start and still fit.
    private static func maxLeading(in width: CGFloat) -> CGFloat {
        max(screenMargin, width - AppMenuLayout.sortMenuWidth - screenMargin)
    }

    private static func placed(_ frame: CGRect?) -> CGRect? {
        frame.flatMap { $0.minY >= 0 ? $0 : nil }
    }

    /// Grows out of the button and shrinks back into it. It starts at most of its size
    /// rather than from a speck, so there's little frosted glass to redraw as it grows.
    private static func growing(from button: CGRect, in size: CGSize, origin: CGPoint) -> AnyTransition {
        let anchor = UnitPoint(
            x: (button.midX - origin.x) / max(size.width, 1),
            y: (button.midY - origin.y) / max(size.height, 1)
        )
        return .scale(scale: 0.85, anchor: anchor).combined(with: .opacity)
    }
}

/// A menu button's icon, which turns into an X while its menu is open. Its own view, so
/// only the icon redraws when the menu opens.
struct AppMenuButtonIcon: View {
    let state: AppMenuState
    let menu: AppMenuState.Menu
    let systemImage: String
    var openSystemImage = "xmark"

    var body: some View {
        Image(systemName: state.open == menu ? openSystemImage : systemImage)
            .contentTransition(.symbolEffect(.replace))
    }
}
