import SwiftUI

struct StatsScreen: View {
    @Environment(AppModel.self) private var app
    @State private var showWrapped = false

    var body: some View {
        let model = app.mineMap
        let wrappedYear = WrappedModel.currentYear()
        let tiles = Dictionary(uniqueKeysWithValues: model.statTiles.map { ($0.id, $0) })
        NavigationStack {
            List {
                Section {
                    Text(scopeLine(model))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 4, trailing: 20))
                }
                Section {
                    Button { showWrapped = true } label: { WrappedBanner(year: wrappedYear) }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets())
                }
                if let distance = tiles["distance"] {
                    Section {
                        StatTileView(tile: distance, compact: false)
                            .padding(.vertical, 6)
                    }
                }
                if let visited = tiles["visited"] {
                    Section {
                        let groups = model.visited?.placeGroups ?? []
                        if groups.isEmpty {
                            VisitedSummary(tile: visited)
                        } else {
                            NavigationLink {
                                PlacesVisitedScreen(groups: groups)
                            } label: {
                                VisitedSummary(tile: visited)
                            }
                        }
                    }
                }
                if model.stats != nil {
                    Section("Records") {
                        ForEach(["area", "altitude", "speed"], id: \.self) { id in
                            let tile = tiles[id]!
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tile.label)
                                    Text(tile.secondary)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(tile.value) \(tile.unit)")
                                    .font(.body.weight(.semibold))
                            }
                        }
                    }
                } else {
                    Section {
                        ContentUnavailableView(
                            "No stats yet",
                            systemImage: "chart.bar",
                            description: Text(model.phase == .idle ? "Nothing loaded yet. Pull the Map tab to refresh." : "Loading your routes…"))
                    }
                }
            }
            .navigationTitle("Stats")
            .fullScreenCover(isPresented: $showWrapped) {
                WrappedScreen(year: wrappedYear, store: app.store, startingAt: app.initialWrappedCard ?? 0)
            }
            .onAppear {
                if app.initialWrappedCard != nil { showWrapped = true }
            }
            .task {
                if !model.hasData, model.phase == .idle {
                    model.reload()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Text(model.configuration.range.title)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
    }

    private func scopeLine(_ model: MapScreenModel) -> String {
        let flights = model.configuration.flightsShown ? "flights included" : "flights excluded"
        return "\(model.configuration.range.title) · \(flights)"
    }
}

private struct VisitedSummary: View {
    let tile: StatTile

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(tile.label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(tile.value)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    Text(tile.unit)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            if let fraction = tile.barFraction {
                CoverageBar(fraction: fraction)
            }
            Text(tile.secondary)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }
}

private struct PlacesVisitedScreen: View {
    let groups: [PlaceGroup]

    var body: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.names, id: \.self) { Text($0) }
                } header: {
                    Text("\(group.title) (\(group.names.count))")
                } footer: {
                    if let note = group.note { Text(note) }
                }
            }
        }
        .navigationTitle("Places visited")
        .navigationBarTitleDisplayMode(.inline)
    }
}
