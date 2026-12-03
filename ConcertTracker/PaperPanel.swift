import SwiftUI

/// Spacing shared by paper panels and the pieces printed on them.
enum PaperLayout {
    /// The space between a panel's edge and what's printed on it.
    static let padding: CGFloat = 16
    static let cornerRadius: CGFloat = 14
    /// The artist-colored strip across the top of a panel.
    static let bandHeight: CGFloat = 6
}

/// A section of a page printed on plain ticket paper with the paper's speckles. The
/// page's ticket carries the full color; panels stay quiet beside it.
struct PaperPanel<Content: View>: View {
    let paperSeed: UInt64
    /// A thin band of the artist's ticket color across the top, like the colored strip on
    /// a real ticket. Only the panel that matters most gets one, so it stands out.
    var band: Color?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
        }
        .padding(PaperLayout.padding)
        .padding(.top, band == nil ? 0 : PaperLayout.bandHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.appCard.overlay(PaperTexture(seed: paperSeed))
        }
        .overlay(alignment: .top) {
            if let band {
                band
                    .frame(height: PaperLayout.bandHeight)
                    .accessibilityHidden(true)
            }
        }
        // Clipping also trims the tear lines' notches to half circles at the edges.
        .clipShape(RoundedRectangle(cornerRadius: PaperLayout.cornerRadius))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
    }
}

/// The tear line across a panel: a dashed line with a half-circle notch bitten out of
/// each edge, like the line between a ticket and its stub.
struct TearLine: View {
    var body: some View {
        HStack(spacing: 6) {
            notch
            DashedLine(dash: [4, 4])
            notch
        }
        // Reaches past the panel's padding so the notches sit on its edges.
        .padding(.horizontal, -(PaperLayout.padding + TicketShape.notchRadius))
        .accessibilityHidden(true)
    }

    /// Painted in the screen's color, so it looks cut out of the paper.
    private var notch: some View {
        Circle()
            .fill(Color.appBackground)
            .frame(width: TicketShape.notchRadius * 2, height: TicketShape.notchRadius * 2)
    }
}

/// A thin printed dashed line, between rows of a list on paper.
struct DashedLine: View {
    var dash: [CGFloat] = [2, 4]

    var body: some View {
        LineShape()
            .stroke(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: dash))
            .frame(height: 1.5)
            .accessibilityHidden(true)
    }

    private struct LineShape: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return path
        }
    }
}

/// A line of a box-office receipt: the label, dots leading across, and the value.
struct ReceiptRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label.uppercased())
                .font(TicketFont.printed(size: 12, relativeTo: .caption, bold: true))
                .tracking(1.5)
                .foregroundStyle(.secondary)
                .layoutPriority(2)
            DashedLine(dash: [0.1, 5])
                .frame(minWidth: 16)
                .alignmentGuide(.firstTextBaseline) { dimensions in dimensions[.bottom] }
            Text(value)
                .font(TicketFont.printed(size: 16, relativeTo: .body, bold: true))
                .multilineTextAlignment(.trailing)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A rubber stamp the user presses to mark a show: faint and dashed until it's chosen,
/// then inked solid and tilted, like the INTERESTED and ADMITTED stamps on tickets.
struct StampToggle: View {
    let title: String
    /// Left off when the words need all the room.
    var systemImage: String?
    let isOn: Bool
    /// Which way the inked stamp leans, so a row of them doesn't look machine-made.
    let tilt: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label(title.uppercased(), systemImage: systemImage)
                } else {
                    Text(title.uppercased())
                }
            }
                .font(TicketFont.printed(size: 15, relativeTo: .body, bold: true))
                .tracking(1)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.primary.opacity(isOn ? 0.12 : 0))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(style: StrokeStyle(lineWidth: isOn ? 3 : 1.5, dash: isOn ? [] : [5, 4]))
                }
                .opacity(isOn ? 1 : 0.55)
                .rotationEffect(.degrees(isOn ? tilt : 0))
                // Lands a little big, as if pressed down, and settles.
                .scaleEffect(isOn ? 1 : 0.96)
        }
        .buttonStyle(TicketPressStyle())
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A small printed price tag, with the hole a tag hangs from.
struct PriceTagLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .strokeBorder(lineWidth: 1.5)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(text)
                .font(TicketFont.printed(size: 14, relativeTo: .subheadline, bold: true))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 36)
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(lineWidth: 1.5)
        }
        .contentShape(Rectangle())
    }
}

/// A full-width button outlined in ink, for actions printed on paper.
struct InkOutlineLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(TicketFont.printed(size: 16, relativeTo: .body, bold: true))
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(lineWidth: 1.5)
            }
            .contentShape(Rectangle())
    }
}

/// An on/off switch printed in ink, so on and off are easy to tell apart: on is a
/// solid inked pill with the knob at the right, off is a faint dashed outline with
/// the knob at the left.
struct InkSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                switchShape(isOn: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // VoiceOver reads it as a regular switch.
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }

    private func switchShape(isOn: Bool) -> some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? Color.primary : Color.clear)
            Capsule()
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: isOn ? [] : [4, 3]))
                .opacity(isOn ? 1 : 0.5)
            Circle()
                .fill(isOn ? Color.appCard : Color.secondary)
                .padding(4)
        }
        .frame(width: 52, height: 30)
    }
}
