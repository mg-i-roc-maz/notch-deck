import AppKit
import Darwin

/// The focus timer: keeps counting while the panel is closed, and once it ends waits for a choice.
@MainActor
final class FocusTimer: ObservableObject {
    enum State { case stopped, running, paused, finished }
    static let choices = [15, 25, 45, 60]

    /// The minutes chosen last.
    @Published private(set) var minutes: Int
    @Published private(set) var remaining: TimeInterval
    @Published private(set) var state = State.stopped
    private(set) var end = Date()
    private var timer: Timer?

    init() {
        let saved = UserDefaults.standard.integer(forKey: "focusMinutes")
        minutes = Self.choices.contains(saved) ? saved : 25
        remaining = Double(Self.choices.contains(saved) ? saved : 25) * 60
    }

    var length: TimeInterval { Double(minutes) * 60 }
    var running: Bool { state == .running }
    /// How much has gone, 0 to 1.
    var share: Double { 1 - remaining / length }

    /// Sets the length without starting.
    func choose(_ minutes: Int) {
        reset()
        self.minutes = minutes
        remaining = length
        UserDefaults.standard.set(minutes, forKey: "focusMinutes")
    }

    func start(_ minutes: Int) {
        choose(minutes)
        toggle()
    }

    /// Starts, pauses or goes on.
    func toggle() {
        if running {
            stop()
            state = .paused
            return
        }
        if state == .finished { reset() }
        state = .running
        end = Date().addingTimeInterval(remaining)
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func reset() {
        stop()
        state = .stopped
        remaining = length
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard running else { return }
        remaining = max(0, end.timeIntervalSinceNow)
        guard remaining == 0 else { return }
        stop()
        state = .finished
        NSSound(named: "Glass")?.play()
    }

    var text: String {
        let seconds = Int(remaining.rounded(.up))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

@MainActor
final class SystemStats: ObservableObject {
    @Published private(set) var cpu = 0.0
    @Published private(set) var ram = 0.0
    @Published private(set) var ramUsed = 0.0
    @Published private(set) var diskFree = 0.0
    @Published private(set) var diskTotal = 0.0
    @Published private(set) var load = 0.0
    let ramTotal = Double(ProcessInfo.processInfo.physicalMemory)
    private var previous: (busy: Double, total: Double)?
    private var diskRead = Date.distantPast

    func refresh() {
        readCPU()
        readRAM()
        var averages = [0.0, 0.0, 0.0]
        if getloadavg(&averages, 3) > 0 { load = averages[0] }
        guard Date().timeIntervalSince(diskRead) > 10 else { return }
        diskRead = Date()
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        diskFree = Double(values?.volumeAvailableCapacityForImportantUsage ?? 0)
        diskTotal = Double(values?.volumeTotalCapacity ?? 0)
    }

    var disk: Double { diskTotal > 0 ? (diskTotal - diskFree) / diskTotal * 100 : 0 }

    private func readCPU() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = info.cpu_ticks
        let busy = Double(ticks.0) + Double(ticks.1) + Double(ticks.3)
        let total = busy + Double(ticks.2)
        if let previous, total > previous.total {
            cpu = (busy - previous.busy) / (total - previous.total) * 100
        }
        previous = (busy, total)
    }

    private func readRAM() {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let pages = Double(info.active_count) + Double(info.wire_count) + Double(info.compressor_page_count)
        ramUsed = pages * Double(getpagesize())
        ram = ramUsed / ramTotal * 100
    }
}
