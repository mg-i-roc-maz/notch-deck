import AppKit
import SwiftUI

/// The first module: the day on a line, the mosaic with the next event and the tiles of the current profile, and a few suggestions.
/// The sheet of a meeting takes their place while it is open.
struct DashboardView: View {
    let model: Model
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var settings: Settings
    @ObservedObject var preparation: Preparation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let item = preparation.item {
                PreparationView(preparation: preparation, tasks: model.tasks, item: item).id(item.id)
                    .transition(.opacity)
            } else {
                day.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: preparation.item?.id)
    }

    private var day: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Above the tiles, so the details of an event can open over them.
            DayTimeline(agenda: model.agenda, settings: settings, preparation: preparation).zIndex(1)
            TileGrid(model: model, dashboard: dashboard, settings: settings)
            if let problem = dashboard.fileProblem {
                FileProblemBanner(problem: problem, retry: dashboard.save, dismiss: dashboard.dismissFileProblem)
            }
            HStack(spacing: 6) {
                if dashboard.editing {
                    Text(L("Trascina per spostare o aggiungere", "Drag to move or add")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                } else {
                    Suggestions(model: model, healthTile: dashboard.current.slots.contains(.water), agenda: model.agenda, health: model.health, system: model.system,
                                shelf: model.shelf, settings: settings)
                }
                ProfileButton(dashboard: dashboard)
            }
            .frame(minHeight: 28)
            if dashboard.editing {
                VStack(spacing: 10) {
                    Catalog(dashboard: dashboard)
                    LookPicker(dashboard: dashboard, weather: model.weather)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.35), value: dashboard.editing)
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: dashboard.current.slots)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.18), value: dashboard.current.sizes)
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.18), value: dashboard.current.eventSize)
    }
}

/// The current profile and the pencil that opens Customize, at the end of the last row.
private struct ProfileButton: View {
    @ObservedObject var dashboard: Dashboard

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(dashboard.profiles) { profile in
                    Button { dashboard.currentID = profile.id } label: {
                        if profile.id == dashboard.currentID { Label(profile.name, systemImage: "checkmark") } else { Text(profile.name) }
                    }
                }
                Divider()
                Button(L("Nuovo profilo", "New profile")) { dashboard.addProfile() }
                if dashboard.profiles.count > 1 { Button(L("Elimina questo profilo", "Delete this profile")) { dashboard.deleteCurrent() } }
            } label: {
                Text(dashboard.current.name).font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .tint(.white)
            .padding(.horizontal, 9).frame(height: 26)
            .background(Color.black.opacity(0.28), in: Capsule())
            .accessibilityLabel(L("Profilo \(dashboard.current.name)", "Profile \(dashboard.current.name)"))
            Button { dashboard.editing.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: dashboard.editing ? "checkmark" : "pencil").font(.system(size: 11, weight: .semibold))
                    if dashboard.editing { Text(L("Fine", "Done")).font(.system(size: 12, weight: .semibold)) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, dashboard.editing ? 11 : 0)
                .frame(minWidth: 26).frame(height: 26)
                .background(dashboard.editing ? Color.blue : Color.black.opacity(0.28), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .help(dashboard.editing ? L("Fine", "Done") : L("Personalizza", "Customize"))
            .accessibilityLabel(dashboard.editing ? L("Fine", "Done") : L("Personalizza", "Customize"))
        }
        .fixedSize()
    }
}

/// In Customize: how strong the colours of the hour are, and glass or coloured tiles. Saved with the profile.
private struct LookPicker: View {
    @ObservedObject var dashboard: Dashboard
    @ObservedObject var weather: Weather

    var body: some View {
        let chosen = dashboard.current.glow ?? .hint
        HStack(spacing: 12) {
            Text(L("Sfondo", "Background")).font(.system(size: 12, weight: .semibold))
            ForEach(Glow.allCases, id: \.self) { glow in
                Button { dashboard.current.glow = glow } label: {
                    HStack(spacing: 7) {
                        SkyView(daylight: weather.light, glow: glow)
                            .frame(width: 58, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(glow == chosen ? Color.blue : Color.white.opacity(0.2), lineWidth: glow == chosen ? 2 : 1))
                        Text(glow.title).font(.system(size: 11, weight: glow == chosen ? .semibold : .regular))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(glow == chosen ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Text(L("Tile", "Tiles")).font(.system(size: 12, weight: .semibold))
            Picker("", selection: Binding(get: { dashboard.current.solid ?? false }, set: { dashboard.current.solid = $0 })) {
                Text(L("Vetro", "Glass")).tag(false)
                Text(L("Colorate", "Coloured")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// A few things worth doing now, each with its button.
private struct Suggestions: View {
    let model: Model
    /// With its tile, Health speaks only there.
    let healthTile: Bool
    @ObservedObject var agenda: Agenda
    @ObservedObject var health: Health
    @ObservedObject var system: SystemStats
    @ObservedObject var shelf: Shelf
    @ObservedObject var settings: Settings

    private struct Hint: Identifiable {
        let id: String
        let color: Color
        let text: String
        let action: String
        let run: () -> Void
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let list = hints(context.date)
            // As many as fit beside the profile.
            HStack(spacing: 0) {
                if !list.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        ForEach(Array((1...list.count).reversed()), id: \.self) { row(Array(list.prefix($0))) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func row(_ list: [Hint]) -> some View {
        HStack(spacing: 6) {
            ForEach(list) { hint in
                Button(action: hint.run) {
                    HStack(spacing: 7) {
                        Circle().fill(hint.color).frame(width: 7, height: 7)
                        Text(hint.text).foregroundStyle(.primary)
                        Text(hint.action + " ›").fontWeight(.semibold).foregroundStyle(Color(red: 0.62, green: 0.79, blue: 1))
                    }
                    .font(.system(size: 12)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Color.black.opacity(0.28), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private func hints(_ now: Date) -> [Hint] {
        var list: [Hint] = []
        let overdue = agenda.reminders.filter(\.overdue).count
        if overdue > 0, settings.isOn(.todo) {
            list.append(Hint(id: "todo", color: Module.todo.color,
                             text: overdue == 1 ? L("1 promemoria scaduto", "1 overdue reminder") : L("\(overdue) promemoria scaduti", "\(overdue) overdue reminders"),
                             action: L("Rivedi", "Review")) { model.module = .todo })
        }
        let sitting = now.timeIntervalSince(health.lastBreak)
        if settings.isOn(.health), !healthTile, health.activity == nil, sitting >= 3600 {
            list.append(Hint(id: "break", color: Module.health.color,
                             text: L("Senza pausa da \(durationText(sitting))", "No break for \(durationText(sitting))"),
                             action: L("Muoviti", "Move")) { health.start(.move) })
        }
        if settings.isOn(.system), system.disk >= 85 {
            list.append(Hint(id: "disk", color: Module.system.color,
                             text: L("Disco al \(Int(system.disk))%", "Disk at \(Int(system.disk))%"),
                             action: L("Libera", "Free up")) { model.module = .system })
        }
        if settings.isOn(.shelf), !shelf.files.isEmpty {
            let count = shelf.files.count
            list.append(Hint(id: "shelf", color: Module.shelf.color,
                             text: count == 1 ? L("1 file sullo scaffale", "1 file on the shelf") : L("\(count) file sullo scaffale", "\(count) files on the shelf"),
                             action: L("Apri", "Open")) { model.module = .shelf })
        }
        return Array(list.prefix(3))
    }
}
