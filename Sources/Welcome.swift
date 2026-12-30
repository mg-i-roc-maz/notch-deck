import SwiftUI

/// The introduction: how to open the panel and its shortcuts, then which sections to keep. Shown once to who is new, and again from Settings.
struct WelcomeView: View {
    @ObservedObject var settings: Settings
    let finish: () -> Void
    @State private var choosing = false
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(choosing ? L("Cosa ti serve?", "What do you need?") : L("Benvenuto in NotchDeck", "Welcome to NotchDeck"))
                    .font(.system(size: 20, weight: .bold))
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($titleFocused)
                Muted(choosing ? L("Spegni ciò che non usi. macOS chiede ogni permesso solo quando usi la funzione che ne ha bisogno.",
                                   "Turn off what you do not use. macOS asks for each permission only when you use the feature that needs it.")
                               : L("Un pannello che scende dall'alto quando ti serve, e se ne va quando sposti il puntatore.",
                                   "A panel that comes down from the top when you need it, and goes when the pointer leaves."))
            }
            if choosing { sections } else { gestures }
            HStack(spacing: 8) {
                Chip(title: L("Salta", "Skip"), action: finish)
                    .keyboardShortcut(.cancelAction)
                    .help(L("Lascia le sezioni come sono; l'introduzione resta nelle Impostazioni", "Leave the sections as they are; the introduction stays in Settings"))
                Spacer()
                if choosing { Chip(title: L("Indietro", "Back")) { choosing = false } }
                Chip(title: choosing ? L("Inizia", "Start") : L("Avanti", "Next"), color: .blue) {
                    if choosing { finish() } else { choosing = true }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(6)
        .onAppear { titleFocused = true }
        .onChange(of: choosing) { titleFocused = true }
    }

    private var gestures: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                way(notch: true, L("Con il notch", "With a notch"), L("Ferma il puntatore sul notch", "Rest the pointer on the notch"))
                way(notch: false, L("Senza notch", "Without a notch"), L("Tocca il bordo in alto, al centro", "Touch the top edge, at the centre"))
            }
            VStack(alignment: .leading, spacing: 8) {
                line(HotKey.label, L("Aggiungi al volo un'attività o una nota, da qualsiasi app", "Quick add a task or a note, from any app"))
                line(Clipboard.shortcut, L("Apri la cronologia della clipboard", "Open the clipboard history"))
                line(nil, L("L'icona nella barra dei menu apre il pannello, cerca gli aggiornamenti ed esce", "The menu bar icon opens the panel, checks for updates and quits"))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    /// A small screen with the place to point at lit up.
    private func way(notch: Bool, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.1))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.35)))
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(bottomLeadingRadius: notch ? 5 : 1, bottomTrailingRadius: notch ? 5 : 1)
                        .fill(notch ? Color.black : Color.blue)
                        .overlay { if notch { UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5).strokeBorder(Color.blue, lineWidth: 1.5) } }
                        .frame(width: 34, height: notch ? 11 : 3)
                }
                .overlay(alignment: .top) { Image(systemName: "cursorarrow").font(.system(size: 13)).offset(x: 5, y: notch ? 6 : 1) }
                .frame(width: 104, height: 66)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Muted(detail).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    private func line(_ keys: String?, _ text: String) -> some View {
        HStack(spacing: 10) {
            Group {
                if let keys { Text(keys).font(.system(size: 12, weight: .semibold, design: .rounded)) } else { Image(systemName: "menubar.rectangle").font(.system(size: 12)) }
            }
            .frame(width: 52, height: 24)
            .background(chipColor, in: RoundedRectangle(cornerRadius: 7))
            Text(text).font(.system(size: 12))
        }
        .accessibilityElement(children: .combine)
    }

    private var sections: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 6) {
            ForEach(Module.allCases.filter { $0 != .settings }) { module in
                Toggle(isOn: Binding(get: { settings.isOn(module) }, set: { settings.set(module, $0) })) {
                    HStack(spacing: 9) {
                        Image(systemName: module.icon).font(.system(size: 13)).foregroundStyle(module.color).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(module.title).font(.system(size: 12, weight: .semibold))
                            Text(module.needs).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .toggleStyle(TrailingSwitch())
                .padding(.horizontal, 12).frame(height: 40)
                .background(cardColor, in: RoundedRectangle(cornerRadius: 11))
            }
        }
    }
}

private extension Module {
    /// What macOS will ask for, or what the section keeps.
    var needs: String {
        switch self {
        case .today: return L("I permessi si chiedono dai riquadri", "Its tiles ask for what they need")
        case .calendar: return L("Chiede il Calendario", "Asks for Calendar")
        case .todo: return L("Chiede i Promemoria", "Asks for Reminders")
        case .notes: return L("Chiede di controllare l'app Note", "Asks to control the Notes app")
        case .day: return L("Chiede Calendario e Promemoria", "Asks for Calendar and Reminders")
        case .clipboard: return L("Conserva ciò che copi, su questo Mac", "Keeps what you copy, on this Mac")
        case .screenTime: return L("Conta le app usate, su questo Mac", "Counts the apps used, on this Mac")
        case .system: return L("Chiede il Finder per vuotare il Cestino", "Asks for Finder to empty the Trash")
        case .dev: return L("Chiede Terminale e Tunnelblick", "Asks for Terminal and Tunnelblick")
        case .health, .shelf, .language, .settings: return L("Nessun permesso", "No permission")
        }
    }
}
