import Foundation

/// Runs a tool (10 s timeout by default) and returns exit status and standard output.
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
    do { try process.run() } catch { return (-1, "") }
    if let stdin, let input {
        // A tool that exits before reading must not take the app down with a broken pipe.
        signal(SIGPIPE, SIG_IGN)
        try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
    }
    let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    killer.cancel()
    return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

let supportFolder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
