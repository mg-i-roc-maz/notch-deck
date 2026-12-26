import Carbon.HIToolbox
import SwiftUI

enum CaptureKind: String, CaseIterable {
    case todo, note, jot

    var title: String {
        switch self {
        case .todo: return L("Attività", "To do")
        case .note: return L("Nota", "Note")
        case .jot: return L("Appunto", "Jotting")
        }
    }
    var icon: String {
        switch self {
        case .todo: return "checklist"
        case .note: return "note.text"
        case .jot: return "text.append"
        }
    }
    var color: Color { self == .todo ? Module.todo.color : self == .note ? Module.notes.color : .cyan }
    var prompt: String {
        switch self {
        case .todo: return L("Cosa devi fare?", "What do you have to do?")
        case .note: return L("Scrivi una nuova nota", "Write a new note")
        case .jot: return L("Aggiungi una riga agli Appunti", "Add a line to Jottings")
        }
    }
    var done: String {
        switch self {
        case .todo: return L("Aggiunta ai Promemoria", "Added to Reminders")
        case .note: return L("Nota salvata", "Note saved")
        case .jot: return L("Aggiunto agli Appunti", "Added to Jottings")
        }
    }
}

/// The quick tip: one line, filed as a task, a note or a jotting. What is written stays until it is saved.
@MainActor
final class Capture: ObservableObject {
    @Published var open = false
    @Published var text = ""
    @Published var kind = CaptureKind(rawValue: UserDefaults.standard.string(forKey: "captureKind") ?? "") ?? .todo {
        didSet {
            UserDefaults.standard.set(kind.rawValue, forKey: "captureKind")
            problem = nil
        }
    }
    @Published var problem: String?
    /// What was just saved, for the moment the confirmation stays on screen.
    @Published private(set) var confirmed: CaptureKind?
    /// Closes the panel, when it was opened only to write this.
    var onFinish: (() -> Void)?
    private var closesPanel = false
    private var leaving: Task<Void, Never>?

    func show(closesPanel: Bool = false) {
        leaving?.cancel()
        confirmed = nil
        problem = nil
        self.closesPanel = closesPanel
        open = true
    }

    func dismiss() {
        leaving?.cancel()
        open = false
        if closesPanel { onFinish?() }
    }

    func saved() {
        text = ""
        problem = nil
        confirmed = kind
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }
}

struct CaptureTip: View {
    @ObservedObject var model: Model
    @ObservedObject var capture: Capture
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if capture.open {
                tip.transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.3), value: capture.open)
    }

    private var tip: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let kind = capture.confirmed {
                Label(kind.done, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(kind.color)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                HStack(spacing: 6) {
                    ForEach(Array(CaptureKind.allCases.enumerated()), id: \.element) { index, kind in
                        let selected = capture.kind == kind
                        Button { capture.kind = kind; focused = true } label: {
                            Label(kind.title, systemImage: kind.icon).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(selected ? kind.color : .secondary)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(selected ? kind.color.opacity(0.2) : Color.white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(PressStyle())
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                        .help("⌘\(index + 1)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                    IconButton(symbol: "xmark", help: L("Chiudi", "Close")) { capture.dismiss() }
                }
                HStack(spacing: 8) {
                    TextField(capture.kind.prompt, text: $capture.text)
                        .textFieldStyle(.plain).font(.system(size: 14)).tint(capture.kind.color)
                        .focused($focused)
                        .onSubmit { model.saveCapture() }
                        .onExitCommand { capture.dismiss() }
                    Image(systemName: "return").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).frame(height: 34)
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                if let problem = capture.problem {
                    Text(problem).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(2)
                }
            }
        }
        .padding(12)
        .frame(width: 380)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.16)))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
        // Next turn of the run loop: the field is not in the window yet when it appears.
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

/// A shortcut that works from any app. A Carbon hot key needs no Accessibility permission, unlike a global event monitor.
@MainActor
final class HotKey {
    static let label = "⌃⌥N"
    private static var actions: [UInt32: () -> Void] = [:]
    /// One handler for every key, told apart by their id: macOS refuses the same one twice.
    private static let handler: Void = {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Lives as long as the app, so the handler is never removed.
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { HotKey.actions[key.id]?() }
            return noErr
        }, 1, &pressed, nil, nil)
    }()

    private var key: EventHotKeyRef?
    private let code: Int
    private let id: UInt32
    /// Off, the shortcut is free for other apps.
    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled {
                RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4E44_434B, id: id),
                                    GetApplicationEventTarget(), 0, &key)
            } else if let key {
                UnregisterEventHotKey(key)
                self.key = nil
            }
        }
    }

    /// Control and Option with the key of this code.
    init(_ code: Int, id: UInt32, action: @escaping () -> Void) {
        self.code = code
        self.id = id
        _ = Self.handler
        Self.actions[id] = action
    }
}
