import SwiftUI

/// Fonts that look like a printed concert ticket.
enum TicketFont {
    /// Tall, narrow, bold letters, like the artist and date on a ticket.
    static func headline(size: CGFloat, relativeTo style: Font.TextStyle = .headline) -> Font {
        .custom("DINCondensed-Bold", size: size, relativeTo: style)
    }

    /// Typewriter letters, like the small print a ticket printer adds.
    static func printed(size: CGFloat, relativeTo style: Font.TextStyle = .footnote, bold: Bool = false) -> Font {
        .custom(bold ? "AmericanTypewriter-Bold" : "AmericanTypewriter", size: size, relativeTo: style)
    }
}

/// Bold colors like real tickets come in. Each artist always gets the same one,
/// so their tickets become recognizable. In light mode they're deeper and less
/// saturated, like ink printed on card stock, because the bright versions looked like
/// neon stickers against the cream background.
enum TicketColor {
    static let palette: [Color] = [
        adaptive(light: (0.62, 0.23, 0.20), dark: (0.80, 0.15, 0.22)), // red / brick
        adaptive(light: (0.69, 0.38, 0.18), dark: (0.88, 0.38, 0.13)), // orange / burnt orange
        adaptive(light: (0.66, 0.49, 0.14), dark: (0.70, 0.50, 0.08)), // gold / mustard
        adaptive(light: (0.18, 0.42, 0.40), dark: (0.07, 0.55, 0.50)), // teal / deep teal
        adaptive(light: (0.18, 0.29, 0.44), dark: (0.16, 0.36, 0.70)), // blue / navy
        adaptive(light: (0.37, 0.27, 0.47), dark: (0.42, 0.28, 0.62)), // purple / dusty purple
        adaptive(light: (0.56, 0.21, 0.34), dark: (0.74, 0.13, 0.43)), // magenta / plum
        adaptive(light: (0.24, 0.42, 0.27), dark: (0.16, 0.50, 0.24)), // green / forest
    ]

    /// The stub of a stack of tickets: dark ink in light mode, cream in dark mode.
    static let stackStub = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.95, blue: 0.86, alpha: 1)
            : UIColor(red: 0.17, green: 0.15, blue: 0.13, alpha: 1)
    })

    /// What's printed on a stack's stub: cream on the dark ink in light mode, and the
    /// ticket's own color on the cream in dark mode.
    static func stackStubPrinting(on ticketColor: Color) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(ticketColor).resolvedColor(with: traits)
                : UIColor(red: 0.95, green: 0.91, blue: 0.82, alpha: 1)
        })
    }

    /// What's printed on a ticket: warm off-white in light mode, so it doesn't glare
    /// against the cream, and pure white in dark mode.
    static let printing = adaptive(light: (0.98, 0.96, 0.91), dark: (1, 1, 1))

    private static func adaptive(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    /// Off-white card stock, for a stack's stub and the ADMITTED stamp.
    static let cream = Color(red: 0.98, green: 0.95, blue: 0.86)

    static func forArtist(_ name: String) -> Color {
        palette[paletteIndex(forArtist: name)]
    }

    /// Adds up the name's letters rather than using Swift's hashing, which changes every
    /// launch, so an artist keeps their color.
    static func paletteIndex(forArtist name: String) -> Int {
        let total = ArtistName.normalized(name).unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return total % palette.count
    }
}

/// The rubber stamp on a ticket for a show you're going to: red ink on a cream
/// patch, so it reads on every ticket color, tilted and worn like it was stamped by hand.
struct AdmittedStamp: View {
    private static let ink = Color(red: 0.78, green: 0.10, blue: 0.12)

    var body: some View {
        Text("ADMITTED")
            .font(TicketFont.headline(size: 20, relativeTo: .headline))
            .tracking(1.5)
            .foregroundStyle(Self.ink)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 3)
            .background(TicketColor.cream, in: RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .inset(by: 2.5)
                    .strokeBorder(Self.ink, lineWidth: 2)
            }
            .mask(InkWear())
            .rotationEffect(.degrees(-10))
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Admitted. You're going.")
    }
}

/// Little gaps where the stamp's ink didn't take. Always the same pattern, so the
/// stamp doesn't change as the list redraws.
private struct InkWear: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            context.blendMode = .destinationOut
            var random = SeededRandom(seed: 0xAD_317_7ED)
            for _ in 0..<Int(size.width * size.height / 40) {
                let diameter = CGFloat.random(in: 0.8...2.2, using: &random)
                let gap = CGRect(
                    x: .random(in: 0..<size.width, using: &random),
                    y: .random(in: 0..<size.height, using: &random),
                    width: diameter, height: diameter
                )
                context.fill(Path(ellipseIn: gap), with: .color(.black))
            }
        }
    }
}

/// How the stamp comes and goes: it slams down from above, big and faint, and
/// fades off when the show is no longer Going.
extension AnyTransition {
    static var stampDown: AnyTransition {
        .asymmetric(insertion: .scale(scale: 2.6).combined(with: .opacity), removal: .opacity)
    }
}

/// A printed-card look laid over a ticket's color: fine specks of grain, a few faint
/// paper fibers, and soft light from the top. The same seed always draws the same
/// pattern, so a ticket's grain doesn't change as the list redraws.
struct PaperTexture: View {
    let seed: UInt64

    var body: some View {
        ZStack {
            Canvas { context, size in
                var random = SeededRandom(seed: seed)
                let speckCount = Int(size.width * size.height / 35)
                for _ in 0..<speckCount {
                    let diameter = CGFloat.random(in: 0.6...1.6, using: &random)
                    let speck = CGRect(
                        x: .random(in: 0..<size.width, using: &random),
                        y: .random(in: 0..<size.height, using: &random),
                        width: diameter, height: diameter
                    )
                    let shade: Color = Bool.random(using: &random) ? .white : .black
                    context.fill(Path(ellipseIn: speck), with: .color(shade.opacity(0.16)))
                }
                for _ in 0..<(speckCount / 60) {
                    let start = CGPoint(
                        x: .random(in: 0..<size.width, using: &random),
                        y: .random(in: 0..<size.height, using: &random)
                    )
                    let angle = Double.random(in: 0..<(2 * .pi), using: &random)
                    let length = CGFloat.random(in: 6...16, using: &random)
                    var fiber = Path()
                    fiber.move(to: start)
                    fiber.addLine(to: CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length))
                    context.stroke(fiber, with: .color(.white.opacity(0.08)), lineWidth: 0.6)
                }
            }
            LinearGradient(
                colors: [.white.opacity(0.12), .clear, .black.opacity(0.15)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A seed that stays the same for an artist from launch to launch.
    static func seed(forArtist name: String) -> UInt64 {
        ArtistName.normalized(name).unicodeScalars.reduce(UInt64(17)) { $0 &* 31 &+ UInt64($1.value) }
    }
}

/// A small repeatable random number generator (SplitMix64), so the paper grain is the
/// same every time a ticket is drawn.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

extension Color {
    /// Every screen's background: warm cream in light mode, so the tickets' white
    /// printing stands out against it, and the usual black in dark mode. A shade deeper
    /// than `TicketColor.cream`, so cream stubs and stamps don't blend into it.
    static let appBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .systemBackground
            : UIColor(red: 0.95, green: 0.91, blue: 0.82, alpha: 1)
    })

    /// Cards and grouped rows on top of the background: a light paper tone in light
    /// mode instead of stark white, and the usual dark gray in dark mode.
    static let appCard = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .secondarySystemGroupedBackground
            : UIColor(red: 0.98, green: 0.96, blue: 0.90, alpha: 1)
    })
}

extension View {
    /// A filled button in the app's ink color. Its text is the background color, so it
    /// reads in both modes: cream on near-black in light mode, black on cream in dark mode.
    func inkProminentButton() -> some View {
        buttonStyle(.borderedProminent)
            .foregroundStyle(Color.appBackground)
    }

    /// Puts a screen on the app's background, including any list or form inside it.
    func appBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.appBackground.ignoresSafeArea())
    }

    /// For bars pinned over content: solid in the screen's own color, cream in light mode
    /// and black in dark mode, so tickets disappear cleanly under it. Reaches up under the
    /// navigation bar when the bar is at the top of the screen.
    func appBarBackground() -> some View {
        background(Color.appBackground.ignoresSafeArea(edges: .top))
    }
}

/// A title in the wide, spaced-out print of the "ADMIT ONE" line on every ticket.
struct TicketTitle: View {
    let text: String
    /// Long titles, like some artists' names, shrink to fit instead of being cut off.
    var shrinksToFit = false

    var body: some View {
        Text(text.uppercased())
            // Small enough to leave room for the toolbar buttons beside it.
            .font(TicketFont.printed(size: 16, relativeTo: .headline, bold: true))
            .tracking(3)
            .lineLimit(1)
            .minimumScaleFactor(shrinksToFit ? 0.5 : 1)
            .fixedSize(horizontal: !shrinksToFit, vertical: false)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Titles a pushed screen in the tickets' wide print instead of the system font.
    /// The navigation title stays for VoiceOver and the back button.
    func ticketNavigationTitle(_ title: String) -> some View {
        // The centered item takes the place of the system title.
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            // A solid bar like the concert list's, rather than the system's blur of
            // whatever scrolls under it.
            .scrollEdgeEffectHidden(true, for: .top)
            .toolbarBackground(Color.appBackground, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    TicketTitle(text: title, shrinksToFit: true)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}
