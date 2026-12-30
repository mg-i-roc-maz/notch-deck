import SwiftUI

/// Every tile, in Customize: drag one where it should go, or pick a place and tap one. A tile dropped here is taken away.
struct Catalog: View {
    @ObservedObject var dashboard: Dashboard
    @State private var targeted = false

    var body: some View {
        let slots = dashboard.current.slots
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(hint).font(.system(size: 11)).foregroundStyle(targeted ? Color.red : Color.secondary).lineLimit(1)
                Spacer(minLength: 4)
                if dashboard.selection == .event || dashboard.selectedKind != nil {
                    Picker("", selection: Binding(get: { dashboard.size(dashboard.selectedKind) }, set: { dashboard.resize(dashboard.selectedKind, $0) })) {
                        ForEach(Dashboard.sizes(dashboard.selectedKind), id: \.self) { Text($0.letter).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .accessibilityLabel(L("Misura", "Size"))
                }
                Text(L("\(slots.count) di \(Dashboard.maxTiles)", "\(slots.count) of \(Dashboard.maxTiles)"))
                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: Capsule())
                if dashboard.canRemove {
                    Button { dashboard.removeSelected() } label: {
                        Text(L("Rimuovi tile", "Remove tile")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.red)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.red.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(WidgetKind.catalog) { kind in
                    let shown = slots.contains(kind)
                    HStack(spacing: 6) {
                        Image(systemName: kind.icon).font(.system(size: 12)).foregroundStyle(Color.accentColor)
                            .frame(width: 18, height: 18)
                        Text(kind.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 32)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                    .onTapGesture { dashboard.choose(kind) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .opacity(shown ? 0.4 : 1)
                    .modifier(TileDrag(enabled: true, payload: "kind:" + kind.rawValue, kind: kind))
                    .help(shown ? L("\(kind.title): già tra le tile", "\(kind.title): already shown") : kind.title)
                }
            }
        }
        .padding(10)
        .background((targeted ? Color.red.opacity(0.12) : Color.white.opacity(0.04)), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(targeted ? Color.red.opacity(0.7) : Color.white.opacity(0.14), style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [4, 3]))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, item.hasPrefix("tile:"), let kind = Dashboard.kind(item) else { return false }
            return dashboard.remove(kind)
        } isTargeted: { targeted = $0 }
        .animation(.easeOut(duration: 0.15), value: targeted)
    }

    private var hint: String {
        if targeted { return L("Rilascia per togliere la tile", "Let go to remove the tile") }
        if dashboard.selection == .add { return L("Scegli la tile da aggiungere", "Choose the tile to add") }
        if dashboard.selection == .event { return L("Scegli la misura del prossimo evento", "Choose the size of the next event") }
        if let kind = dashboard.selectedKind {
            return L("Sostituisci «\(kind.title)» con… (quelle già mostrate si scambiano)",
                     "Replace “\(kind.title)” with… (tiles already shown swap places)")
        }
        return L("Trascina una tile dove vuoi · sposta quelle sopra · trascinala qui per toglierla",
                 "Drag a tile where you want it · move the ones above · drop one here to remove it")
    }
}
