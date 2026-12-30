import Foundation

/// Runs a tool (10 s timeout by default) and returns exit status and standard output. The status is -1 if it did not start or ran out of time.
/// - input: written to standard input, for values that must not show up in the process list.
/// - environment, directory: for the tool's process; nil keeps the app's own.
/// - errors: standard error joins the output, to tell one failure from another.
func runTool(_ path: String, _ arguments: [String], timeout: TimeInterval = 10,
             input: String? = nil, environment: [String: String]? = nil,
             directory: URL? = nil, errors: Bool = false) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    if let environment { process.environment = environment }
    if let directory { process.currentDirectoryURL = directory }
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = errors ? pipe : FileHandle.nullDevice
    let stdin = input.map { _ in Pipe() }
    if let stdin { process.standardInput = stdin }
    let exited = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    let deadline = DispatchTime.now() + timeout
    let name = (path as NSString).lastPathComponent
    do { try process.run() } catch {
        Log.failed(.process, "Tool not started", name)
        return (-1, "")
    }

    // Input and output move while the tool runs: a full pipe on either side must not stop the clock.
    let queue = DispatchQueue(label: "it.rocco.notchdeck.tool")
    var data = Data()
    let reader = DispatchIO(type: .stream, fileDescriptor: pipe.fileHandleForReading.fileDescriptor, queue: queue) { _ in
        try? pipe.fileHandleForReading.close()
    }
    reader.setLimit(lowWater: 1)
    reader.read(offset: 0, length: Int.max, queue: queue) { done, part, _ in
        if let part { data.append(contentsOf: part) }
        if done { ended.signal() }
    }
    var writer: DispatchIO?
    if let stdin, let input {
        // A tool that exits before reading must not take the app down with a broken pipe.
        signal(SIGPIPE, SIG_IGN)
        let channel = DispatchIO(type: .stream, fileDescriptor: stdin.fileHandleForWriting.fileDescriptor, queue: queue) { _ in
            try? stdin.fileHandleForWriting.close()
        }
        channel.write(offset: 0, data: Data(input.utf8).withUnsafeBytes { DispatchData(bytes: $0) }, queue: queue) { done, _, _ in
            if done { channel.close() }
        }
        writer = channel
    }

    let late = exited.wait(timeout: deadline) == .timedOut
    if late {
        Log.failed(.process, "Tool stopped: too slow", name)
        process.terminate()
        if exited.wait(timeout: .now() + 1) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            _ = exited.wait(timeout: .now() + 1)
        }
    }
    // A child of the tool can keep the output open after it: read what is there, not until the child ends.
    _ = ended.wait(timeout: max(late ? .now() : deadline, .now() + 0.5))
    reader.close(flags: .stop)
    writer?.close(flags: .stop)
    let output = queue.sync { String(data: data, encoding: .utf8) ?? "" }
    return (late ? -1 : process.terminationStatus, output)
}

let supportFolder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
