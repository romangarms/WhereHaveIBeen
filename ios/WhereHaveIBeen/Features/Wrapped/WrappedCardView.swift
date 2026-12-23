import SwiftUI

extension WrappedTheme {
    var background: RadialGradient {
        let (colors, centre): ([UInt32], UnitPoint) = switch self {
        case .blue: ([0x5A8BC7, 0x3D6BA8, 0x2D5080], .topLeading)
        case .amber: ([0xDB9A35, 0xC27F1C, 0x94590C], .topTrailing)
        case .green: ([0x35A568, 0x1F8A50, 0x14603A], .bottomLeading)
        case .ink: ([0x3E5368, 0x2C3E50, 0x1A2633], .topTrailing)
        case .rose: ([0xEF6F7D, 0xD4475A, 0x9C2A3D], .topLeading)
        case .violet: ([0x8F7AD8, 0x6A55B8, 0x47378A], .bottomTrailing)
        }
        return RadialGradient(colors: colors.map(Color.init(rgb:)), center: centre, startRadius: 0, endRadius: 800)
    }

    /// Dark enough to read on the light map.
    var trackColor: UIColor {
        let rgb: UInt32 = switch self {
        case .blue: 0x1F4F8F
        case .amber: 0xC0560F
        case .green: 0x127A43
        case .ink: 0x1F6FD1
        case .rose: 0xC8203F
        case .violet: 0x5B3FC4
        }
        return UIColor(Color(rgb: rgb))
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(
            red: Double(rgb >> 16 & 0xFF) / 255,
            green: Double(rgb >> 8 & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255)
    }
}

extension Text {
    func wrappedKicker() -> some View {
        font(.footnote.weight(.bold)).textCase(.uppercase).tracking(1.4).opacity(0.9)
    }
}

struct WrappedCardView: View {
    var card: WrappedCard
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        Group {
            switch card.visual {
            case .map(let spec): mapLayout(spec)
            case let visual?: drawingLayout(visual)
            case nil: text
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { card.theme.background.ignoresSafeArea() }
    }

    private var sideBySide: Bool { verticalSizeClass == .compact }

    @ViewBuilder
    private func mapLayout(_ spec: WrappedMapSpec) -> some View {
        let map = WrappedMap(spec: spec, color: card.theme.trackColor)
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 110)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        if sideBySide {
            HStack(spacing: 0) {
                map.ignoresSafeArea()
                text
            }
        } else {
            VStack(spacing: 0) {
                map.frame(minHeight: 220).ignoresSafeArea(edges: [.top, .horizontal])
                WrappedBlocks(blocks: card.blocks)
                    .padding(.vertical, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func drawingLayout(_ visual: WrappedVisual) -> some View {
        let drawing = WrappedDrawing(visual: visual)
        if sideBySide {
            HStack(spacing: 0) {
                drawing.padding(28).frame(maxWidth: .infinity)
                text
            }
        } else {
            let blocks = WrappedBlocks(blocks: card.blocks).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 28) {
                if card.visualBelow { blocks }
                drawing.padding(.horizontal, 28)
                if !card.visualBelow { blocks }
            }
            .padding(.top, 64).padding(.bottom, 24)
        }
    }

    private var text: some View {
        ViewThatFits(in: .vertical) {
            WrappedBlocks(blocks: card.blocks)
            ScrollView { WrappedBlocks(blocks: card.blocks) }
        }
        .padding(.top, 64).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WrappedBlocks: View {
    var blocks: [WrappedBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func view(for block: WrappedBlock) -> some View {
        switch block {
        case .kicker(let text):
            Text(text).wrappedKicker()
        case .hero(let text):
            Text(text).font(.system(size: 54, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
        case .title(let text):
            Text(text).font(.title.weight(.heavy))
        case .big(let value, let unit):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value).font(.system(size: 60, weight: .heavy)).tracking(-1.5).monospacedDigit()
                Text(unit).font(.title2.weight(.bold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityElement(children: .combine)
        case .lead(let text):
            Text(text).font(.title3.weight(.semibold))
        case .note(let text):
            Text(text).font(.subheadline).opacity(0.95)
        case .fine(let text):
            Text(text).font(.caption).opacity(0.85).padding(.top, 6)
        case .rank(let percent):
            Text("Top \(percent)% of the group")
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.white.opacity(0.2), in: .capsule)
        case .months(let km):
            WrappedMonthBars(km: km)
        case .figures(let figures, let columns):
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .topLeading), count: columns), alignment: .leading, spacing: 20) {
                ForEach(Array(figures.enumerated()), id: \.offset) { _, figure in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(figure.value).font(.system(size: 38, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
                        Text(figure.label).font(.footnote).opacity(0.9)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 4)
        case .list(let rows):
            WrappedList(rows: rows)
        case .share(let summary):
            ShareLink(item: summary) { Label("Share summary", systemImage: "square.and.arrow.up") }
                .buttonStyle(WrappedPillStyle())
                .padding(.top, 10)
        }
    }
}

private struct WrappedList: View {
    var rows: [WrappedListRow]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Rectangle().fill(.white.opacity(0.22)).frame(height: 1) }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(.headline.weight(.heavy)).opacity(0.75).frame(width: 18, alignment: .leading)
                    Text(row.name).font(.subheadline.weight(.bold))
                    if row.isHome {
                        Text("Home")
                            .font(.caption2.weight(.bold)).textCase(.uppercase)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.white.opacity(0.22), in: .capsule)
                    }
                    Spacer(minLength: 0)
                    Text(row.value).font(.footnote).opacity(0.9).fixedSize()
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct WrappedMonthBars: View {
    var km: [Double]

    var body: some View {
        let most = max(km.max() ?? 0, 1)
        let top = WrappedText.indexOfMax(km)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(km.enumerated()), id: \.offset) { month, value in
                VStack(spacing: 6) {
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                        .fill(.white.opacity(month == top ? 1 : 0.45))
                        .frame(height: max(3, 140 * value / most))
                    Text(WrappedText.months[month].prefix(1)).font(.caption2.weight(.bold))
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("\(WrappedText.months[month]), \(WrappedText.miles(value)) miles")
            }
        }
        .frame(height: 164, alignment: .bottom)
        .padding(.top, 12)
    }
}
