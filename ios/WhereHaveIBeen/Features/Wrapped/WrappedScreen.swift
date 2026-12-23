import SwiftUI

struct WrappedScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: WrappedModel
    @State private var index: Int
    @State private var forward = true
    @State private var attempt = 0

    init(year: Int, store: TrackStore, startingAt index: Int = 0) {
        _model = State(initialValue: WrappedModel(year: year, store: store))
        _index = State(initialValue: index)
    }

    var body: some View {
        ZStack(alignment: .top) {
            WrappedTheme.ink.background.ignoresSafeArea()
            switch model.phase {
            case .loading:
                WrappedLoadingView(fraction: model.fraction, note: model.note)
            case .ready(let cards):
                story(cards)
            case .empty:
                message("No data for \(String(model.year)) yet", "Once your phone reports a few trips, come back.")
            case .failed(let reason):
                message("Couldn't build your year", reason, retry: true)
            }
            topBar
        }
        .foregroundStyle(.white)
        .statusBarHidden()
        .task(id: attempt) {
            if case .ready = model.phase { return }
            await model.load()
        }
    }

    private var cardCount: Int {
        if case .ready(let cards) = model.phase { return cards.count }
        return 0
    }

    private var topBar: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<cardCount, id: \.self) { item in
                    Capsule().fill(.white.opacity(item <= index ? 1 : 0.35)).frame(height: 3)
                }
            }
            .accessibilityHidden(true)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .frame(width: 32, height: 32)
                    .background(.black.opacity(0.35), in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func story(_ cards: [WrappedCard]) -> some View {
        let current = min(index, cards.count - 1)
        return GeometryReader { proxy in
            WrappedCardView(card: cards[current])
                .id(current)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: forward ? 24 : -24)),
                    removal: .opacity))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .onTapGesture { location in
                    step(location.x < proxy.size.width * 0.3 ? -1 : 1, count: cards.count)
                }
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { drag in
                    let shift = drag.translation
                    guard abs(shift.width) > 50, abs(shift.width) > abs(shift.height) else { return }
                    step(shift.width < 0 ? 1 : -1, count: cards.count)
                })
                .accessibilityAction(named: "Next card") { step(1, count: cards.count) }
                .accessibilityAction(named: "Previous card") { step(-1, count: cards.count) }
        }
    }

    private func step(_ change: Int, count: Int) {
        let target = min(max(min(index, count - 1) + change, 0), count - 1)
        guard target != index else { return }
        forward = change > 0
        withAnimation(.easeOut(duration: 0.3)) { index = target }
    }

    private func message(_ title: String, _ detail: String, retry: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title.weight(.heavy))
            Text(detail).font(.subheadline)
            if retry {
                Button("Try again") { attempt += 1 }
                    .buttonStyle(WrappedPillStyle())
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: 440, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
    }
}

private struct WrappedLoadingView: View {
    var fraction: Double
    var note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("WhereHaveIBeen Wrapped").wrappedKicker()
            Text("Putting your year together…").font(.title.weight(.heavy))
            ProgressView(value: max(0.04, fraction))
                .tint(.white)
                .animation(.easeOut(duration: 0.4), value: fraction)
            Text(note).font(.subheadline)
            Text("The first time can take a few minutes.").font(.footnote).opacity(0.75)
        }
        .frame(maxWidth: 440, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
        .background { WrappedTheme.blue.background.ignoresSafeArea() }
    }
}

struct WrappedPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Color(red: 0.17, green: 0.24, blue: 0.31))
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(.white.opacity(configuration.isPressed ? 0.8 : 1), in: .capsule)
    }
}

/// The way in, at the top of the Stats tab.
struct WrappedBanner: View {
    var year: Int

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Wrapped").wrappedKicker()
                Text("Your \(String(year))").font(.title.weight(.heavy))
                Text("The year in miles, places and maps").font(.subheadline).opacity(0.9)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.body.weight(.bold)).opacity(0.8)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background { WrappedTheme.violet.background }
        .contentShape(.rect)
    }
}
