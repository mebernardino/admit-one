import Observation
import SwiftUI

/// One tip in the first-launch tutorial, each pointing at a real control on the main screen.
enum TutorialStep: Int, CaseIterable, Identifiable {
    case ticket, sectionHeader, jumpBar, filters, checkPrices, calendar, myShows, more

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .ticket: "Shows for you"
        case .sectionHeader: "Fold sections away"
        case .jumpBar: "Jump around"
        case .filters: "Your filters"
        case .checkPrices: "Find missing prices"
        case .calendar: "Calendar"
        case .myShows: "My Shows"
        case .more: "More"
        }
    }

    var message: String {
        switch self {
        case .ticket:
            "Each ticket is an upcoming show by an artist you listen to. Tap one for the venue, setlist, and prices, and to mark it Going or Interested. Going asks what you paid."
        case .sectionHeader:
            "Tap a section's title to fold it shut, and tap again to open it."
        case .jumpBar:
            "Skip to a section, or change how shows are sorted."
        case .filters:
            "Where, how far, your budget, and which dates. Tap Edit to change them."
        case .checkPrices:
            "Ticketmaster doesn't list every price. This opens each unpriced show on another ticket site, to save its lowest price to the ticket. Pick the site in More."
        case .calendar:
            "See your shows laid out by date."
        case .myShows:
            "Shows you marked Interested or Going, and the ones you've been to."
        case .more:
            "Your top artists, which site to check prices on, whether prices save automatically, and light or dark mode. You can replay this tutorial here too."
        }
    }
}

/// Where each control the tips point at is on screen.
///
/// Its own object, read only by the tutorial: the first ticket and the section header
/// move with every frame of scrolling, and when these were the main screen's own state,
/// each of those moves redrew the whole concert list.
@Observable
final class TutorialTargets {
    var frames: [TutorialStep: CGRect] = [:]
}

extension View {
    /// Reports where this control is on screen, so a tutorial tip can point at it. With no
    /// step (a ticket other than the first, say), it reports nothing.
    func tutorialTarget(_ step: TutorialStep?, in targets: TutorialTargets) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if let step { targets.frames[step] = frame }
        }
        // Found by the second break-it run: a folded section's ticket kept its old spot, so
        // its tip outlined empty space. A control that goes away is forgotten.
        .onDisappear {
            if let step { targets.frames[step] = nil }
        }
    }
}

/// Dims the screen except for the control a tip is about, with the tip in a card beside it.
/// Steps whose control isn't on screen are skipped.
struct TutorialOverlay: View {
    let tutorialTargets: TutorialTargets
    let onFinish: () -> Void
    @State private var stepIndex = 0

    private var targets: [TutorialStep: CGRect] { tutorialTargets.frames }

    /// The steps whose controls are showing, in order.
    private var steps: [TutorialStep] {
        TutorialStep.allCases.filter { targets[$0].map { !$0.isEmpty } ?? false }
    }

    /// The outline around a control: a little room on every side, but never past the
    /// screen's edges, which full-width controls like tickets would otherwise push it over.
    static func outline(around control: CGRect, in screen: CGSize) -> CGRect {
        let padded = control.insetBy(dx: -6, dy: -6)
        let onScreen = CGRect(origin: .zero, size: screen).insetBy(dx: 4, dy: 4)
        let clipped = padded.intersection(onScreen)
        return clipped.isNull ? padded : clipped
    }

    /// Where a step's control is on a screen `width` wide.
    ///
    /// The My Shows bookmark is the top bar's first button, and the bar measures it only
    /// before placing it, so it reports a spot above the screen. It sits level with the
    /// More button, mirrored on the other side, so it's placed by that button instead.
    static func frame(of step: TutorialStep, in targets: [TutorialStep: CGRect], screenWidth width: CGFloat) -> CGRect? {
        guard let frame = targets[step] else { return nil }
        guard step == .myShows, frame.minY < 0, let more = targets[.more], more.minY >= 0 else { return frame }
        // The More button's group has 6 points of padding past its right edge, the same
        // padding the bookmark's group has on its left.
        let leadingEdge = width - (more.maxX + 6)
        return CGRect(x: leadingEdge, y: more.midY - frame.height / 2, width: frame.width, height: frame.height)
    }

    var body: some View {
        GeometryReader { geometry in
            // The overlay's own position on screen, to turn screen positions into its own.
            let origin = geometry.frame(in: .global).origin
            if steps.indices.contains(stepIndex),
               let target = Self.frame(of: steps[stepIndex], in: targets, screenWidth: geometry.size.width) {
                let step = steps[stepIndex]
                let hole = Self.outline(around: target.offsetBy(dx: -origin.x, dy: -origin.y), in: geometry.size)
                let showsCardBelow = hole.midY < geometry.size.height / 2
                ZStack(alignment: .topLeading) {
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: geometry.size))
                        path.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14))
                    }
                    .fill(.black.opacity(0.65), style: FillStyle(eoFill: true))
                    // Taps outside the card do nothing, so the tip can't be missed.
                    .contentShape(Rectangle())
                    .onTapGesture {}

                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.white, lineWidth: 2)
                        .frame(width: hole.width, height: hole.height)
                        .offset(x: hole.minX, y: hole.minY)
                        .allowsHitTesting(false)

                    card(for: step)
                        .frame(maxWidth: 360)
                        .padding(.horizontal, 16)
                        .frame(width: geometry.size.width)
                        .alignmentGuide(.top) { dimensions in
                            showsCardBelow ? -(hole.maxY + 12) : -(hole.minY - 12) + dimensions.height
                        }
                }
                .animation(.snappy, value: stepIndex)
            }
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
        .onChange(of: steps.isEmpty) {
            if steps.isEmpty { onFinish() }
        }
    }

    private func card(for step: TutorialStep) -> some View {
        let isLast = stepIndex == steps.count - 1
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(stepIndex + 1) OF \(steps.count)")
                .font(TicketFont.printed(size: 12, relativeTo: .caption, bold: true))
                .tracking(1.5)
                .foregroundStyle(.secondary)
            Text(step.title.uppercased())
                .font(TicketFont.headline(size: 24, relativeTo: .title3))
            Text(step.message)
                .font(TicketFont.printed(size: 15, relativeTo: .body))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if stepIndex > 0 {
                    Button("Back") { stepIndex -= 1 }
                        .font(TicketFont.printed(size: 15, relativeTo: .body))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                Spacer()
                Button(isLast ? "Got It" : "Next") {
                    if isLast { onFinish() } else { stepIndex += 1 }
                }
                .font(TicketFont.printed(size: 16, relativeTo: .body, bold: true))
                .inkProminentButton()
            }
            .padding(.top, 4)
        }
        .padding(PaperLayout.padding)
        .overlay(alignment: .topTrailing) {
            Button(action: onFinish) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Skip tutorial")
        }
        .background(Color.appCard, in: RoundedRectangle(cornerRadius: PaperLayout.cornerRadius))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}
